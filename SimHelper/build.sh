#!/bin/zsh
# 시뮬레이터 안에서 실행할 도우미를 iOS 시뮬레이터용으로 빌드한다.
set -euo pipefail
HERE=${0:A:h}
# 소스는 앱에도 함께 들어가는 한 벌뿐이다. 앱은 완성된 도우미가 없으면 이 소스로 빌드한다.
SOURCES="$HERE/../Sources/SimulatorEngine/Resources/SimHelper"
OUT="$HERE/build"
mkdir -p "$OUT"
ARCH=$(uname -m)
[[ "$ARCH" == "x86_64" ]] || ARCH=arm64
xcrun --sdk iphonesimulator clang -target "$ARCH-apple-ios26.0-simulator" -fobjc-arc -O2 \
  -framework Foundation -framework IOKit "$SOURCES/main.m" -o "$OUT/GestureHubSimHelper" \
  -Wl,-sectcreate,__TEXT,__entitlements,"$SOURCES/entitlements.plist"
codesign --force --sign - --timestamp=none "$OUT/GestureHubSimHelper" >/dev/null
echo "built: $OUT/GestureHubSimHelper"

xcrun --sdk iphonesimulator clang -dynamiclib -target "$ARCH-apple-ios17.0-simulator" -fobjc-arc -O2 \
  -framework Foundation -framework CFNetwork "$SOURCES/net_interceptor.m" -o "$OUT/SimNetInterceptor.dylib" \
  -install_name "@rpath/SimNetInterceptor.dylib"
codesign --force --sign - --timestamp=none "$OUT/SimNetInterceptor.dylib" >/dev/null
echo "built: $OUT/SimNetInterceptor.dylib"
