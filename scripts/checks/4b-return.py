"""Exercise the actual relay and app at the boundaries of a fallback transfer.

The private development state normally requires a host. In a disposable helper
build allow fallback, control its clock and interrupt a single greeting. All
selection, ownership, wire, verification and dispatch code stays in place.
"""
import contextlib
import fcntl
import json
import os
from pathlib import Path
import select
import shutil
import signal
import subprocess
import sys
import tempfile
import time

work = Path(os.environ["EYEBUILD_DIR"]).resolve()
app = Path(sys.argv[1]).resolve()
assert work in app.parents and app.parent.name.startswith("mac-host.")
binary = app / "Contents/MacOS/gesturectl"


def build():
    with tempfile.TemporaryDirectory(dir=work) as directory:
        root = Path(directory)
        subprocess.run(["git", "checkout-index", "--all", "--prefix=" + directory + "/"], timeout=60, check=True)
        source = root / "Sources/gesturectl/AppHost.swift"
        text = source.read_text()
        for old, new in [
            ('ProcessInfo.processInfo.environment["GESTUREHUB_STATE_DIR"]?.isEmpty == false', 'false'),
            ('var now: TimeInterval { ProcessInfo.processInfo.systemUptime }', '''
    private var cut: String { ProcessInfo.processInfo.environment["CUT"] ?? "" }
    private func marked(_ name: String) -> Bool {
        FileManager.default.fileExists(atPath: engine.stateDirectory.appendingPathComponent(name).path)
    }
    var now: TimeInterval { marked("later") ? 5 : 0 }
'''),
            ('try? FramedChannels.connect', 'guard marked("online") else { return nil }; return try? FramedChannels.connect'),
            ('try link.write(JSONEncoder().encode(hello)', '''
        var hello = hello
        if hello.handoff == true && cut == "yield" { throw ChannelError.ended }
        if hello.handoff == true && cut == "refused" { hello.tokens.append("missing") }
        try link.write(JSONEncoder().encode(hello)'''),
            ('guard let frame = try link.read', '''
        if hello.handoff == true && cut == "hello" { throw ChannelError.ended }
        guard let frame = try link.read'''),
            ('return try JSONDecoder().decode(Welcome.self, from: frame)', '''
        let reply = try JSONDecoder().decode(Welcome.self, from: frame)
        if cut == "old" { return Welcome(versions: reply.versions, connection: reply.connection) }
        if hello.handoff == true {
            if cut == "welcome" { throw ChannelError.ended }
            if cut == "refused" && reply.refusedTokens != ["missing"] { fatalError("partial welcome") }
            if cut == "client" || cut == "app" {
                try Data().write(to: engine.stateDirectory.appendingPathComponent("offered"))
                for _ in 0..<800 where !marked("continue") { Thread.sleep(forTimeInterval: 0.05) }
                throw ChannelError.ended
            }
        }
        return reply''')
        ]:
            assert text.count(old) == 1, old
            text = text.replace(old, new)
        source.write_text(text)
        client = root / "Sources/gesturectl/MCPServer.swift"
        client.write_text(client.read_text().replace("hello.areas = areas", 'hello.areas = areas\n        hello.versions.catalog = "fallback"'))
        out = work / "return-client"
        subprocess.run(["swift", "build", "--product", "gesturectl", "--scratch-path", out,
                        "--disable-automatic-resolution"], cwd=root, check=True, timeout=900)
        staged = root / "staged"
        shutil.copy2(out / "debug/gesturectl", staged)
        staged.replace(binary)
        for item, name in [(binary, "gesturectl"), (app, "dev.gesturehub.GestureHub.dev")]:
            subprocess.run(["codesign", "--force", "--sign", "-", "--identifier", name, item], check=True, timeout=60)
        subprocess.run(["codesign", "--verify", "--strict", "--deep", app], check=True, timeout=30)


def until(predicate):
    deadline = time.monotonic() + 20
    while time.monotonic() < deadline:
        if predicate():
            return
        time.sleep(0.05)
    raise TimeoutError(predicate)


def send(child, action, **kwargs):
    args = dict(action=action, **kwargs)
    request = dict(id=1, method="tools/call", params=dict(name="device", arguments=args))
    child.stdin.write(json.dumps(request).encode() + b"\n")


def receive(child):
    row = bytearray()
    while not row.endswith(b"\n"):
        assert select.select([child.stdout], [], [], 20)[0], "no reply"
        byte = child.stdout.read(1)
        assert byte, child.poll()
        row.extend(byte)
    return json.loads(row)


