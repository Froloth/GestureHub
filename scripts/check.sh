#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
: "${UNIFIED_BASELINE:?set UNIFIED_BASELINE to the frozen reference directory}"
stage=${1:-1}
[[ $stage =~ ^[0-9]+[a-z]?$ && -f docs/unified/allowed/$stage.txt ]] || {
    echo "Unknown stage $stage" >&2
    exit 64
}
if [[ ${2:-} != --locked ]]; then
    UNIFIED_BASELINE=$(cd "$UNIFIED_BASELINE" && pwd -P)
    export UNIFIED_BASELINE
    export EYEBUILD_PASS_ENV="${EYEBUILD_PASS_ENV:+$EYEBUILD_PASS_ENV,}UNIFIED_BASELINE"
    key=$(pwd -P | shasum -a 256 | cut -c1-16)
    exec eyebuild run "unified-check-$key" -- bash scripts/check.sh "$stage" --locked
fi
work=${EYEBUILD_DIR:?}
# Keep Unix socket paths below Darwin's sockaddr_un limit.
scratch=$(cd "$work/../../.." && pwd -P)/tmp
mkdir -p "$scratch"
TMPDIR=$(mktemp -d "$scratch/check.XXXXXXXX")
export TMPDIR
out="$work/evidence"
if [[ -e $out ]]; then mv "$out" "$(mktemp -d "$work/previous.XXXXXXXX")/"; fi
mkdir -p "$out/logs"
snapshot() {
    local dir=$1
    mkdir -p "$dir"
    git rev-parse HEAD > "$dir/revision"
    git rev-parse 'HEAD^{tree}' > "$dir/tree"
    git status --porcelain=v1 --untracked-files=all --branch > "$dir/status"
    git diff --binary HEAD | shasum -a 256 > "$dir/changes"
    git ls-files --others --exclude-standard -z | xargs -0 shasum -a 256 -- > "$dir/untracked"
}
finish() {
    local result=$?
    trap - EXIT
    snapshot "$out/end"
    if ! diff -ru "$out/start" "$out/end"; then
        echo "Checkout changed during verification" >&2
        result=1
    fi
    rm -rf "$TMPDIR"
    echo "$result" > "$out/check-status.txt"
    echo "$out"
    exit "$result"
}
snapshot "$out/start"
trap finish EXIT
echo "$stage" > "$out/stage"
python3 -B scripts/check-layers.py --scratch-path "$work/swift"
python3 -B scripts/check-dispatch.py
status=0
failed=
python3 -B scripts/export-evidence.py "$work" || status=$?
scripts/check-baseline.sh "$out" "$stage" || status=1
cmp docs/unified/commands.json "$out/commands.json" || status=1
for check in scripts/checks/*.sh; do
    [[ -f $check ]] || continue
    echo "Running $check"
    bash "$check" "$stage" 2>&1 | tee "$out/logs/${check##*/}.log" || { status=1; failed+=" ${check##*/}"; }
done
echo "Failed checks:${failed:- none}" | tee "$out/failed-checks.txt"
exit "$status"
