#!/usr/bin/env bash
# build.sh / run.sh에서 공통으로 사용하는 질문과 플랫폼별 버전 처리.

read_answer() {
  if ! IFS= read -r "$1"; then
    printf '\n' >&2
    err "입력이 종료되어 작업을 취소했습니다." >&2
    exit 1
  fi
}

# 결과는 첫 번째 인자의 변수에 저장한다. 빈 입력은 기본값을 사용한다.
choose_option() {
  local variable="$1" question="$2" default="$3" answer option index
  shift 3
  printf '\n%s\n' "$question" >&2
  index=1
  for option in "$@"; do
    printf '  %s) %s\n' "$index" "${option#*:}" >&2
    index=$((index + 1))
  done
  while true; do
    printf '선택 [기본 %s]: ' "$default" >&2
    read_answer answer
    answer="${answer:-$default}"
    index=1
    for option in "$@"; do
      if [ "$answer" = "$index" ] || [ "$answer" = "${option%%:*}" ]; then
        printf -v "$variable" '%s' "${option%%:*}"
        return 0
      fi
      index=$((index + 1))
    done
    warn "목록의 번호 또는 옵션 이름을 입력하세요." >&2
  done
}

ask_bool() {
  local variable="$1" question="$2" default="$3" answer label=N
  answer="${!variable:-}"
  if [ -z "$answer" ] && [ -t 0 ]; then
    [ "$default" = true ] && label=Y
    while true; do
      printf '%s [Y/N, 기본 %s]: ' "$question" "$label" >&2
      read_answer answer
      answer="${answer:-$default}"
      case "$answer" in
        y|Y|yes|YES|true|false|n|N|no|NO|1|0) break ;;
        *) warn "Y 또는 N을 입력하세요." >&2 ;;
      esac
    done
  fi
  case "${answer:-$default}" in
    y|Y|yes|YES|true|1) printf -v "$variable" '%s' true ;;
    n|N|no|NO|false|0) printf -v "$variable" '%s' false ;;
    *) err "$variable 값은 true 또는 false여야 합니다." >&2; exit 1 ;;
  esac
}

