"""Compares the instructions, the tool list and every help page of two MCP servers of one build."""
import copy
import json
import re
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

QUESTIONS = Path(__file__).resolve().parents[2] / "docs/unified/agent-test/questions.json"


def answers(command, calls):
    requests = [("initialize", {"protocolVersion": "2025-06-18", "capabilities": {}}), ("tools/list", {})]
    requests += [("tools/call", {"name": tool, "arguments": arguments}) for tool, arguments in calls]
    lines = "".join(json.dumps({"jsonrpc": "2.0", "id": number, "method": method, "params": params}) + "\n"
                    for number, (method, params) in enumerate(requests))
    run = subprocess.run(command, input=lines, capture_output=True, text=True, timeout=60, check=True)
    replies = {reply["id"]: reply["result"] for reply in map(json.loads, run.stdout.splitlines()) if "id" in reply}
    assert len(replies) == len(requests), f"{command[0]} gave {len(replies)} of {len(requests)} answers"
    return [replies[number] for number in range(len(requests))]


def text(reply):
    """The answer without the version of the app and without the live state, which a test server cannot know."""
    lines = reply["content"][0]["text"].splitlines()
    kept = [re.sub(r"^GestureHub \S+, catalog", "GestureHub, catalog", line) for line in lines if not re.match(r"Now\b.*: ", line)]
    return kept, reply.get("isError", False)


def differences(one, other, calls):
    found = [] if one[0]["instructions"] == other[0]["instructions"] else ["the instructions"]
    found += [] if one[1]["tools"] == other[1]["tools"] else ["the tool list"]
    return found + [json.dumps(call) for call, a, b in zip(calls, one[2:], other[2:]) if text(a) != text(b)]


def main(server, program):
    known = json.loads(subprocess.run([server, "vocabulary"], capture_output=True, text=True, check=True).stdout)["entries"]
    calls = [("help", {})] + [("help", {"tool": tool}) for tool in sorted({entry["tool"] for entry in known})]
    calls += [("help", {"tool": entry["tool"], "action": entry["action"]}) for entry in known if entry["action"]]
    calls += [("help", {"query": item["question"]}) for item in json.loads(QUESTIONS.read_text())["questions"]]
    calls += [("gesture", {"action": "tapp"}), ("browser", {"action": "page"}), ("nothing", {})]
    with ThreadPoolExecutor() as pool:
        test, real = pool.map(lambda command: answers(command, calls), ([server, "serve"], [program, "mcp"]))
    if found := differences(test, real, calls):
        raise SystemExit("\n".join(["FAIL the test server and gesturectl mcp differ in"] + found[:20]))
    planted = copy.deepcopy(test)
    planted[0]["instructions"] += " "
    planted[1]["tools"][0]["description"] += " "
    planted[-1]["content"][0]["text"] += " "
    if len(differences(planted, real, calls)) != 3:
        raise SystemExit("FAIL the check does not see a planted difference")
    print(f"PASS the test server gives the instructions, the {len(real[1]['tools'])} tools and {len(calls)} answers of gesturectl mcp; "
          "3 planted differences are found")


if __name__ == "__main__":
    main(*sys.argv[1:])
