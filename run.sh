#!/usr/bin/env bash
# 가톨릭 달력 — 대화형 iOS / Android 실행
set -uo pipefail
export PATH="$PATH:$HOME/Programs/flutter/bin:/opt/homebrew/bin"
cd "$(dirname "$0")" || exit 1

info() { printf "\033[1;34m[run]\033[0m %s\n" "$*"; }
warn() { printf "\033[1;33m[run] !\033[0m %s\n" "$*"; }
err()  { printf "\033[1;31m[run] x\033[0m %s\n" "$*"; }
source scripts/mobile-common.sh

usage() {
  cat <<'EOF'
가톨릭 달력 실행
  ./run.sh                         플랫폼 → 기기 종류 → 모드 → 광고 → 서버 UI → 버전 선택
  ./run.sh <대상> [device|simulator] [debug|profile|release]
  ./run.sh --help

대상: ios | android | auto | all | <deviceId>
  auto: 연결된 첫 모바일 기기 / all: iOS + Android 실기기 동시 실행
예:
  ./run.sh ios simulator debug
  ./run.sh android device release
  MODE=debug ADS_ENABLED=false SHOW_REMOTE_STATUS_BADGE=true ./run.sh ios simulator

환경 변수 (지정한 항목은 질문 생략):
  MODE=debug|profile|release        기본 release
  ADS_ENABLED=true|false           광고 (기본 true)
  SHOW_REMOTE_STATUS_BADGE=true|false  서버 상태 UI (기본 false)
  ANDROID_AVD=<이름>               시작할 Android 에뮬레이터
  ANDROID_BUILD_NAME=1.1.0 ANDROID_BUILD_NUMBER=22
  IOS_BUILD_NAME=1.1.0 IOS_BUILD_NUMBER=1

플랫폼별 release_version.properties의 버전을 사용하며, 변경한 버전은 빌드 성공 후 저장합니다.
iOS 실기기는 호환성을 위해 release로 빌드·설치하고 홈 화면에서 직접 실행합니다.
iOS 시뮬레이터는 debug로 실행합니다. 터미널이 없으면 질문 없이 기본값을 사용합니다.
EOF
}

case "${1:-}" in -h|--help) usage; exit 0 ;; esac
[ "$#" -le 3 ] || { err "인자가 너무 많습니다."; usage; exit 1; }
TARGET="${1:-}"
DEVICE_KIND="${2:-}"
if [ -n "${3:-}" ]; then MODE="$3"; fi
case "$DEVICE_KIND" in
  debug|profile|release)
    [ -z "${3:-}" ] || { err "실행 모드가 중복되었습니다."; exit 1; }
    MODE="$DEVICE_KIND"; DEVICE_KIND= ;;
esac
if [ -z "$TARGET" ]; then
  if [ -t 0 ]; then
    choose_option TARGET '어디에서 실행할까요?' 1 \
      'ios:iOS' 'android:Android' 'auto:연결된 첫 모바일 기기' \
      'all:iOS + Android 실기기 동시 실행' 'custom:기기 ID 직접 입력'
    if [ "$TARGET" = custom ]; then
      printf '기기 ID (flutter devices에서 확인): ' >&2
      read_answer TARGET
      [ -n "$TARGET" ] || { err "기기 ID가 비어 있습니다."; exit 1; }
    fi
  else TARGET=auto; fi
fi
case "$TARGET" in -*) err "알 수 없는 옵션: $TARGET"; usage; exit 1 ;; esac
case "$TARGET" in
  ios|android)
    if [ -z "$DEVICE_KIND" ]; then
      if [ -t 0 ]; then
        choose_option DEVICE_KIND '어떤 기기를 사용할까요?' 1 \
          'device:연결된 실기기' 'simulator:시뮬레이터 / 에뮬레이터'
      else DEVICE_KIND=device; fi
    fi
    ;;
  *)
    [ -z "$DEVICE_KIND" ] || { err "기기 종류는 ios/android 대상에서만 지정하세요."; exit 1; }
    ;;
