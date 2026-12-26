"""Exercise both directions of the frozen browserctl wire protocol on private sockets."""
import json
import os
from pathlib import Path
import select
import shutil
import socket
import subprocess
import tempfile
import time


def check_end(path, pid):
    # The CLI only prints the events. Check the terminal record separately on the same daemon.
    with socket.socket(socket.AF_UNIX) as peer:
        peer.settimeout(15)
        peer.connect(str(path))
        with peer.makefile("rb") as reader:
            def call(number, method, params):
                request = dict(jsonrpc="2.0", id=number, method=method, params=params)
                peer.sendall(json.dumps(request).encode() + b"\n")
                response = json.loads(reader.readline())
                assert response["id"] == number, response
                return response["result"]

            hello = call(1, "hello", dict(protocolVersion=1, clientBuild="fixture"))
            assert hello["pid"] == pid
            call(2, "events.subscribe", dict(session="default", since=0, maxEvents=1))
            assert json.loads(reader.readline())["event"]["kind"] == "sessionOpened"
            end = json.loads(reader.readline())["end"]
            assert end == dict(reason="maxEvents", delivered=1, dropped=0), end


def ready(process):
    deadline = time.monotonic() + 30
    while time.monotonic() < deadline:
        if not select.select([process.stderr], [], [], max(0, deadline - time.monotonic()))[0]:
            break
        line = process.stderr.readline()
        if not line:
            break
        if f"listening pid={process.pid} ".encode() in line:
            return
    raise RuntimeError("test daemon did not start")


def exercise(server, client, fake):
    with tempfile.TemporaryDirectory() as home:
        root = Path(home) / "bh"
        env = dict(HOME=home, CFFIXED_USER_HOME=home, TMPDIR=home, PATH=os.defpath,
                   BROWSERHUB_HOME=str(root), BROWSERHUB_AUTOMATED_CHROME=str(fake),
                   BROWSERHUB_NO_PORTAL="1", BROWSERHUB_DEFAULT_BACKEND="chromium")

        def run(binary, *args):
            output = subprocess.run([binary, *args], cwd=home, env=env, timeout=30,
                                    check=True, stdout=subprocess.PIPE)
            return json.loads(output.stdout)

        process = subprocess.Popen([server, "daemon"], cwd=home, env=env, stderr=subprocess.PIPE, bufsize=0)
        try:
            ready(process)
            # Only the matching client may auto-start. A mismatched build would replace an idle daemon.
            run(server, "session", "open", "--json")
            status = run(client, "daemon", "status", "--json")["data"]["daemon"]
            assert status["pid"] == process.pid, status
            event = run(client, "events", "--watch", "--since", "0", "--max-events", "1")
            assert event["seq"] == 1 and event["kind"] == "sessionOpened", event
            check_end(root / "daemon.sock", process.pid)
            assert run(client, "daemon", "stop", "--json")["data"]["stopped"]
            assert process.wait(timeout=15) == 0
        finally:
            if process.poll() is None:
                process.terminate()
                try:
                    process.wait(timeout=15)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.wait(timeout=5)


if __name__ == "__main__":
    products = Path(os.environ["EYEBUILD_DIR"]) / "swift/debug"
    frozen = Path(os.environ["UNIFIED_BASELINE"]) / "build/BrowserHub.app/Contents/MacOS/browserctl"
    with tempfile.TemporaryDirectory() as folder:
        # Inside the app the daemon route launches a menu. Run the same executable outside its bundle.
        old = shutil.copy2(frozen, Path(folder) / "browserctl")
        new = products / "browserctl"
        fake = products / "ab-fake-browser"
        for label, server, client in (("new to frozen", old, new), ("frozen to new", new, old)):
            exercise(server, client, fake)
            print(f"{label}: status, event replay, end frame and shutdown passed")
