"""Only fake browsers, no physical input or writes to installed homes."""
import json
import os
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import runpy
import select
import signal
import subprocess
import sys
import tempfile
import time
import traceback

# A shell starts a background job with SIGINT ignored, and every child inherits that. The programs under test do not.
signal.signal(signal.SIGINT, signal.default_int_handler)
mode, bundle = sys.argv[1:]
state = Path(os.environ["GESTUREHUB_STATE_DIR"])
assert state.parent == Path(os.environ["TMPDIR"])
out = Path(os.environ["EYEBUILD_DIR"]) / "evidence/browser-hosted"
out.mkdir(parents=True, exist_ok=True)
base = Path(os.environ["UNIFIED_BASELINE"]) / "contracts"
ctl = Path(bundle) / "Contents/MacOS/browserctl"
home, default = state / "configured", state / "BrowserHub"


def snapshot():
    results = {}
    for folder in [".local/share/browserhub/state", "Library/Application Support/BrowserHub"]:
        lock = Path.home() / folder / "daemon.lock"
        if lock.is_symlink():
            raise RuntimeError("Unexpected linked lock")
        try:
            metadata = lock.stat()
        except FileNotFoundError:
            results[folder] = None
            continue
        results[folder] = [metadata.st_dev, metadata.st_ino, metadata.st_mtime_ns, lock.read_bytes().hex()]
    return results


def invoke(*args, code=0, **env):
    reply = subprocess.run([ctl, *args], env=dict(os.environ, **env), stdin=subprocess.DEVNULL,
                           capture_output=True, text=True, timeout=20)
    assert reply.returncode == code, (args, reply)
    return reply


def rpc(proc, request):
    proc.stdin.write(json.dumps(request).encode() + b"\n")
    proc.stdin.flush()
    assert select.select([proc.stdout], [], [], 12)[0], request
    return json.loads(proc.stdout.readline())


def replay():
    probes = runpy.run_path("scripts/checks/6b-replay.py")
    expected = probes["load_probes"]()

    def compare(item):
        label, argv, extra, code, stdout, stderr = item
        with tempfile.TemporaryDirectory() as folder:
            env = probes["probe_env"](folder, extra)
            # The original parser fixture puts bh beside state. The hosted name requires it inside.
            env["BROWSERHUB_HOME"] = env["GESTUREHUB_STATE_DIR"] + "/bh"
            done = subprocess.run([ctl, *argv], stdin=subprocess.DEVNULL, env=env, cwd=folder,
                                  capture_output=True, timeout=15)
            if (done.returncode, done.stderr) != (code, stderr) or not probes["matches"](stdout, done.stdout, extra):
                return label, argv, done.returncode, done.stdout[:200], done.stderr[:200]
        return None

    with ThreadPoolExecutor(max_workers=3) as pool:
        differences = [result for result in pool.map(compare, expected) if result]
    assert len(expected) >= 1084 and not differences, (len(differences), differences[:10])
    print(f"Packaged browserctl matched all {len(expected)} CLI probes")


def startup():
    requests = json.loads((base / "browserhub.json").read_text())["requests"][:2]
    payload = b"".join(json.dumps(req).encode() + b"\n" for req in requests)
    old = base.parent / "src/BrowserHub/.build/debug/browserctl"
    times = {}
    for name, binary in [("baseline", old), ("hosted", ctl)]:
        if name == "baseline" and not binary.is_file():
            continue
        samples = []
        for _ in range(5):
            env = dict(os.environ, BROWSERHUB_HOME=str(home))
            start = time.perf_counter()
            proc = subprocess.run([binary, "mcp"], input=payload, capture_output=True, timeout=10,
                                  env=env, check=True)
            samples.append((time.perf_counter() - start) * 1000)
            assert [json.loads(line)["id"] for line in proc.stdout.splitlines()] == [1, 2]
        times[name] = sorted(samples)
    (out / "startup.json").write_text(json.dumps(times, indent=2))
    limit = 20 * max(1, times["baseline"][2] / 13.4) if "baseline" in times else 20
    print(f"Packaged browserctl mcp startup median {times['hosted'][2]:.2f}ms, limit {limit:.2f}ms")
    assert not (home / "daemon.lock").exists() and not default.exists()
    assert times["hosted"][2] <= limit, times


