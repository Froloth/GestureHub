#!/bin/bash
set -euo pipefail
case "$1" in 5b|7|8c|9|final) ;; *) exit 0 ;; esac
python3 -B scripts/checks/5b-wire.py "${EYEBUILD_DIR:?}/swift/debug/browserctl"
