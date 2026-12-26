#!/bin/bash
# The test server of the agent test serves what `gesturectl mcp` serves. No app starts: the state folder is a private one.
set -euo pipefail
case "$1" in 1|2|2b|3|3b|3c|4a|4b|4c|5|5b|6a|6b|7|7b|8a|8b) exit 0 ;; esac
bin="$EYEBUILD_DIR/swift/debug"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
contents="$work/GestureHub.app/Contents"
mkdir -p "$contents/"{MacOS,Resources} "$work/state"
cp Resources/Info.plist "$contents/"
/usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier dev.gesturehub.GestureHub.dev' "$contents/Info.plist"
cp "$bin/gesturectl" "$contents/MacOS/"
for bundle in "$bin"/*_*.bundle; do cp -R "$bundle" "$contents/Resources/"; done
codesign --force --sign - --identifier gesturectl "$contents/MacOS/gesturectl" 2>/dev/null
GESTUREHUB_STATE_DIR="$work/state" python3 -B scripts/checks/8c-server.py "$bin/agent-test-server" "$contents/MacOS/gesturectl"
