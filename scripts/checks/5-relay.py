"""Run a signed fake hub in the test process. Use only a private app and state directory."""
from base64 import b64encode
from contextlib import contextmanager
import json
import os
from pathlib import Path
import plistlib
import select
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import time
import uuid

signal.alarm(150)
changed = {"jsonrpc": "2.0", "method": "notifications/tools/list_changed"}


def encoded(value):
    return json.dumps(value, separators=(",", ":")).encode()


def bootstrap():
    work = Path(os.environ["EYEBUILD_DIR"])
    interpreter = Path(sys.base_prefix) / "Resources/Python.app/Contents/MacOS/Python"
    with tempfile.TemporaryDirectory(dir=work) as directory:
        app = Path(directory) / "Relay.app"
        mac = app / "Contents/MacOS"
        mac.mkdir(parents=True)
        info = dict(CFBundleExecutable="Relay", CFBundleIdentifier="dev.gesturehub.RelayTests",
                    CFBundlePackageType="APPL", CFBundleShortVersionString="1.1", CFBundleVersion="1",
                    LSBackgroundOnly=True)
        (app / "Contents/Info.plist").write_bytes(plistlib.dumps(info))
        shutil.copy2(interpreter, mac / "Relay")
        shutil.copy2(work / "swift/debug/gesturectl", mac / "gesturectl")
        for item in [mac / "gesturectl", app]:
            subprocess.run(["codesign", "-f", "-s", "-", item], check=True, timeout=30)
        subprocess.run([mac / "Relay", "-u", "-B", Path(__file__).resolve(), mac / "gesturectl"],
                       env=dict(os.environ, PYTHONHOME=sys.base_prefix), check=True, timeout=135)


def call(key, name="browser", **arguments):
    return dict(jsonrpc="2.0", id=key, method="tools/call", params=dict(name=name, arguments=arguments))


def listing(key):
    return dict(jsonrpc="2.0", id=key, method="tools/list")


def send(child, *messages):
    child.stdin.write(b"".join(encoded(m) + b"\n" for m in messages))
    child.stdin.flush()


def receive(child):
    line = child.stdout.readline()
    assert line, ("unexpected EOF", child.poll())
    return json.loads(line)


def result(child, key):
    msg = receive(child)
    assert msg.get("id") == key and "result" in msg, (key, str(msg)[:220])
    return msg["result"]


@contextmanager
def client(*args, **extra):
    with tempfile.TemporaryDirectory(dir="/tmp", prefix="relay5-") as temp:
        state = Path(temp)
        env = {k: v for k, v in os.environ.items() if not k.startswith("BROWSERHUB_")}
        env.update(GESTUREHUB_STATE_DIR=temp, GESTUREHUB_NO_AUTO_LAUNCH="1", **extra)
        child = subprocess.Popen([binary, "mcp", *args], stdin=subprocess.PIPE, stdout=subprocess.PIPE, env=env)
        try:
            yield child, state
            if not child.stdin.closed:
                child.stdin.close()
            assert child.wait(10) == 0
            assert not child.stdout.read(1), "unexpected extra reply"
        finally:
            if child.poll() is None:
                child.kill()
                child.wait()


@contextmanager
def listener(state):
    with socket.socket(socket.AF_UNIX) as server:
        path = state / "hub.sock"
        server.bind(str(path))
        server.settimeout(12)
        server.listen()
        try:
            yield server
        finally:
            path.unlink(missing_ok=True)


class Hub:
    def __init__(self, server, digest=None, version=None, refused=None):
        self.sock, _ = server.accept()
        self.sock.settimeout(10)
        self.input = self.sock.makefile("rb")
        self.hello = self.read()
        assert self.hello["startedAs"] == "gesturectl"
        versions = self.hello["versions"].copy()
        if digest:
            versions["catalog"] = digest
        if version:
            versions["app"] = version
        self.send(dict(connection=str(uuid.uuid4()), versions=versions, refusedTokens=refused or []))

    def send(self, obj):
        self.sock.sendall(encoded(obj) + b"\n")

    def read(self, expected=None):
        line = self.input.readline()
        assert line, "relay hung up before request"
        frame = json.loads(line)
        if expected is not None:
            assert frame == expected, (expected, frame)
        return frame

    def answer(self, key, value, tokens=None):
        reply = dict(jsonrpc="2.0", id=key, result=value)
        msg = dict(response=b64encode(encoded(reply)).decode())
        if tokens is not None:
            msg["tokens"] = tokens
        self.send(msg)

    def close(self):
        self.input.close()
        self.sock.close()


