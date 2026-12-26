#!/bin/bash
# Run inside check.sh's eyebuild job. Compile exactly the same probe with the pre-connection adapter.
set -euo pipefail
[[ $1 == 2 ]] || exit 0
base=$(git log -1 --format=%H --grep='^Merge stage 1: import six histories and unify SwiftPM without changing legacy contracts$')
test -n "$base"
echo "Counter-proof revision $base"
root=$(mktemp -d "$EYEBUILD_DIR/old-probe.XXXXXXXX")
trap 'rm -rf "$root"' EXIT
git archive "$base" | tar -x -C "$root"
cp -R Sources/lease-probe "$root/Sources/"
cat >> "$root/Package.swift" <<'SWIFT'

package.targets.append(.executableTarget(
    name: "lease-probe", dependencies: ["GestureAutomationServer", "SimulatorCoordination"],
    swiftSettings: [.swiftLanguageMode(.v5), .define("NO_CONNECTION")]))
SWIFT
swift build --package-path "$root" --scratch-path "$EYEBUILD_DIR/counterproof" \
    --disable-automatic-resolution --product lease-probe
export HOME="$root/home" CFFIXED_USER_HOME="$root/home" GESTUREHUB_STATE_DIR="$root/state" GESTUREHUB_NO_AUTO_LAUNCH=1
mkdir -p "$HOME"
status=0
"$EYEBUILD_DIR/counterproof/debug/lease-probe" > "$root/result" || status=$?
cat "$root/result"
[[ $status == 1 && $(grep -c '^FAIL ' "$root/result") == 7 && $(grep -c '^PASS ' "$root/result") == 4 ]] || exit 1
grep -qx 'no connection' "$root/result"
grep -qx '7 FAILED' "$root/result"
