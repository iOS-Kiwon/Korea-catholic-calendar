#!/usr/bin/env bash
# 가톨릭 달력 — 대화형 iOS / Android 빌드
set -uo pipefail
export PATH="$PATH:$HOME/Programs/flutter/bin:/opt/homebrew/bin"
cd "$(dirname "$0")" || exit 1

info() { printf "\033[1;34m[build]\033[0m %s\n" "$*"; }
warn() { printf "\033[1;33m[build] !\033[0m %s\n" "$*"; }
err()  { printf "\033[1;31m[build] x\033[0m %s\n" "$*"; }
source scripts/mobile-common.sh

usage() {
  cat <<'EOF'
가톨릭 달력 빌드
  ./build.sh                      대상 → 빌드 종류 → 광고 → 버전 선택
  ./build.sh <대상> [test|release]  생략한 옵션만 질문
  ./build.sh --help

대상: ios | android | aab | apk | all
  android/aab: Android AAB, apk: 설치용 APK, all: Android AAB + iOS
종류: test (iOS 서명 없는 앱) | release (iOS IPA / Android 심사용 빌드)
  snapshot은 test의 별칭입니다. Android는 두 종류 모두 release 모드로 빌드합니다.

환경 변수 (지정한 항목은 질문 생략):
  ADS_ENABLED=true|false          광고 (기본 true)
  OPEN_XCODE=true|false           iOS 빌드 후 Xcode 열기 (기본 false)
  ANDROID_BUILD_NAME=1.1.0 ANDROID_BUILD_NUMBER=22
  IOS_BUILD_NAME=1.1.0 IOS_BUILD_NUMBER=1

모든 빌드는 플랫폼별 release_version.properties의 버전을 명시적으로 적용합니다.
변경한 버전은 해당 플랫폼 빌드 성공 후 저장합니다.
터미널 없이 실행하면 대상 all, 종류 test, 저장된 버전을 사용합니다.
출시 빌드에는 플랫폼별 버전 환경 변수 두 개를 함께 지정해야 합니다.
EOF
}

case "${1:-}" in -h|--help) usage; exit 0 ;; esac
[ "$#" -le 2 ] || { err "인자가 너무 많습니다."; usage; exit 1; }
TARGET="${1:-}"
MODE="${2:-}"
if [ -z "$TARGET" ]; then
  if [ -t 0 ]; then
    choose_option TARGET '어떤 앱을 빌드할까요?' 1 \
      'ios:iOS' 'android:Android AAB' 'apk:Android APK' 'all:Android AAB + iOS'
  else TARGET=all; fi
fi
case "$TARGET" in ios|android|aab|apk|all) ;; *) err "알 수 없는 대상: $TARGET"; usage; exit 1 ;; esac
if [ -z "$MODE" ]; then
  if [ -t 0 ]; then
    choose_option MODE '어떤 종류로 빌드할까요?' 1 \
      'test:확인용 (iOS 서명 없음 / Android release)' 'release:스토어 출시용 (iOS IPA / Android release)'
  else MODE=test; fi
fi
[ "$MODE" = snapshot ] && MODE=test
case "$MODE" in test|release) ;; *) err "알 수 없는 빌드 종류: $MODE"; usage; exit 1 ;; esac
RELEASE=0
[ "$MODE" = release ] && RELEASE=1
FAIL=0
RELEASE_OUTPUT_DIRS=()
command -v flutter >/dev/null 2>&1 || { err "flutter 명령을 찾을 수 없습니다."; exit 1; }
case "$TARGET" in
  ios|all)
    [ "$(uname)" = Darwin ] || { err "iOS 빌드는 macOS에서만 가능합니다."; exit 1; }
    ;;
esac
case "$TARGET" in
  android|aab|apk|all)
    if [ -z "${ANDROID_HOME:-}${ANDROID_SDK_ROOT:-}" ] && [ ! -d "$HOME/Library/Android/sdk" ]; then
      err "Android SDK를 찾을 수 없습니다. ANDROID_HOME 또는 ANDROID_SDK_ROOT를 설정하세요."
      exit 1
    fi
    ;;
esac
ask_bool ADS_ENABLED '광고를 표시할까요?' true
BUILD_DEFINES=(--dart-define=ADS_ENABLED="$ADS_ENABLED")
case "$TARGET" in ios|all) ask_bool OPEN_XCODE '빌드 후 Xcode를 열까요?' false ;; esac

