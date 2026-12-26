#!/usr/bin/env python3
"""Record the audited parser-only calls. Run under eyebuild, never on installed binaries."""
import argparse
import json
import subprocess
import tempfile
from pathlib import Path


def commands(roots, groups):
    yield ""
    yield from roots.split()
    for parent, children in groups.items():
        yield parent
        for child in children.split():
            yield parent + " " + child


gesture = commands("""
list devices displays screenshot tap longpress drag swipe pinch rotate edge touch button hid
type orientation hinge crown crown-press side-button action-button camera-control remote shake
run export-xctest example monkey selftest sessions queue protect unprotect mcp boot shutdown
restart freeze thaw frozen telemetry benchmark ps profile compare env fidelity runtimes
devicetypes create logs console caps photos record sensor-replay budget
""", {
    "keyboard": "status hardware toggle caps next language add remove catalog",
    "ui": "appearance content-size contrast",
    "lease": "acquire release renew status list", "pool": "list status up take release down prune",
    "ocr": "tap", "net": "capture log mock-add mock-list mock-clear",
    "saved": "list save restore delete", "app-cache": "inspect diff install clear",
    "pointer": "at move click down up scroll remove", "trackpad": "on off",
    "biometric": "enroll unenroll match nomatch", "watch-gesture": "doubletap wristflick",
    "pair": "list create unpair activate", "serve": "start status link",
    "runtime": "install add", "catalog": "show update resolve clear validate",
    "ax": "describe wait tap action audit", "app": "launch install",
    "handoff": "list notices request decline release",
    "webinspector": "list eval navigate reload screenshot console network cookies",
    "physical": "list screenshot tap swipe button type",
    "vision": "tap drag zoom hover", "vision camera": "show reset set move turn orbit",
})
groups = {
    "tab": "list new switch close", "dialog": "status accept dismiss",
    "cookie": "list set delete clear", "storage": "list get set delete clear",
    "download": "list", "network": "list clear har", "console": "list clear capture",
    "route": "add list remove clear", "emulate": "viewport ua reset",
    "session": "open list close resume relaunch", "trace": "start stop",
    "record": "start stop status", "daemon": "status stop",
}
browser = commands("""
help open snapshot click fill type press hover select drag scroll wait eval screenshot get back
forward reload upload pdf events request-human takeover handback tui connect replay schema
install mcp status portal --version --native-host --batch --engine --backend --browser
""", {
    **groups, "remote": "pair serve devices revoke help",
    "browser": "--batch tabs open navigate select select_tab close_tab back forward reload page click fill key "
               "wait js screenshot network response_body console cookies quit capabilities",
    "browser control": "take release status",
})
# Only groups, pure queries and commands with a required positional can be called bare.
bare = set("help open click fill type press hover select drag eval get upload connect replay schema "
           "browser remote --version".split()) | {
    "", "tab switch", "cookie set", "cookie delete", "storage get", "storage set", "storage delete",
    "console capture", "route add", "route remove", "emulate viewport", "emulate ua",
    "remote help", "remote revoke", "browser screenshot",
} | (set(groups) - {"daemon"})
mac = {
    "": "runClient can launch the daemon, even for --help",
    "--mode": None,
    "--request-accessibility": "requests Accessibility",
    "--request-screen-recording": "requests Screen Recording",
    "--check-screen-recording": "probes live TCC state, ignores all arguments",
    "--approve": "opens approval dialog or falls through to runClient",
    "--accessibility-guide": "opens permission guide",
    "--screen-recording-guide": "opens permission guide",
    "--daemon": "starts daemon", "--status": "contacts daemon", "--status --json": "contacts daemon",
    "--json": "falls through to runClient", "--quit-daemon": "stops daemon", "--update": "updates app",
    "chrome-extension://": "enters native host",
}


redirects = "tabs navigate select_tab close_tab page key js response_body cookies quit".split()
# Maximum positional count, including optional slots. Other leaves take zero.
arity = {
    **dict.fromkeys(("open click press hover scroll wait eval tui connect replay".split() + [
        "tab new", "tab switch", "tab close", "cookie delete", "storage get", "storage delete",
        "console capture", "route add", "route remove", "emulate ua", "session resume",
    ]), 1),
    **dict.fromkeys(["fill", "type", "drag", "cookie set", "storage set", "emulate viewport"], 2),
    "get": 3,
}
numeric = {
    **dict.fromkeys(["open", "back", "forward", "reload", "tab new", "dialog accept", "wait", "eval"], "timeout-ms"),
    **dict.fromkeys("click fill type press hover select drag upload".split(), "gen timeout-ms"),
    "snapshot": "depth max-tokens", "scroll": "dx dy x y gen timeout-ms", "get": "gen",
    "events": "since limit max-events timeout-ms", "network list": "status limit",
    "console list": "limit", "route add": "status", "emulate viewport": "scale",
}


