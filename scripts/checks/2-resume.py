"""Crash the waiting process, keeping both client processes alive across the restart."""
import json
import os
from pathlib import Path
import signal
import socket
import subprocess
import sys
import tempfile
import time

signal.alarm(600)
products = Path(os.environ["EYEBUILD_DIR"]) / "swift/debug"
old = Path(os.environ["UNIFIED_BASELINE"]) / "src/GestureHub/build/gesturectl"


def start():
    child = subprocess.Popen([products / "lease-probe", "serve", "probe.sock", directory],
                             stdout=subprocess.PIPE, text=True)
    assert child.stdout.readline().strip() == "ready"
    return child


def connect():
    client = socket.socket(socket.AF_UNIX)
    client.settimeout(60)
    client.connect("probe.sock")
    return client


def exchange(client, message):
    client.sendall(json.dumps(message).encode() + b"\n")
    with client.makefile("rb") as stream:
        return json.loads(stream.readline())


def request(action, **args):
    return dict(id=1, method="tools/call", params=dict(name="device", arguments=dict(action=action, **args)))


def registry():
    return json.loads((directory / "registry.json").read_text())


def renew(binary, token):
    subprocess.run([binary, "lease", "renew", "--no-app", "--lease", token, "--ttl", "1800"],
                   check=True, timeout=60, stdout=subprocess.DEVNULL)


def compatibility():
    # The two frozen processes must still see their own spelling after a new writer intervenes.
    args = [old, "lease", "acquire", "--udid", "sim-old", "--json", "--no-app"]
    token = json.loads(subprocess.check_output([*args, "--owner", "first"], timeout=60))["token"]
    waiter = subprocess.Popen([*args, "--wait", "90", "--owner", "next"], stdout=subprocess.PIPE)
    try:
        deadline = time.monotonic() + 30
        while not registry()["queues"].get("sim-old"):
            assert time.monotonic() < deadline and waiter.poll() is None
            time.sleep(0.05)
        ticket = registry()["queues"]["sim-old"][0]["token"]
        queue = subprocess.check_output([products / "gesturectl", "queue", "--udid", "sim-old",
                                         "--json", "--no-app"], timeout=60)
        assert len(json.loads(queue)["queues"]) == 1
        renew(products / "gesturectl", token)
        assert registry()["leases"]["sim-old"]["token"] == token
        assert registry()["queues"]["sim-old"][0]["token"] == ticket
        assert waiter.poll() is None
        subprocess.run([old, "lease", "release", "--lease", token, "--no-app"], check=True, timeout=60)
        result = json.loads(waiter.communicate(timeout=60)[0])
        assert waiter.returncode == 0 and registry()["leases"]["sim-old"]["token"] == result["token"]
        subprocess.run([products / "gesturectl", "lease", "release", "--lease", result["token"], "--no-app"],
                       check=True, timeout=60)
    finally:
        if waiter.poll() is None:
            waiter.kill()
        waiter.wait(timeout=60)
    print("PASS lower-case legacy holder and waiter across new writer")


def piped():
    message = json.dumps(request("sessions")).encode() + b"\n"
    for binary in (old, products / "gesturectl"):
        response = subprocess.check_output([binary, "mcp", "--no-app"], input=message, timeout=60)
        result = json.loads(response)["result"]
        assert not result["isError"] and "sessions" in result["structuredContent"]
        invalid = b'{"method":"ping","id":"x\xff"}\n'
        response = subprocess.check_output([binary, "mcp", "--no-app"], input=invalid, timeout=60)
        assert json.loads(response)["id"] == "x\ufffd"
    print("PASS piped device sessions after stdin EOF and replacement of invalid UTF-8")


