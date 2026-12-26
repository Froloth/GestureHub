#!/bin/bash
set -euo pipefail
case "$1" in 1|2|2b|3|8a|8b) exit 0 ;; esac
bin="${EYEBUILD_DIR:?}/swift/debug/browserctl"
python3 -B scripts/checks/6b-replay.py replay "$bin"
python3 -B scripts/checks/6b-replay.py counterproof "$bin"
python3 -B scripts/checks/6b-replay.py schema "$bin"
baseline_bin="${UNIFIED_BASELINE:-}/src/BrowserHub/.build/debug/browserctl"
if [[ -x $baseline_bin ]]; then
    python3 -B scripts/checks/6b-replay.py latency "$bin" --baseline "$baseline_bin"
else
    python3 -B scripts/checks/6b-replay.py latency "$bin"
fi

deps=$(swift package --scratch-path "$EYEBUILD_DIR/swift" show-dependencies --format json)
python3 -B -c 'import json, sys; d = json.loads(sys.argv[1]); assert not d.get("dependencies"), d; print("show-dependencies: 0 packages")' "$deps"
[[ ! -e Package.resolved ]] || { echo "Package.resolved still exists after all remote packages removed" >&2; exit 1; }
mobile_resolved="Apps/BrowserHubMobile/BrowserHubMobile.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
if [[ -e $mobile_resolved ]]; then
    python3 -B -c 'import json, sys; d = json.load(open(sys.argv[1])); assert not d.get("pins"), d; print("mobile Package.resolved: 0 pins")' "$mobile_resolved"
fi

if [[ $1 != 6b && $1 != 10 ]]; then
    echo "Skipping offline empty-cache build for stage $1 (runs on 6b and 10)."
    exit 0
fi

# Offline, empty-cache build with network denied via sandbox-exec, plus planted-remote counterproof.
offline=$(mktemp -d "$EYEBUILD_DIR/offline-6b.XXXXXXXX")
trap 'rm -rf "$offline"' EXIT
mkdir -p "$offline/home" "$offline/cache" "$offline/security" "$offline/config" \
    "$offline/planted/Sources/Planted" "$offline/planted-home" "$offline/planted-cache" \
    "$offline/planted-security" "$offline/planted-config"
profile='(version 1)(allow default)(deny network-outbound (remote ip))'

HOME="$offline/home" sandbox-exec -p "$profile" \
    swift build \
    --disable-sandbox \
    --package-path "$PWD" \
    --scratch-path "$offline/scratch" \
    --cache-path "$offline/cache" \
    --security-path "$offline/security" \
    --config-path "$offline/config" \
    > "$offline/offline-build.log" 2>&1 || {
    echo "Offline empty-cache build failed:" >&2
    tail -n 40 "$offline/offline-build.log" >&2
    exit 1
}
[[ ! -e Package.resolved ]] || { echo "Offline build unexpectedly created Package.resolved" >&2; exit 1; }
echo "Offline empty-cache build passed (network denied, empty cache)."

cat > "$offline/planted/Package.swift" <<'EOF'
// swift-tools-version:6.2
import PackageDescription
let package = Package(
    name: "PlantedOfflineProof",
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.8.2"),
    ],
    targets: [
        .executableTarget(
            name: "Planted",
            dependencies: [.product(name: "ArgumentParser", package: "swift-argument-parser")]
        ),
    ]
)
EOF
printf 'print("unreachable")\n' > "$offline/planted/Sources/Planted/main.swift"
if LC_ALL=C HOME="$offline/planted-home" sandbox-exec -p "$profile" \
    swift build \
    --disable-sandbox \
    --package-path "$offline/planted" \
    --scratch-path "$offline/planted-scratch" \
    --cache-path "$offline/planted-cache" \
    --security-path "$offline/planted-security" \
    --config-path "$offline/planted-config" \
    > "$offline/planted-build.log" 2>&1; then
    echo "Counterproof failed: offline build unexpectedly succeeded with a planted remote dependency" >&2
    exit 1
fi
grep -Fq 'Failed to connect to github.com port 443' "$offline/planted-build.log" || {
    echo "Counterproof failed without expected network block message:" >&2
    cat "$offline/planted-build.log" >&2
    exit 1
}
echo "Offline build counterproof passed: planted remote dependency failed under network-denied sandbox."
grep -F 'Failed to connect to github.com port 443' "$offline/planted-build.log" | head -n 3
