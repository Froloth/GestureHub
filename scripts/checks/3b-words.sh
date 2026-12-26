#!/bin/bash
set -euo pipefail
case "$1" in 1|2|2b|3|4a|6a|6b|8a|8b) exit 0 ;; esac
python3 -B scripts/checks/3b-words.py "$EYEBUILD_DIR/swift/debug/gesturectl"
