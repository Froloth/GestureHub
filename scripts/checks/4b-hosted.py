"""Compare the disposable app and the old client. Never run an unrestricted tool or an installed binary."""
import json
import os
from pathlib import Path
import select
import subprocess
import sys
import time

state = Path(os.environ["GESTUREHUB_STATE_DIR"])
assert state.parent == Path(os.environ["TMPDIR"]) and (state / "dev-app.pid").exists()
app = Path(sys.argv[1])
link = app / "Contents/MacOS/mac-cu"
assert link.is_symlink() and link.resolve() == link.with_name("gesturectl")
base = Path(os.environ["UNIFIED_BASELINE"]) / "contracts"
contracts = Path(__file__).resolve().parents[2] / "docs/unified/contracts"
out = Path(os.environ["EYEBUILD_DIR"]) / "evidence/mac-hosted"
out.mkdir(parents=True, exist_ok=True)


def compare(name, result, base=base):
    """4c-contracts.sh explains each difference between the two folders."""
    filename = name + ".json"
    data = json.dumps(result, sort_keys=True, indent=2, ensure_ascii=False) + "\n"
    (out / filename).write_text(data)
    assert data == (base / filename).read_text(), filename
    print(filename, "identical")


def run(*args):
    return subprocess.run([link, *args], stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=35)


def exchange(client, line):
    client.stdin.write(line + b"\n")
    client.stdin.flush()
    assert select.select([client.stdout], [], [], 30)[0], "No reply"
    return json.loads(client.stdout.readline())


deadline = time.monotonic() + 30
while not (state / "hub.sock").is_socket():
    assert time.monotonic() < deadline, "No dev socket"
    time.sleep(0.05)
for name, args in [("mac-cu-mode", ["--mode"]), ("mac-cu-mode-help", ["--mode", "--help"])]:
    done = run(*args)
    compare(name, dict(args=args, exit=done.returncode, stdout=done.stdout, stderr=done.stderr))

fixture = json.loads((base / "mac-cu.json").read_text())
requests = fixture["requests"]
assert [r["method"] for r in requests] == ["initialize", "tools/list", "baseline/unknown", "tools/call"]
assert requests[-1]["params"] == {"name": "get_app_state", "arguments": {"app": "System Settings"}}
client = subprocess.Popen([link], stdin=subprocess.PIPE, stdout=subprocess.PIPE, bufsize=0)
try:
    replies = [exchange(client, json.dumps(req).encode()) for req in requests]
    compare("mac-cu", dict(requests=requests, initialize=replies[0], tools_list=replies[1],
                           error=replies[2], refusal=replies[3]), contracts)
    # Neither needs the app, and a wrong word has no effect: the client above goes on.
    done = run("--help")
    compare("mac-cu-help", dict(args=["--help"], exit=done.returncode, stdout=done.stdout, stderr=done.stderr), contracts)
    for words in (["status"], ["--statsu"], ["--status", "--quit-daemon"], ["--daemon", "--mode", "show=off"], ["--as"]):
        done = run(*words)
        assert done.returncode == 2 and not done.stdout and "Ask for the permission Accessibility" in done.stderr, words
    call = dict(jsonrpc="2.0", id=8, method="tools/call", params=dict(name="help", arguments=dict(tool="act")))
    page = exchange(client, json.dumps(call).encode())["result"]
    assert "\nNow: " in page["content"][0]["text"] and not page.get("isError"), page
    call["params"] = dict(name="actt", arguments={})
    assert "Nearest: act" in exchange(client, json.dumps(call).encode())["result"]["content"][0]["text"]
    assert json.loads(run("--status", "--json").stdout)["running"]
    private = br'{"id":1,"jsonrpc":"2.0","method":"mac-cu/control","params":{"word":"--mode","arguments":["show=off"]}}'
    for spelling in [b"mac-cu/control", br"mac-cu\/control", br"mac-cu/\u0063ontrol"]:
        line = private.replace(b"mac-cu/control", spelling)
        client.stdin.write(line.replace(b'"id":1,', b'') + b"\n")
        response = exchange(client, line)
        assert response == dict(id=1, jsonrpc="2.0", error=dict(code=-32601, message="Method not found: mac-cu/control"))
        # A local rejection can overtake a leaked notification's remote error.
        # Wait for a host reply on that same ordered stream before declaring it silent.
        response = exchange(client, b'{"jsonrpc":"2.0","id":7,"method":"ping"}')
        assert response == dict(id=7, jsonrpc="2.0", result={})
    assert not (state / "mac-cu/modes.json").exists()
    assert run("--quit-daemon").returncode == 0
    assert run("--mode").stdout == "input=auto show=glow\n"
finally:
    client.stdin.close()
    client.wait(timeout=15)
