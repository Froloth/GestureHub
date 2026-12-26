#!/bin/bash
# Stage a disposable development bundle from this job's debug products. No keychain access.
set -euo pipefail
case "$1" in 1|2|2b|8a) exit 0 ;; esac
stage=$(mktemp -d "$EYEBUILD_DIR/hosted.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/GestureHub.app"
bin="$EYEBUILD_DIR/swift/debug"
mkdir -p "$app/Contents/"{MacOS,Resources}
cp Resources/Info.plist "$app/Contents/"
/usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier dev.gesturehub.GestureHub.dev' "$app/Contents/Info.plist"
cp "$bin/"{GestureHub,gesturectl} "$app/Contents/MacOS/"
for bundle in "$bin"/*_*.bundle; do cp -R "$bundle" "$app/Contents/Resources/"; done
codesign --force --sign - --identifier gesturectl "$app/Contents/MacOS/gesturectl"
codesign --force --sign - --identifier dev.gesturehub.GestureHub.dev "$app"
codesign --verify --strict --deep "$app"
python3 -B scripts/checks/3-hosted.py "$app"
python3 -B scripts/checks/3-mismatch.py "$app"