def result(child):
    answer = receive(child)
    assert "result" in answer and not answer["result"].get("isError"), "expected one successful tool reply"
    return answer["result"]["structuredContent"]


def stop_host(state):
    pid = int((state / "dev-app.pid").read_text())
    path = subprocess.check_output(["ps", "-p", str(pid), "-o", "command="], text=True, timeout=5).strip()
    assert path.startswith(str(app / "Contents/MacOS/GestureHub") + " ")
    os.kill(pid, signal.SIGKILL)

    def exited():
        try:
            os.kill(pid, 0)
        except ProcessLookupError:
            return True
        return False
    until(exited)


def busy_fallback(child, state, marker, token):
    # Keep the old process's marker busy through two local calls, independently
    # of how fast macOS actually tears down the disposable app.
    (state / "online").unlink()
    with marker.open() as file:
        stop_host(state)

        def locked():
            try:
                fcntl.flock(file, fcntl.LOCK_EX | fcntl.LOCK_NB)
                return True
            except BlockingIOError:
                return False
        until(locked)
        for expected in (1, 0):
            send(child, "lease_status", udid="SIM-A")
            answer = receive(child)
            text = json.dumps(answer["result"]["content"])
            assert text.count("Could not resume simulator") == expected, "resume notice count"
            assert token not in text
    send(child, "release", token=token)
    assert result(child)["released"], "retry after busy marker"


def attempt(state, cut):
    for name in ["online", "later", "offered", "continue"]:
        (state / name).unlink(missing_ok=True)
    env = dict(os.environ, GESTUREHUB_STATE_DIR=str(state), GESTUREHUB_NO_AUTO_LAUNCH="1", CUT=cut)
    child = subprocess.Popen([binary, "mcp", "--areas", "simulator"], env=env,
                             stdin=subprocess.PIPE, stdout=subprocess.PIPE, bufsize=0)

    def lease():
        return json.loads((state / "coordination/registry.json").read_text())["leases"].get("SIM-A")

    try:
        send(child, "acquire", udid="SIM-A", boot=False, wait_seconds=0)
        token = result(child)["token"]
        original = lease()["connection"]
        marker = state / "coordination" / (".lease-" + token.upper())
        (state / "online").touch()
        send(child, "lease_status", udid="SIM-A")
        assert result(child)["in_use"] and lease()["connection"] == original, "probe was too early"
        (state / "later").touch()
        send(child, "lease_status", udid="SIM-A")
        if cut in ("app", "client"):
            until(lambda: (state / "offered").exists())
            assert lease()["connection"] != original and lease()["token"] == token
            if cut == "client":
                child.kill()
                child.wait(timeout=10)
                # The app drops the marker on EOF. A new reader prunes by client PID.
                with marker.open() as file:
                    def free():
                        try:
                            fcntl.flock(file, fcntl.LOCK_EX | fcntl.LOCK_NB)
                            return True
                        except BlockingIOError:
                            return False
                    until(free)
                return
            stop_host(state)
            (state / "continue").touch()
        # This client never asked for the list, so it hears no word of a changed one: the answer comes next.
        assert result(child)["in_use"], "lost lease"
        assert (lease()["connection"] != original) == (cut in ("success", "busy")), "unexpected process"
        if cut == "busy":
            busy_fallback(child, state, marker, token)
            assert lease() is None
            return
        with marker.open() as file:
            try:
                fcntl.flock(file, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError:
                pass
            else:
                raise AssertionError("no owner")
        send(child, "release", token=token)
        assert result(child)["released"] and lease() is None
    finally:
        with contextlib.suppress(BrokenPipeError):
            child.stdin.close()
        if child.poll() is None:
            try:
                child.wait(timeout=12)
            except subprocess.TimeoutExpired:
                child.kill()
                child.wait(timeout=10)


build()
for cases in [("old", "yield", "hello", "welcome", "refused", "success", "client", "app"), ("busy",)]:
    with tempfile.TemporaryDirectory(dir="/tmp", prefix="hub-3c-") as folder:
        state = Path(folder)
        (state / "3-hosted.json").write_text(json.dumps(["SIM-A"]))
        run = ["scripts/run-dev.sh", "--app", app, "--state-dir", state]
        try:
            subprocess.run(run, check=True, timeout=45)
            until(lambda: (state / "hub.sock").is_socket())
            for case in cases:
                attempt(state, case)
                print("PASS fallback", case, flush=True)
        finally:
            subprocess.run([*run, "--quit"], check=True, timeout=30)