valid_version_name() { [[ "$1" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; }
valid_build_number() { [[ "$1" =~ ^[0-9]+$ ]]; }

read_platform_version() {
  local file="$1" name number fallback
  if [ -f "$file" ]; then
    name="$(sed -n 's/^appVersion=//p' "$file" | head -n 1)"
    number="$(sed -n 's/^buildNumber=//p' "$file" | head -n 1)"
  else
    fallback="$(awk '/^version:/ {print $2; exit}' pubspec.yaml)"
    name="${fallback%%+*}"
    number="${fallback#*+}"
  fi
  if ! valid_version_name "$name" || ! valid_build_number "$number"; then
    err "버전 형식을 읽을 수 없습니다: $file" >&2
    return 1
  fi
  printf '%s+%s\n' "$name" "$number"
}

compare_versions() {
  awk -v left="$1" -v right="$2" 'BEGIN {
    split(left, a, "."); split(right, b, ".");
    for (i = 1; i <= 3; i++) {
      if (a[i]+0 < b[i]+0) {print -1; exit}
      if (a[i]+0 > b[i]+0) {print 1; exit}
    }
    print 0
  }'
}

# 환경 변수로 버전을 지정할 수도 있다. 예: IOS_BUILD_NAME=1.1.0 IOS_BUILD_NUMBER=1
prepare_platform_version() {
  local platform="$1" context="$2" prefix file label prepared current
  local name_var number_var name number current_name current_number choice=keep comparison
  case "$platform" in
    android*) prefix=ANDROID; label=Android; file=android/release_version.properties ;;
    ios*) prefix=IOS; label=iOS; file=ios/release_version.properties ;;
    *) err "지원하지 않는 플랫폼: $platform"; return 1 ;;
  esac
  prepared="${prefix}_VERSION_READY"
  [ "${!prepared:-false}" = true ] && return 0
  current="$(read_platform_version "$file")" || return 1
  current_name="${current%%+*}"
  current_number="${current#*+}"
  name_var="${prefix}_BUILD_NAME"
  number_var="${prefix}_BUILD_NUMBER"
  name="${!name_var:-}"
  number="${!number_var:-}"

  info "$label 저장된 버전: $current ($file)"
  if [ -n "$name" ] || [ -n "$number" ]; then
    if [ -z "$name" ] || [ -z "$number" ]; then
      err "$name_var 및 $number_var 값을 함께 지정하세요."
      return 1
    fi
  elif [ -t 0 ]; then
    if [ "$context" = release ]; then
      choice=edit
    else
      choose_option choice "$label 앱 버전을 어떻게 사용할까요?" 1 \
        "keep:저장된 버전 사용 ($current)" 'edit:앱 버전과 빌드번호 입력'
    fi
    name="$current_name"
    number="$current_number"
    if [ "$choice" = edit ]; then
      while true; do
        printf '%s 앱 버전 [기본 %s]: ' "$label" "$current_name" >&2
        read_answer name
        name="${name:-$current_name}"
        if ! valid_version_name "$name"; then
          warn "앱 버전은 1.1.0 형식으로 입력하세요."
        elif [ "$context" = release ] && [ "$(compare_versions "$name" "$current_name")" -lt 0 ]; then
          warn "출시 앱 버전은 $current_name 이상이어야 합니다."
        else
          break
        fi
      done
      if [ "$context" = release ]; then
        if [ "$prefix" = IOS ] && [ "$(compare_versions "$name" "$current_name")" -gt 0 ]; then
          number=1
        else
          number=$((10#$current_number + 1))
        fi
      fi
      while true; do
        printf '%s 빌드번호 [기본 %s]: ' "$label" "$number" >&2
        read_answer choice
        choice="${choice:-$number}"
        if ! valid_build_number "$choice"; then
          warn "빌드번호는 0 이상의 정수로 입력하세요."
        elif [ "$context" = release ] &&
          { [ "$prefix" = ANDROID ] || [ "$(compare_versions "$name" "$current_name")" -eq 0 ]; } &&
          [ "$(awk -v a="$choice" -v b="$current_number" 'BEGIN {print (a < b)}')" = 1 ]; then
          warn "빌드번호는 $current_number 이상이어야 합니다."
        else
          number="$choice"
          break
        fi
      done
    fi
  elif [ "$context" = release ]; then
    err "출시 빌드는 터미널에서 버전을 입력하거나 $name_var 및 $number_var 값을 지정하세요."
    return 1
  else
    name="$current_name"
    number="$current_number"
  fi

  if ! valid_version_name "$name" || ! valid_build_number "$number"; then
    err "$label 버전 형식이 올바르지 않습니다: $name+$number"
    return 1
  fi
  if [ "$context" = release ]; then
    comparison="$(compare_versions "$name" "$current_name")"
    if [ "$comparison" -lt 0 ] || {
      { [ "$prefix" = ANDROID ] || [ "$comparison" -eq 0 ]; } &&
      [ "$(awk -v a="$number" -v b="$current_number" 'BEGIN {print (a < b)}')" = 1 ];
    }; then
      err "$label 출시 버전이 저장된 버전보다 낮습니다. 버전을 다시 지정하세요."
      return 1
    fi
  fi
  printf -v "$name_var" '%s' "$name"
  printf -v "$number_var" '%s' "$number"
  printf -v "$prepared" '%s' true
  info "$label 적용 버전: $name+$number (빌드 성공 후 저장)"
}

persist_platform_version() {
  local prefix file name_var number_var name number current temp
  case "$1" in
    android*) prefix=ANDROID; file=android/release_version.properties ;;
    ios*) prefix=IOS; file=ios/release_version.properties ;;
    *) return 1 ;;
  esac
  name_var="${prefix}_BUILD_NAME"
  number_var="${prefix}_BUILD_NUMBER"
  name="${!name_var}"
  number="${!number_var}"
  current="$(read_platform_version "$file")" || return 1
  [ "$current" = "$name+$number" ] && return 0
  temp="$(mktemp "${file}.tmp.XXXXXX")" || return 1
  if ! printf 'appVersion=%s\nbuildNumber=%s\n' "$name" "$number" > "$temp" || ! mv "$temp" "$file"; then
    rm -f "$temp"
    err "버전 파일 저장 실패: $file"
    return 1
  fi
  info "$file 저장: $name+$number"
}
