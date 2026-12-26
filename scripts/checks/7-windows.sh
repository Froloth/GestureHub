#!/bin/bash
set -euo pipefail
case "$1" in 1|2|2b|3|3b|3c|4a|4b|4c|5|6a|6b|8a|8b) exit 0 ;; esac
python3 -B scripts/checks/7-windows.py
# The hosted app links the Mac area without the menu and the start of the old daemon.
names=$(nm -j "$EYEBUILD_DIR/swift/debug/GestureHub" | grep '^_$s10MacControl' | xcrun swift-demangle --simplified)
grep -q 'MacMenu' <<< "$names"
if grep -E 'MacControl\.(MenuBar|runDaemon|openDaemon)\b' <<< "$names"; then
    echo "The hosted app contains the mac-cu menu" >&2
    exit 1
fi
echo "PASS no mac-cu menu in the hosted app"