def parallel():
    with client() as (child, state), listener(state) as server:
        browser, help_call = call("1", action="page"), call(1, "help")
        first, second = call(2, "device", action="list"), call(3, "inspect", action="describe")
        mac = call(4, "act")
        send(child, browser, help_call, first, second, mac)
        hub = Hub(server)
        for request in [browser, help_call, first, mac]:
            hub.read(request)
        hub.answer(4, "mac")
        hub.answer(1, "help")
        hub.answer(2, "sim-first", ["first"])
        assert [result(child, key) for key in [4, 1, 2]] == ["mac", "help", "sim-first"]
        hub.read(second)
        hub.answer(3, "sim-second", ["second"])
        assert result(child, 3) == "sim-second"
        cancel = dict(jsonrpc="2.0", method="notifications/cancelled", params=dict(requestId="1"))
        send(child, cancel)
        hub.read(cancel)
        child.stdin.close()
        hub.answer("1", "cancelled")
        assert result(child, "1") == "cancelled"
        hub.close()
    print("PASS held browser, independent help and Mac, FIFO simulator, typed cancellation, EOF drain")


def drop():
    with client() as (child, state), listener(state) as server:
        send(child, listing(1))
        hub = Hub(server, "old")
        hub.read(listing(1))
        hub.answer(1, {"tools": ["old"]})
        assert result(child, 1)["tools"] == ["old"]
        acquire = call(2, "device", action="acquire")
        send(child, acquire)
        hub.read(acquire)
        hub.answer(2, "leased", ["kept", "refused"])
        assert result(child, 2) == "leased"
        send(child, call(3), call(4, "act"))
        hub.read(call(3))
        hub.read(call(4, "act"))
        hub.close()
        failures = [receive(child), receive(child)]
        assert {m["id"] for m in failures} == {3, 4}
        assert all("not retried" in m["error"]["message"] for m in failures)
        assert not select.select([server], [], [], 0.15)[0]
        send(child, listing(5))
        hub = Hub(server, "new", "2.1", ["refused"])
        assert hub.hello["tokens"] == ["kept", "refused"]
        hub.read(listing(5))
        hub.answer(5, {"tools": ["new"]})
        assert receive(child) == changed
        assert result(child, 5)["tools"] == ["new"]
        send(child, call(6, "help"))
        hub.read(call(6, "help"))
        hub.answer(6, "new help")
        assert result(child, 6) == "new help"
        send(child, call(7))
        hub.read(call(7))
        hub.close()
        assert receive(child)["id"] == 7
        send(child, listing(8))
        hub = Hub(server, "new", "2.1")
        assert hub.hello["tokens"] == ["kept"]
        hub.read(listing(8))
        hub.answer(8, {"tools": ["new"]})
        assert result(child, 8)["tools"] == ["new"]
        hub.close()
    print("PASS lost replies exactly once, no retry, resume and partial refusal, old/new catalogs and one notification")


