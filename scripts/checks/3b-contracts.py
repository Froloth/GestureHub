"""Every difference from the original programs is listed, with the reason, in docs/unified/contracts.

    changes.tsv           path in a contract, and its ids
    commands-changes.tsv  part of a recorded probe, and its ids

One line too many or too few fails. An id is a row of KNOWLEDGE.md, or `PLAN:<fixture>` for a row of "Named changes".
compare.sh cuts long texts, so the changed contracts are here in full and the export must equal them.
"""
import hashlib
import json
import os
from pathlib import Path
import re
import sys

root = Path(__file__).resolve().parents[2]
folder = root / "docs/unified/contracts"
reference = Path(os.environ["UNIFIED_BASELINE"])
recording = reference.with_name(reference.name + "-additional") / "commands.json"
digest = "99c5a1833ac2a6a5aa60f71911757cfc1ed9194f31158198cf1250da7fd905db"
missing = object()
# The standalone mac-cu stays as it is until stage 10. The contracts of the app come from its own client, 4b-hosted.py.
hosted = ("mac-cu", "mac-cu-help")


def load(path):
    return json.loads(path.read_text())


def differences(old, new, at):
    """The places that differ, as deep as possible. Tools and parameters count by name, not by position."""
    if isinstance(old, dict) and isinstance(new, dict):
        for key in sorted(old.keys() | new.keys()):
            yield from differences(old.get(key, missing), new.get(key, missing), f"{at}.{key}")
    elif isinstance(old, list) and isinstance(new, list) and all(isinstance(v, dict) and "name" in v for v in old + new):
        yield from differences({v["name"]: v for v in old}, {v["name"]: v for v in new}, at)
        # The names alone would hide a new order.
        before, after = [v["name"] for v in old], [v["name"] for v in new]
        if [n for n in before if n in after] != [n for n in after if n in before]:
            yield at + " order"
    elif old is missing or new is missing or type(old) is not type(new) or old != new:
        yield at


def contracts(export):
    names = {path.name for place in (reference, export) for path in (place / "contracts").glob("*.json")}
    for name in sorted(names):
        old, new = reference / "contracts" / name, export / "contracts" / name
        if not old.exists() or not new.exists():
            yield Path(name).stem
        else:
            yield from differences(load(old), load(new), Path(name).stem)


def parts(data):
    """Each part of each probe, with its text instead of the number of the text."""
    for command, row in data["commands"].items():
        for kind, record in row.items():
            for part, value in record.items():
                yield f"{command} {kind} {part}", data["strings"][value] if part in ("stdout", "stderr") else value


def probes(old, new):
    old, new = dict(parts(old)), dict(parts(new))
    return sorted(name for name in old.keys() | new.keys() if old.get(name, missing) != new.get(name, missing))


def known_ids():
    rows = re.findall(r"^\| ([a-z]+-[\w-]+)", (root / "docs/unified/KNOWLEDGE.md").read_text(), re.M)
    plan = (root / "docs/unified/PLAN.md").read_text()
    table = plan.split("| Fixture | What changes | Stage |")[1].split("\n\n")[0]
    cells = [line.split("|")[1] for line in table.splitlines()[2:]]
    return set(rows) | {"PLAN:" + name for cell in cells for name in re.findall(r"`([\w-]+)`", cell)}


def compare(name, text, actual):
    """The lines of one table against the real differences."""
    lines = text.splitlines()
    if lines != sorted(lines):
        yield f"{name}: the lines are not sorted"
    ids = known_ids()
    listed = []
    for line in lines:
        path, _, reasons = line.partition("\t")
        listed.append(path)
        for reason in reasons.split(",") if reasons else [""]:
            if reason not in ids:
                yield f"{name}: {path} has the unknown id {reason!r}"
    for path in sorted(set(listed)):
        if listed.count(path) > 1:
            yield f"{name}: {path} is there twice"
    for path in sorted(set(actual) - set(listed)):
        yield f"{name}: {path} changed and is not listed"
    for path in sorted(set(listed) - set(actual)):
        yield f"{name}: {path} is listed and did not change"