esac
case "$DEVICE_KIND" in ''|device|simulator) ;; *) err "알 수 없는 기기 종류: $DEVICE_KIND"; exit 1 ;; esac
if [ -z "${MODE:-}" ]; then
  if [ -t 0 ]; then
    choose_option MODE '어떤 모드로 실행할까요?' 2 \
      'debug:개발 (테스트 광고)' 'release:출시 모드 (실 광고)' 'profile:성능 측정 (테스트 광고)'
  else MODE=release; fi
fi
case "$MODE" in debug|release|profile) ;; *) err "알 수 없는 MODE: $MODE"; exit 1 ;; esac
command -v flutter >/dev/null 2>&1 || { err "flutter 명령을 찾을 수 없습니다."; exit 1; }
ask_bool ADS_ENABLED '광고를 표시할까요?' true
ask_bool SHOW_REMOTE_STATUS_BADGE '서버 상태 UI를 표시할까요?' false
RUN_DEFINES=(
  --dart-define=ADS_ENABLED="$ADS_ENABLED"
  --dart-define=SHOW_REMOTE_STATUS_BADGE="$SHOW_REMOTE_STATUS_BADGE"
)
ANDROID_APP_ID="com.sidore.catholiccalendar"
IOS_APP_ID="com.sidore.catholiccalendar"
info "실행 설정: 대상=$TARGET / 기기=${DEVICE_KIND:-자동} / 모드=$MODE / 광고=$ADS_ENABLED / 서버 UI=$SHOW_REMOTE_STATUS_BADGE"

android_apk_for_mode() {
  case "$1" in
    debug) printf "build/app/outputs/flutter-apk/app-debug.apk\n" ;;
    profile) printf "build/app/outputs/flutter-apk/app-profile.apk\n" ;;
    release) printf "build/app/outputs/flutter-apk/app-release.apk\n" ;;
  esac
}

android_sdk_dir() {
  if [ -n "${ANDROID_HOME:-}" ]; then
    printf "%s\n" "$ANDROID_HOME"
  elif [ -n "${ANDROID_SDK_ROOT:-}" ]; then
    printf "%s\n" "$ANDROID_SDK_ROOT"
  elif [ -d "$HOME/Library/Android/sdk" ]; then
    printf "%s\n" "$HOME/Library/Android/sdk"
  fi
}

adb_cmd() {
  if command -v adb >/dev/null 2>&1; then
    command -v adb
    return 0
  fi
  local sdk
  sdk="$(android_sdk_dir)"
  if [ -n "$sdk" ] && [ -x "$sdk/platform-tools/adb" ]; then
    printf "%s\n" "$sdk/platform-tools/adb"
    return 0
  fi
  return 1
}

emulator_cmd() {
  if command -v emulator >/dev/null 2>&1; then
    command -v emulator
    return 0
  fi
  local sdk
  sdk="$(android_sdk_dir)"
  if [ -n "$sdk" ] && [ -x "$sdk/emulator/emulator" ]; then
    printf "%s\n" "$sdk/emulator/emulator"
    return 0
  fi
  return 1
}

# 지정 플랫폼(ios|android)과 종류(device|simulator)에 맞는 첫 번째 기기 ID를 출력.
pick_device() {
  flutter devices --machine 2>/dev/null | python3 -c '
import sys, json
plat = sys.argv[1]
kind = sys.argv[2]
try:
    devs = json.load(sys.stdin)
except Exception:
    sys.exit(0)
for d in devs:
    tp = str(d.get("targetPlatform", ""))
    is_emulator = bool(d.get("emulator", False))
    platform_matches = (
        (plat == "ios" and tp.startswith("ios")) or
        (plat == "android" and tp.startswith("android"))
    )
    kind_matches = (
        (kind == "simulator" and is_emulator) or
        (kind == "device" and not is_emulator)
    )
    if platform_matches and kind_matches:
        print(d["id"])
        break
' "$1" "$2"
}

# 기기 메타데이터 출력: "<targetPlatform> <emulator(true|false)>"
device_meta() {
  flutter devices --machine 2>/dev/null | python3 -c '
import sys, json
tid = sys.argv[1]
try:
    devs = json.load(sys.stdin)
except Exception:
    sys.exit(0)
for d in devs:
    if d.get("id") == tid:
        print(str(d.get("targetPlatform", "")), str(d.get("emulator", False)).lower())
        break
' "$1"
}

