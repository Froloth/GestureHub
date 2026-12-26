"""Every row mac-* of KNOWLEDGE.md has a passed test for each kind of proof that it names.

A test says it in its name, "mac-H1 result, mac-R29 result", or in the description of an argument of one of the tables
below. The source says in which suite and function a name stands, and the report of the run says whether exactly that one
passed. Rows whose repair ends in stage 8c are listed as open there.
"""
from pathlib import Path
import re
import sys
import xml.etree.ElementTree as ElementTree

root = Path(__file__).resolve().parents[2]
kinds = set("error find result text same live".split())
# A test whose arguments name rows: suite and function. The first one states for each wrong call that nothing was done.
tables = {"aWrongCallDoesNothing": "MacRoutingTests", "row": "MacFindTests", "says": "MacRefusalTests",
          "isSame": "MacArgumentsTests"}
nothing = "#expect(done.effects?.isEmpty == true"
label = re.compile(r"(mac-[HsfR]\d+) ((?:error|find|result|text|same|live)(?: (?:error|find|result|text|same|live))*)")


def rows(text):
    for line in text.splitlines():
        cells = [cell.strip() for cell in line.split("|")]
        if len(cells) > 6 and cells[1].startswith("mac-"):
            yield cells[1].split()[0], set(cells[-2].split(",")), "8c" in line


def named(sources):
    """The rows in the names of tests: (row, kinds, suite, function)."""
    for source in sources:
        suite = ""
        for part in re.split(r"(?m)^(?=(?:@Suite.*)?(?:final class|struct|enum|extension) |    @Test)", source):
            if match := re.match(r"(?:@Suite[^\n]*?)?\s*(?:@MainActor\s+)?(?:final class|struct|enum|extension) (\w+)", part):
                suite = match[1]
            if match := re.match(r'    @Test\("([^"]+)"[\s\S]*?\bfunc (\w+)\(', part):
                for row, proof in label.findall(match[1]):
                    yield row, set(proof.split()), suite, match[2]


def outcomes(report):
    """Suite and function of each case, and whether all of its cases passed."""
    found = {}
    for case in ElementTree.fromstring(report).iter("testcase"):
        key = case.get("classname").rpartition(".")[2], case.get("name").partition("(")[0]
        found[key] = found.get(key, True) and len(case) == 0
    return found


def problems(wanted, sources, log, report):
    passed, found = outcomes(report), {}
    if not any(nothing in source for source in sources):
        yield "The statement that a wrong call does nothing is gone"
    for name, own, suite, function in named(sources):
        if passed.get((suite, function)):
            found.setdefault(name, set()).update(own)
    # The report of the run gives a test its written name, if it has one.
    functions = {name: function for source in sources
                 for name, function in re.findall(r'    @Test\("([^"]+)", arguments[\s\S]*?\bfunc (\w+)\(', source)}
    for line in re.findall(r'argument \w+ → (.+?) to (?:"([^"]+)"|(\w+)\(_:\)) started', log):
        function = line[2] or functions.get(line[1])
        if passed.get((tables.get(function), function)):
            for name, own in label.findall(line[0].partition(":")[0]):
                found.setdefault(name, set()).update(own.split())
    for name, (needs, is_later) in wanted.items():
        for kind in sorted(needs - {"live"} - found.get(name, set())):
            if not (is_later and kind == "text"):
                yield f'{name} has no passed test "{kind}"'
    for name in sorted(found.keys() - wanted.keys()):
        yield f"{name} is not a row"


log = Path(sys.argv[1])
report = log.with_name(log.stem + "-swift-testing.xml").read_text()
log = log.read_text(errors="replace")
sources = [path.read_text() for path in sorted((root / "Tests/MacControlTests").glob("*.swift"))]
wanted = {name: (needs, later) for name, needs, later in rows((root / "docs/unified/KNOWLEDGE.md").read_text())}
if len(wanted) != 90:
    sys.exit(f"{len(wanted)} rows instead of 90")
found = list(problems(wanted, sources, log, report))
print(*found, sep="\n")
if found:
    sys.exit(1)


def failed(suite, function):
    """The report with a failure in this test, and with a passed test of the same name in another suite."""
    line = re.compile(rf'<testcase classname="MacControlTests\.{suite}" name="({function}\([^"]*\))" time="[^"]*" ?/>')
    if not line.search(report):
        sys.exit(f"{suite}.{function} is not in the report")
    return line.sub(r'<testcase classname="MacControlTests.X" name="\1"><failure/></testcase>'.replace("X", suite)
                    + r'<testcase classname="MacControlTests.Other" name="\1"/>', report)


def without(old, new):
    changed = [source.replace(old, new) for source in sources]
    if changed == sources:
        sys.exit(f"{old} is not in the tests")
    return changed


# Planted defects.
defects = {
    "failed test beside a passed one of the same name": (sources, log, failed("TutorPinTests", "oneRefusal")),
    "lost test": (without('@Test("mac-R22 result")', "@Test"), log, report),
    "lost argument": (sources, log.replace("→ mac-H8 find to", "→ other to"), report),
    "statement that nothing was done": (without(nothing, "_ = (true"), log, report),
    **{f"failed table {name}": (sources, log, failed(suite, name)) for name, suite in tables.items()},
}
for name, defect in defects.items():
    if not list(problems(wanted, *defect)):
        sys.exit(f"The planted defect was not found: {name}")
print(len(wanted), "rows proved. The text of the skill is open for stage 8c:",
      *(name for name, (needs, later) in wanted.items() if later and "text" in needs))