require_android_release_signing() {
  [ "$RELEASE" -eq 0 ] && return

  local props="android/key.properties"
  if [ ! -f "$props" ]; then
    err "Android 심사용 release 빌드에는 $props 파일이 필요합니다."
    err "필수 키: storePassword, keyPassword, keyAlias, storeFile"
    FAIL=1
    return 1
  fi

  local missing=0 key value store_file
  for key in storePassword keyPassword keyAlias storeFile; do
    value="$(sed -n "s/^${key}=//p" "$props" | head -n 1)"
    if [ -z "$value" ]; then
      err "$props에 $key 값이 없습니다."
      missing=1
    fi
  done

  store_file="$(sed -n 's/^storeFile=//p' "$props" | head -n 1)"
  if [ -n "$store_file" ] && [ "${store_file#/}" = "$store_file" ]; then
    store_file="android/app/$store_file"
  fi
  if [ -n "$store_file" ] && [ ! -f "$store_file" ]; then
    err "Android keystore 파일을 찾을 수 없습니다: $store_file"
    missing=1
  fi

  if [ "$missing" -eq 1 ]; then
    FAIL=1
    return 1
  fi
}

case "$TARGET" in android|aab|apk|all) require_android_release_signing || exit 1 ;; esac
case "$TARGET" in
  android|aab|apk|all)
    prepare_platform_version android "$MODE" || exit 1
    ANDROID_BUILD_ARGS=(--build-name="$ANDROID_BUILD_NAME" --build-number="$ANDROID_BUILD_NUMBER")
    ;;
esac
case "$TARGET" in
  ios|all)
    prepare_platform_version ios "$MODE" || exit 1
    IOS_BUILD_ARGS=(--build-name="$IOS_BUILD_NAME" --build-number="$IOS_BUILD_NUMBER")
    ;;
esac
info "빌드 설정: 대상=$TARGET / 종류=$MODE / 광고=$ADS_ENABLED"
info "flutter pub get"
flutter pub get || { err "pub get 실패"; exit 1; }

build_android() {
  local artifact=appbundle output=build/app/outputs/bundle/release
  if [ "$TARGET" = apk ]; then
    artifact=apk
    output=build/app/outputs/flutter-apk
  fi
  info "Android $artifact 빌드 ($ANDROID_BUILD_NAME+$ANDROID_BUILD_NUMBER)"
  if flutter build "$artifact" --release "${BUILD_DEFINES[@]}" "${ANDROID_BUILD_ARGS[@]}"; then
    persist_platform_version android || FAIL=1
    info "산출물: $output"
    [ "$RELEASE" -eq 1 ] && RELEASE_OUTPUT_DIRS+=("$output")
  else
    err "Android 빌드 실패"
    FAIL=1
  fi
}

build_ios() {
  local artifact=ios output=build/ios/iphoneos
  local signing_args=(--no-codesign)
  if [ "$RELEASE" -eq 1 ]; then
    artifact=ipa
    output=build/ios/ipa
    signing_args=()
  fi
  info "iOS $artifact 빌드 ($IOS_BUILD_NAME+$IOS_BUILD_NUMBER)"
  # Bash 3.2의 nounset은 빈 배열 확장을 허용하지 않아 조건부 확장을 사용한다.
  if flutter build "$artifact" --release ${signing_args[@]+"${signing_args[@]}"} "${BUILD_DEFINES[@]}" "${IOS_BUILD_ARGS[@]}"; then
    persist_platform_version ios || FAIL=1
    info "산출물: $output"
    [ "$RELEASE" -eq 1 ] && RELEASE_OUTPUT_DIRS+=("$output")
    if [ "$OPEN_XCODE" = true ]; then
      open -a Xcode ios/Runner.xcworkspace || { err "Xcode 열기 실패"; FAIL=1; }
    fi
  else
    err "iOS 빌드 실패 (Xcode 및 서명 설정을 확인하세요)"
    FAIL=1
  fi
}

case "$TARGET" in
  ios) build_ios ;;
  android|aab|apk) build_android ;;
  all) build_android; build_ios ;;
esac
[ "$FAIL" -eq 0 ] || { err "일부 작업에 실패했습니다."; exit 1; }
info "빌드 완료"
if [ "${#RELEASE_OUTPUT_DIRS[@]}" -gt 0 ] && [ "$(uname)" = Darwin ]; then
  for output in "${RELEASE_OUTPUT_DIRS[@]}"; do
    [ ! -d "$output" ] || open "$output"
  done
fi
