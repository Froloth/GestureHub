#!/bin/bash
# The reference pages of the skills are those of the catalog.
set -euo pipefail
case "$1" in 1|2|2b|3|3b|3c|4a|4b|4c|5|5b|6a|6b|7|7b|8a|8b) exit 0 ;; esac
server="$EYEBUILD_DIR/swift/debug/agent-test-server"
committed=skills/gesturehub/catalog
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
scripts/generate-reference.sh --server "$server" "$work/pages"
if ! diff -ru "$committed" "$work/pages"; then
    echo "FAIL $committed differs from the catalog. Run scripts/generate-reference.sh" >&2
    exit 1
fi
# The check must see one other parameter name.
cp -R "$committed" "$work/other"
python3 -B - "$work/other/gesture.md" <<'P'
import sys
from pathlib import Path
page = Path(sys.argv[1])
text = page.read_text()
assert "hold_before_move" in text
page.write_text(text.replace("hold_before_move", "hold_before", 1))
P
if diff -rq "$work/other" "$work/pages" >/dev/null; then
    echo "FAIL the check does not see another parameter name" >&2
    exit 1
fi
echo "PASS $(find "$committed" -name '*.md' | wc -l | tr -d ' ') pages are those of the catalog, and another parameter name is found"