def lost_reader(discard=False):
    # Wait until the call is actually queued before dropping the stdout reader.
    args = [products / "gesturectl", "lease", "acquire", "--udid", "SIM-HOLD", "--json", "--no-app"]
    token = json.loads(subprocess.check_output(args, timeout=60))["token"]
    child = subprocess.Popen([products / "gesturectl", "mcp", "--no-app"],
                             stdin=subprocess.PIPE, stdout=subprocess.DEVNULL if discard else subprocess.PIPE)
    try:
        child.stdin.write(json.dumps(request("acquire", udid="SIM-HOLD", boot=False, wait_seconds=120)).encode() + b"\n")
        child.stdin.close()
        deadline = time.monotonic() + 30
        while not registry()["queues"].get("SIM-HOLD"):
            assert time.monotonic() < deadline and child.poll() is None
            time.sleep(0.05)
        if discard:
            subprocess.run([products / "gesturectl", "lease", "release", "--lease", token, "--no-app"],
                           check=True, timeout=60)
        else:
            child.stdout.close()
        assert child.wait(timeout=30) == 0
        assert not registry()["queues"]
    finally:
        if child.poll() is None:
            child.kill()
        child.wait(timeout=60)
        subprocess.run([products / "gesturectl", "lease", "release", "--lease", token, "--no-app"],
                       check=True, timeout=60)
    print("PASS /dev/null still runs calls" if discard else "PASS stdout hangup cancels waiting call after stdin EOF")


def check():
    server = start()
    waiter = subprocess.Popen([sys.executable, "-B", __file__, "wait"], stdin=subprocess.PIPE)
    try:
        with connect() as a:
            result = exchange(a, request("acquire", udid="sim-a", boot=False))["result"]
            token = result["structuredContent"]["token"]
            held = registry()["leases"]["SIM-A"]
            assert held["pid"] == os.getpid() and held["connection"]
            waiter.stdin.write(b"go\n")
            waiter.stdin.flush()
            deadline = time.monotonic() + 60
            while not registry()["queues"].get("SIM-A"):
                assert time.monotonic() < deadline, "missing waiter"
                time.sleep(0.05)
            assert registry()["queues"]["SIM-A"][0]["pid"] == server.pid
            renew(old, token)
            assert "connection" not in registry()["leases"]["SIM-A"]
            server.kill()
            server.wait(timeout=60)
            assert registry()["queues"]["SIM-A"]
            server = start()
        with connect() as a:
            assert exchange(a, {"resume": []}) == {"resumed": []}
            assert waiter.poll() is None and not registry()["queues"]
            assert exchange(a, {"resume": ["wrong"]}) == {"resumed": []}
            assert exchange(a, request("release", token=token))["result"]["isError"]
            assert exchange(a, {"resume": [token]}) == {"resumed": [token]}
            assert registry()["leases"]["SIM-A"]["connection"] != held["connection"]
            assert exchange(a, request("release", token=token))["result"]["structuredContent"]["released"]
            output = subprocess.check_output([products / "gesturectl", "lease", "acquire", "--udid", "SIM-CLI",
                                              "--json", "--no-app"], timeout=60)
            cli = json.loads(output)["token"]
            assert registry()["leases"]["SIM-CLI"]["pid"] == 0
            assert exchange(a, {"resume": [cli]}) == {"resumed": []}
            assert exchange(a, request("release", token=cli))["result"]["isError"]
            renew(products / "gesturectl", cli)
            subprocess.run([products / "gesturectl", "lease", "release", "--lease", cli, "--no-app"],
                           check=True, timeout=60, stdout=subprocess.DEVNULL)
            assert not registry()["leases"]
        print("PASS server crash, first-access pruning, frozen writer, resume and CLI token ownership")
    finally:
        for child in (waiter, server):
            if child.poll() is None:
                child.kill()
            child.wait(timeout=60)


if sys.argv[1:] == ["wait"]:
    sys.stdin.buffer.readline()
    with connect() as b:
        message = request("acquire", udid="sim-a", boot=False, wait_seconds=120)
        b.sendall(json.dumps(message).encode() + b"\n")
        sys.stdin.buffer.read()  # Stay alive even if the server closes its socket.
    sys.exit(0)


with tempfile.TemporaryDirectory() as scratch:
    os.chdir(scratch)
    directory = Path(scratch) / "coordination"
    os.environ.update(HOME=scratch, CFFIXED_USER_HOME=scratch, GESTUREHUB_STATE_DIR=scratch,
                      GESTUREHUB_NO_AUTO_LAUNCH="1")
    compatibility()
    piped()
    lost_reader()
    lost_reader(discard=True)
    check()
