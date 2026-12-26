"""Exercise real app ownership, crash recovery and cancellation without booting a simulator."""
import contextlib
import datetime
import ctypes
import json
import os
from pathlib import Path
import select
import shutil
import signal
import socket
import statistics
import subprocess
import sys
import tempfile
import time

app = Path(sys.argv[1]).resolve()
binary = app / "Contents/MacOS/gesturectl"
baseline = Path(os.environ["UNIFIED_BASELINE"])
changed = Path("docs/unified/contracts")
clients = []
state = None
host = None


def until(predicate, seconds=40):
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        if predicate():
            return
        time.sleep(0.05)
    raise TimeoutError(str(predicate))


def start():
    global host
    options = ["--device-helpers"] if helpers else []
    subprocess.run(["scripts/run-dev.sh", "--app", app, "--state-dir", state, "--", *options],
                   timeout=45, check=True)
    host = int((state / "dev-app.pid").read_text())
    until(lambda: (state / "hub.sock").is_socket() and connected())


def connected():
    with socket.socket(socket.AF_UNIX) as channel:
        channel.settimeout(2)
        try:
            channel.connect(str(state / "hub.sock"))
            return True
        except OSError:
            return False


def stop():
    global host
    if (state / "dev-app.pid").exists():
        subprocess.run(["scripts/run-dev.sh", "--quit", "--app", app, "--state-dir", state],
                       timeout=30, check=True)
    host = None


def remaining():
    # The hook owns this entire mktemp bundle. Never match another copy by name.
    rows = subprocess.check_output(["ps", "-axo", "pid=,command="], text=True, timeout=10)
    prefixes = (str(binary) + " ", str(app / "Contents/MacOS/GestureHub") + " ")
    return [int(row[0]) for row in (line.split(None, 1) for line in rows.splitlines())
            if len(row) == 2 and (row[1] + " ").startswith(prefixes)]


def finish():
    try:
        cleanup()
    finally:
        for pid in remaining():
            with contextlib.suppress(ProcessLookupError):
                os.kill(pid, signal.SIGKILL)
        until(lambda: not remaining(), seconds=15)


def registry():
    path = state / "coordination/registry.json"
    return json.loads(path.read_text()) if path.exists() else {}


def client(*options):
    child = subprocess.Popen([binary, "mcp", *options], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                             env=environment, bufsize=0)
    clients.append(child)
    return child


def send(child, data):
    child.stdin.write(json.dumps(data).encode() + b"\n")


def receive(child):
    deadline = time.monotonic() + 45
    data = bytearray()
    while not data.endswith(b"\n"):
        assert select.select([child.stdout], [], [], max(0, deadline - time.monotonic()))[0], "reply timeout"
        chunk = os.read(child.stdout.fileno(), 65536)
        assert chunk, child.poll()
        data.extend(chunk)
    return json.loads(data)


def request(action, **args):
    return dict(method="tools/call", id=7, params=dict(name="device", arguments=dict(action=action, **args)))


def call(child, action, **args):
    send(child, request(action, **args))
    result = receive(child)["result"]
    if result.get("isError"):
        raise AssertionError((action, result["content"][0]["text"]))
    return result["structuredContent"]


def resume_during_update():
    plist = app / "Contents/Info.plist"
    saved = plist.read_bytes()
    with tempfile.TemporaryFile() as stream:
        stream.write(json.dumps({"tokens": []}).encode())
        stream.seek(0)
        try:
            plist.unlink()
            child = subprocess.Popen([binary, "mcp", "--resume-fd", str(stream.fileno())], pass_fds=(stream.fileno(),),
                                     stdin=subprocess.PIPE, stdout=subprocess.PIPE, env=environment, bufsize=0)
            clients.append(child)
            send(child, dict(method="ping", id=1))
            assert not select.select([child.stdout], [], [], 1.5)[0], "resumed before the bundle was complete"
        finally:
            plist.write_bytes(saved)
        assert receive(child)["result"] == {}
        child.stdin.close()
        assert child.wait(timeout=15) == 0
    print("PASS exec waits for readable bundle")


def contract(name):
    """The new expected contract, or the original one when nothing in it changed."""
    path = changed / (name + ".json")
    return json.loads((path if path.exists() else baseline / "contracts" / path.name).read_text())


