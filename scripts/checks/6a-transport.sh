#!/bin/bash
set -euo pipefail
case "$1" in 1|2|2b|3|8a|8b) exit 0 ;; esac
# Count descriptors without other tests concurrently opening files.
HUBIPC_ISOLATED=1 swift test --scratch-path "$EYEBUILD_DIR/swift" --disable-automatic-resolution \
    --skip-build --filter 'HubIPCTests.BrowserTransportTests/(thousandConnections|cancelBlockedPipe)'
python3 -B scripts/checks/6a-wire.py
