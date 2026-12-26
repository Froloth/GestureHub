#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
evidence=${1:?pass the evidence directory}
stage=${2:-1}
allowed=docs/unified/allowed
status=0
"$UNIFIED_BASELINE/compare.sh" "$PWD" --evidence "$evidence" > "$evidence/comparison.txt" || status=$?
cat "$evidence/comparison.txt"
python3 -B - "$UNIFIED_BASELINE" "$evidence" "$allowed" "$stage" "$status" <<'PY'
from collections import Counter
import hashlib
import json
from pathlib import Path
import re
import sys

reference, evidence, allowed = map(Path, sys.argv[1:4])
stage, status = sys.argv[4:]
if not re.fullmatch(r"[0-9]+[a-z]?", stage):
    sys.exit("Invalid stage")
lines = (evidence / "comparison.txt").read_text().splitlines()
if not lines or not re.fullmatch(r"Compared \d+ test entries and \d+ contracts\. .+", lines.pop()):
    sys.exit("Incomplete baseline comparison")
if int(status) != int(bool(lines)):
    sys.exit("Inconsistent comparison exit status")
if any(line.startswith(("NEW_FAILURE ", "LOST_COVERAGE ", "NO_EVIDENCE ", "INVALID_STATUS ")) for line in lines):
    sys.exit("Non-waivable baseline regression")

def statuses(path):
    return {k: v["status"] if isinstance(v, dict) else v for k, v in json.loads(path.read_text()).items()}

frozen = {
    "Swiftail": ("Swiftail-0.1.6.json", "da5bf2352b50a6a379e7c0b58b20a78643c837ecf0f994f64e9fb51d22e6540b"),
    "TerminalUI": ("TerminalUI.json", "0e22117b10ac5fbfb1e34ec47478ca4228de83da11397a90d54eaaeb1bf461c6"),
}

# Compare all seven suites by name. The reference script overlooks gains
# and new skips, and only has the original five suites.
suites = [(path, evidence / "tests" / path.name) for path in sorted((reference / "tests").glob("*.json"))]
for name, (original, digest) in frozen.items():
    path = reference.with_name(reference.name + "-additional") / original
    if hashlib.sha256(path.read_bytes()).hexdigest() != digest:
        sys.exit(f"Unexpected original suite: {path}")
    suites.append((path, evidence / "additional" / (name + ".json")))

# The tests that came with the merge have no original: all must pass, and a skipped one is held by name too.
suites.append((None, evidence / "additional" / "unified.json"))

for original, path in suites:
    old, new = statuses(original) if original else {}, statuses(path)
    if path.parent == evidence / "additional":
        for name in sorted(old.keys() - new.keys()):
            lines.append(f"MISSING_TEST {path.stem} {name}")
    for name in sorted(new):
        if new[name] not in ("passed", "skipped", "not_run") or (
                old.get(name) == "passed" and new[name] != "passed"):
            sys.exit(f"Non-waivable regression {path.stem} {name} {new[name]}")
        if name not in old:
            if stage != "1" and new[name] == "skipped":
                lines.append(f"NEW_SKIPPED {path.stem} {name}")
            elif stage == "1" or new[name] != "passed":
                sys.exit(f"Unexpected test {path.stem} {name} {new[name]}")
        elif new[name] != old[name]:
            lines.append(f"STATUS {path.stem} {name} {old[name]} -> {new[name]}")
expected = Counter((allowed / (stage + ".txt")).read_text().splitlines())
expected.update((allowed / "ported.txt").read_text().splitlines())
if stage != "1":
    expected.update((allowed / "live.txt").read_text().splitlines())
actual = Counter(lines)
(evidence / "differences.txt").write_text("".join(line + "\n" for line in lines))
for line in (actual - expected).elements():
    print("+", line)
for line in (expected - actual).elements():
    print("-", line)
sys.exit(int(actual != expected))
PY