def native(hosted):
    # Replace Chrome's native message pipe. The two peers still check each other's signatures.
    def send(message):
        data = json.dumps(message).encode()
        relay.stdin.write(len(data).to_bytes(4, "little") + data)
        relay.stdin.flush()

    profile = "0123456789abcdef"
    path = home / "chrome-sockets" / (profile + ".sock")
    with subprocess.Popen([ctl, "--native-host"], stdin=subprocess.PIPE, stdout=subprocess.PIPE) as relay:
        send({"hello": {"profile": profile}})
        end = time.monotonic() + 5
        while not path.is_socket():
            assert relay.poll() is None and time.monotonic() < end, path
            time.sleep(0.02)
        if hosted:
            assert "No BrowserHub daemon" in invoke("status").stdout
            with subprocess.Popen([ctl, "browser", "--engine", "extension", "tabs"],
                                  stdout=subprocess.PIPE, stderr=subprocess.PIPE) as tabs:
                try:
                    assert select.select([relay.stdout], [], [], 8)[0]
                    size = int.from_bytes(relay.stdout.read(4), "little")
                    request = json.loads(relay.stdout.read(size))
                    assert request["method"] == "tabs"
                    send({"id": request["id"], "result": []})
                    stdout, stderr = tabs.communicate(timeout=8)
                    assert tabs.returncode == 0 and b"No open tabs." in stdout, (stdout, stderr)
                finally:
                    if tabs.poll() is None:
                        tabs.terminate()
            invoke("daemon", "stop")
        else:
            assert not (home / "daemon.lock").exists() and not default.exists()
        relay.stdin.close()
        assert relay.wait(timeout=5) == 0
    assert not path.exists()


def closed_pipe():
    reader, writer = os.pipe()
    os.close(reader)
    try:
        done = subprocess.run([ctl, "browser", "--batch"], input=b"[]\n", stdout=writer,
                              stderr=subprocess.PIPE, timeout=5)
        assert (done.returncode, done.stderr) == (-signal.SIGPIPE, b""), (done.returncode, done.stderr[:120])
    finally:
        os.close(writer)


