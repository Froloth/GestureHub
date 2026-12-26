#!/bin/bash
set -euo pipefail
binary="$EYEBUILD_DIR/swift/debug/gesturectl"
"$binary" --help --all > "$EYEBUILD_DIR/evidence/gesturectl-all.txt"
"$binary" > "$EYEBUILD_DIR/evidence/gesturectl-bare.txt"
python3 -B scripts/checks/3b-contracts.py "$EYEBUILD_DIR/evidence"
