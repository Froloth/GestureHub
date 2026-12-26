"""Run only against the disposable, privately signed app and helper."""
import json
import os
from pathlib import Path
import select
import shutil
import signal
import subprocess
import sys
import time

app = Path(sys.argv[1]).resolve()
state = Path(os.environ["GESTUREHUB_STATE_DIR"])
assert app.parent.parent == Path(os.environ["EYEBUILD_DIR"]).resolve()
assert app.parent.name.startswith("mac-host.") and state.parent == Path(os.environ["TMPDIR"])
link = app / "Contents/MacOS/mac-cu"
binary = link.with_name("gesturectl")
assert link.is_symlink() and link.resolve() == binary
ping = b'{"id":42,"method":"ping"}\n'


def until(predicate):
    deadline = time.monotonic() + 15
    while not predicate():
        if time.monotonic() >= deadline:
            raise TimeoutError(predicate)
        time.sleep(0.05)


def read(client):
    assert select.select([client.stdout], [], [], 12)[0], "Missing relay reply"
    return json.loads(client.stdout.readline())


def relay():
    return subprocess.Popen([link], stdin=subprocess.PIPE, stdout=subprocess.PIPE, bufsize=0)


def close(client):
    client.stdin.close()
    try:
        assert client.wait(timeout=6) == 0
    finally:
        if client.poll() is None:
            client.kill()
            client.wait(timeout=5)


def command(*words):
    return subprocess.run([link, *words], capture_output=True, text=True, timeout=20, stdin=subprocess.DEVNULL)


def absent():
    stopped = command("--status")
    assert (stopped.returncode, stopped.stdout, stopped.stderr) == (0, "mac-cu daemon is not running.\n", "")
    assert json.loads(command("--status", "--json").stdout) == dict(running=False, sessions=[], holders=[], queues=[])
    quit_result = command("--quit-daemon")
    assert (quit_result.returncode, quit_result.stdout, quit_result.stderr) == (0, "", "")
    assert not (state / "hub.sock").exists()
    client = relay()
    try:
        client.stdin.write(ping)
        error = read(client)["error"]["message"]
        assert error.count("quit and reopen GestureHub") == 1
    finally:
        close(client)


def invalid():
    client = relay()
    try:
        client.stdin.write(b'{"id":-1e400,"method":"ping"}\n{"id":4,"method":"ping","pages":-1e400}\n')
        for expected in [None, 4]:
            result = read(client)
            assert result["id"] == expected and result["error"]["code"] == -32600
        client.stdin.write(ping)
        assert read(client)["id"] == 42
    finally:
        close(client)


def pipe_closed():
    client = relay()
    try:
        client.stdin.write(ping)
        assert read(client)["id"] == 42
        client.stdout.close()
        client.stdin.write(ping)
        assert client.wait(timeout=6) == 0
    finally:
        close(client)


def replacement():
    client = relay()
    try:
        client.stdin.write(b'{"method":"tools/list","id":3}\n')
        assert read(client)["result"]["tools"][0]["name"] == "get_app_state"
        other = binary.with_suffix(".new")
        shutil.copy2(binary, other)
        other.replace(binary)
        until(lambda: "--resume-fd" in subprocess.check_output(
            ["ps", "-p", str(client.pid), "-o", "command="], text=True, timeout=5))
        client.stdin.write(b'{"id":5,"method":"tools/list"}\n{"id":6,"method":"initialize"}\n')
        assert read(client)["id"] == 5
        assert read(client)["result"]["serverInfo"]["name"] == "mac-cu"
    finally:
        close(client)


def process(pid):
    return subprocess.run(["ps", "-p", str(pid), "-o", "command="], text=True,
                          capture_output=True, timeout=5).stdout.strip()


def send_signal(pid, number):
    assert pid > 1 and int((state / "dev-app.pid").read_text()) == pid
    assert process(pid).split(" --")[0] == str(link.with_name("GestureHub"))
    os.kill(pid, number)


def orderly_signal():
    client = relay()
    try:
        client.stdin.write(ping)
        assert read(client)["id"] == 42
        pid = int((state / "dev-app.pid").read_text())
        guard = state / "mac-cu/daemon.sock"
        assert guard.is_socket()
        send_signal(pid, signal.SIGHUP)
        until(lambda: not process(pid))
        assert not guard.exists(), "An unhandled signal left the Mac guard behind"
    finally:
        close(client)


def app_ends():
    until(lambda: (state / "hub.sock").is_socket() and (state / "mac-cu/daemon.sock").is_socket())
    client = relay()
    pid = int((state / "dev-app.pid").read_text())
    try:
        client.stdin.write(ping)
        assert read(client)["id"] == 42
        send_signal(pid, signal.SIGSTOP)
        try:
            until(lambda: "T" in subprocess.check_output(["ps", "-p", str(pid), "-o", "state="], text=True, timeout=5))
            # The local rejection is a barrier after a call and a legacy control left for the stopped app.
            client.stdin.write(ping + b'{"mac-cu":"status"}\n{"id":9,"method":"mac-cu/control"}\n')
            assert read(client)["error"]["code"] == -32601
            assert command("--status").returncode == 1
            send_signal(pid, signal.SIGKILL)
        except BaseException:
            if process(pid):
                send_signal(pid, signal.SIGCONT)
            raise
        until(lambda: not process(pid))
        assert "may already have been delivered" in read(client)["error"]["message"]
        control = read(client)
        assert control["mac-cu"] == "status" and control["error"]
    finally:
        close(client)


checks = {check.__name__: check for check in (absent, replacement, invalid, pipe_closed, orderly_signal, app_ends)}
for name in sys.argv[2:]:
    checks[name]()
    print("PASS", name, flush=True)
