#!/bin/bash
# Same private, signed layout and installed-lock invariant as the old-name fixtures.
set -euo pipefail
case "$1" in 5|5b|7|8c|9|final) ;; *) exit 0 ;; esac
# Opt in only on an otherwise quiet machine, after the test targets are built.
if [[ "${2:-}" == load ]]; then
    export GESTUREHUB_BROWSER_LOAD=1 LIBDISPATCH_COOPERATIVE_POOL_STRICT=1
    exec /usr/bin/timeout -k 5 180 swift test --scratch-path "$EYEBUILD_DIR/swift" \
        --skip-build --disable-automatic-resolution --no-parallel --filter 'HubServerTests.HostedBrowserLoadTests'
fi
python3 -B scripts/checks/5-relay.py
bash scripts/checks/5-host.sh "$1" joined