def lists():
    """A client gets the same list through the app and without it. The list without an option has the Mac and browser
    tools only through the app."""
    seen = []
    for options in [["--areas", "simulator"], ["--legacy-tools"], []]:
        replies = []
        for child in [client(*options), client("--no-app", *options)]:
            send(child, dict(jsonrpc="2.0", id=1, method="tools/list"))
            replies.append({tool["name"]: tool for tool in receive(child)["result"]["tools"]})
            child.stdin.close()
            assert child.wait(timeout=20) == 0
        hosted, alone = replies
        seen.append(hosted)
        if not options:
            assert set(hosted) - set(alone) == {"get_app_state", "act", "tutor", "browser"}, list(hosted)
            assert list(alone) == list(seen[0]), list(alone)
            # The words of help name the areas of the list.
            hosted = {name: tool for name, tool in hosted.items() if name in alone and name != "help"}
            alone = {name: tool for name, tool in alone.items() if name != "help"}
        assert list(hosted.items()) == list(alone.items()), (options, [str(reply)[:600] for reply in (hosted, alone)])
    assert all("help" in tools for tools in seen) and len(seen[1]) == 42, [list(tools) for tools in seen]
    assert seen[0] != seen[2], "the new list equals the old one"
    print("PASS the lists of --areas simulator and --legacy-tools are the same through the app, and a client without "
          "either gets the simulator tools of --no-app and the Mac and browser tools")


def contracts():
    for name, options in [("gesturehub", ["--areas", "simulator"]), ("legacy", ["--legacy-tools"]), ("unified", [])]:
        fixture = contract(name)
        child = client(*options)
        for data, key in zip(fixture["requests"], ["initialize", "tools_list", "error", "refusal"], strict=True):
            send(child, data)
            actual = receive(child)
            assert actual == fixture[key], (name, key, str(actual)[:1200])
        if name == "unified":
            # The app adds live requirements to the first page. Include them in the search budget.
            for number, query in enumerate(["act", "act open_file", "browser tabs", "answer an alert on the Mac"], 10):
                send(child, dict(method="tools/call", id=number, params=dict(name="help", arguments=dict(query=query))))
                result = receive(child)["result"]
                text = result["content"][0]["text"]
                assert not result.get("isError") and len(text.encode()) <= 16_000, (query, len(text.encode()))
        child.stdin.close()
        assert child.wait(timeout=20) == 0
        print("PASS", name, "through development app")


def startup():
    requests = json.loads((baseline / "contracts/gesturehub.json").read_text())["requests"][:2]
    samples = []
    for _ in range(8):
        start_time = time.monotonic()
        child = client()
        for message in requests:
            send(child, message)
            reply = receive(child)
            assert reply["id"] == message["id"] and "result" in reply, str(reply)[:400]
        samples.append((time.monotonic() - start_time) * 1000)
        child.stdin.close()
        assert child.wait(timeout=20) == 0
    print("Start to list ms", samples, "warm median", statistics.median(samples[1:]), "load", os.getloadavg())


def children():
    result = subprocess.run(["ps", "-axo", "pid=,ppid=,command="], capture_output=True, text=True,
                            check=True, timeout=10)
    return [int(pid) for pid, parent, command in (line.split(None, 2) for line in result.stdout.splitlines())
            if int(parent) == host and str(binary) in command and "helper" in command]


def send_helper_call(child, token):
    # A right call: the client refuses a wrong one before it asks the helper. The helper has no controller for this fixture.
    send(child, dict(method="tools/call", id=8, params=dict(
        name="gesture", arguments=dict(action="tap", x=0.5, y=0.5, token=token))))


def helper_call(child, token):
    send_helper_call(child, token)
    return receive(child)["result"]["content"][0]["text"]


NO_DEVICE = "No controller for a hosted fixture."


def busy(sessions, child):
    for file in sessions.glob("*.json"):
        try:
            row = json.loads(file.read_text())
        except FileNotFoundError:
            continue
        if row["pid"] == child.pid and "busy" in row["state"]:
            return True
    return False


