#!/bin/bash
# The pages of the skill name every command that `gesturectl --help` and `browserctl --help` list.
set -euo pipefail
case "$1" in 1|2|2b|3|3b|3c|4a|4b|4c|5|5b|6a|6b|7|7b|8a|8b) exit 0 ;; esac
python3 -B scripts/checks/8c-commands.py "$EYEBUILD_DIR/swift/debug"