android_data_free_kb() {
  local id="$1" adb_bin
  adb_bin="$(adb_cmd)" || return 1
  "$adb_bin" -s "$id" shell df -k /data 2>/dev/null \
    | awk 'NR == 2 { gsub(/\r/, "", $4); print $4 }'
}

trim_android_emulator_caches() {
  local id="$1" adb_bin before after
  adb_bin="$(adb_cmd)" || return 0

  before="$(android_data_free_kb "$id" || true)"
  if [ -n "$before" ]; then
    info "Android 에뮬레이터 저장공간 확인: /data 여유 $((before / 1024))MB"
  fi

  # Safe cleanup: ask Android to trim app caches. This does not uninstall apps or
  # wipe user data, but often frees enough space for a release APK install.
  "$adb_bin" -s "$id" shell pm trim-caches 2G >/dev/null 2>&1 || true

  after="$(android_data_free_kb "$id" || true)"
  if [ -n "$after" ] && [ "$after" != "$before" ]; then
    info "Android 에뮬레이터 캐시 정리 후 /data 여유 $((after / 1024))MB"
  fi
}

is_android_install_no_space() {
  local log_file="$1"
  grep -qiE 'not enough space|INSTALL_FAILED_INSUFFICIENT_STORAGE|Requested internal only' "$log_file"
}

first_android_avd() {
  local emulator_bin="$1"
  if [ -n "${ANDROID_AVD:-}" ]; then
    printf "%s\n" "$ANDROID_AVD"
    return 0
  fi
  "$emulator_bin" -list-avds 2>/dev/null | sed '/^[[:space:]]*$/d' | head -n 1
}

wait_for_android_emulator() {
  local timeout="${1:-120}"
  local elapsed=0
  local dev=""

  while [ "$elapsed" -lt "$timeout" ]; do
    dev="$(pick_device android simulator)"
    if [ -n "$dev" ]; then
      printf "%s\n" "$dev"
      return 0
    fi
    sleep 2
    elapsed=$((elapsed + 2))
    if [ $((elapsed % 10)) -eq 0 ]; then
      info "Android 에뮬레이터 부팅 대기 중... (${elapsed}s/${timeout}s)" >&2
    fi
  done
  return 1
}

ensure_android_simulator() {
  local dev adb_bin emulator_bin avd log_file

  dev="$(pick_device android simulator)"
  if [ -n "$dev" ]; then
    printf "%s\n" "$dev"
    return 0
  fi

  adb_bin="$(adb_cmd)" || {
    err "adb를 찾을 수 없습니다. Android Studio/SDK 설치 또는 ANDROID_HOME 설정을 확인하세요." >&2
    return 1
  }
  emulator_bin="$(emulator_cmd)" || {
    err "emulator 명령을 찾을 수 없습니다. Android Studio/SDK 설치 또는 ANDROID_HOME 설정을 확인하세요." >&2
    return 1
  }
  avd="$(first_android_avd "$emulator_bin")"
  if [ -z "$avd" ]; then
    err "사용 가능한 Android AVD가 없습니다. Android Studio ▸ Device Manager에서 에뮬레이터를 생성하세요." >&2
    return 1
  fi

  mkdir -p build/run-logs
  log_file="build/run-logs/android-emulator.log"
  info "Android 에뮬레이터 시작: $avd" >&2
  info "에뮬레이터 로그: $log_file" >&2
  "$adb_bin" start-server >/dev/null 2>&1 || true
  nohup "$emulator_bin" -avd "$avd" >"$log_file" 2>&1 &

  dev="$(wait_for_android_emulator 120)" || {
    err "Android 에뮬레이터가 제한 시간 안에 Flutter 기기로 인식되지 않았습니다." >&2
    warn "로그 확인: tail -f $log_file" >&2
    return 1
  }
  printf "%s\n" "$dev"
}

