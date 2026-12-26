#!/bin/bash
set -euo pipefail
[[ $1 == 2 ]] || exit 0
python3 -B scripts/checks/2-resume.py
python3 -B scripts/checks/2-routes.py
