#!/usr/bin/env python3
"""Run the offline suites and export their original IDs. Invoke via check.sh."""
import ast
from concurrent.futures import ThreadPoolExecutor
import threading
from collections import Counter
import json
import os
from pathlib import Path
import re
import runpy
import shlex
import subprocess
import sys
import tempfile
import time
import xml.etree.ElementTree as ET

root = Path(__file__).resolve().parents[1]
work = Path(sys.argv[1]).resolve()
additional = {"Swiftail", "TerminalUI", "unified"}
record_lock = threading.Lock()
optimized = ["--scratch-path", work / "optimized", "--disable-automatic-resolution", "-j", "6", "-Xswiftc", "-O"]
reference = Path(os.environ["UNIFIED_BASELINE"]).resolve()
out = work / "evidence"
logs = out / "logs"
swift = ["--scratch-path", work / "swift", "--disable-automatic-resolution"]
debug = work / "swift/debug"
mac = root / "MacPilot"
browser = root / "Imported/BrowserHub"
native = mac / "mac-computer-use/skills/mac-computer-use/scripts"
src = native / "mac-cu-src"
py = [sys.executable, "-B"]
context = runpy.run_path(str(root / "scripts/record-commands.py"))["context"]
results = {repo: {} for repo in ("GestureHub", "GestureKit", "GestureStageKit", "mac-pilot", "BrowserHub", *sorted(additional))}
metrics = []
failures = []


def write(path, data):
    path.write_text(json.dumps(data, indent=2, sort_keys=True, ensure_ascii=False) + "\n")


def run(label, command, cwd=root, isolated=True):
    env = dict(os.environ, PYTHONDONTWRITEBYTECODE="1")
    phase = "extra" if label.startswith("Swiftail") or label == "discover-optimized" else "main"
    tmp = Path(os.environ["TMPDIR"]) / phase
    tmp.mkdir(exist_ok=True)
    env["TMPDIR"] = str(tmp)
    if isolated:
        env.update(context(str(tmp / "home")))
        env.update(PATH=os.environ["PATH"], TMPDIR=str(tmp),
                   BROWSERHUB_AUTOMATED_CHROME=str(work / "absent"))
    for key in list(env):
        if key.startswith("SWIFTAIL_"):
            del env[key]
    env["SWIFTAIL_TEST_SCRATCH"] = str(tmp)
    for key in ("GESTUREKIT_PATH", "GESTURESTAGEKIT_PATH", "MAC_PILOT_LIVE_DESKTOP_CHECKS",
                "BROWSERHUB_DEFAULT_BACKEND", "SIGN_IDENTITY", "NOTARY_PROFILE"):
        env.pop(key, None)
    start = time.monotonic()
    info = dict(phase=label, command=shlex.join(map(str, command)), load=os.getloadavg())
    with (logs / (label + ".log")).open("w") as log:
        status = subprocess.run(command, cwd=cwd, env=env, stdout=log, stderr=subprocess.STDOUT).returncode
    info.update(seconds=round(time.monotonic() - start, 3), exit=status, load_end=os.getloadavg())
    print(label, status, info["seconds"], info["load"], flush=True)
    with record_lock:
        metrics.append(info)
        write(out / "metrics.json", metrics)
        if status:
            failures.append(label)
    return "failed" if status else "passed"


def text(label):
    return (logs / (label + ".log")).read_text(errors="replace")


def test_statuses(names, label, scratch, *, skip=None, serial=False):
    tests = dict.fromkeys(names, "not_run")
    if not tests:
        raise ValueError(f"No tests discovered for {label}")
    modules = sorted({key.partition(".")[0] for key in tests})
    pattern = "^(" + "|".join(map(re.escape, modules)) + r")\."
    command = ["swift", "test", *scratch, "--skip-build", "--filter", pattern]
    if skip:
        command.extend(["--skip", skip])
    if serial:
        command.append("--no-parallel")
    status = run(label, [*command, "--xunit-output", logs / f"{label}.xml"])
    read_cases(tests, label)
    # check-baseline.sh holds the skipped ones to docs/unified/allowed/live.txt by name.
    if label == "unified" and any(value not in ("passed", "skipped") for value in tests.values()):
        failures.append("unified incomplete")
    return tests


def read_cases(tests, label):
    for suffix in (".xml", "-swift-testing.xml"):
        path = logs / (label + suffix)
        if not path.exists():
            continue
        for case in ET.parse(path).iter("testcase"):
            cls, method = case.attrib["classname"], case.attrib["name"]
            key = cls + "/" + method
            if key not in tests:
                key = cls + "." + method
            if key not in tests:
                raise ValueError(f"Unknown test {key}")
            if case.find("error") is not None or case.find("failure") is not None:
                tests[key] = "failed"
            elif tests[key] != "failed":
                tests[key] = "skipped" if case.find("skipped") is not None else "passed"
    for cls, method, status in re.findall(r"Test Case '-\[(\S+) (\w+)\]' (passed|failed|skipped)", text(label)):
        key = cls + "/" + method
        if key not in tests:
            raise ValueError(f"Unknown test {key}")
        tests[key] = status


