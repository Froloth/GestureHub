#!/bin/bash
# Isolated development copy, private state and no foreground windows.
set -euo pipefail
case "$1" in 1|2|2b|3|4a|6a|6b|8a|8b) exit 0 ;; esac
python3 -B scripts/checks/4b-app.py
stage=$(mktemp -d "$EYEBUILD_DIR/mac-host.XXXXXXXX")
state=$(mktemp -d "$TMPDIR/m.XXXXXX")
app="$stage/GestureHub.app"
cleanup() {
    if [[ -f "$state/dev-app.pid" ]]; then
        scripts/run-dev.sh --quit --app "$app" --state-dir "$state"
    fi
    rm -rf "$stage" "$state"
}
trap cleanup EXIT
bin="$EYEBUILD_DIR/swift/debug"
mkdir -p "$app/Contents/"{MacOS,Resources}
cp Resources/Info.plist "$app/Contents/"
/usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier dev.gesturehub.GestureHub.dev' "$app/Contents/Info.plist"
cp "$bin/"{GestureHub,gesturectl} "$app/Contents/MacOS/"
ln -s gesturectl "$app/Contents/MacOS/mac-cu"
for bundle in "$bin"/*_*.bundle; do cp -R "$bundle" "$app/Contents/Resources/"; done
codesign --force --sign - --identifier gesturectl "$app/Contents/MacOS/gesturectl"
codesign --force --sign - --identifier dev.gesturehub.GestureHub.dev "$app"
codesign --verify --strict --deep "$app"
export GESTUREHUB_STATE_DIR="$state"
python3 -B scripts/checks/4b-relay.py "$app" absent replacement
scripts/run-dev.sh --app "$app" --state-dir "$state"
python3 -B scripts/checks/4b-hosted.py "$app"
python3 -B scripts/checks/4b-relay.py "$app" invalid pipe_closed orderly_signal
scripts/run-dev.sh --app "$app" --state-dir "$state"
python3 -B scripts/checks/4b-relay.py "$app" app_ends
python3 -B scripts/checks/4b-return.py "$app"
