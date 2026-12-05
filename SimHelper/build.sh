#!/bin/zsh
# 시뮬레이터 안에서 실행할 도우미를 iOS 시뮬레이터용으로 빌드한다.
set -euo pipefail
HERE=${0:A:h}
OUT="$HERE/build"
mkdir -p "$OUT"
ARCH=$(uname -m)
[[ "$ARCH" == "x86_64" ]] || ARCH=arm64
xcrun --sdk iphonesimulator clang -target "$ARCH-apple-ios26.0-simulator" -fobjc-arc -O2 \
  -framework Foundation -framework IOKit "$HERE/main.m" -o "$OUT/GestureHubSimHelper" \
  -Wl,-sectcreate,__TEXT,__entitlements,"$HERE/entitlements.plist"
codesign --force --sign - --timestamp=none "$OUT/GestureHubSimHelper" >/dev/null
echo "built: $OUT/GestureHubSimHelper"