def discover(label, scratch):
    run(label, ["swift", "test", *scratch, "list"], isolated=False)
    # Backtick-quoted Swift Testing names can contain spaces. A build that runs first prints its notes here too, and a note
    # about a declaration without a file starts like a test: "Module.Type.init:2:8: note: ...".
    names = {name for name in re.findall(r"^\w+\..+$", text(label), re.M) if not re.match(r"[^`/ ]+:\d+:\d+: ", name)}
    if not names:
        raise ValueError(f"No tests discovered by {label}")
    return names


def suites(names):
    modules = {
        "GestureKit": "GestureKitTests",
        "GestureStageKit": "SimulatorStageUITests|ViewInspectorTests",
        "BrowserHub": r"AB\w+Tests|BrowserHubTests|BrowserKitTests|HubDaemonTests|HubRemoteTests",
        "TerminalUI": "TerminalUITests|TerminalDriverTests",
        "Swiftail": r"Swiftail\w*Tests",
    }
    groups = {key: set() for key in (*modules, "unified")}
    for name in names:
        module = name.partition(".")[0]
        repo = next((k for k, regex in modules.items() if re.fullmatch(regex, module)), "unified")
        groups[repo].add(name)
    return groups


def swiftail_tests(expected):
    discovered = suites(discover("discover-optimized", optimized))["Swiftail"]
    if discovered != expected:
        failures.append("Swiftail discovery changed with optimization")
    noncontrol = {name for name in discovered if not name.startswith("SwiftailControlTests.")}
    return test_statuses(noncontrol, "Swiftail", optimized)


def unittest(repo, cwd, label, command, files):
    run(label, [*py, *command], cwd)
    for path in files:
        for cls in ast.parse((cwd / path).read_text()).body:
            if not isinstance(cls, ast.ClassDef):
                continue
            for method in cls.body:
                if not isinstance(method, (ast.FunctionDef, ast.AsyncFunctionDef)) or not method.name.startswith("test_"):
                    continue
                match = re.search(rf"^{method.name} \(.*?{cls.name}\..*?\) \.\.\. (.*)$", text(label), re.M)
                status = "not_run" if not match else "passed" if match[1] == "ok" else "failed"
                results[repo][f"{path}/{cls.name}.{method.name}"] = status


def browser_checks():
    repo = "BrowserHub"
    unittest(repo, browser, "runtime", ["scripts/check-chromium-runtime.py", "-v"],
             ["scripts/check-chromium-runtime.py"])
    for name, args in [("check-webkit-terminal", []),
                       ("check-mcp-tools", ["--mac-pilot", root, "--ref", "a7c4c40", "--bin", debug / "browserctl"])]:
        results[repo]["check/" + name] = run(name, [*py, f"scripts/{name}.py", *args], browser)
    # Live browser, desktop, installed plugin or agent checks.
    for name in """agent-browser-check.py agent-registration-check.py apple-events-live-check.py
        automated-chrome-live-check.py check-agent-plugin.py chromium-profile-check.py compare-mac-cu.py
        devtools-live-check.sh extension-live-check.py mcp-sessions-check.py measure-cli-latency.sh""".split():
        if not (root / "scripts/live" / name).is_file():
            raise FileNotFoundError(name)
        results[repo]["scripts/" + name] = "not_run"


