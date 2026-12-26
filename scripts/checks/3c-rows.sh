#!/bin/bash
set -euo pipefail
logs="$EYEBUILD_DIR/evidence/logs"
python3 -B scripts/checks/3b-audit-ids.py "$logs/GestureKit.log" "$logs/3c-calls.sh.log"
