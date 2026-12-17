#!/bin/zsh
# GestureHub.app 번들을 만든다.
#   - GestureHub(호스트 앱)와 외부 엔진 패키지 GestureKit(gesturectl, GestureLab, SimHelper),
#     GestureStageKit(SimulatorStageUI, ViewInspector)을 함께 묶고
#   - ad-hoc 서명한다(개인 개발용. 배포하려면 Developer ID로 다시 서명할 것).
#
#   ./scripts/build-app.sh            # build/GestureHub.app 생성
#   ./scripts/build-app.sh --open     # 만든 뒤 실행
set -euo pipefail

ROOT=${0:A:h:h}
cd "$ROOT"
OUT="$ROOT/build"
APP="$OUT/GestureHub.app"

resolve_pkg_dir() {
  local env_val="$1"
  local name="$2"
  if [[ -n "$env_val" && -d "$env_val" ]]; then
    printf '%s\n' "${env_val:A}"
    return 0
  fi
  if [[ "${GESTUREHUB_FORCE_REMOTE:-0}" != "1" && -f "$ROOT/../$name/Package.swift" ]]; then
    printf '%s\n' "${ROOT:h}/$name"
    return 0
  fi
  if [[ -d "$ROOT/.build/checkouts/$name" ]]; then
    printf '%s\n' "$ROOT/.build/checkouts/$name"
    return 0
  fi
  return 1
}

if ! GESTUREKIT_DIR=$(resolve_pkg_dir "${GESTUREKIT_PATH:-}" "GestureKit"); then
  swift package resolve
  GESTUREKIT_DIR=$(resolve_pkg_dir "${GESTUREKIT_PATH:-}" "GestureKit")
fi
if ! GESTURESTAGEKIT_DIR=$(resolve_pkg_dir "${GESTURESTAGEKIT_PATH:-}" "GestureStageKit"); then
  swift package resolve
  GESTURESTAGEKIT_DIR=$(resolve_pkg_dir "${GESTURESTAGEKIT_PATH:-}" "GestureStageKit")
fi

echo "▸ GestureLab(iOS 검증 앱) 빌드 ($GESTUREKIT_DIR)"
"$GESTUREKIT_DIR/GestureLab/build.sh" >/dev/null

echo "▸ 시뮬레이터 안 도우미(GestureHubSimHelper) 빌드 ($GESTUREKIT_DIR)"
"$GESTUREKIT_DIR/SimHelper/build.sh" >/dev/null

echo "▸ GestureHub, gesturectl release 빌드"
swift build -c release --product GestureHub
BIN=$(swift build -c release --show-bin-path)
swift build -c release --package-path "$GESTUREKIT_DIR" --product gesturectl
CTL_BIN=$(swift build -c release --package-path "$GESTUREKIT_DIR" --show-bin-path)

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/GestureHub" "$APP/Contents/MacOS/GestureHub"
cp "$CTL_BIN/gesturectl" "$APP/Contents/MacOS/gesturectl"
cp -R "$GESTUREKIT_DIR/GestureLab/build/GestureLab.app" "$APP/Contents/Resources/GestureLab.app"
cp "$GESTUREKIT_DIR/SimHelper/build/GestureHubSimHelper" "$APP/Contents/Resources/GestureHubSimHelper"
cp "$GESTUREKIT_DIR/SimHelper/build/SimNetInterceptor.dylib" "$APP/Contents/Resources/SimNetInterceptor.dylib"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"

# SwiftPM 리소스 번들(앱 아이콘 SVG, ViewInspector view-capture, SimulatorEngine SimHelper 소스).
# Bundle.module이 Contents/Resources에서 찾으므로 생성된 모든 리소스 번들을 넣는다.
for bundle in "$BIN"/*_*.bundle(N); do
  if [[ -d "$bundle" ]]; then
    cp -R "$bundle" "$APP/Contents/Resources/${bundle:t}"
  fi
done
for bundle in "$CTL_BIN"/*_*.bundle(N); do
  if [[ -d "$bundle" && ! -d "$APP/Contents/Resources/${bundle:t}" ]]; then
    cp -R "$bundle" "$APP/Contents/Resources/${bundle:t}"
  fi
done

if [[ -f "$GESTURESTAGEKIT_DIR/NOTICE.md" ]]; then
  cp "$GESTURESTAGEKIT_DIR/NOTICE.md" "$APP/Contents/Resources/ViewInspector-NOTICE.md"
fi

# 화면 문자열 번역. 원문(한국어)이 키라서 ko.lproj는 비어 있어도 된다(키가 그대로 보임).
xcrun xcstringstool compile "$ROOT/Resources/Localizable.xcstrings" --output-directory "$APP/Contents/Resources"
mkdir -p "$APP/Contents/Resources/ko.lproj"
: > "$APP/Contents/Resources/ko.lproj/Localizable.strings"
# 번들에 넣은 서드파티 아이콘의 라이선스 고지.
cp "$ROOT/THIRD_PARTY_NOTICES.md" "$APP/Contents/Resources/THIRD_PARTY_NOTICES.md"

echo "▸ 앱 아이콘(Icon Composer 형식) 컴파일"
xcrun actool "$ROOT/Resources/AppIcon.icon" --compile "$APP/Contents/Resources" \
  --platform macosx --minimum-deployment-target 26.0 --app-icon AppIcon \
  --output-partial-info-plist "$OUT/icon-partial.plist" >/dev/null

REMOTE_SCRIPT=""
if [[ -f "$GESTUREKIT_DIR/scripts/gesturectl-remote" ]]; then
  REMOTE_SCRIPT="$GESTUREKIT_DIR/scripts/gesturectl-remote"
elif [[ -f "$ROOT/scripts/gesturectl-remote" ]]; then
  REMOTE_SCRIPT="$ROOT/scripts/gesturectl-remote"
fi
if [[ -n "$REMOTE_SCRIPT" ]]; then
  cp "$REMOTE_SCRIPT" "$APP/Contents/Resources/gesturectl-remote"
  chmod +x "$APP/Contents/Resources/gesturectl-remote"
  cp "$REMOTE_SCRIPT" "$OUT/gesturectl-remote"
  chmod +x "$OUT/gesturectl-remote"
fi

# 안쪽부터 서명한다. GestureLab은 시뮬레이터용이라 build.sh에서 이미 서명했다.
codesign --force --sign - --timestamp=none "$APP/Contents/MacOS/gesturectl"
codesign --force --sign - --timestamp=none "$APP"
cp "$CTL_BIN/gesturectl" "$OUT/gesturectl"
cp "$GESTUREKIT_DIR/SimHelper/build/GestureHubSimHelper" "$OUT/GestureHubSimHelper"
cp "$GESTUREKIT_DIR/SimHelper/build/SimNetInterceptor.dylib" "$OUT/SimNetInterceptor.dylib"

echo "✓ $APP"
echo "✓ $OUT/gesturectl"

if [[ "${1:-}" == "--open" ]]; then
  open "$APP"
fi