def catalogs():
    with client(BROWSERHUB_HOME="/tmp/relay5-home", BROWSERHUB_AUTOMATED_CHROME="pin",
                BROWSERHUB_ALLOW_DOMAINS="A.test, b.test a.test", BROWSERHUB_DENY_DOMAINS="x.test",
                BROWSERHUB_NO_EVAL="yes") as (child, state):
        send(child, listing(1))
        local = result(child, 1)["tools"]
        assert len(local) == 13 and "browser" in {t["name"] for t in local}
        send(child, dict(jsonrpc="2.0", id=20, method="initialize"))
        assert result(child, 20)["capabilities"]["tools"]["listChanged"]
        send(child, call(21, "help", tool="get_app_state"), call(22, "get_app_state", app="Test"))
        unavailable = "not now: No compatible GestureHub in the selected state folder"
        assert unavailable in result(child, 21)["content"][0]["text"]
        refused = result(child, 22)
        assert refused["isError"] and unavailable in refused["content"][0]["text"], refused
        send(child, call(23, "help", tool="browser", action="tabs"), call(24, engine="chromium", action="tabs"))
        assert unavailable in result(child, 23)["content"][0]["text"]
        assert unavailable in result(child, 24)["content"][0]["text"]
        with listener(state) as server:
            init = dict(jsonrpc="2.0", id=2, method="initialize")
            send(child, init)
            hub = Hub(server)
            assert hub.hello["browserHome"] == "/tmp/relay5-home"
            assert hub.hello["browser"] == dict(pin=str(Path.cwd() / "pin"), allow=["A.test", "b.test"],
                                                 deny=["x.test"], noEval=True), hub.hello["browser"]
            hub.read(init)
            hub.answer(2, {"instructions": "live"})
            assert result(child, 2)["instructions"] == "live"
            send(child, listing(3))
            hub.read(listing(3))
            hub.answer(3, {"tools": ["actual"]})
            assert result(child, 3)["tools"] == ["actual"]
            send(child, listing(4))
            hub.read(listing(4))
            hub.close()
            assert result(child, 4)["tools"] == local
    with client(BROWSERHUB_HOME="", BROWSERHUB_AUTOMATED_CHROME="") as (child, state), listener(state) as server:
        send(child, listing(1))
        hub = Hub(server, version="0.9")
        assert "browserHome" not in hub.hello and "pin" not in hub.hello["browser"]
        assert len(result(child, 1)["tools"]) == 13
        hub.close()
    print("PASS client options, equal identity across host changes, local fallback and older app")


def compatibility():
    for args, count in [(("--areas", "simulator"), 9), (("--legacy-tools",), 42), (("--no-app",), 9)]:
        with client(*args, BROWSERHUB_NO_EVAL="invalid") as (child, state), listener(state) as server:
            send(child, listing(1))
            if "--no-app" not in args:
                hub = Hub(server)
                assert "browser" not in hub.hello
            assert len(result(child, 1)["tools"]) == count
            if "--no-app" not in args:
                hub.close()
            else:
                assert not select.select([server], [], [], 0)[0]
    with client("--areas", "simulator") as (child, state), listener(state) as server:
        send(child, listing(1))
        hub = Hub(server, "other")
        hub.read(listing(1))
        hub.answer(1, {"tools": ["skew"]})
        assert result(child, 1)["tools"] == ["skew"]
        hub.close()
    with client(BROWSERHUB_NO_EVAL="invalid") as (child, state), listener(state) as server:
        send(child, call(1), call(2, "device", action="list"))
        hub = Hub(server)
        hub.read(call(2, "device", action="list"))
        hub.answer(2, "unaffected")
        assert "BROWSERHUB_NO_EVAL" in str(result(child, 1))
        assert result(child, 2) == "unaffected"
        hub.close()
    print("PASS compatibility lists, --no-app, skew, deferred browser error")


def replacement():
    with client() as (child, state), listener(state) as server:
        send(child, call(1), call(2, "help"))
        hub = Hub(server)
        hub.read(call(1))
        hub.read(call(2, "help"))
        hub.answer(2, "quick")
        assert result(child, 2) == "quick"
        copy = binary.with_suffix(".replacement")
        shutil.copy2(binary, copy)
        copy.replace(binary)

        def resumed():
            return b"--resume-fd" in subprocess.check_output(["ps", "-p", str(child.pid), "-o", "command="])
        time.sleep(1.3)
        assert not resumed()
        hub.answer(1, "late")
        assert result(child, 1) == "late"
        end = time.monotonic() + 10
        while not resumed():
            assert time.monotonic() < end
            time.sleep(0.1)
        send(child, call(3))
        hub.read(call(3))
        hub.answer(3, "same socket")
        assert result(child, 3) == "same socket"
        hub.close()
    print("PASS update waits for every reply and retains the original connection through exec")


if len(sys.argv) == 1:
    bootstrap()
else:
    binary = Path(sys.argv[1])
    parallel()
    drop()
    catalogs()
    compatibility()
    replacement()