def fence(sessions, close_client):
    previous = set(children())
    child = client()
    token = call(child, "acquire", udid="SIM-FENCE", boot=False)["token"]
    until(lambda: len(set(children()) - previous) == 1)
    helper = (set(children()) - previous).pop()
    assert NO_DEVICE in helper_call(child, token)
    os.kill(helper, signal.SIGSTOP)
    send_helper_call(child, token)
    until(lambda: busy(sessions, child))
    if close_client:
        child.kill()
        child.wait(timeout=10)
    else:
        send(child, dict(method="notifications/cancelled", params=dict(requestId=8)))

    def ended():
        # Reading the registry first avoids attributing a subsequent exit to a premature release.
        leased = registry()["leases"].get("SIM-FENCE")
        if helper in children():
            assert leased and leased["token"] == token
            return False
        return True

    until(ended)
    if not close_client:
        assert "unverifiable" in receive(child)["result"]["content"][0]["text"]
        assert registry()["leases"]["SIM-FENCE"]["token"] == token
        assert call(child, "release", token=token)["released"]
        child.stdin.close()
        assert child.wait(timeout=10) == 0
    until(lambda: "SIM-FENCE" not in registry()["leases"])
    print("PASS stopped helper fenced before release on", "disconnect" if close_client else "cancel")


def normal_quit():
    global host
    child = client()
    token = call(child, "acquire", udid="SIM-QUIT", boot=False)["token"]
    until(lambda: len(children()) == 1)
    helper = children()[0]
    assert NO_DEVICE in helper_call(child, token)
    # Only the private menu-bar app may be asked to quit. Compile before starting the clock.
    terminate = app.parent / "terminate"
    subprocess.run(["swiftc", "-o", terminate, "-"], input="""
import AppKit
guard let pid = Int32(CommandLine.arguments[1]),
      let host = NSRunningApplication(processIdentifier: pid),
      host.bundleIdentifier == "dev.gesturehub.GestureHub.dev",
      host.executableURL?.resolvingSymlinksInPath().path == CommandLine.arguments[2],
      host.terminate() else { exit(1) }
""", text=True, timeout=90, check=True)
    os.kill(helper, signal.SIGSTOP)
    send_helper_call(child, token)
    sessions = state / "coordination/sessions"
    until(lambda: busy(sessions, child))
    presence, = sessions.glob(f"*-{child.pid}.json")
    assert json.loads(presence.read_text())["serverPID"] == host
    assert helper in remaining()
    before = time.monotonic()
    subprocess.run([terminate, str(host), app / "Contents/MacOS/GestureHub"], timeout=8, check=True)
    until(lambda: host not in remaining(), seconds=8 - (time.monotonic() - before))
    elapsed = time.monotonic() - before
    host = None
    # A stopped child can also disappear when its process group is orphaned.
    # Check the actual close before restarting a host that might prune dead records.
    assert not presence.exists(), "normal quit left the client presence record"
    assert helper not in remaining(), "stopped helper survived normal app termination"
    assert registry()["leases"]["SIM-QUIT"]["token"] == token
    assert "error" in receive(child)
    start()
    assert NO_DEVICE in helper_call(child, token)
    assert call(child, "release", token=token)["released"]
    child.stdin.close()
    assert child.wait(timeout=15) == 0
    print("PASS normal quit drains stopped helper and resumes same lease", elapsed, "seconds")


def idle():
    library = ctypes.CDLL("/usr/lib/libproc.dylib")

    def counters(pid):
        # rusage_info_v0. The two wakeup counters follow the UUID and CPU times.
        stats = (ctypes.c_uint64 * 32)()
        assert library.proc_pid_rusage(pid, 0, ctypes.byref(stats)) == 0
        return stats[4], stats[5]

    child = client()
    send(child, dict(method="ping", id=1))
    assert receive(child)["result"] == {}
    before = counters(child.pid)
    time.sleep(10)
    after = counters(child.pid)
    delta = [end - start for start, end in zip(before, after, strict=True)]
    print("Idle client 10 s package/interrupt wakeups", delta)
    assert delta[1] < 50, delta
    child.stdin.close()
    assert child.wait(timeout=15) == 0


