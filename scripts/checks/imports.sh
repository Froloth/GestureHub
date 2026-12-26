#!/bin/bash
set -euo pipefail
# SwiftLint resolves "included" relative to the old manifest and would scan
# PairingDemo once per input directory. Keep upstream rules and supply our paths.
config="$EYEBUILD_DIR/swiftail.yml"
sed '/^included:/,/^$/d' Imported/Swiftail/.swiftlint.yml > "$config"
folders=(Sources/Swiftail* Tests/Swiftail*)
count=$(find "${folders[@]}" -type f -name '*.swift' | wc -l | tr -d ' ')
swiftlint lint --strict --config "$config" "${folders[@]}" 2>&1 | tee "$EYEBUILD_DIR/swiftail-lint.log"
grep -Fq " in $count files." "$EYEBUILD_DIR/swiftail-lint.log"
platform=$(xcrun --sdk iphonesimulator --show-sdk-platform-path)
xcrun --sdk iphonesimulator swiftc -typecheck \
    -target "$(uname -m)-apple-ios26.0-simulator" \
    -module-cache-path "$EYEBUILD_DIR/runner-modulecache" \
    -F "$platform/Developer/Library/Frameworks" -I "$platform/Developer/usr/lib" \
    PhysicalRunner/Runner/Runner.swift
