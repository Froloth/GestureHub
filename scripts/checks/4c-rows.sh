#!/bin/bash
set -euo pipefail
case "$1" in 1|2|2b|3|3b|3c|4a|4b|6a|6b|8a|8b) exit 0 ;; esac
python3 -B scripts/checks/4c-rows.py "$EYEBUILD_DIR/evidence/logs/unified.log"