def outstanding(burst):
    # Hold the first call at a fake native host. No sleeps decide whether a browser call is in flight.
    profile = "0123456789abcdef"
    path = home / "chrome-sockets" / (profile + ".sock")
    proc = subprocess.Popen([ctl, "mcp"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, bufsize=0)
    relay = subprocess.Popen([ctl, "--native-host"], stdin=subprocess.PIPE, stdout=subprocess.PIPE)

    def send(message):
        data = json.dumps(message).encode()
        relay.stdin.write(len(data).to_bytes(4, "little") + data)
        relay.stdin.flush()

    try:
        send({"hello": {"profile": profile}})
        end = time.monotonic() + 5
        while not path.is_socket():
            assert relay.poll() is None and time.monotonic() < end, path
            time.sleep(0.02)
        fixture = json.loads((base / "browserhub.json").read_text())
        first = dict(fixture["requests"][-1], id=0, params={
            "name": "browser", "arguments": {"engine": "extension", "action": "tabs"}})
        proc.stdin.write(json.dumps(first).encode() + b"\n")
        assert select.select([relay.stdout], [], [], 8)[0], "no native request"
        size = int.from_bytes(relay.stdout.read(4), "little")
        request = json.loads(relay.stdout.read(size))
        assert request["method"] == "tabs"
        if burst:
            for index in range(1, 41):
                proc.stdin.write(json.dumps(dict(fixture["requests"][-1], id=index)).encode() + b"\n")
        else:
            proc.stdin.close()
        assert not select.select([proc.stdout], [], [], 0.4)[0], "lost the blocked call"
        send({"id": request["id"], "result": []})
        for index in range(41 if burst else 1):
            assert select.select([proc.stdout], [], [], 8)[0], index
            reply = json.loads(proc.stdout.readline())
            if index == 0:
                assert reply["id"] == 0 and "No open tabs." in reply["result"]["content"][0]["text"], reply
            else:
                assert reply == dict(fixture["refusal"], id=index), reply
        proc.stdin.close()
        assert proc.wait(timeout=5) == 0 and proc.stdout.read() == b""
        print("PASS", "41 pipelined calls with a blocked first reply" if burst else "EOF with a blocked reply")
    finally:
        for child in (proc, relay):
            child.stdin.close()
            try:
                child.wait(timeout=3)
            except subprocess.TimeoutExpired:
                child.kill()
                child.wait()
        invoke("daemon", "stop")


def private_methods():
    for name, args in [("gesturectl", ["mcp"]), ("mac-cu", []), ("browserctl", ["mcp"])]:
        with subprocess.Popen([ctl.with_name(name), *args], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                              bufsize=0) as client:
            try:
                for method in ("browserctl/control", "mac-cu/control"):
                    reply = rpc(client, {"id": 1, "jsonrpc": "2.0", "method": method, "params": {"word": "wait"}})
                    assert reply["error"]["code"] == -32601, (name, reply)
            finally:
                client.stdin.close()
                try:
                    client.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    client.kill()
                    raise
        assert client.returncode == 0
    assert "No BrowserHub daemon" in invoke("status").stdout


def contract(name):
    """What a program must answer today. 3b-contracts.py proves each difference from the released program."""
    today = Path("docs/unified/contracts") / (name + ".json")
    return json.loads((today if today.exists() else base / (name + ".json")).read_text())


def fixture(name, backend):
    expected = contract(name)
    env = os.environ.copy()
    if backend:
        env["BROWSERHUB_DEFAULT_BACKEND"] = backend
    proc = subprocess.Popen([ctl, "mcp"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, bufsize=0, env=env)
    try:
        rows = expected["requests"]
        assert rows[-1]["params"]["arguments"] == {"action": "control", "op": "take", "backend": "chromium"}
        got = {"requests": rows}
        for key, row in zip(["initialize", "tools_list", "error", "refusal"], rows, strict=True):
            got[key] = rpc(proc, row)
            if key == "error":
                assert "No BrowserHub daemon" in invoke("status").stdout
            if key == "refusal":
                assert "holders" in invoke("status").stdout, "fixture did not reach the app"
        for method in ["mac-cu/control", "browserctl/control"]:
            assert rpc(proc, {"id": 7, "method": method})["error"]["code"] == -32601
        (out / (name + ".json")).write_text(json.dumps(got, sort_keys=True, indent=2, ensure_ascii=False) + "\n")
        assert got == expected, name
    finally:
        proc.stdin.close()
        if proc.wait(timeout=10):
            raise RuntimeError(name + " exited with an error")
    assert invoke("daemon", "stop").stdout.strip() == "stopped"


def stubborn_children(app_pid, quit_app=False):
    # Pin the actual test product. Only suspend a child after checking the PID, parent and executable.
    fake = (Path(os.environ["EYEBUILD_DIR"]) / "swift/debug/ab-fake-browser").resolve(strict=True)
    (state / "browser.json").write_text(json.dumps({"home": str(home), "pin": str(fake)}))
    alias = state / "fake-link"
    if not alias.exists():
        alias.symlink_to(fake)
    children = []
    waiter = start_waiter() if quit_app else None

    def owns(pid):
        line = subprocess.run(["ps", "-p", str(pid), "-o", "ppid=,comm="], capture_output=True, text=True).stdout
        if not line.strip():
            return False
        parent, executable = line.strip().split(None, 1)
        assert int(parent) == app_pid and Path(executable).resolve() == fake, line
        return True

    try:
        for name in ("one", "two"):
            proc = invoke("session", "open", "--session", name, "--json", BROWSERHUB_AUTOMATED_CHROME=str(alias))
            record = json.loads(proc.stdout)["data"]["session"]["browser"]
            child = record["pid"]
            assert record["product"] == "FakeBrowser/1.0" and child > 1 and owns(child)
            children.append(child)
        assert len(set(children)) == 2
        mismatch = invoke("session", "open", "--session", "wrong", "--json", code=2,
                          BROWSERHUB_AUTOMATED_CHROME="/usr/bin/false")
        assert json.loads(mismatch.stdout)["error"]["code"] == "invalid_arguments"
        for child in children:
            assert owns(child)
            os.kill(child, signal.SIGSTOP)
        started = time.monotonic()
        if quit_app:
            subprocess.run(["scripts/run-dev.sh", "--quit", "--app", bundle, "--state-dir", state],
                           check=True, timeout=12)
        else:
            assert invoke("daemon", "stop").stdout.strip() == "stopped"
        elapsed = time.monotonic() - started
        assert elapsed < 5.5 and all(not owns(child) for child in children), elapsed
        method = "app quit" if quit_app else "daemon stop"
        print(f"Both unresponsive fake browser groups exited on {method} in {elapsed:.3f}s including client launch")
        if waiter:
            status = waiter.wait(timeout=5)
            assert status == 0 and not waiter.stderr.read(), status
            print("PASS foreground daemon ended on app quit")
        else:
            os.kill(app_pid, 0)
    finally:
        if waiter and waiter.poll() is None:
            waiter.kill()
            waiter.wait()
        for child in children:
            if owns(child):
                os.kill(child, signal.SIGCONT)


def start_waiter():
    waiter = subprocess.Popen([ctl, "daemon"], stderr=subprocess.PIPE)
    try:
        end = time.monotonic() + 10
        while invoke("daemon", "status").stdout.strip() == "not running":
            assert waiter.poll() is None and time.monotonic() < end
            time.sleep(0.05)
        return waiter
    except BaseException:
        if waiter.poll() is None:
            waiter.kill()
        waiter.wait()
        raise


def wait_for_stop(pid, number=None):
    waiter = start_waiter()
    try:
        invoke("daemon", "status", code=2, BROWSERHUB_HOME=str(default))
        if number is not None:
            waiter.send_signal(number)
        else:
            assert invoke("daemon", "stop").stdout.strip() == "stopped"
        status = waiter.wait(timeout=8)
        assert status == 0 and not waiter.stderr.read(), status
        assert invoke("daemon", "status").stdout.strip() == "not running"
        os.kill(pid, 0)
        print("PASS foreground daemon ended on", number or "daemon stop")
    finally:
        if waiter.poll() is None:
            waiter.kill()
            waiter.wait()


def already_running():
    owner = start_waiter()
    try:
        for number in (signal.SIGTERM, signal.SIGINT, None):
            second = subprocess.Popen([ctl, "daemon"], stderr=subprocess.PIPE)
            start = time.monotonic()
            try:
                if number:
                    time.sleep(0.25)
                    second.send_signal(number)
                status = second.wait(timeout=13)
                elapsed = time.monotonic() - start
                assert status == (-number if number else 0) and not second.stderr.read(), status
                assert number or 9.8 <= elapsed <= 13, elapsed
                assert owner.poll() is None and invoke("daemon", "status").stdout.strip() != "not running"
            finally:
                if second.poll() is None:
                    second.kill()
                    second.wait()
        print("PASS duplicate daemon waits ten seconds and never signals its predecessor")
    finally:
        invoke("daemon", "stop")
        if owner.poll() is None:
            owner.wait(timeout=7)


failures = []


def check(test, *args):
    try:
        test(*args)
    except Exception:
        traceback.print_exc()
        failures.append(test.__name__)
        if mode == "hosted" and (state / "dev-app.pid").exists():
            invoke("daemon", "stop")


if mode in ("before", "after"):
    contents = json.dumps(snapshot(), indent=2)
    (out / (mode + ".json")).write_text(contents)
    if mode == "after":
        assert contents == (out / "before.json").read_text(), "installed locks changed"
elif mode == "absent":
    assert ctl.is_symlink() and ctl.samefile(ctl.with_name("gesturectl"))
    settings = state / "browser.json"
    with os.fdopen(os.open(settings, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600), "w") as file:
        json.dump({"home": str(home)}, file)
    for path in sorted(base.glob("browserctl-*.json")):
        expected = contract(path.stem)
        done = invoke(*expected["args"], code=expected["exit"])
        assert done.stdout == expected["stdout"] and done.stderr == expected["stderr"], (path, done.stderr[:220])
    assert invoke("daemon", "status").stdout.strip() == "not running"
    assert invoke("daemon", "stop").stdout.strip() == "not running"
    assert "No BrowserHub daemon" in invoke("status").stdout
    via_prefix = subprocess.run([ctl.with_name("gesturectl"), "--as", "browserctl", "status"],
                                capture_output=True, timeout=10, check=True)
    assert b"No BrowserHub daemon" in via_prefix.stdout
    assert json.loads(invoke("session", "list", "--json").stdout)["data"]["sessions"] == []
    absent = invoke("session", "close", "--json", code=8)
    assert json.loads(absent.stdout)["error"]["code"] == "session_not_found"
    outside = invoke("session", "open", "--json", BROWSERHUB_HOME=str(state.parent), code=2)
    assert json.loads(outside.stdout)["error"]["code"] == "invalid_arguments"
    assert "GESTUREHUB_STATE_DIR" in invoke("daemon", code=10).stderr
    assert "error" in json.loads(invoke("open", "about:blank", "--json", code=10).stdout)
    assert not home.exists() and not default.exists()
    invoke("chrome-extension://invalid/", code=1)
    check(native, False)
    check(replay)
    check(closed_pipe)
else:
    end = time.monotonic() + 25
    while not (state / "hub.sock").is_socket():
        assert time.monotonic() < end, "no dev socket"
        time.sleep(0.05)
    pid = int((state / "dev-app.pid").read_text())
    check(startup)
    check(private_methods)
    check(native, True)
    for backend in ("chromium", None, "webkit", "required"):
        check(fixture, "browserhub" if backend == "chromium" else "browserhub-" + (backend or "unset"), backend)
        os.kill(pid, 0)
    assert sorted(p.name for p in default.iterdir()) == ["daemon.lock"]
    assert not (home / "daemon.sock").exists()
    check(outstanding, False)
    check(outstanding, True)
    check(wait_for_stop, pid)
    check(wait_for_stop, pid, signal.SIGINT)
    check(wait_for_stop, pid, signal.SIGTERM)
    check(already_running)
    check(stubborn_children, pid)
    check(stubborn_children, pid, True)
if failures:
    raise SystemExit("Failed packaged browser checks: " + ", ".join(failures))
