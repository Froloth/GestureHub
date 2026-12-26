"""Verify each public transport against an isolated signed app. No live desktop calls."""
from contextlib import contextmanager
import json
import os
from pathlib import Path
import signal
import subprocess
import sys
import urllib.request
import uuid

signal.alarm(150)
state = Path(os.environ["GESTUREHUB_STATE_DIR"])
assert state.parent == Path(os.environ["TMPDIR"])
mode, app = sys.argv[1:]
bin_dir = Path(app) / "Contents/MacOS"
ctl, browser = bin_dir / "gesturectl", bin_dir / "browserctl"
home = state / "BrowserHub"
added = {"tutor", "get_app_state", "act", "browser"}


def request(method, **params):
    return dict(jsonrpc="2.0", id=uuid.uuid4().hex, method=method, params=params)


def call(name, **args):
    return request("tools/call", name=name, arguments=args)


def exchange(child, message):
    child.stdin.write(json.dumps(message).encode() + b"\n")
    child.stdin.flush()
    reply = json.loads(child.stdout.readline())
    assert reply["id"] == message["id"], reply
    return reply


@contextmanager
def process(*argv):
    child = subprocess.Popen(argv, stdin=subprocess.PIPE, stdout=subprocess.PIPE)
    try:
        yield child
    finally:
        child.stdin.close()
        if len(argv) > 1 and argv[1] == "serve" and child.poll() is None:
            child.send_signal(signal.SIGINT)
        try:
            assert child.wait(timeout=12) == 0, argv
        finally:
            if child.poll() is None:
                child.kill()
                child.wait()


def names(send):
    tools = send(request("tools/list"))["result"]["tools"]
    labels = [item["name"] for item in tools]
    assert len(set(labels)) == len(labels)
    return set(labels)


def excluded(send):
    result = names(send)
    assert not result & added, result
    for name in added:
        reply = send(call(name))
        assert reply.get("error") or reply.get("result", {}).get("isError"), reply
    for word in ("browser page", "get_app_state", "tutor status", "act"):
        reply = send(call("help", query=word))
        text = reply.get("result", {}).get("content", [{}])[0].get("text", "")
        assert not text.startswith(word), text[:130]
    return result


def web():
    token = uuid.uuid4().hex
    with process(ctl, "serve", "--port", "0", "--token", token, "--json") as child:
        endpoint = json.loads(child.stdout.readline())["mcpEndpoint"]
        assert endpoint.startswith("http://127.0.0.1:") and endpoint.endswith("/api/mcp")

        def post(msg):
            headers = {"Content-Type": "application/json", "X-GestureHub-Token": token, "X-GestureHub-Owner": "joined"}
            req = urllib.request.Request(endpoint, json.dumps(msg).encode(), headers)
            with urllib.request.urlopen(req, timeout=10) as response:
                return json.load(response)

        assert len(excluded(post)) == 9
        assert post(request("gesturehub/close"))["ok"]
    print("PASS full-access /api/mcp on gesturectl serve stays simulator only")


def private(child, methods):
    for method in methods:
        answer = exchange(child, request(method))
        assert answer.get("error", {}).get("code") == -32601, answer


def hosted():
    with process(ctl, "mcp") as child:
        def send(msg):
            return exchange(child, msg)
        labels = names(send)
        assert len(labels) == 13 and added <= labels, labels
        private(child, ["browserctl/control", "mac-cu/control"])
        page = send(call("help", query="browser page"))["result"]
        assert page["content"][0]["text"].startswith("browser page")
        assert send(call("browser", action="tabs"))["result"]["isError"]
        assert not (home / "daemon.lock").exists()
        first = send(call("browser", action="page", engine="chromium"))["result"]
        assert "effect" not in first.get("structuredContent", {})
        assert (home / "daemon.lock").exists(), first
        for _ in range(2):
            subprocess.run([browser, "daemon", "stop"], timeout=10, check=True)
            assert names(send) == labels
            assert "result" in send(call("device", action="sessions"))
            assert "result" in send(call("browser", action="page", engine="chromium"))
        subprocess.run([browser, "daemon", "stop"], timeout=10, check=True)
    with process(browser, "mcp") as child:
        private(child, ["browserctl/control", "mac-cu/control"])
    with process(bin_dir / "mac-cu") as child:
        private(child, ["browserctl/control", "mac-cu/control"])
    print("PASS joined stdio survives browser stop and rejects private methods")


if mode == "absent":
    pin = (Path(os.environ["EYEBUILD_DIR"]) / "swift/debug/ab-fake-browser").resolve(strict=True)
    with os.fdopen(os.open(state / "browser.json", os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600), "w") as file:
        json.dump({"pin": str(pin)}, file)
    web()
    with process(ctl, "mcp") as child:
        labels = names(lambda msg: exchange(child, msg))
        assert len(labels) == 13 and added <= labels, labels
        for tool, args in [("get_app_state", {}), ("browser", {"action": "tabs"})]:
            help_page = exchange(child, call("help", tool=tool, **args))["result"]["content"][0]["text"]
            assert "not now" in help_page, help_page[:220]
    assert not (home / "daemon.lock").exists()
else:
    for flags in [("--no-app",), ("--areas", "simulator"), ("--legacy-tools",)]:
        with process(ctl, "mcp", *flags) as child:
            excluded(lambda msg: exchange(child, msg))
    hosted()
