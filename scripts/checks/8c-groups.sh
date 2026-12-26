#!/bin/bash
# The groups of the agent test.
set -euo pipefail
case "$1" in 1|2|2b|3|3b|3c|4a|4b|4c|5|5b|6a|6b|7|7b|8a|8b) exit 0 ;; esac
python3 -B scripts/agent-test/groups.py check
# The check must see a question in two groups, and two questions about one action in one group.
python3 -B - <<'P'
import json
import sys
sys.path.insert(0, "scripts/agent-test")
import groups
items = groups.questions() | groups.places()
known = groups.load(groups.FOLDER / "groups.json")["groups"]
twice = json.loads(json.dumps(known))
twice[0][0] = twice[1][0]
assert any("twice" in line for line in groups.problems(twice, items)), "a question in two groups is not seen"
same = json.loads(json.dumps(items))
same[known[0][0]]["entries"] = same[known[0][1]]["entries"] = ["gesture tap"]
assert any("one action" in line for line in groups.problems(known, same)), "two questions about one action are not seen"
print("PASS planted faults in the groups are found")
P
