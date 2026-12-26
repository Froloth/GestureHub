#!/bin/bash
# Replay the released names through an ad-hoc development bundle, isolated from both installed homes.
set -euo pipefail
case "$1" in 5|5b|7|8c|9|final) ;; *) exit 0 ;; esac
stage=$(mktemp -d "$EYEBUILD_DIR/browser-host.XXXXXXXX")
state=$(mktemp -d "$TMPDIR/b.XXXXXX")
app="$stage/GestureHub.app"
export GESTUREHUB_STATE_DIR="$state"
unset BROWSERHUB_HOME BROWSERHUB_DEFAULT_BACKEND BROWSERHUB_AUTOMATED_CHROME
cleanup() {
    local status=$?
    trap - EXIT
    if [[ -f "$state/dev-app.pid" ]]; then
        "$app/Contents/MacOS/browserctl" daemon stop || status=1
        scripts/run-dev.sh --quit --app "$app" --state-dir "$state" || status=1
    fi
    python3 -B scripts/checks/5-host.py after "$app" || status=1
    rm -rf "$stage" "$state"
    exit "$status"
}
python3 -B scripts/checks/5-host.py before "$app"
trap cleanup EXIT
bin="$EYEBUILD_DIR/swift/debug"
mkdir -p "$app/Contents/"{MacOS,Resources}
cp Resources/Info.plist "$app/Contents/"
/usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier dev.gesturehub.GestureHub.dev' "$app/Contents/Info.plist"
cp "$bin/"{GestureHub,gesturectl} "$app/Contents/MacOS/"
ln -s gesturectl "$app/Contents/MacOS/browserctl"
ln -s gesturectl "$app/Contents/MacOS/mac-cu"
for bundle in "$bin"/*_*.bundle; do cp -R "$bundle" "$app/Contents/Resources/"; done
codesign --force --sign - --identifier gesturectl "$app/Contents/MacOS/gesturectl"
codesign --force --sign - --identifier dev.gesturehub.GestureHub.dev "$app"
codesign --verify --strict --deep "$app"
fixture=scripts/checks/5-host.py
if [[ "${2:-}" == joined ]]; then fixture=scripts/checks/5-joined.py; fi
python3 -B "$fixture" absent "$app"
scripts/run-dev.sh --app "$app" --state-dir "$state"
python3 -B "$fixture" hosted "$app"
