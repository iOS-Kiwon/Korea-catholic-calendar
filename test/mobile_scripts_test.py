"""스크립트의 질문/명령 전달/실패 처리를 가짜 Flutter로 검증한다.

실행: python3 test/mobile_scripts_test.py -v
실제 SDK, 기기, 버전 파일은 변경하지 않는다.
"""

import errno
import json
import os
from pathlib import Path
import pty
import select
import shutil
import subprocess
import tempfile
import time
import unittest


ROOT = Path(__file__).resolve().parents[1]
DEVICES = [
    {"id": "ios-phone", "targetPlatform": "ios", "emulator": False},
    {"id": "ios-sim", "targetPlatform": "ios", "emulator": True},
    {"id": "android-phone", "targetPlatform": "android-arm64", "emulator": False},
    {"id": "android-sim", "targetPlatform": "android-arm64", "emulator": True},
]
MOCK_TOOL = """#!/usr/bin/env python3
import json, os, sys
from pathlib import Path
tool = Path(sys.argv[0]).name
args = sys.argv[1:]
with open(os.environ['MOCK_LOG'], 'a') as log:
    log.write(json.dumps([tool] + args) + '\\n')
if tool == 'uname':
    print('Darwin')
elif tool == 'flutter':
    if args[:1] == ['devices']:
        print(os.environ['MOCK_DEVICES'])
    elif args[:1] == ['build']:
        failure = os.environ.get('MOCK_BUILD_FAILURE')
        if failure == 'all' or failure == args[1]:
            sys.exit(1)
    elif args[:1] == ['install'] and os.environ.get('MOCK_INSTALL_FAILURE'):
        sys.exit(1)
"""


class MobileScriptsTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="kcc scripts ")
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        for relative in ("build.sh", "run.sh", "scripts/mobile-common.sh"):
            target = self.root / relative
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(ROOT / relative, target)
        (self.root / "pubspec.yaml").write_text("version: 1.0.0+1\n")
        for platform, number in (("android", 21), ("ios", 1)):
            directory = self.root / platform
            directory.mkdir()
            (directory / "release_version.properties").write_text(
                f"appVersion=1.0.9\nbuildNumber={number}\n"
            )
        (self.root / "android/app").mkdir()
        (self.root / "android/app/mock.jks").touch()
        (self.root / "android/key.properties").write_text(
            "storePassword=test\nkeyPassword=test\nkeyAlias=test\nstoreFile=mock.jks\n"
        )
        self.bin = self.root / "bin"
        self.bin.mkdir()
        for name in ("flutter", "uname", "open", "xcrun", "adb"):
            target = self.bin / name
            target.write_text(MOCK_TOOL)
            target.chmod(0o755)
        self.log = self.root / "commands.jsonl"
        self.env = os.environ.copy()
        for name in (
            "MODE", "ADS_ENABLED", "SHOW_REMOTE_STATUS_BADGE", "OPEN_XCODE",
            "ANDROID_BUILD_NAME", "ANDROID_BUILD_NUMBER", "IOS_BUILD_NAME",
            "IOS_BUILD_NUMBER", "ANDROID_VERSION_READY", "IOS_VERSION_READY",
        ):
            self.env.pop(name, None)
        self.env.update(
            PATH=f"{self.bin}:{self.env['PATH']}",
            ANDROID_HOME=str(self.root / "sdk"),
            MOCK_LOG=str(self.log),
            MOCK_DEVICES=json.dumps(DEVICES),
        )

    def run_script(self, script, *args, answers=None, **env):
        environment = dict(self.env, **env)
        command = ["/bin/bash", str(self.root / script), *args]
        if answers is None:
            result = subprocess.run(
                command, env=environment, input="", text=True,
                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=15,
            )
            return result.returncode, result.stdout
        master, slave = pty.openpty()
        process = subprocess.Popen(
            command, env=environment, stdin=slave, stdout=slave, stderr=slave,
        )
        os.close(slave)
        output = bytearray()
        try:
            os.write(master, answers.encode())
            deadline = time.monotonic() + 15
            while time.monotonic() < deadline:
                readable, _, _ = select.select([master], [], [], 0.1)
                if readable:
                    try:
                        chunk = os.read(master, 65536)
                    except OSError as error:
                        if error.errno == errno.EIO:
                            break
                        raise
                    if not chunk:
                        break
                    output.extend(chunk)
                elif process.poll() is not None:
                    break
            if process.poll() is None:
                process.wait(timeout=2)
            return process.returncode, output.decode(errors="replace")
        finally:
            if process.poll() is None:
                process.kill()
                process.wait()
            os.close(master)

    def commands(self, *prefix):
        commands = [json.loads(line) for line in self.log.read_text().splitlines()] if self.log.exists() else []
        return [command for command in commands if command[:len(prefix)] == list(prefix)]

    def version(self, platform):
        return (self.root / platform / "release_version.properties").read_text()

    def test_check_build_injects_stored_version(self):
        code, output = self.run_script("build.sh", "ios", "test")
        self.assertEqual(code, 0, output)
        command, = self.commands("flutter", "build")
        for argument in ("ios", "--no-codesign", "--build-name=1.0.9", "--build-number=1"):
            self.assertIn(argument, command)

    def test_interactive_build_validates_answers_and_opens_xcode(self):
        code, output = self.run_script(
            "build.sh", answers="9\n1\n1\nmaybe\n\ny\n2\nbad\n1.1.0\nbad\n1\n",
        )
        self.assertEqual(code, 0, output)
        command, = self.commands("flutter", "build")
        self.assertIn("--build-name=1.1.0", command)
        self.assertIn("--dart-define=ADS_ENABLED=true", command)
        self.assertEqual(self.version("ios"), "appVersion=1.1.0\nbuildNumber=1\n")
        self.assertTrue(self.commands("open", "-a", "Xcode"))

    def test_failed_build_preserves_version(self):
        code, _ = self.run_script(
            "build.sh", "ios", "test", IOS_BUILD_NAME="1.1.0", IOS_BUILD_NUMBER="2",
            MOCK_BUILD_FAILURE="ios", OPEN_XCODE="true",
        )
        self.assertNotEqual(code, 0)
        self.assertEqual(self.version("ios"), "appVersion=1.0.9\nbuildNumber=1\n")
        self.assertFalse(self.commands("open"))

    def test_release_build_requires_explicit_versions_without_terminal(self):
        code, _ = self.run_script("build.sh", "ios", "release")
        self.assertNotEqual(code, 0)
        self.assertFalse(self.commands("flutter"))

    def test_release_ipa_is_signed_and_uses_selected_version(self):
        code, output = self.run_script(
            "build.sh", "ios", "release", IOS_BUILD_NAME="1.1.0", IOS_BUILD_NUMBER="1",
        )
        self.assertEqual(code, 0, output)
        command, = self.commands("flutter", "build")
        self.assertIn("ipa", command)
        self.assertNotIn("--no-codesign", command)

    def test_interactive_android_release_defaults_to_next_build_number(self):
        code, output = self.run_script("build.sh", "android", "release", answers="\n\n\n")
        self.assertEqual(code, 0, output)
        command, = self.commands("flutter", "build")
        self.assertIn("--build-number=22", command)
        self.assertIn("appbundle", command)

    def test_interactive_release_reprompts_for_lower_versions(self):
        code, output = self.run_script(
            "build.sh", "ios", "release", answers="\n\n1.0.8\n1.0.9\n0\n2\n",
        )
        self.assertEqual(code, 0, output)
        command, = self.commands("flutter", "build")
        self.assertIn("--build-name=1.0.9", command)
        self.assertIn("--build-number=2", command)

    def test_android_release_rejects_lower_build_number_across_versions(self):
        code, _ = self.run_script(
            "build.sh", "android", "release", ANDROID_BUILD_NAME="1.1.0", ANDROID_BUILD_NUMBER="1",
        )
        self.assertNotEqual(code, 0)
        self.assertFalse(self.commands("flutter", "build"))

    def test_all_build_saves_only_successful_platform(self):
        code, _ = self.run_script(
            "build.sh", "all", "test", MOCK_BUILD_FAILURE="ios",
            ANDROID_BUILD_NAME="1.1.0", ANDROID_BUILD_NUMBER="22",
            IOS_BUILD_NAME="1.1.0", IOS_BUILD_NUMBER="1",
        )
        self.assertNotEqual(code, 0)
        self.assertIn("appVersion=1.1.0", self.version("android"))
        self.assertIn("appVersion=1.0.9", self.version("ios"))

    def test_interactive_run_selects_simulator_flags_and_version(self):
        code, output = self.run_script(
            "run.sh", answers="1\n2\n2\n\n\n2\n1.1.0\n1\n",
        )
        self.assertEqual(code, 0, output)
        command, = self.commands("flutter", "build")
        for argument in ("--simulator", "--debug", "--build-name=1.1.0",
                         "--dart-define=ADS_ENABLED=true", "--dart-define=SHOW_REMOTE_STATUS_BADGE=false"):
            self.assertIn(argument, command)
        self.assertTrue(self.commands("xcrun", "simctl", "launch", "ios-sim"))

    def test_android_apk_and_noninteractive_run(self):
        code, output = self.run_script("build.sh", "apk", "test", ADS_ENABLED="false")
        self.assertEqual(code, 0, output)
        self.assertIn("--dart-define=ADS_ENABLED=false", self.commands("flutter", "build")[0])
        self.log.unlink()
        code, output = self.run_script("run.sh", "android", "device", "debug")
        self.assertEqual(code, 0, output)
        self.assertIn("--build-number=21", self.commands("flutter", "build")[0])
        self.assertIn("--use-application-binary=build/app/outputs/flutter-apk/app-debug.apk",
                      self.commands("flutter", "run")[0])

    def test_ios_install_failure_is_reported(self):
        code, _ = self.run_script("run.sh", "ios", "device", MOCK_INSTALL_FAILURE="1")
        self.assertNotEqual(code, 0)

    def test_all_run_propagates_child_failure(self):
        code, _ = self.run_script("run.sh", "all", MOCK_BUILD_FAILURE="ios")
        self.assertNotEqual(code, 0)
        self.assertEqual(len(self.commands("flutter", "build")), 2)

    def test_eof_cancels_instead_of_looping(self):
        code, output = self.run_script("build.sh", answers="\x04")
        self.assertNotEqual(code, 0)
        self.assertIn("취소", output)
        self.assertFalse(self.commands("flutter"))

    def test_invalid_configuration_does_not_build(self):
        for env in ({"ADS_ENABLED": "maybe"}, {"IOS_BUILD_NAME": "1.1.0"}):
            with self.subTest(env=env):
                code, _ = self.run_script("build.sh", "ios", "test", **env)
                self.assertNotEqual(code, 0)
                self.assertFalse(self.commands("flutter", "build"))


if __name__ == "__main__":
    unittest.main()
