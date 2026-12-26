#!/bin/bash
# After 4b-hosted.sh, which records what the app and its client answer under the name mac-cu.
set -euo pipefail
case "$1" in 1|2|2b|3|3b|3c|4a|4b|6a|6b|8a|8b) exit 0 ;; esac
python3 -B scripts/checks/3b-contracts.py --hosted "$EYEBUILD_DIR/evidence/mac-hosted"
