#!/usr/bin/env python3
"""The groups of the agent test: 72 questions in 12 groups of 6, and who starts where.

  groups.py make                        write groups.json for the 32 regression questions and 40 held-out places
  groups.py fill HELD.json OUT.json     put held-out questions into the places; both files stay outside the checkout
  groups.py check [GROUPS.json [HELD.json]]
"""
import json
import random
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
FOLDER = ROOT / "docs/unified/agent-test"
AREAS = ["sim", "device", "mac", "browser"]
COMBINATIONS = [{"provider": p, "skills": s} for s in (False, True) for p in ("claude", "codex", "gemini")]
SIZE, COUNT, REGRESSION, HELD = 6, 12, 8, 10


def load(path):
    return json.loads(Path(path).read_text())


def questions(held=None):
    """All questions by ID. The questions that are held out come from their own file."""
    items = load(FOLDER / "questions.json")["questions"] + (load(held)["questions"] if held else [])
    if len({item["id"] for item in items}) != len(items):
        raise SystemExit("Two questions have the same id")
    return {item["id"]: item for item in items}


def actions(question):
    """The entries that a question is about, and those of its calls."""
    calls = [call for call in question["calls"] if "tool" in call]
    return set(question["entries"]) | {
        f"{call['tool']} {call['arguments'].get('action', '')}".strip() for call in calls}


def places():
    return {f"held-{area}-{number:02}": {"area": area, "entries": [], "calls": []}
            for area in AREAS for number in range(1, HELD + 1)}


def order(group, combination):
    """The questions of one session. Each combination starts at another place of the group."""
    start = COMBINATIONS.index(combination)
    return group[start:] + group[:start]


def unrelated(group, items):
    seen = set()
    for name in group:
        own = actions(items[name])
        if own & seen:
            return False
        seen |= own
    return True


def problems(groups, items):
    found = []
    if [len(group) for group in groups] != [SIZE] * COUNT:
        found.append(f"There must be {COUNT} groups of {SIZE}")
    names = [name for group in groups for name in group]
    found += [f"{name} is in no group" for name in items if name not in names]
    found += [f"{name} is unknown" for name in names if name not in items]
    found += [f"{name} is there twice" for name in sorted(set(names)) if names.count(name) > 1]
    if found:
        return found
    for number, group in enumerate(groups, 1):
        missing = [area for area in AREAS if area not in {items[name]["area"] for name in group}]
        found += [f"Group {number} has no question of the area {area}" for area in missing]
        if not unrelated(group, items):
            found.append(f"Group {number} has two questions about one action")
    first = [order(group, combination)[0] for group in groups for combination in COMBINATIONS]
    found += [f"{name} is first in {first.count(name)} sessions, not in one" for name in names if first.count(name) != 1]
    return found


def make(items):
    """Every area has 18 questions: one in each group, and a second one in six groups."""
    pairs = [(AREAS[a], AREAS[b]) for a in range(4) for b in range(a + 1, 4)] * 2
    for seed in range(10_000):
        chance = random.Random(seed)
        pools = {area: [name for name, item in items.items() if item["area"] == area] for area in AREAS}
        for pool in pools.values():
            chance.shuffle(pool)
        groups = [[pools[area].pop() for area in AREAS + list(pair)] for pair in pairs]
        for group in groups:
            chance.shuffle(group)
        if not problems(groups, items):
            return groups
    raise SystemExit("No arrangement keeps the questions of a group unrelated")


def main(words):
    known = FOLDER / "groups.json"
    if words == ["make"]:
        groups = make(questions() | places())
        lines = ",\n  ".join(json.dumps(group) for group in groups)
        known.write_text(f'{{\n "groups": [\n  {lines}\n ]\n}}\n')
        print(f"Wrote {known.relative_to(ROOT)}")
    elif len(words) == 3 and words[0] == "fill":
        out = Path(words[2]).resolve()
        if out.is_relative_to(ROOT) or Path(words[1]).resolve().is_relative_to(ROOT):
            raise SystemExit("The held-out questions must stay outside the checkout until the first round is finished")
        items = questions(words[1])
        count = {area: sum(item["area"] == area for item in items.values()) for area in AREAS}
        if any(number != REGRESSION + HELD for number in count.values()):
            raise SystemExit(f"Each area needs {HELD} held-out questions. The areas have {count}")
        # The regression questions keep their places. Only the held-out ones look for one.
        groups, taken = load(known)["groups"], [item for item in load(words[1])["questions"]]
        for seed in range(10_000):
            chance = random.Random(seed)
            pools = {area: [item["id"] for item in taken if item["area"] == area] for area in AREAS}
            for pool in pools.values():
                chance.shuffle(pool)
            full = [[pools[name.split("-")[1]].pop() if name.startswith("held-") else name for name in group]
                    for group in groups]
            if not problems(full, items):
                out.write_text(json.dumps({"groups": full}, indent=1) + "\n")
                print(f"Wrote {out}")
                return
        raise SystemExit("No arrangement keeps the questions of a group unrelated")
    elif words[:1] == ["check"] and len(words) <= 3:
        items = questions(words[2]) if len(words) == 3 else questions() | places()
        found = problems(load(words[1] if len(words) > 1 else known)["groups"], items)
        if found:
            raise SystemExit("\n".join(found))
        waiting = [name for name, item in items.items() if item.get("status") == "open"]
        print(f"PASS {COUNT} groups of {SIZE}; each question is first in one of {COUNT * len(COMBINATIONS)} sessions; "
              f"{len(waiting)} questions are open")
    else:
        raise SystemExit(__doc__)


if __name__ == "__main__":
    main(sys.argv[1:])
