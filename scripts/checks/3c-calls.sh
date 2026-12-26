#!/bin/bash
# Run through eyebuild run <label> -- scripts/checks/3c-calls.sh
set -euo pipefail
cd "$(dirname "$0")/../.."
build=${EYEBUILD_DIR:?Run under eyebuild}
state=$(mktemp -d "$build/fixture-3c-XXXXXX")
trap 'rm -rf "$state"' EXIT
export GESTUREHUB_STATE_DIR="$state" GESTUREHUB_3C_FIXTURE="$state"
export GESTUREHUB_CATALOG_URL="$state/builtin.json" TMPDIR="$state/"
unset GESTUREHUB_LEASE GESTUREHUB_UDID GESTUREHUB_RECORD_3C
python3 -B scripts/checks/3c-remote.py
swift build --scratch-path "$build/swift" --product gesturectl
bin=$(swift build --scratch-path "$build/swift" --show-bin-path)
if [[ ${1:-} == --record ]]; then
    python3 -B scripts/checks/3c-cli.py "$bin/gesturectl" --record scripts/checks/3c-cli.jsonl
fi
python3 -B scripts/checks/3c-cli.py "$bin/gesturectl"
swift test --scratch-path "$build/swift" --filter 'deviceOldCalls|DeviceOld(Engine|Input)Tests|Device(EntryAudit|Command|Find|Spelling|Rule)Tests' 2>&1 | tee "$state/results"
for test in deviceOldCalls filteredLeaseAndRestart; do
    grep -Eq "Test .*$test.* passed" "$state/results" || { echo "Missing passing fixture: $test" >&2; exit 1; }
done
