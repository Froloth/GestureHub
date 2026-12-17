#!/bin/zsh
# 배포용 DMG를 만든다: Developer ID 서명(강화된 런타임) → 앱 공증·스테이플 → DMG → DMG 공증·스테이플.
#
#   ./scripts/package-release.sh                 # 서명·DMG·공증·스테이플
#   ./scripts/package-release.sh --skip-notarize # 공증 없이 서명한 DMG만
#
# 필요한 것
#   - 키체인의 "Developer ID Application" 인증서. 여러 개면 SIGN_IDENTITY로 고른다.
#   - 공증 자격 증명 프로필(한 번만 등록, 앱 암호는 직접 입력):
#       xcrun notarytool store-credentials gesturehub --apple-id <Apple ID> --team-id <팀 ID>
#     프로필 이름은 NOTARY_PROFILE로 바꿀 수 있다(기본 gesturehub).
#
# 결과: build/release/GestureHub-<버전>.dmg 와 같은 내용의 build/release/GestureHub.dmg
#       (GitHub Releases에 둘 다 올리면 .../releases/latest/download/GestureHub.dmg 주소가 늘 최신판을 가리킨다)
set -euo pipefail

ROOT=${0:A:h:h}
cd "$ROOT"
NOTARIZE=1
[[ "${1:-}" == "--skip-notarize" ]] && NOTARIZE=0

IDENTITY=${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | sed -nE 's/.*"(Developer ID Application: [^"]+)".*/\1/p' | head -1)}
if [[ -z "$IDENTITY" ]]; then
  echo "✗ Developer ID Application 인증서를 찾지 못했습니다" >&2
  exit 1
fi
PROFILE=${NOTARY_PROFILE:-gesturehub}

./scripts/build-app.sh
APP="$ROOT/build/GestureHub.app"
VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")
OUT="$ROOT/build/release"
rm -rf "$OUT"; mkdir -p "$OUT"

echo "▸ Developer ID 서명: $IDENTITY"
sign() { codesign --force --options runtime --timestamp --sign "$IDENTITY" "$@"; }
# 안쪽부터 서명한다. 시뮬레이터에서 도는 GestureLab·도우미도 같은 인증서로 서명해야 공증을 통과한다.
# 다만 강화된 런타임은 DYLD_ROOT_PATH 같은 환경 변수와 시뮬레이터 런타임 라이브러리 로드를 막아,
# 그대로 서명하면 시뮬레이터에서 실행되지 않는다(GestureLab "No such process", 도우미 "DYLD_ROOT_PATH not set").
# 두 바이너리에만 환경 변수 허용·라이브러리 검증 끔 권한을 붙인다.
SIM_ENTITLEMENTS="$ROOT/scripts/simulator-entitlements.plist"
sign --entitlements "$SIM_ENTITLEMENTS" "$APP/Contents/Resources/GestureLab.app"
sign --entitlements "$SIM_ENTITLEMENTS" "$APP/Contents/Resources/GestureHubSimHelper"
if [[ -f "$APP/Contents/Resources/SimNetInterceptor.dylib" ]]; then
  sign "$APP/Contents/Resources/SimNetInterceptor.dylib"
fi
for bin in "$APP/Contents/Resources/GestureLab.app" "$APP/Contents/Resources/GestureHubSimHelper"; do
  codesign -d --entitlements - "$bin" 2>/dev/null | grep -q allow-dyld-environment-variables \
    || { echo "✗ 시뮬레이터 권한이 빠졌습니다: $bin" >&2; exit 1; }
done
sign "$APP/Contents/MacOS/gesturectl"
sign "$APP"
codesign --verify --strict --deep --verbose=1 "$APP"

notarize() {
  xcrun notarytool submit "$1" --keychain-profile "$PROFILE" --wait | tee "$OUT/notary.log"
  grep -q 'status: Accepted' "$OUT/notary.log" || { echo "✗ 공증 실패: $1" >&2; exit 1; }
}

if (( NOTARIZE )); then
  # 앱에도 공증 티켓을 붙인다. DMG에서 꺼낸 앱을 인터넷 없이 처음 열어도 Gatekeeper가 통과시킨다.
  echo "▸ 앱 공증(몇 분 걸립니다)"
  ZIP="$OUT/GestureHub-app.zip"
  ditto -c -k --keepParent "$APP" "$ZIP"
  notarize "$ZIP"
  rm -f "$ZIP"
  xcrun stapler staple "$APP"
  xcrun stapler validate "$APP"
fi

echo "▸ DMG 만들기"
STAGE=$(mktemp -d)
ditto "$APP" "$STAGE/GestureHub.app"
ln -s /Applications "$STAGE/Applications"
DMG="$OUT/GestureHub-$VERSION.dmg"
hdiutil create -volname "GestureHub $VERSION" -srcfolder "$STAGE" -fs HFS+ -format ULFO -ov "$DMG" >/dev/null
rm -rf "$STAGE"
sign "$DMG"

if (( NOTARIZE )); then
  echo "▸ DMG 공증(몇 분 걸립니다)"
  notarize "$DMG"
  rm -f "$OUT/notary.log"
  xcrun stapler staple "$DMG"
  xcrun stapler validate "$DMG"
  spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"
  spctl --assess --type exec --verbose=2 "$APP"
else
  echo "▸ 공증 건너뜀(--skip-notarize). 받은 사람은 처음 열 때 '그래도 열기'가 필요합니다."
fi

cp "$DMG" "$OUT/GestureHub.dmg"
shasum -a 256 "$OUT"/*.dmg
echo "✓ $DMG"