def helper_crash(sessions, holder, token, other):
    until(lambda: len(children()) == 1)
    helper = children()[0]
    second = call(other, "acquire", udid="SIM-B", boot=False)["token"]
    until(lambda: len(children()) == 2)
    assert NO_DEVICE in helper_call(holder, token)
    os.kill(helper, signal.SIGSTOP)
    try:
        send_helper_call(holder, token)
        until(lambda: busy(sessions, holder))
        assert NO_DEVICE in helper_call(other, second)
    finally:
        if helper in children():
            os.kill(helper, signal.SIGKILL)
    until(lambda: helper not in children())
    assert "unverifiable" in receive(holder)["result"]["content"][0]["text"]
    assert call(other, "release", token=second)["released"]
    print("PASS helper death scoped to one device")
    fence(sessions, False)
    fence(sessions, True)


def scenario():
    global host
    assert (state / "hub.sock").stat().st_mode & 0o777 == 0o600
    with socket.socket(socket.AF_UNIX) as channel:
        channel.settimeout(10)
        channel.connect(str(state / "hub.sock"))
        hello = dict(versions=dict(wire=1, app="2.3.0", catalog="1"), startedAs="gesturectl", owner="other",
                     legacy=False, identity=dict(agentName="test", provider="local", project="", sessionID="x"),
                     directory=str(state), buildRoots=[], browserHome=str(state), tokens=[])
        try:
            channel.sendall(json.dumps(hello).encode() + b"\n")
            assert not channel.recv(1)
        except (ConnectionResetError, BrokenPipeError):
            pass
    print("PASS signature rejection and socket mode")
    group = [client() for _ in range(30)]
    for child in group:
        send(child, dict(method="ping", id=1))
    for child in group:
        assert receive(child)["result"] == {}
    sessions = state / "coordination/sessions"
    until(lambda: len(list(sessions.glob("*.json"))) == 30)
    records = [json.loads(file.read_text()) for file in sessions.glob("*.json")]
    assert {row["serverPID"] for row in records} == {host}
    assert {row["pid"] for row in records} == {child.pid for child in group}
    print("PASS 30 clients on one app")
    # argv[0] can be a bare name. The process image must still identify the signed bundle.
    bare = subprocess.Popen(["gesturectl", "mcp"], executable=binary, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                            env=environment, bufsize=0)
    clients.append(bare)
    send(bare, dict(method="notifications/initialized", id=3))
    send(bare, dict(method="ping", id=4))
    assert receive(bare)["id"] == 4
    until(lambda: any(json.loads(file.read_text())["pid"] == bare.pid for file in sessions.glob("*.json")))
    bare.stdin.close()
    assert bare.wait(timeout=15) == 0
    print("PASS kernel executable path and notification with id")
    holder, waiter, other = group[:3]
    token = call(holder, "acquire", udid="SIM-A", boot=False)["token"]
    if helpers:
        helper_crash(sessions, holder, token, other)
    else:
        assert not children()
        second = call(other, "acquire", udid="SIM-B", boot=False)["token"]
        assert call(other, "release", token=second)["released"]
    wait = request("acquire", udid="SIM-A", boot=False, wait_seconds=60)
    send(waiter, wait)
    until(lambda: registry()["queues"].get("SIM-A"))
    before = time.monotonic()
    send(waiter, dict(method="notifications/cancelled", params=dict(requestId=7)))
    assert receive(waiter)["result"]["isError"]
    elapsed = time.monotonic() - before
    print("cancel seconds", elapsed, "load", os.getloadavg())
    assert elapsed < 1
    send(waiter, wait)
    until(lambda: registry()["queues"].get("SIM-A"))
    old = baseline / "src/GestureHub/build/gesturectl"
    subprocess.run([old, "lease", "renew", "--lease", token, "--ttl", "1800", "--no-app"],
                   env=environment, check=True, timeout=30)
    assert "connection" not in registry()["leases"]["SIM-A"]
    extra = call(group[3], "acquire", udid="SIM-C", boot=False, ttl_seconds=15)["token"]
    lease = registry()["leases"]["SIM-C"]
    os.kill(host, signal.SIGKILL)
    host = None
    assert "error" in receive(waiter)
    until(lambda: registry()["leases"]["SIM-C"]["renewedAt"] != lease["renewedAt"])
    renewed = registry()["leases"]["SIM-C"]
    duration = datetime.datetime.fromisoformat(renewed["expiresAt"]) - datetime.datetime.fromisoformat(renewed["renewedAt"])
    assert renewed["token"] == extra and abs(duration.total_seconds() - 15) <= 1
    assert (state / "dev-app.pid").read_text().strip() == str(records[0]["serverPID"])
    print("PASS idle renewal after server death")
    start()
    assert call(holder, "lease_status", udid="SIM-A")["in_use"]
    assert registry()["leases"]["SIM-A"]["token"] == token
    assert not registry()["queues"]
    fresh = client()
    assert call(fresh, "acquire", udid="SIM-B", boot=False, wait_seconds=0)["token"]
    before = registry()["leases"]["SIM-A"]["connection"]
    replacement = binary.with_suffix(".new")
    shutil.copy2(binary, replacement)
    partial = binary.with_suffix(".partial")
    partial.write_bytes(b"incomplete")
    partial.chmod(0o755)
    partial.replace(binary)
    plist = app / "Contents/Info.plist"
    saved = plist.read_bytes()
    try:
        # The reader checks the inode once per second. Neither a partial executable
        # nor a missing version may end a session or discard its inherited channel.
        time.sleep(2.2)
        assert call(holder, "lease_status", udid="SIM-A")["in_use"]
        plist.unlink()
        replacement.replace(binary)
        time.sleep(2.2)
        assert "--resume-fd" not in subprocess.check_output(
            ["ps", "-p", str(holder.pid), "-o", "command="], text=True, timeout=5)
        assert call(holder, "lease_status", udid="SIM-A")["in_use"]
    finally:
        plist.write_bytes(saved)
    until(lambda: "--resume-fd" in subprocess.check_output(
        ["ps", "-p", str(holder.pid), "-o", "command="], text=True, timeout=5))
    assert call(holder, "lease_status", udid="SIM-A")["in_use"]
    assert registry()["leases"]["SIM-A"]["connection"] == before
    assert call(holder, "release", token=token)["released"]
    print("PASS app crash, old write, token resume and client replacement")