def parser_probes(command, calls, skipped):
    args = command.split()
    calls["help_path"] = ["help", *args]
    if (not args or args[0] in {"browser", "remote", "portal", "mcp", "status", "help", *redirects}
            or args[0].startswith("--") or command in groups):
        reason = "dispatcher, group or redirect without an ArgumentParser leaf"
        skipped.update(numeric=reason, surplus=reason, near=reason)
        return
    values = ["value"] * arity.get(command, 0)
    if command == "emulate viewport":
        values = ["1", "1"]
        calls["numeric_width"] = [*args, "abc", "1"]
        calls["numeric_height"] = [*args, "1", "abc"]
    if command == "route add":
        values.extend(["--action", "abort"])
    if command in ("select", "upload"):
        skipped["surplus"] = "variadic positional would accept another value"
        values = ["target", "value"]
    else:
        calls["surplus"] = [*args, *values, "surplus"]
    # Supply required positionals so a missing argument cannot mask the hint.
    calls["near"] = [*args, *values, "--sesion", "unused"]
    if command not in numeric:
        skipped["numeric"] = "no numeric parser field"
    for option in numeric.get(command, "").split():
        calls["numeric_" + option] = [*args, *values, "--" + option, "abc"]


def probes(tool, command):
    cases = dict(help="--help", bare="", unknown="--unknown-option", missing="--session", wrong="--json=bad")
    omitted = {}
    if tool == "mac-cu":
        if mac[command]:
            return {}, dict.fromkeys(cases, mac[command])
        cases.update(missing="input=", wrong="show=bad")
    elif tool == "gesturectl":
        # Numeric options are validated before selecting a simulator or opening a connection.
        cases.update(missing="--ttl --no-app", wrong="--ttl invalid")
        if command in ("webinspector eval", "physical type"):
            cases.update(missing="--wait --no-app", wrong="--wait invalid")
            omitted["unknown"] = "an undeclared option is free text and can reach a page or a device"
        if command in ("type", "ocr tap"):
            # An option that the command does not declare is text to type or to find.
            omitted.update(dict.fromkeys(("bare", "unknown", "missing", "wrong"),
                                         "every other word is text, so the command selects a device"))
        elif command:
            omitted["bare"] = "selects a device when the command needs no further words"
    elif command == "--version" or command in redirects:
        # CommandLineRoute rejects redirects before consulting the daemon.
        pass
    elif command == "--native-host":
        return {}, dict.fromkeys(cases, "native host runs before parsing help")
    else:
        if command not in bare:
            omitted["bare"] = "can enter daemon, session, browser, pairing or UI code without arguments"
        if command.startswith(("browser", "--")):
            cases.update(missing="--limit", wrong="--limit bad")
            if command in ("--engine", "--backend", "--browser", "--batch", "browser --batch"):
                # These routes consume the first value before checking the next option.
                cases.update(missing="bad --limit", wrong="bad --limit bad", unknown="bad --unknown-option")
        elif command.startswith("remote"):
            cases.update(missing="--port", wrong="--port bad", unknown="--unknown-option bad")
        elif command == "portal":
            cases.update(missing="--crop", wrong="--crop bad")
    return {k: v for k, v in cases.items() if k not in omitted}, omitted


def context(home):
    return dict(HOME=home, CFFIXED_USER_HOME=home, TMPDIR=home + "/", PATH="/usr/bin:/bin:/usr/sbin:/sbin",
                LANG="en_US.UTF-8", GESTUREHUB_NO_AUTO_LAUNCH="1", MAC_CU_NO_GESTUREHUB_LAUNCH="1",
                GESTUREHUB_STATE_DIR=home + "/state", BROWSERHUB_HOME=home + "/bh", BROWSERHUB_NO_PORTAL="1")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("root", type=Path, help="frozen baseline root, or candidate evidence root")
    parser.add_argument("output", type=Path)
    parser.add_argument("--candidate", action="store_true", help="use the unified SwiftPM scratch directory")
    args = parser.parse_args()
    root = args.root.resolve()
    outputs, records = {}, {}
    for tool, paths, relative in [
        ("gesturectl", gesture, "src/GestureKit/.build/debug"),
        ("browserctl", [*browser, *redirects], "src/BrowserHub/.build/debug"),
        ("mac-cu", mac, "build"),
    ]:
        if args.candidate and tool != "mac-cu":
            relative = "swift/debug"
        binary = root / relative / tool
        for command in paths:
            calls, skipped = probes(tool, command)
            name = (tool + " " + command).strip()
            records[name] = row = {"omitted": skipped}
            vectors = {kind: command.split() + suffix.split() for kind, suffix in calls.items()}
            if tool == "browserctl":
                parser_probes(command, vectors, skipped)
            for kind, argv in vectors.items():
                with tempfile.TemporaryDirectory() as home:
                    p = subprocess.run([binary, *argv], stdin=subprocess.DEVNULL, capture_output=True,
                                       env=context(home), cwd=home, timeout=15)
                if p.returncode < 0:
                    raise RuntimeError((name, kind, p.returncode))
                row[kind] = dict(args=argv, exit=p.returncode, **{
                    stream: outputs.setdefault(data.decode(), len(outputs))
                    for stream, data in (("stdout", p.stdout), ("stderr", p.stderr))
                })
    args.output.write_text(json.dumps(dict(strings=list(outputs), commands=records),
                                      ensure_ascii=False, indent=2) + "\n")


if __name__ == "__main__":
    main()