def lost_commands(old, new):
    """Commands of the original --help that the new one does not have, down to the second word."""
    def commands(text):
        for line in text.splitlines():
            words = line.strip().split("  ")[0].split()
            if not line.startswith("  ") or line.startswith("      ") or not words or not re.fullmatch(r"[a-z][\w-]*", words[0]):
                continue
            yield words[0]
            if len(words) > 1 and re.fullmatch(r"[a-z][\w-]*(\|[a-z][\w-]*)*", words[1]):
                yield from (f"{words[0]} {second}" for second in words[1].split("|"))
    # The compact alternatives in the original share a parent or a line. The old help wrote
    # e.g. "boot | shutdown | restart", "webinspector eval <JS>|navigate <URL>|reload" and "pair [list | create ...]".
    aliases = {
        "boot": "shutdown restart", "freeze": "thaw frozen", "pool": "prune", "net": "mock-clear",
        "pair": "list create unpair activate", "handoff": "notices", "saved": "save restore delete",
        "app-cache": "diff install clear", "serve": "start status link", "ui": "appearance content-size contrast",
        "keyboard": "status language catalog", "ocr": "tap", "ax": "describe",
        "webinspector": "navigate reload screenshot console network cookies",
        "vision camera": "move turn reset set orbit", "watch-gesture": "doubletap wristflick",
    }
    wanted = set(commands(old))
    for parent, choices in aliases.items():
        for word in choices.split():
            if not re.search(rf"(?m)^  {parent}\b.*\b{word}\b", old):
                yield f"unexpected original help for {parent}: {word}"
            wanted.add(word if parent in ("boot", "freeze") else f"{parent} {word}")
    for command in sorted(wanted):
        if not re.search(rf"(?m)^(?:gesturectl )?{re.escape(command)}(?: |$)", new):
            yield f"gesturectl --help lost: {command}"


def helps(export):
    old, new = (load(place / "contracts/gesturectl-help.json") for place in (reference, export))
    return old["stdout"] + old["stderr"], new["stdout"] + new["stderr"]


def is_hosted(line):
    return line.split("\t")[0].split(".")[0] in hosted


def check_hosted(folder_of_app):
    """The contracts of the app under the name mac-cu, and their part of changes.tsv."""
    actual, found = [], []
    for name in hosted:
        old, frozen, new = (place / f"{name}.json" for place in (reference / "contracts", folder, folder_of_app))
        if load(frozen) != load(new):
            found.append(f"{name} is not the contract in docs/unified/contracts")
        actual += differences(load(old), load(new), name)
    text = "".join(line for line in (folder / "changes.tsv").read_text().splitlines(keepends=True) if is_hosted(line))
    found += compare("changes.tsv", text, actual)
    if not list(compare("changes.tsv", text.partition("\n")[2], actual)):
        found.append("changes.tsv: a missing line was not found")
    print(*found, sep="\n")
    print(len(actual), "differences of mac-cu")
    return bool(found)


def main(export):
    if hashlib.sha256(recording.read_bytes()).hexdigest() != digest:
        sys.exit(f"Unexpected original recording: {recording}")
    found = []
    for path in sorted(folder.glob("*.json")):
        # The joined list first shipped in the app. It has no standalone baseline. 3-hosted.py compares it.
        if path.stem == "unified":
            continue
        if path.stem not in hosted and load(path) != load(export / "contracts" / path.name):
            found.append(f"{path.stem} is not the contract in docs/unified/contracts")
    tables = {
        "changes.tsv": sorted(contracts(export)),
        "commands-changes.tsv": probes(load(recording), load(export / "commands.json")),
    }
    for name in sorted({line.split(".")[0] for line in tables["changes.tsv"]} - {path.stem for path in folder.glob("*.json")}):
        found.append(f"docs/unified/contracts has no {name}.json, and it changed")
    for name, actual in tables.items():
        text = "".join(line for line in (folder / name).read_text().splitlines(keepends=True) if not is_hosted(line))
        found += compare(name, text, actual)
        # Planted defects: one line too many, and one too few.
        first = text.splitlines(keepends=True)[0]
        if not any("did not change" in p for p in compare(name, "a planted path\t" + first.split("\t")[1] + text, actual)):
            found.append(f"{name}: a line too many was not found")
        if not any("is not listed" in p for p in compare(name, text.replace(first, "", 1), actual)):
            found.append(f"{name}: a missing line was not found")
    old, new = helps(export)
    if (export / "gesturectl-bare.txt").read_text() != new:
        found.append("bare gesturectl and gesturectl --help disagree")
    for label, text in [("overview", new), ("complete", (export / "gesturectl-all.txt").read_text())]:
        found += [f"{label}: {problem}" for problem in lost_commands(old, text)]
        if not list(lost_commands(old, text.replace("screenshot", "picture"))):
            found.append(f"{label}: a command that the help lost was not found")
    print(*found, sep="\n")
    print({name: len(actual) for name, actual in tables.items()}, "differences")
    return bool(found)


if __name__ == "__main__":
    sys.exit(check_hosted(Path(sys.argv[2])) if sys.argv[1] == "--hosted" else main(Path(sys.argv[1])))