def cleanup():
    for child in clients:
        with contextlib.suppress(OSError):
            child.stdin.close()
    deadline = time.monotonic() + 10
    for child in clients:
        try:
            child.wait(timeout=max(0, deadline - time.monotonic()))
        except subprocess.TimeoutExpired:
            child.kill()
            child.wait(timeout=10)
    stop()


def mismatch():
    fixture = contract("gesturehub")
    listing = fixture["requests"][1]
    local = client("--no-app", "--areas", "simulator")
    send(local, listing)
    assert "local-marker" in str(receive(local))
    proxy = client("--areas", "simulator")
    send(proxy, listing)
    assert receive(proxy) == fixture["tools_list"]
    send(proxy, dict(method="tools/call", id=42, params=dict(name="gesture", arguments=dict(action="client-only"))))
    refusal = receive(proxy)["result"]
    assert refusal["isError"] and all(value in refusal["content"][0]["text"] for value in [
        "catalog client-only", "gesture.client-only"]) and str(refusal).count("catalog ") == 2, refusal
    print("PASS client with a different catalog serves the app list and refuses the missing action with both versions")


for helpers in [False, True]:
    with tempfile.TemporaryDirectory(dir="/tmp", prefix="hub-3c-") as folder:
        state = Path(folder)
        (state / "3-hosted.json").write_text(json.dumps(["SIM-A", "SIM-B", "SIM-C", "SIM-FENCE", "SIM-QUIT"]))
        clients = []
        environment = dict(os.environ, GESTUREHUB_STATE_DIR=folder, GESTUREHUB_NO_AUTO_LAUNCH="1")
        try:
            start()
            if "--mismatch" in sys.argv:
                mismatch()
                break
            print("Device helpers", helpers)
            if not helpers:
                startup()
                idle()
                resume_during_update()
            contracts()
            lists()
            if helpers:
                normal_quit()
            scenario()
        except Exception:
            if (state / "dev-app.err").exists():
                for line in (state / "dev-app.err").read_text(errors="replace").splitlines()[-40:]:
                    if "Hub connection" in line or "hub.sock" in line:
                        print(line)
            raise
        finally:
            finish()
