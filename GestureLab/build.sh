#!/bin/zsh
# GestureLab(iOS 검증 앱)을 Xcode 프로젝트 없이 시뮬레이터용으로 빌드하고, 지정한 시뮬레이터에 설치·실행한다.
#
#   ./build.sh                # 빌드만
#   ./build.sh <UDID>         # 빌드 후 설치하고 실행
set -euo pipefail

HERE=${0:A:h}
OUT="$HERE/build"
APP="$OUT/GestureLab.app"
SDK=$(xcrun --sdk iphonesimulator --show-sdk-path)
ARCH=$(uname -m)
[[ "$ARCH" == "x86_64" ]] || ARCH=arm64

rm -rf "$APP"
mkdir -p "$APP"

xcrun --sdk iphonesimulator swiftc \
  -target "$ARCH-apple-ios26.0-simulator" \
  -sdk "$SDK" \
  -module-name GestureLab \
  -parse-as-library \
  -O \
  "$HERE"/Sources/*.swift \
  -o "$APP/GestureLab"

cp "$HERE/Info.plist" "$APP/Info.plist"
codesign --force --sign - --timestamp=none "$APP" >/dev/null
echo "built: $APP"

if [[ $# -ge 1 ]]; then
  UDID=$1
  xcrun simctl install "$UDID" "$APP"
  xcrun simctl terminate "$UDID" dev.gesturehub.GestureLab >/dev/null 2>&1 || true
  xcrun simctl launch "$UDID" dev.gesturehub.GestureLab
fi
