"""Every row browser-* of KNOWLEDGE.md has a passed test for each kind of proof that it names.

A test says it in its name, "browser-R3 error, browser-R9 result: click". The source says in which suite and function a
name stands, and the reports of the run say whether exactly that one passed. A test that the run skipped proves nothing.
5b-questions.jsonl names the rows that `help` finds. They count when the test of that file passed. The kind "live" is of
the live runs and stands in the report of the stage.

Arguments: the Swift Testing reports of the run.
"""
from pathlib import Path
import json
import re
import sys
import xml.etree.ElementTree as ElementTree

root = Path(__file__).resolve().parents[2]
kinds = "error|find|result|text|same"
label = re.compile(rf"(browser-[\w-]+) ((?:{kinds})(?: (?:{kinds}))*)")
finder = "HubCLITests.BrowserFindTests", "row"
# `command` is on the list of tools, and its tests are here, when the filter of HostedList is gone. Until then no test
# can prove these rows over MCP. Afterwards an open row is a fault.
later = {"browser-hidden-chrome-commands", "browser-hidden-js-world", "browser-R6"}
closed = '$0.name != "browser command"'
token = re.compile(
    r"^(?:(?:@[\w(.)]+|private|fileprivate|public|final) )*(?:class|struct|enum|extension|actor) (?P<suite>\w+)"
    r'|^(?P<indent> *)@Test\((?:"(?P<name>[^"]+)")?', re.MULTILINE)


def rows(text):
    for line in text.splitlines():
        cells = [cell.strip() for cell in line.split("|")]
        if len(cells) > 6 and cells[1].startswith("browser-"):
            yield cells[1].split()[0], set(cells[-2].split(","))


def named(sources):
    """The rows in the names of tests: (row, kinds, suite, function, its text)."""
    for target, source in sources:
        suite, found = "", list(token.finditer(source))
        for match, following in zip(found, [*found[1:], None]):
            suite = match["suite"] or suite
            body = source[match.end():following.start() if following else len(source)]
            if not match["name"] or not (function := re.search(r"\bfunc (\w+)\(", body)):
                continue
            key = f"{target}.{suite}" if match["indent"] else target, function[1]
            marks = label.findall(match["name"])
            for row, proof in marks:
                yield row, set(proof.split()), key, body, len(marks)


def outcomes(reports):
    """Suite and function of each case, and whether all of its cases passed."""
    found = {}
    for report in reports:
        for case in ElementTree.fromstring(report).iter("testcase"):
            key = case.get("classname"), case.get("name").partition("(")[0]
            found[key] = found.get(key, True) and len(case) == 0
    return found


def problems(wanted, sources, questions, listed, reports):
    passed, found = outcomes(reports), {}
    for name, own, key, body, count in named(sources):
        if passed.get(key):
            found.setdefault(name, set()).update(own)
        # One name over many rows is easily wrong, so the test says at which of its calls each row stands.
        if count > 3 and not re.search(rf"{name}\b(?!-)", body):
            yield f"{key[1]} names {name} and does not say where"
    for question in map(json.loads, questions.splitlines()):
        if question["kind"] == "row" and passed.get(finder):
            found.setdefault(question["row"], set()).add("find")
    for name, needs in wanted.items():
        if name in later and closed in listed:
            continue
        for kind in sorted(needs - {"live"} - found.get(name, set())):
            yield f'{name} has no passed test "{kind}"'
    for name in sorted(found.keys() - wanted.keys()):
        yield f"{name} is not a row"


reports = [Path(path).read_text() for path in sys.argv[1:]]
sources = [(path.relative_to(root / "Tests").parts[0], path.read_text())
           for path in sorted((root / "Tests").rglob("*.swift")) if "browser-" in path.read_text()]
questions = (root / "scripts/checks/5b-questions.jsonl").read_text()
listed = (root / "Sources/HubList/HostedList.swift").read_text()
wanted = dict(rows((root / "docs/unified/KNOWLEDGE.md").read_text()))
if len(wanted) != 59 or not later <= wanted.keys():
    sys.exit(f"{len(wanted)} rows instead of 59")
found = list(problems(wanted, sources, questions, listed, reports))
print(*found, sep="\n")
if found:
    sys.exit(1)


def failed(key, how):
    """The reports with this outcome of a test, and with a passed test of the same name in another suite."""
    suite, function = key
    line = re.compile(rf'<testcase classname="{re.escape(suite)}" name="({function}\([^"]*\))" time="[^"]*" ?/>')
    other = r'<testcase classname="BrowserKitTests.Other" name="\1"/>'
    changed = [line.sub(rf'<testcase classname="{suite}" name="\1"><{how}/></testcase>' + other, report)
               for report in reports]
    if changed == reports:
        sys.exit(f"{suite}.{function} is not in the reports")
    return changed


def without(old, new):
    changed = [(target, source.replace(old, new)) for target, source in sources]
    if changed == sources:
        sys.exit(f"{old} is not in the tests")
    return changed


def unasked(names):
    return "\n".join(line for line in questions.splitlines() if json.loads(line).get("row") not in names)


unlabelled = [(target, re.sub("|".join(later), "browser-R3", source)) for target, source in sources]
one = next(key for name, _, key, _, _ in named(sources) if name == "browser-R3")
# Planted defects.
defects = {
    "lost test": (wanted, without('@Test("browser-R3 error")', "@Test"), questions, listed, reports),
    "failed test beside a passed one of the same name": (wanted, sources, questions, listed, failed(one, "failure")),
    "skipped test": (wanted, sources, questions, listed, failed(one, "skipped")),
    "failed questions": (wanted, sources, questions, listed, failed(finder, "failure")),
    "lost question": (wanted, sources, unasked({"browser-hidden-fkeys"}), listed, reports),
    "name without its place": (wanted, without("// browser-silent-foreign-param", "//"), questions, listed, reports),
    "row that does not exist": ({name: needs for name, needs in wanted.items() if name != "browser-R9"},
                                sources, questions, listed, reports),
    "row of the command without its test": (wanted, unlabelled, unasked(later), listed.replace(closed, "true"),
                                            reports),
}
for name, defect in defects.items():
    if not list(problems(*defect)):
        sys.exit(f"The planted defect was not found: {name}")
still = sorted(later) if closed in listed else []
print(len(wanted) - len(still), "rows proved.", *["Open until `command` is on the list:", *still] if still else [])
