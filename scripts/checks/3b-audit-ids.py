"""Every row of KNOWLEDGE.md of a finished stage has a passed test for each kind of proof that it names.

A test says it in its name, "sim-H6 result", or in the description of an argument of the table of find rows. The source says
in which suite and function a name stands, and the report of the run says whether exactly that one passed. `live` needs a
simulator and is only listed.
"""
from pathlib import Path
import re
import sys
import xml.etree.ElementTree as ElementTree

root = Path(__file__).resolve().parents[2]
# The stage that finishes the rows adds their prefix.
finished = ("sim-", "device-") if len(sys.argv) > 2 else ("sim-",)
kinds = set("error find result text same live".split())
# The table of find rows: its suite, its function and the type of its argument.
table = ("AuditFindTests", "find", "AuditRow")
# What a test of a refusal must state: nothing reached the device. `check` states it for all that go through it.
shared = "#expect(call.effects == [], sourceLocation: place)"
# Each way into it must reach it with a call that was recorded. Other suites have local functions of the same name.
recorder = "struct AuditRefusalTests"
entrance = re.compile(r"(?m)^    (?:fileprivate |private )?func refused\([^{]*\{\n(.*)\n    \}$")
empty = re.compile(r"\b(?:refused|check)\(|#expect\(mac\.opened == \[\]")


# A device refusal can be observed at the parser, in an unchanged registry or file, or by the fake backend.
device_proof = re.compile(
    r"\brefused\(|#(?:expect|require)\((?:throws: (?:InputError|WebInspectorError)|[^\n]*(?:\.isEmpty|== before|== bytes|"
    r"== first.token|\.token ==|\.contains\(\"A, B|\.isRunning|\.timedOut|\.isInputClosed|\.fileExists|\.contains\(\"iPhone 16))"
)


def rows():
    text = (root / "docs/unified/KNOWLEDGE.md").read_text()
    for line in text.splitlines():
        cells = [cell.strip() for cell in line.split("|")]
        name = cells[1].split()[0] if len(cells) > 6 and cells[1] else ""
        if name.startswith(finished):
            yield name, set(cells[-2].split(","))


def named(sources):
    """The rows in the names of tests: (row, kinds, suite, function, body)."""
    for source in sources:
        suite = ""
        parts = re.split(r"(?m)^(?=(?:@Suite.*)?(?:final class|struct|enum) |    @Test|@Test)", source)
        for part in parts:
            if match := re.match(r"(?:@Suite.*)?(?:final class|struct|enum) (\w+)", part):
                suite = match[1]
            if match := re.match(r'    @Test\("([^"]+)"[^\n]*?\bfunc (\w+)\(', part):
                for row in match[1].split(", "):
                    name, _, proof = row.partition(" ")
                    if name.startswith(finished) and set(proof.split()) <= kinds:
                        yield name, set(proof.split()), suite, match[2], part.partition("\n    }\n")[0]


def outcomes(report):
    """Suite and function of each case, and whether all of its cases passed."""
    found = {}
    for case in ElementTree.fromstring(report).iter("testcase"):
        key = case.get("classname").rpartition(".")[2], case.get("name").partition("(")[0]
        found[key] = found.get(key, True) and len(case) == 0
    return found


def problems(wanted, sources, log, report):
    passed, found = outcomes(report), {}
    joined = "\n".join(sources)
    suite = "\n".join(source for source in sources if recorder in source)
    if joined.count(shared) != 1:
        yield "The shared statement that nothing reached the device is gone"
    bodies = entrance.findall(suite)
    if len(bodies) != suite.count("func refused(") or not bodies:
        yield "A helper for refused calls has another form than this check knows"
    for body in bodies:
        if not body.strip().startswith("check(try AuditCall("):
            yield f"A helper for refused calls checks nothing: {body.strip()}"
    for name, own, suite, function, body in named(sources):
        proof = device_proof if name.startswith("device-") else empty
        if "error" in own and not proof.search(body):
            yield f"{suite}.{function} does not state that nothing reached the device"
        if passed.get((suite, function)):
            found.setdefault(name, set()).update(own)
    if len(re.findall(rf"func {table[1]}\(_ \w+: {table[2]}\)", joined)) != 1:
        yield "The table of find rows has no test, or two"
    if passed.get(table[:2]):
        for name, own in re.findall(rf"argument \w+ → (\S+) ([a-z ]+) to {table[1]}\(_:\) started", log):
            if name.startswith(finished):
                found.setdefault(name, set()).update(own.split())
    if "device-" in finished:
        for name, own in re.findall(r"(?m)^(device-\w+) ([a-z ]+) passed$", scripts):
            found.setdefault(name, set()).update(own.split())
    for name, needs in wanted.items():
        for kind in sorted(needs - {"live"} - found.get(name, set())):
            yield f"{name} has no passed test \"{kind}\""
    for name in sorted(found.keys() - wanted.keys()):
        yield f"{name} is not a row"


scripts = Path(sys.argv[2]).read_text() if len(sys.argv) > 2 else ""
log = Path(sys.argv[1])
report = log.with_name(log.stem + "-swift-testing.xml").read_text()
log = log.read_text(errors="replace")
sources = [path.read_text() for path in sorted((root / "Tests/GestureKitTests").glob("*.swift"))]
wanted = dict(rows())
count = 147 if "device-" in finished else 77
if len(wanted) != count:
    sys.exit(f"{len(wanted)} rows instead of {count}")
found = list(problems(wanted, sources, log, report))
print(*found, sep="\n")
if found:
    sys.exit(1)


def failed(suite, function):
    """The report with a failure in this case, and with a passed case of the same name in another suite."""
    line = re.compile(rf'<testcase classname="GestureKitTests\.{suite}" name="({function}\([^"]*\))" time="[^"]*"/>')
    if not line.search(report):
        sys.exit(f"{suite}.{function} is not in the report")
    return line.sub(rf'<testcase classname="GestureKitTests.{suite}" name="\1"><failure/></testcase>'
                    rf'<testcase classname="GestureKitTests.Other" name="\1"/>', report)


def without(old, new):
    changed = [source.replace(old, new) for source in sources]
    if changed == sources:
        sys.exit(f"{old} is not in the tests")
    return changed


# Planted defects.
defects = {
    "failed test beside a passed one of the same name": (sources, log, failed("AuditRefusalTests", "unknownKey")),
    "failed table beside a passed one": (sources, log, failed(*table[:2])),
    "lost test": (without('@Test("sim-F5 result")', "@Test"), log, report),
    "lost argument": (sources, log.replace("→ sim-H8 find to", "→ other to"), report),
    "test that states nothing": (without(
        '@Test("sim-S6 error") func trackpadKey() throws {', '@Test("sim-S6 error") func trackpadKey() {}\n\n    @Test func other() throws {'
    ), log, report),
    "shared statement": (without(shared, ""), log, report),
    "disconnected way to it": (without("check(try AuditCall(command: words)", "_ = (try AuditCall(command: words)"), log, report),
}
if "device-" in finished:
    defects["failed device test"] = (sources, log, failed("DeviceAuditTests", "unknownKey"))
    defects["missing device refusal"] = (without('@Test("device-S02 error")', "@Test"), log, report)
for name, defect in defects.items():
    if not list(problems(wanted, *defect)):
        sys.exit(f"The planted defect was not found: {name}")
print(len(wanted), "rows proved. Not run, they need a simulator:", *(name for name, needs in wanted.items() if "live" in needs))
