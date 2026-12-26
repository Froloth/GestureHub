#!/bin/zsh
# GestureHub.app 번들을 만든다.
#   - GestureHub(호스트 앱)와 엔진 모듈 GestureKit(gesturectl, GestureLab, SimHelper),
#     GestureStageKit(SimulatorStageUI, ViewInspector)을 함께 묶고
#   - pick-identity.sh로 고른 개인 인증서로 안쪽부터 서명한다(없으면 ad-hoc + 경고).
#
#   ./scripts/build-app.sh            # build/GestureHub.app 생성
#   ./scripts/build-app.sh --dev      # build/dev/GestureHub.app 생성 (개발용 별도 번들 ID)
#   ./scripts/build-app.sh --open     # 만든 뒤 실행
#   ./scripts/build-app.sh --check-files <앱>  # 만들지 않고, 앱의 파일이 아래 목록과 같은지만 확인
set -euo pipefail

ROOT=${0:A:h:h}
cd "$ROOT"

DEV=0
OPEN_AFTER=0
CHECK_APP=""
while (( $# )); do
  case "$1" in
    --dev) DEV=1 ;;
    --open) OPEN_AFTER=1 ;;
    --check-files)
      [[ -d "${2:-}/Contents" ]] || { echo "--check-files needs an app bundle" >&2; exit 64; }
      CHECK_APP=${2:A}
      shift
      ;;
    -h|--help)
      echo "usage: $0 [--dev] [--open] | --check-files <app>"
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 64
      ;;
  esac
  shift
done

# 저장소에서 번들의 Contents/Resources로 그대로 복사하는 파일: "원본 대상".
# 하나라도 없으면 빌드를 시작하지 않는다.
typeset -a COPIES
COPIES=(
  "scripts/gesturectl-remote gesturectl-remote"
  # Chrome 확장과 설치 파일
  "chrome-extension/manifest.json chrome-extension/manifest.json"
  "chrome-extension/background.js chrome-extension/background.js"
  "scripts/install-extension.sh install-extension.command"
  # 고정 Chromium 설치 스크립트
  "scripts/chromium/provision-chromium.py chromium/provision-chromium.py"
  "scripts/chromium/chromium_runtime.py chromium/chromium_runtime.py"
  # 실기기 러너 소스
  "PhysicalRunner/prepare.py PhysicalRunner/prepare.py"
  "PhysicalRunner/Runner/Runner.swift PhysicalRunner/Runner/Runner.swift"
  # 라이선스와 고지. LICENSE(GPL-3.0)는 GestureHub, TerminalUI, ViewInspector에 적용되고,
  # 아이콘 라이선스는 THIRD_PARTY_NOTICES.md에 있다.
  "LICENSE LICENSE"
  "THIRD_PARTY_NOTICES.md THIRD_PARTY_NOTICES.md"
  "Resources/TerminalUI-NOTICE.md TerminalUI-NOTICE.md"
  "Imported/GestureStageKit/NOTICE.md ViewInspector-NOTICE.md"
  "Imported/Swiftail/LICENSE Swiftail-LICENSE"
  "Imported/Swiftail/THIRD-PARTY-NOTICES.md Swiftail-THIRD-PARTY-NOTICES.md"
  "Imported/BrowserHub/THIRD_PARTY_NOTICES.md BrowserHub-THIRD_PARTY_NOTICES.md"
  "MacPilot/NOTICE.md mac-pilot-NOTICE.md"
  "MacPilot/mac-computer-use/skills/mac-computer-use/LICENSE mac-computer-use-LICENSE"
)

# BrowserHub 화면의 DW 색. 앱 아이콘과 같은 Assets.car에 들어간다.
COLOR_CATALOG="$ROOT/docs/menu-design/.design-env/generated/apple/Assets.xcassets"

