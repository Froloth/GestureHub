#!/bin/bash
# Stage 9: scripts/migrate-local.py in test homes only. No build and no file of the real home is needed.
set -euo pipefail
cd "$(dirname "$0")/../.."
python3 -B scripts/checks/9-migrate.py
