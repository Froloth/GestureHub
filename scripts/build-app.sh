#!/bin/zsh
# GestureHub.app 번들을 만든다.
#   - release 빌드한 GestureHub, gesturectl을 묶고
#   - iOS 검증 앱 GestureLab.app을 Resources에 넣고
#   - ad-hoc 서명한다(개인 개발용. 배포하려면 Developer ID로 다시 서명할 것).
#
#   ./scripts/build-app.sh            # build/GestureHub.app 생성
#   ./scripts/build-app.sh --open     # 만든 뒤 실행
set -euo pipefail

ROOT=${0:A:h:h}
cd "$ROOT"
OUT="$ROOT/build"
APP="$OUT/GestureHub.app"

echo "▸ GestureLab(iOS 검증 앱) 빌드"
"$ROOT/GestureLab/build.sh" >/dev/null

echo "▸ 시뮬레이터 안 도우미(GestureHubSimHelper) 빌드"
"$ROOT/SimHelper/build.sh" >/dev/null

echo "▸ GestureHub, gesturectl release 빌드"
swift build -c release --product GestureHub
swift build -c release --product gesturectl
BIN=$(swift build -c release --show-bin-path)

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/GestureHub" "$APP/Contents/MacOS/GestureHub"
cp "$BIN/gesturectl" "$APP/Contents/MacOS/gesturectl"
cp -R "$ROOT/GestureLab/build/GestureLab.app" "$APP/Contents/Resources/GestureLab.app"
cp "$ROOT/SimHelper/build/GestureHubSimHelper" "$APP/Contents/Resources/GestureHubSimHelper"
cp "$ROOT/SimHelper/build/SimNetInterceptor.dylib" "$APP/Contents/Resources/SimNetInterceptor.dylib"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
# SwiftPM 리소스 번들(인스펙터 아이콘 SVG 등). 앱은 Contents/Resources 안에서 찾는다.
if [[ -d "$BIN/GestureHub_GestureHub.bundle" ]]; then
  cp -R "$BIN/GestureHub_GestureHub.bundle" "$APP/Contents/Resources/GestureHub_GestureHub.bundle"
fi
# 3D 뷰 검사 리소스 번들(Packages/ViewInspector의 view-capture 도우미). Bundle.module이 Contents/Resources에서 찾고,
# 번들이 없으면 앱이 멈추므로 반드시 넣는다.
cp -R "$BIN/ViewInspector_ViewInspector.bundle" "$APP/Contents/Resources/ViewInspector_ViewInspector.bundle"
cp "$ROOT/Packages/ViewInspector/NOTICE.md" "$APP/Contents/Resources/ViewInspector-NOTICE.md"
# 화면 문자열 번역. 원문(한국어)이 키라서 ko.lproj는 비어 있어도 된다(키가 그대로 보임).
xcrun xcstringstool compile "$ROOT/Resources/Localizable.xcstrings" --output-directory "$APP/Contents/Resources"
mkdir -p "$APP/Contents/Resources/ko.lproj"
: > "$APP/Contents/Resources/ko.lproj/Localizable.strings"
# 번들에 넣은 서드파티 아이콘의 라이선스 고지.
cp "$ROOT/THIRD_PARTY_NOTICES.md" "$APP/Contents/Resources/THIRD_PARTY_NOTICES.md"

echo "▸ 앱 아이콘(Icon Composer 형식) 컴파일"
# macOS 26의 레이어 아이콘(Assets.car)과 이전 방식 대체본(AppIcon.icns)을 함께 만든다.
xcrun actool "$ROOT/Resources/AppIcon.icon" --compile "$APP/Contents/Resources" \
  --platform macosx --minimum-deployment-target 26.0 --app-icon AppIcon \
  --output-partial-info-plist "$OUT/icon-partial.plist" >/dev/null

if [[ -f "$ROOT/scripts/gesturectl-remote" ]]; then
  cp "$ROOT/scripts/gesturectl-remote" "$APP/Contents/Resources/gesturectl-remote"
  chmod +x "$APP/Contents/Resources/gesturectl-remote"
  cp "$ROOT/scripts/gesturectl-remote" "$OUT/gesturectl-remote"
  chmod +x "$OUT/gesturectl-remote"
fi

# 안쪽부터 서명한다. GestureLab은 시뮬레이터용이라 build.sh에서 이미 서명했다.
codesign --force --sign - --timestamp=none "$APP/Contents/MacOS/gesturectl"
codesign --force --sign - --timestamp=none "$APP"
cp "$BIN/gesturectl" "$OUT/gesturectl"
cp "$ROOT/SimHelper/build/GestureHubSimHelper" "$OUT/GestureHubSimHelper"
cp "$ROOT/SimHelper/build/SimNetInterceptor.dylib" "$OUT/SimNetInterceptor.dylib"

echo "✓ $APP"
echo "✓ $OUT/gesturectl"

if [[ "${1:-}" == "--open" ]]; then
  open "$APP"
fi