# SwiftPM 리소스 번들이 있는 타깃: 파일이 하나라도 있는 Sources/<타깃>/Resources. 복사와 파일 목록이 함께 쓴다.
# 브랜치를 바꾸면 빈 폴더나 .DS_Store, *.pyc만 있는 폴더가 남을 수 있다.
typeset -a RESOURCE_TARGETS
RESOURCE_TARGETS=()
for folder in "$ROOT"/Sources/*/Resources(/N); do
  files=$(find "$folder" -type f ! -name .DS_Store ! -name '*.pyc') || { echo "Could not list the files of $folder" >&2; exit 1; }
  [[ -z "$files" ]] || RESOURCE_TARGETS+=("${folder:h:t}")
done
(( ${#RESOURCE_TARGETS} )) || { echo "No Sources/<target>/Resources folder with files in $ROOT" >&2; exit 1; }

# 번들에 있어야 하는 모든 파일(Contents 기준). 새 파일은 여기나 COPIES에 적어야 빌드가 끝난다.
# Contents/MacOS의 프로그램은 앱의 번들 ID로 등록되어 실행 중인 GestureHub로 세어지므로, 창을 띄우는 도우미는 Contents/Helpers에 둔다.
bundle_files() {
  local entry lang target
  print -l Info.plist _CodeSignature/CodeResources MacOS/{GestureHub,gesturectl,mac-cu,browserctl} Helpers/focus-overlay
  print -l Resources/{AppIcon.icns,Assets.car,GestureHubSimHelper,SimNetInterceptor.dylib}
  print -l Resources/GestureLab.app/{GestureLab,Info.plist,_CodeSignature/CodeResources}
  for lang in ar de en es fr it ja ko nl pl pt ru sv uk zh-Hans zh-Hant; do
    print "Resources/$lang.lproj/Localizable.strings"
  done
  print -l Resources/{en,ko}.lproj/InfoPlist.strings
  for entry in "${COPIES[@]}"; do
    print "Resources/${entry#* }"
  done
  # 리소스 번들의 내용은 각 타깃의 Resources 폴더와 같다.
  for target in "${RESOURCE_TARGETS[@]}"; do
    print "Resources/GestureHub_$target.bundle/Contents/Info.plist"
    (cd "$ROOT/Sources/$target/Resources" && find . -type f ! -name .DS_Store ! -name '*.pyc') \
      | sed "s|^\./|Resources/GestureHub_$target.bundle/Contents/Resources/|" || return 1
  done
}

# 목록을 만드는 명령이 실패하면 불완전한 목록을 비교하지 않고 멈춘다.
check_files() {
  local listed present
  local -a expected found missing extra
  listed=$(bundle_files) || { echo "Could not list the expected files" >&2; return 1; }
  present=$(cd "$1/Contents" && find . ! -type d) || { echo "Could not list the files of $1" >&2; return 1; }
  expected=("${(@f)listed}")
  # 배포 후 검사에서는 stapler가 붙인 공증 티켓도 검증한 뒤 허용한다.
  local ticket="$1/Contents/CodeResources"
  if [[ -n "$CHECK_APP" && -f "$ticket" && ! -L "$ticket" ]] && xcrun stapler validate "$1" >/dev/null 2>&1; then
    expected+=(CodeResources)
  fi
  found=("${(@f)present}")
  found=("${(@)found#./}")
  missing=("${(@)expected:|found}")
  extra=("${(@)found:|expected}")
  (( ${#missing} + ${#extra} )) || return 0
  echo "The files of $1 differ from the list in scripts/build-app.sh:" >&2
  (( ! ${#missing} )) || print -rl -- "  missing: "${^missing} >&2
  (( ! ${#extra} )) || print -rl -- "  not in the list: "${^extra} >&2
  return 1
}

if [[ -n "$CHECK_APP" ]]; then
  check_files "$CHECK_APP"
  exit
fi

for entry in "${COPIES[@]}"; do
  [[ -f "$ROOT/${entry%% *}" ]] || { echo "Missing file for the bundle: ${entry%% *}" >&2; exit 1; }
done
[[ -f "$COLOR_CATALOG/Contents.json" ]] || { echo "Missing color catalog: $COLOR_CATALOG" >&2; exit 1; }

OUT="$ROOT/build"
if (( DEV )); then
  APP_OUT="$OUT/dev"
else
  APP_OUT="$OUT"
fi
APP="$APP_OUT/GestureHub.app"
mkdir -p "$APP_OUT"

if (( DEV )); then
  DEV_EXEC="$APP/Contents/MacOS/GestureHub"
  running_dev=$(ps -axo pid=,command= | awk -v exec="$DEV_EXEC" '
    {
      pid = $1
      sub(/^[[:space:]]*[0-9]+[[:space:]]+/, "")
      if ($0 == exec || index($0, exec " ") == 1) {
        print pid
      }
    }
  ')
  if [[ -n "$running_dev" ]]; then
    echo "Development app is already running from $APP (PID: ${running_dev//$'\n'/ }). Stop it with scripts/run-dev.sh --quit before rebuilding." >&2
    exit 1
  fi
fi

GESTUREKIT_DIR="$ROOT"

typeset -a SWIFT_BUILD_ARGS
SWIFT_BUILD_ARGS=(-c release)
if [[ -n "${SWIFTPM_SCRATCH_PATH:-}" ]]; then
  SWIFT_BUILD_ARGS+=(--scratch-path "$SWIFTPM_SCRATCH_PATH")
fi

# Choose the signing identity before building or deleting the previous app.
IDENTITY_LINE=$("$ROOT/scripts/pick-identity.sh")
read -r SIGN_ID SIGN_KIND SIGN_TEAM <<< "$IDENTITY_LINE"

echo "▸ GestureLab(iOS 검증 앱) 빌드 ($GESTUREKIT_DIR)"
"$GESTUREKIT_DIR/GestureLab/build.sh" >/dev/null

echo "▸ 시뮬레이터 안 도우미(GestureHubSimHelper) 빌드 ($GESTUREKIT_DIR)"
"$GESTUREKIT_DIR/SimHelper/build.sh" >/dev/null

echo "▸ GestureHub, gesturectl release 빌드"
swift build "${SWIFT_BUILD_ARGS[@]}" --product GestureHub
BIN=$(swift build "${SWIFT_BUILD_ARGS[@]}" --show-bin-path)
swift build "${SWIFT_BUILD_ARGS[@]}" --product gesturectl
CTL_BIN=$(swift build "${SWIFT_BUILD_ARGS[@]}" --show-bin-path)
for target in "${RESOURCE_TARGETS[@]}"; do
  [[ -d "$BIN/GestureHub_$target.bundle" ]] || { echo "The build made no GestureHub_$target.bundle" >&2; exit 1; }
done

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers" "$APP/Contents/Resources"
cp "$BIN/GestureHub" "$APP/Contents/MacOS/GestureHub"
cp "$CTL_BIN/gesturectl" "$APP/Contents/MacOS/gesturectl"
cp -R "$GESTUREKIT_DIR/GestureLab/build/GestureLab.app" "$APP/Contents/Resources/GestureLab.app"
cp "$GESTUREKIT_DIR/SimHelper/build/GestureHubSimHelper" "$APP/Contents/Resources/GestureHubSimHelper"
cp "$GESTUREKIT_DIR/SimHelper/build/SimNetInterceptor.dylib" "$APP/Contents/Resources/SimNetInterceptor.dylib"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
# 플러그인 훅(hooks/focus.py)이 실행하는 글로우 표시 도우미.
xcrun swiftc -O -target "$(uname -m)-apple-macos26.0" "$ROOT/hooks/focus-overlay.swift" -o "$APP/Contents/Helpers/focus-overlay"

if (( DEV )); then
  /usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier dev.gesturehub.GestureHub.dev' "$APP/Contents/Info.plist"
  /usr/libexec/PlistBuddy -c 'Set :CFBundleDisplayName GestureHub Dev' "$APP/Contents/Info.plist"
fi

# SwiftPM 리소스 번들. Bundle.module이 Contents/Resources에서 찾는다.
# 이름으로 복사한다. 빌드 폴더에는 다른 제품, 테스트, 이전 빌드의 번들이 남아 있을 수 있다.
for target in "${RESOURCE_TARGETS[@]}"; do
  cp -R "$BIN/GestureHub_$target.bundle" "$APP/Contents/Resources/"
done

for entry in "${COPIES[@]}"; do
  target="$APP/Contents/Resources/${entry#* }"
  mkdir -p "${target:h}"
  cp "$ROOT/${entry%% *}" "$target"
done

# 화면 문자열 번역. 원문(한국어)이 키라서 ko.lproj는 비어 있어도 된다(키가 그대로 보임).
xcrun xcstringstool compile "$ROOT/Resources/Localizable.xcstrings" --output-directory "$APP/Contents/Resources"
mkdir -p "$APP/Contents/Resources/ko.lproj"
: > "$APP/Contents/Resources/ko.lproj/Localizable.strings"
# Info.plist 권한 설명 문자열 번역(en, ko).
xcrun xcstringstool compile "$ROOT/Resources/InfoPlist.xcstrings" --output-directory "$APP/Contents/Resources"

echo "▸ 앱 아이콘(Icon Composer 형식)과 색 카탈로그 컴파일"
# 한 번에 컴파일한다. 두 번째 actool은 첫 번째가 만든 Assets.car를 덮어쓴다.
ACTOOL_LOG="$APP_OUT/actool.plist"
xcrun actool "$ROOT/Resources/AppIcon.icon" "$COLOR_CATALOG" --compile "$APP/Contents/Resources" \
  --platform macosx --target-device mac --minimum-deployment-target 26.0 --app-icon AppIcon \
  --errors --warnings --output-partial-info-plist "$APP_OUT/icon-partial.plist" > "$ACTOOL_LOG" \
  || { cat "$ACTOOL_LOG" >&2; exit 1; }
if grep -q 'com.apple.actool.\(document\.\)\{0,1\}errors' "$ACTOOL_LOG"; then
  cat "$ACTOOL_LOG" >&2
  exit 1
fi
rm -f "$ACTOOL_LOG"

if (( ! DEV )); then
  cp "$ROOT/scripts/gesturectl-remote" "$OUT/gesturectl-remote"
fi

# 안쪽부터 개인 인증서로 서명한다. 인증서 이름이나 해시는 출력하지 않는다.
echo "▸ 코드 서명 (방식: $SIGN_KIND)"

SIM_ENTITLEMENTS="$ROOT/scripts/simulator-entitlements.plist"
APP_ENTITLEMENTS="$ROOT/scripts/app-entitlements.plist"
sign_item() {
  codesign --force --options runtime --timestamp=none --sign "$SIGN_ID" "$@"
}

sign_item --entitlements "$SIM_ENTITLEMENTS" "$APP/Contents/Resources/GestureLab.app"
sign_item --entitlements "$SIM_ENTITLEMENTS" "$APP/Contents/Resources/GestureHubSimHelper"
if [[ -f "$APP/Contents/Resources/SimNetInterceptor.dylib" ]]; then
  sign_item "$APP/Contents/Resources/SimNetInterceptor.dylib"
fi
sign_item --identifier dev.gesturehub.focus-overlay "$APP/Contents/Helpers/focus-overlay"
sign_item --identifier gesturectl "$APP/Contents/MacOS/gesturectl"
# 명령 이름으로 동작을 고르는 링크(선택 로직은 stage 3).
ln -sfn gesturectl "$APP/Contents/MacOS/mac-cu"
ln -sfn gesturectl "$APP/Contents/MacOS/browserctl"
sign_item --entitlements "$APP_ENTITLEMENTS" "$APP"
codesign --verify --strict --deep "$APP"
check_files "$APP"

if (( ! DEV )); then
  cp "$APP/Contents/MacOS/gesturectl" "$OUT/gesturectl"
  cp "$GESTUREKIT_DIR/SimHelper/build/GestureHubSimHelper" "$OUT/GestureHubSimHelper"
  cp "$GESTUREKIT_DIR/SimHelper/build/SimNetInterceptor.dylib" "$OUT/SimNetInterceptor.dylib"
  echo "✓ $APP"
  echo "✓ $OUT/gesturectl"
else
  echo "✓ $APP (dev: dev.gesturehub.GestureHub.dev)"
fi

if (( OPEN_AFTER )); then
  if (( DEV )); then
    "$ROOT/scripts/run-dev.sh"
  else
    open "$APP"
  fi
fi
