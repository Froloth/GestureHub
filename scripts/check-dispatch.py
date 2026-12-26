#!/usr/bin/env python3
"""Compare literal CLI branches without opening a simulator set."""
from collections import Counter
from pathlib import Path
import re
import subprocess
import sys

root = Path(__file__).resolve().parents[1]
revision = "6a2521ed23b674bfa9fc3430833d38f6eeb50d4d"
files = subprocess.check_output(
    ["git", "ls-tree", "-r", "--name-only", revision, "Sources/gesturectl"], cwd=root, text=True
).splitlines()


def branches(source):
    # Distinguish the same spelling in two commands (e.g. lease list / pool list).
    function = ""
    parents = {}
    for line in source.splitlines():
        if match := re.match(r"^(?:private )?func (\w+)", line):
            function = match[1]
            parents.clear()
        if function == "commandNeedsLease":
            continue
        indent = len(line) - len(line.lstrip())
        if case := re.match(r'^\s*case ((?:"[^"]+"(?:,\s*)?)+):', line):
            parents = {n: v for n, v in parents.items() if n < indent}
            for value in re.findall(r'"([^"]+)"', case[1]):
                yield function, *parents.values(), "case", value
            parents[indent] = case[1]
        if re.match(r"^\s*(?:} else )?if ", line):
            for variable, value in re.findall(r'\b(command|sub|args\.first) == "([^"]+)"', line):
                yield function, *[v for n, v in parents.items() if n < indent], variable, value
        if 'let sub = ' in line and line.endswith(': "start"'):
            yield function, "default", "start"
        if 'contains(raw.lowercased())' in line:
            yield function, "accepted", *re.findall(r'"([^"]+)"', line)


def names(read):
    for file in files:
        if file.endswith(".swift"):
            for branch in branches(read(file)):
                yield (file, *branch)
    for path, name in [("GestureCore/CoreTypes", "WatchHandGesture"),
                       ("SimulatorTurbo/SimulatorTurbo", "BiometricAction")]:
        body = read("Sources/" + path + ".swift").split("enum " + name + ":", 1)[1].split("\n}", 1)[0]
        for identifier, raw in re.findall(r'(?m)^    case (\w+)(?: = "([^"]+)")?', body):
            yield name, raw or identifier
    pointer = read("Sources/SimulatorTurbo/SimulatorTurboPro.swift").split("func pointer(", 1)[1].split("\n    }", 1)[0]
    for case in branches(pointer):
        yield ("pointer", *case)


original = Counter(names(lambda path: subprocess.check_output(
    ["git", "show", f"{revision}:{path}"], cwd=root, text=True)))
def present(path):
    file = root / path
    return file.read_text() if file.exists() else ""


# The commands of the tools with entries are data. A test of the catalog keeps this list equal to its commands.
inventory = set((root / "scripts/checks/3b-commands.txt").read_text().splitlines())
inventory |= set((root / "scripts/checks/3c-commands.txt").read_text().splitlines())
# These words did nothing by themselves.
groups = {"app", "app-cache", "vision", "watch-gesture", "runtime"}


def moved(branch, commands=inventory):
    _, function, *parents, kind, value = branch
    if "accepted" in branch:
        # One reader for all commands with such a word.
        return {f"{command} {word}" for command in ("trackpad", "net capture") for word in (kind, value)} <= commands
    outer = [re.findall(r'"([^"]+)"', parent) for parent in parents]
    words = [] if kind == "command" else [names[0] for names in outer if len(names) == 1]
    prefix = {"runVisionCommand": ["vision"], "runWebInspectorCommand": ["webinspector"],
              "runPhysicalCommand": ["physical"]}.get(function, [])
    if kind == "default" and function == "runTurboServiceCommand":
        prefix = ["serve"]
    path = " ".join(prefix + words + [value])
    return path in commands or path in groups and any(command.startswith(path + " ") for command in commands)


current = Counter(names(present))
gone = list((original - current).elements())
missing = [branch for branch in gone if not moved(branch)]
if not original or missing:
    sys.exit(f"Missing gesturectl dispatch branches: {missing}")
# Planted defects: a command that is a name elsewhere in the catalog, one with other commands below it, one below another,
# and a value.
for lost in ("tap", "ocr", "vision camera set", "trackpad off"):
    if all(moved(branch, inventory - {lost}) for branch in gone):
        sys.exit(f"The planted loss of {lost} was not found")
print(f"Verified {sum(original.values())} gesturectl dispatch branches against {revision[:7]}, {len(gone)} of them in the catalog")

# Reverse direction. A literal added to today's dispatcher has to be in the inventory checked by Swift.
def unlisted(source):
    for branch in branches(source):
        function, *_, kind, word = branch
        if function == "runDeviceCommand" and kind == "sub":
            # A combined condition (command == "pool", sub == "take") is not a nested switch.
            continue
        if function in {"runLibraryCommand", "runCoordinationCommand", "runTurboServiceCommand", "runDeviceCommand", "run"}:
            if kind in {"command", "case", "sub"} and not moved(("fixture", *branch)):
                yield word
    # A local word decoded from an IPC message is not the CLI's command argument.
    command_word = False
    for line in source.splitlines():
        if re.match(r"^(?:\w+ )*func ", line):
            command_word = bool(re.search(r"\(\s*(?:_ )?word: String\b", line))
        if line.startswith("}"):
            command_word = False
        for parent, child in re.findall(r'command == "([a-z]+)", sub == "([a-z]+)"', line):
            if f"{parent} {child}" not in inventory:
                yield f"{parent} {child}"
        if command_word and (".contains(word)" in line or "if word ==" in line):
            for word in re.findall(r'"([a-z][a-z-]*)"', line):
                if not moved(("fixture", "run", "command", word)):
                    yield word


for path in sorted((root / "Sources/gesturectl").glob("*.swift")):
    extra = list(unlisted(path.read_text()))
    if extra:
        sys.exit(f"{path.name}: dispatch without an entry: {extra}")
planted = present("Sources/gesturectl/Coordination.swift").replace('case "acquire":', 'case "forgotten":', 1)
if list(unlisted(planted)) != ["forgotten"]:
    sys.exit("The planted lease command without an entry was not found")
planted = present("Sources/gesturectl/main.swift").replace('"catalog", "pair"].contains(word)', '"catalog", "pair", "forgotten"].contains(word)', 1)
if list(unlisted(planted)) != ["forgotten"]:
    sys.exit("The planted command word without an entry was not found")