# 물리 iOS 기기는 install(설치 전용), 그 외는 flutter run.
launch() { # $1 = device id, $2 = label
  local id="$1" label="$2"
  local meta plat emu run_log status version_label apk_path
  local version_args=()
  meta="$(device_meta "$id")"
  plat="${meta%% *}"
  emu="${meta##* }"
  if [[ "$plat" != ios* && "$plat" != android* ]]; then
    err "모바일 기기 정보를 확인할 수 없습니다: $id (flutter devices를 확인하세요)"
    return 1
  fi
  prepare_platform_version "$plat" run || return 1
  case "$plat" in
    android*) version_args=(--build-name="$ANDROID_BUILD_NAME" --build-number="$ANDROID_BUILD_NUMBER") ;;
    ios*) version_args=(--build-name="$IOS_BUILD_NAME" --build-number="$IOS_BUILD_NUMBER") ;;
  esac
  version_label="${version_args[0]#--build-name=}+${version_args[1]#--build-number=}"
  info "$label 버전: $version_label"
  if [[ "$plat" == ios* && "$emu" == "false" ]]; then
    info "$label: 물리 iOS 기기 → flutter install (설치 전용)"
    warn "이 기기(구형 iOS + 최신 Xcode)는 flutter run 자동 실행이 실패하므로 install만 수행합니다."
    [ "$MODE" = release ] || warn "iOS 실기기는 설치 호환성을 위해 release 모드로 빌드합니다."
    info "실기기 설치용 iOS 앱 빌드/서명 중..."
    if ! flutter build ios --release "${RUN_DEFINES[@]}" "${version_args[@]}"; then
      err "iOS 앱 빌드/서명 실패 — Xcode의 Signing & Capabilities 설정을 확인하세요."
      return 1
    fi
    persist_platform_version ios || return 1
    if flutter install --release -d "$id"; then
      info "설치 완료 ✅  아이폰 홈 화면에서 '가톨릭 달력' 아이콘을 탭해 실행하세요."
    else
      err "설치 실패 — 기기 신뢰/개발자 모드 또는 앱 서명 상태를 확인하세요."
      return 1
    fi
  else
    if [[ "$plat" == ios* && "$emu" == "true" && "$MODE" != "debug" ]]; then
      warn "iOS 시뮬레이터는 debug 모드로 전환합니다."
      MODE=debug
    fi
    info "$label 실행 (version=$version_label, mode=$MODE, ads=$ADS_ENABLED, serverBadge=$SHOW_REMOTE_STATUS_BADGE, device=$id)"
    if [[ "$plat" == ios* && "$emu" == "true" ]]; then
      info "iOS 시뮬레이터 앱 빌드 (배포 버전 주입): build/ios/iphonesimulator/Runner.app"
      if ! flutter build ios --simulator --"$MODE" "${RUN_DEFINES[@]}" "${version_args[@]}"; then
        err "iOS 시뮬레이터 앱 빌드 실패"
        return 1
      fi
      persist_platform_version ios || return 1
      if ! xcrun simctl install "$id" build/ios/iphonesimulator/Runner.app; then
        err "iOS 시뮬레이터 설치 실패"
        return 1
      fi
      if xcrun simctl launch "$id" "$IOS_APP_ID"; then
        info "iOS 시뮬레이터 실행 완료"
        return 0
      fi
      err "iOS 시뮬레이터 실행 실패"
      return 1
    fi
    if [[ "$plat" == android* ]]; then
      mkdir -p build/run-logs
      run_log="build/run-logs/android-flutter-run.log"
      apk_path="$(android_apk_for_mode "$MODE")"
      info "Android APK 빌드 (version=$version_label, 배포 버전 주입): $apk_path"
      if ! flutter build apk --"$MODE" "${RUN_DEFINES[@]}" "${version_args[@]}"; then
        err "Android APK 빌드 실패"
        return 1
      fi
      persist_platform_version android || return 1
      if [[ "$emu" == "true" ]]; then
        trim_android_emulator_caches "$id"
      fi
      info "Android APK 실행 (version=$version_label): $apk_path"
      flutter run --"$MODE" -d "$id" --use-application-binary="$apk_path" 2>&1 | tee "$run_log"
      status=${PIPESTATUS[0]}
      if [[ "$emu" == "true" && "$status" -ne 0 ]] && is_android_install_no_space "$run_log"; then
        warn "에뮬레이터 저장공간 부족으로 설치가 실패했습니다. 캐시를 한 번 더 정리한 뒤 재시도합니다."
        trim_android_emulator_caches "$id"
        flutter run --"$MODE" -d "$id" --use-application-binary="$apk_path"
        status=$?
        if [ "$status" -ne 0 ]; then
          warn "계속 실패하면 에뮬레이터에서 불필요한 앱을 삭제하거나 Android Studio Device Manager에서 해당 AVD를 Wipe Data 하세요."
          warn "현재 앱만 지워도 되는 경우: $(adb_cmd 2>/dev/null || printf adb) -s $id uninstall $ANDROID_APP_ID"
        fi
      fi
      return "$status"
    fi
  fi
}