def mac_checks():
    tests = results["mac-pilot"]
    folder = mac / "mac-computer-use/tests"
    build = work / "build"
    products = sorted(p for p in src.glob("*.swift") if p.name != "main.swift")

    def check(name, command):
        tests["check/" + name] = run("mac-" + name, command, mac)

    check("distribution", [*py, "scripts/validate_distribution.py"])
    unittest("mac-pilot", mac, "unittest", ["-m", "unittest", "discover", "-s", "scripts/tests", "-v"],
             ["scripts/tests/test_distribution.py", "scripts/tests/test_native_check_safety.py"])
    unittest("mac-pilot", mac, "native-build", [folder / "test_native_build.py", "-v"],
             ["mac-computer-use/tests/test_native_build.py"])
    check("mcp", [*py, folder / "check-mcp-tools.py", "--output-parent", build])
    # Compile only the audited, headless self-checks from the standalone build.
    names = set("security-broker browser-safety app-matching gesturehub-route coordination input-safety "
                "element-guard companion tutor-model".split())
    (build / "main-definitions.swift").write_text("import AppKit\n")
    for line in (mac / "scripts/check.sh").read_text().splitlines():
        if not line.startswith("swiftc -parse-as-library ") or line.endswith("\\"):
            continue
        name = Path(shlex.split(line)[-1]).name
        if name not in names:
            continue
        names.remove(name)
        command = []
        for arg in shlex.split(line):
            if arg == "${products[@]}":
                command.extend(products)
            else:
                command.append(arg.replace("$src", str(src)).replace("$tests", str(folder)).replace("$out", str(build)))
        if run("compile-" + name, command, mac) == "passed":
            check(name, [build / name, *([src] if name in ("companion", "tutor-model") else [])])
        else:
            tests["check/" + name] = "failed"
    if names:
        raise ValueError(f"Missing native checks {names}")
    check("desktop-build", [*py, folder / "desktop-e2e/run.py", "--build-only", "--output-parent", build])
    for name in ("signing", "icon"):
        check("setup-" + name, [*py, folder / f"setup-{name}-selfcheck.py"])
    check("focus", [*py, native / "focus.py", "selftest"])
    check("git", ["git", "diff", "--check"])
    for name in ("desktop-e2e", "status-item-popover", "tutor-ui"):
        tests["check/" + name] = "not_run"
    for line in (folder / "modes.test.tsx").read_text().splitlines():
        if line.startswith("test("):
            tests["mac-computer-use/tests/modes.test.tsx/" + line[6:line.index("async") - 3]] = "not_run"

    # Build the legacy CLI and a handler-only adapter. Never start the installed app.
    run("legacy", ["swiftc", "-O", *products, src / "main.swift", "-o", build / "mac-cu"], mac)
    run("overlay", ["swiftc", "-O", native / "focus-overlay.swift", "-o", build / "focus-overlay"], mac)
    sys.path.insert(0, str(native))
    import setup
    version = json.loads((native.parents[2] / ".claude-plugin/plugin.json").read_text())["version"]
    (build / "Info.plist").write_text(setup.INFO_PLIST.format(version=version))
    (build / "main.swift").write_text("""
import Foundation
while let line = readLine(), let req = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String:Any] {
    let method = req.str("method") ?? ""
    if method == "tools/call" {
        guard let p = req.dict("params"), p.str("name") == "get_app_state",
              p.dict("arguments")?.str("app") == "System Settings" else { exit(64) }
    } else if !["initialize","tools/list","baseline/unknown"].contains(method) { exit(64) }
    let data = try JSONSerialization.data(withJSONObject: handle(req) ?? [:])
    FileHandle.standardOutput.write(data + Data([10]))
}
""")
    run("adapter", ["swiftc", "-O", *products, build / "main.swift", "-Xlinker", "-sectcreate", "-Xlinker",
                    "__TEXT", "-Xlinker", "__info_plist", "-Xlinker", build / "Info.plist", "-o", build / "probe"], mac)


def contracts():
    def capture(name, binary, args, backend=None, payload=None):
        with tempfile.TemporaryDirectory() as home:
            env = context(home)
            if backend:
                env["BROWSERHUB_DEFAULT_BACKEND"] = backend
            response = subprocess.run([binary, *args], input=payload or "", env=env, cwd=home,
                                      capture_output=True, text=True, timeout=60)
        if payload:
            response.check_returncode()
            replies = [json.loads(line) for line in response.stdout.splitlines()]
            if [v["id"] for v in replies] != [1, 2, 3, 4] or not replies[-1]["result"]["isError"]:
                raise ValueError(f"Unexpected response from {name}")
            data = dict(requests=[json.loads(line) for line in payload.splitlines()], initialize=replies[0],
                        tools_list=replies[1], error=replies[2], refusal=replies[3])
        else:
            data = dict(args=args, exit=response.returncode, stdout=response.stdout, stderr=response.stderr)
        write(out / "contracts" / (name + ".json"), data)

    g, b, m = debug / "gesturectl", debug / "browserctl", work / "build/mac-cu"
    for name, binary, args in [
        ("gesturectl-help", g, ["--help"]), ("gesturectl-usage-error", g, ["--ttl", "invalid", "--no-app", "mcp"]),
        ("browserctl-help", b, ["--help"]), ("browserctl-no-args", b, []),
        ("browserctl-usage-error", b, ["click", "1"]), ("browserctl-schema", b, ["schema"]),
        ("mac-cu-mode-help", m, ["--mode", "--help"]), ("mac-cu-mode", m, ["--mode"]),
    ]:
        capture(name, binary, args)

    # The original fixture is a source observation. Verify the same dispatch
    # before retaining its historical location. Never let --help start a client.
    path = src.relative_to(mac) / "main.swift"
    original = subprocess.check_output(["git", "show", f"a7c4c40:{path}"], text=True)
    dispatch = "// Chrome starts mac-cu as the native messaging host"
    if (mac / path).read_text() != "import AppKit\n\n" + dispatch + original.split(dispatch)[1]:
        raise ValueError("Re-audit mac-cu --help before running it")
    write(out / "contracts/mac-cu-help.json", dict(
        args=["--help"], exit=None, stdout=None, stderr=None, source=f"{path}:252-271",
        behavior="No help branch. Falls through to runClient(). Exit and output not measured."))

    def mcp(name, binary, args, tool, arguments, backend=None):
        params = [{"protocolVersion": "2025-06-18", "capabilities": {},
                   "clientInfo": {"name": "fixture", "version": "1"}}, {}, {}, dict(name=tool, arguments=arguments)]
        methods = ["initialize", "tools/list", "baseline/unknown", "tools/call"]
        data = "".join(json.dumps(dict(jsonrpc="2.0", id=i + 1, method=method, params=params[i])) + "\n"
                       for i, method in enumerate(methods))
        capture(name, binary, args, backend, data)

    mcp("gesturehub", g, ["mcp", "--no-app", "--areas", "simulator"], "gesture", dict(action="tap"))
    mcp("legacy", g, ["mcp", "--no-app", "--legacy-tools"], "tap", dict(x=0.5, y=0.5))
    for backend in ("chromium", None, "webkit", "required"):
        name = "browserhub" if backend == "chromium" else "browserhub-" + (backend or "unset")
        mcp(name, b, ["mcp"], "browser", dict(action="control", op="take", backend="chromium"), backend)
    mcp("mac-cu", work / "build/probe", [], "get_app_state", dict(app="System Settings"))


