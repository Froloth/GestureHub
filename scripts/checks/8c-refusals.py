"""The test server refuses what the app refuses for the arguments alone, and takes the same call with a possible target.

Each row has a wrong call, a part of the refusal of the app and the change that makes the call possible."""
import json
import subprocess
import sys

DEVICE = "00000000-0000-0000-0000-000000000000"
PRESS = {"actions": [{"type": "press_key", "key": "tab"}]}


def mac(app, says, tool="get_app_state"):
    return tool, {"app": app, **(PRESS if tool == "act" else {})}, says, {"app": "TextEdit"}


def web(engine, action, says, cure, **rest):
    return "browser", {"engine": engine, "action": action, **rest}, says, cure


def command(name, options, cure, session="shop"):
    arguments = {"engine": "chromium", "action": "command", "session": session, "command": name, "options": options}
    return "browser", arguments, "command " + name, cure


ROWS = [
    mac("System Settings", "strictly local-only"), mac("com.apple.keychainaccess", "strictly local-only", "act"),
    mac("Passwords", "strictly local-only", "act"), mac("loginwindow", "strictly local-only"),
    mac("GestureHub", "own windows", "act"), mac("dev.gesturehub.GestureHub", "own windows", "act"),
    mac("Simulator", "gesturehub device list"), mac("com.apple.iphonesimulator", "gesturehub device list", "act"),
    mac("iPhone Mirroring", "gesturehub physical list"), mac(DEVICE, "gesturehub physical list", "act"),
    mac("  ", "Give the app name"),
    web("apple_events", "tabs", "Firefox cannot run", {"browser": "Safari"}, browser="Firefox"),
    web("apple_events", "tabs", "Firefox cannot run", {"browser": "Safari"}, browser="org.mozilla.firefox"),
    web("apple_events", "tabs", "strictly local-only", {"browser": "com.apple.Safari"}, browser="com.apple.Passwords"),
    web("apple_events", "js", "js is refused in Safari", {"browser": "Chrome"}, browser="Safari", code="1"),
    web("apple_events", "js", "not JavaScript", {"code": "(1)"}, code="((("),
    web("apple_events", "select_tab", "window.tab", {"tab": "1.5"}, tab="5"),
    web("apple_events", "key", "Unknown modifier", {"key": "cmd+a"}, key="foo+a"),
    web("devtools", "key", "Unknown key", {"key": "Enter"}, key="Entr"),
    web("chromium", "key", "Unknown key", {"key": "Enter"}, key="Entr"),
    web("devtools", "click", "use its ref", {"ref": "devtools/a"}, ref="chromium/a", element=3),
    web("chromium", "click", "ref", {"ref": "chromium/shop/g1/a"}, session="shop", ref="webkit/shop/g1/a", element=3),
    web("webkit", "click", "ref", {"ref": "webkit/shop/g1/a"}, session="shop", ref="webkit/other/g1/a", element=3),
    web("extension", "close_tab", "tab id", {"tab": "7"}, tab="t7"),
    web("chromium", "close_tab", "invalid tab id", {"tab": "t7"}, tab="7"),
    web("webkit", "open", "not a session name", {"session": "a-b"}, session="a b", url="https://example.org/"),
    web("webkit", "open", "profile", {"profile": "work"}, profile="a b/", url="https://example.org/"),
    web("chromium", "open", "http", {"url": "https://example.org/"}, url="file:///tmp/a"),
    command("click", {"target": "@@"}, {"options": {"target": "@e3"}}),
    command("open", {"url": "file:///tmp/a"}, {"options": {"url": "https://example.org/"}}),
    command("press", {"key": "Entr"}, {"options": {"key": "Enter"}}),
    command("back", {}, {"session": "shop"}, session="a b"),
    ("library", {"action": "pair", "op": "create", "watch_udid": "a", "phone_udid": "A"}, "separate Watch and phone",
     {"phone_udid": "B"}),
    ("physical", {"action": "xctest_start", "bundle_id": "com.apple.Preferences"}, "cannot be automated",
     {"bundle_id": "org.example.app"}),
]
# The state decides: no such Mac app may run, and a reader of the front app of GestureHub is allowed.
OPEN = [("get_app_state", {"app": "iPhone Backup"}), ("get_app_state", {"app": "GestureHub"}),
        ("browser", {"engine": "apple_events", "action": "tabs", "browser": "Orion"})]


def parsed(server, calls):
    lines = "".join(json.dumps({"tool": tool, "arguments": arguments}) + "\n" for tool, arguments in calls)
    run = subprocess.run([server, "parse"], input=lines, capture_output=True, text=True, timeout=60, check=True)
    return [(reply["ok"], reply.get("error", "")) for reply in map(json.loads, run.stdout.splitlines())]


def served(server, calls):
    lines = "".join(json.dumps({"jsonrpc": "2.0", "id": number, "method": "tools/call",
                                "params": {"name": tool, "arguments": arguments}}) + "\n"
                    for number, (tool, arguments) in enumerate(calls))
    run = subprocess.run([server, "serve"], input=lines, capture_output=True, text=True, timeout=60, check=True)
    results = [json.loads(line)["result"] for line in run.stdout.splitlines()]
    return [(not result["isError"], result["content"][0]["text"] if result["isError"] else "") for result in results]


def faults(rows, answers):
    """`answers` has the wrong calls, then the possible ones, then the open ones."""
    assert len(answers) == 2 * len(rows) + len(OPEN), f"{len(answers)} answers"
    wrong, right = answers[:len(rows)], answers[len(rows):]
    found = [f"{row[0]} {json.dumps(row[1])}: expected “{row[2]}”, got {answer}" for row, answer in zip(rows, wrong)
             if answer[0] or row[2] not in answer[1]]
    calls = [(tool, {**arguments, **cure}) for tool, arguments, _, cure in rows] + OPEN
    return found + [f"{call[0]} {json.dumps(call[1])}: refused with {answer[1]}" for call, answer in zip(calls, right)
                    if not answer[0]]


def main(server):
    calls = [row[:2] for row in ROWS] + [(tool, {**arguments, **cure}) for tool, arguments, _, cure in ROWS] + OPEN
    one, two = parsed(server, calls), served(server, calls)
    if one != two:
        raise SystemExit("FAIL serve and parse differ")
    if found := faults(ROWS, one):
        raise SystemExit("\n".join(["FAIL"] + found))
    # A server without the refusals, and one that refuses everything.
    if len(faults(ROWS, [(True, "")] * len(one))) != len(ROWS):
        raise SystemExit("FAIL the check does not see a missing refusal")
    if len(faults(ROWS, one[:len(ROWS)] + [(False, "no")] * (len(ROWS) + len(OPEN)))) != len(ROWS) + len(OPEN):
        raise SystemExit("FAIL the check does not see a refusal too many")
    print(f"PASS {len(ROWS)} calls get the refusal of the app and pass with a possible target; {len(OPEN)} calls that the "
          "state decides pass; missing and extra refusals are found")


if __name__ == "__main__":
    main(*sys.argv[1:])