case "$TARGET" in
  auto)
    info "연결된 첫 기기에서 실행 (mode=$MODE, ads=$ADS_ENABLED, serverBadge=$SHOW_REMOTE_STATUS_BADGE)"
    dev="$(pick_device android device)"
    [ -n "$dev" ] || dev="$(pick_device ios device)"
    [ -n "$dev" ] || dev="$(pick_device android simulator)"
    [ -n "$dev" ] || dev="$(pick_device ios simulator)"
    if [ -n "$dev" ]; then
      launch "$dev" "auto"
    else
      err "연결된 모바일 기기가 없습니다. 실기기를 연결하거나 ./run.sh ios simulator 또는 ./run.sh android simulator를 사용하세요."
      exit 1
    fi
    ;;
  ios|android)
    if [[ "$DEVICE_KIND" != "device" && "$DEVICE_KIND" != "simulator" ]]; then
      err "기기 종류는 device 또는 simulator를 사용하세요."
      exit 1
    fi

    if [[ "$TARGET" == "android" && "$DEVICE_KIND" == "simulator" ]]; then
      dev="$(ensure_android_simulator)"
    else
      dev="$(pick_device "$TARGET" "$DEVICE_KIND")"
    fi
    if [ -z "$dev" ]; then
      if [[ "$DEVICE_KIND" == "simulator" ]]; then
        err "$TARGET 시뮬레이터를 찾을 수 없습니다 (flutter devices 로 확인)"
      else
        err "$TARGET 실기기를 찾을 수 없습니다 (flutter devices 로 확인)"
      fi
      exit 1
    fi

    if [[ "$DEVICE_KIND" == "simulator" ]]; then
      launch "$dev" "$TARGET simulator" "$TARGET"
    else
      launch "$dev" "$TARGET device" "$TARGET"
    fi
    ;;
  all)
    ios_dev="$(pick_device ios device)"
    and_dev="$(pick_device android device)"
    [ -n "${ios_dev}${and_dev}" ] || { err "실행할 iOS/Android 기기가 없습니다"; exit 1; }
    # 자식 실행 전에 질문을 마친다. 두 플랫폼은 별도 프로세스로 실행한다.
    if [ -n "$ios_dev" ]; then prepare_platform_version ios run || exit 1; fi
    if [ -n "$and_dev" ]; then prepare_platform_version android run || exit 1; fi
    mkdir -p build/run-logs
    pids=()
    if [ -n "$ios_dev" ]; then
      info "iOS 실행 → build/run-logs/ios.log"
      (launch "$ios_dev" 'ios device' ios) >build/run-logs/ios.log 2>&1 &
      pids+=("$!")
    else warn "iOS 기기 없음"; fi
    if [ -n "$and_dev" ]; then
      info "Android 실행 → build/run-logs/android.log"
      (launch "$and_dev" 'android device' android) >build/run-logs/android.log 2>&1 &
      pids+=("$!")
    else warn "Android 기기 없음"; fi
    info "로그 확인: tail -f build/run-logs/*.log"
    status=0
    for pid in "${pids[@]}"; do wait "$pid" || status=1; done
    exit "$status"
    ;;
  *)
    launch "$TARGET" "지정 기기"
    ;;
esac