def main():
    if work == reference or reference in work.parents:
        sys.exit("Evidence must be outside the reference")
    if (work / "build").exists():
        (work / "build").rename(work / f"build-{time.time_ns()}")
    for folder in (out / "tests", out / "additional", work / "build", out / "contracts",
                   Path(os.environ["TMPDIR"]) / "main/home", Path(os.environ["TMPDIR"]) / "extra/home"):
        folder.mkdir(parents=True)
    build = ["swift", "build", *swift]
    if run("build", build, isolated=False) != "passed":
        sys.exit("Debug build failed")
    run("incremental", build, isolated=False)
    run("MacControl", [*build, "--target", "MacControl"], isolated=False)
    groups = suites(discover("discover", swift))
    # One background process at most. SwiftPM commands on each scratch path
    # are serial. Keep all timed control fixtures outside the overlap.
    with ThreadPoolExecutor(max_workers=1) as executor:
        pending = executor.submit(swiftail_tests, groups["Swiftail"])
        for repo, names in groups.items():
            if repo == "Swiftail" or (repo == "unified" and not names):
                continue
            skip = "WebKitSessionTests" if repo == "BrowserHub" else None
            results[repo] = test_statuses(names, repo, swift, skip=skip)
        browser_checks()
        results["GestureHub"]["check/plugin"] = run("plugin", [*py, "scripts/validate_plugin.py"])
        mac_checks()
        mobile_checks()
        if not set(failures).intersection({"adapter", "legacy"}):
            contracts()
            run("commands", [*py, "scripts/record-commands.py", work, out / "commands.json", "--candidate"])
        results["Swiftail"] = pending.result()
    control = {n for n in groups["Swiftail"] if n.startswith("SwiftailControlTests.")}
    results["Swiftail"].update(test_statuses(control, "Swiftail-control", optimized, serial=True))
    for repo, tests in results.items():
        print(repo, dict(Counter(tests.values())))
        folder = "additional" if repo in additional else "tests"
        write(out / folder / (repo + ".json"), tests)
    omissions = [f"{repo} {state} {name}" for repo, tests in results.items()
                 for name, state in sorted(tests.items()) if state in ("skipped", "not_run")]
    (out / "omissions.txt").write_text("\n".join(omissions) + "\n")
    print(*omissions, sep="\n")
    if failures:
        sys.exit("Failed: " + ", ".join(failures))


def mobile_checks():
    mobile = ["xcodebuild", "-project", "Apps/BrowserHubMobile/BrowserHubMobile.xcodeproj",
              "-jobs", "4", "-scheme", "BrowserHubMobile", "-configuration", "Debug", "-destination", "generic/platform=iOS",
              "-derivedDataPath", work / "mobile", "-onlyUsePackageVersionsFromResolvedFile",
              "CODE_SIGNING_ALLOWED=NO", "CODE_SIGNING_REQUIRED=NO", "build"]
    if run("mobile", mobile, isolated=False) == "passed":
        run("mobile-incremental", mobile, isolated=False)


if __name__ == "__main__":
    main()
