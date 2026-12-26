"""Replay the old commands that can run without a simulator, USB, app or external server."""
import argparse
import datetime
import json
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
import re
import subprocess
import tempfile
import threading


def stamp():
    return datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def stable(value):
    if isinstance(value, dict):
        dates = {"at", "since", "requestedAt", "resolvedAt", "lastChecked", "renewedAt", "expiresAt"}
        return {k: "DATE" if k in dates and v else stable(v) for k, v in value.items()}
    if isinstance(value, list):
        return [stable(v) for v in value]
    if isinstance(value, str):
        return re.sub(r"(?i)\b[0-9a-f]{8}-[a-f0-9-]{27}\b", "REQUEST", value)
    return value


def check_remaining(lease, lifetime):
    remaining = lease["expiresIn"]
    # Each command has a 20 s wall clock limit. Registry dates lose subsecond precision.
    if type(remaining) is not int or not lifetime - 21 <= remaining <= lifetime:
        raise ValueError(("expiresIn", remaining, lifetime))
    lease["expiresIn"] = "remaining"


def replay(binary, root):
    calls, requests = [], []
    registry = root / "coordination/registry.json"
    inbox = registry.with_name("handoffs.json")
    image = root / "image.dmg"
    image.touch()
    source = root / "builtin.json"
    copy = root / "saved_states/Example"

    def run(words, *, guest=False, plain=False):
        env = dict(PATH="/usr/bin:/bin", ORCA_AGENT_ID="guest" if guest else "holder", ORCA_WORKTREE="/",
                   GESTUREHUB_AGENT="holder", GESTUREHUB_TEST_INVENTORY="SIM-A", GESTUREHUB_STATE_DIR=str(root), GESTUREHUB_CATALOG_URL=str(source))
        args = words.split() + ["--no-app"]
        if not plain and words not in ("catalog", "catalog show") and not words.startswith("mcp"):
            args.append("--json")
        request = dict(jsonrpc="2.0", id=1, method="tools/list") if words.startswith("mcp") else None
        result = subprocess.run([binary, *args], cwd=root, env=env, capture_output=True,
                                input=json.dumps(request) + "\n" if request else "",
                                text=True, timeout=20)
        if result.returncode:
            raise RuntimeError((words, result.returncode, result.stderr[:1600], result.stdout[:200]))
        try:
            value = json.loads(result.stdout)
        except ValueError:
            value = result.stdout.strip()
        effects = {}
        if request:
            assert value["id"] == request["id"]
            effects["request"] = request
            value = [tool["name"] for tool in value["result"]["tools"]]
        if registry.exists():
            info = json.loads(registry.read_text())
            effects["protected"] = info["protected"]
            effects["leases"] = sorted(info["leases"])
            if words.startswith("lease renew"):
                entry = info["leases"]["SIM-A"]
                date = lambda key: datetime.datetime.strptime(entry[key], "%Y-%m-%dT%H:%M:%SZ")
                assert (date("expiresAt") - date("renewedAt")).total_seconds() in (299, 300)
                effects["ttl"] = 300
                if not plain:
                    check_remaining(value, 300)
        if not plain and words.startswith("lease status --lease"):
            check_remaining(value["lease"], 90)
        if words.startswith("handoff") and inbox.exists():
            effects["handoffs"] = json.loads(inbox.read_text())["requests"]
        if words.startswith("saved"):
            effects["copy"] = copy.exists()
        if words.startswith("catalog"):
            effects["cache"] = (root / "Devices/catalog.json").exists()
        if requests:
            effects["http"] = requests.pop()
            if words.startswith("serve status"):
                if value.get("port") != int(port):
                    raise ValueError(("unexpected hub port", value.get("port")))
                value["port"] = "$PORT"
        if plain:
            if words.startswith(("lease status --lease", "lease renew")):
                match = re.search(r"남은 (\d+)초", result.stdout)
                if not match:
                    raise ValueError(("missing remaining seconds", result.stdout))
                check_remaining({"expiresIn": int(match.group(1))}, 300 if words.startswith("lease renew") else 90)
            value = re.sub(r"남은 \d+초", "남은 REMAINING초", result.stdout)
        calls.append(stable(dict(words=args, result=value, stderr=result.stderr, effects=effects, status=result.returncode)))
        return value

    for words in ["sessions", "queue --udid SIM-A", "lease list", "pool list", "lease status --udid SIM-A",
                  "protect SIM-A --note personal", "unprotect --udid SIM-A",
                  "protect --udid SIM-A", "unprotect SIM-A", "frozen", "saved list --sizes",
                  "saved", "lease", "handoff", "mcp", "mcp --areas simulator", "mcp --legacy-tools"]:
        run(words)
    copy.mkdir(parents=True)
    run("saved delete Example")
    run("runtime install ios --build 22A3354 --dry-run")
    run("runtime add image.dmg --dry-run")
    source.write_text(json.dumps(run("catalog show --builtin")))
    for words in ["catalog", "catalog show", "catalog validate builtin.json", "catalog update --url builtin.json", "catalog clear"]:
        run(words)

    def seed():
        state = json.loads(registry.read_text())
        state["leases"]["SIM-A"] = dict(udid="SIM-A", token="sample", kind="agent", owner="holder",
                                       pid=0, acquiredAt="2020-01-01T00:00:00Z", renewedAt=stamp(),
                                       expiresAt=(datetime.datetime.now(datetime.timezone.utc) + datetime.timedelta(seconds=90)).strftime("%Y-%m-%dT%H:%M:%SZ"))
        registry.write_text(json.dumps(state))

    seed()
    def isolated(*words, owner="owner", expected=0, **settings):
        env = dict(PATH="/usr/bin:/bin", GESTUREHUB_STATE_DIR=str(root), GESTUREHUB_TEST_INVENTORY="SIM-A",
                   GESTUREHUB_AGENT=owner, **settings)
        result = subprocess.run([binary, "--no-app", "--json", *words], cwd=root, env=env, capture_output=True, timeout=10)
        assert result.returncode == expected, (words, result.returncode, result.stderr)
        return json.loads(result.stdout)

    def refused(*words):
        before = registry.read_bytes()
        env = dict(PATH="/usr/bin:/bin", GESTUREHUB_STATE_DIR=str(root), GESTUREHUB_TEST_INVENTORY="SIM-A")
        result = subprocess.run([binary, "--no-app", *words], cwd=root, env=env, capture_output=True, timeout=10)
        if result.returncode != 1 or not result.stderr.strip() or registry.read_bytes() != before or b"secret" in result.stderr:
            raise RuntimeError(("expected refusal without effects", words, result.returncode))

    for words in ["boot", "shutdown", "restart", "thaw", "saved save Copy", "protect", "unprotect", "lease status",
                  "handoff request", "lease acquire --udid Absent", "pool release --udid Fixture", "sessions --lease secret",
                  "queue --udid Absent", "protect Absent", "serve link --device Absent"]:
        refused(*words.split())
    for sub in ["down", "prune"]:
        refused("pool", sub, "--udid", "SIM-A")
    refused("pool", "down", "--udid", "SIM-A", "--delete")
    run("lease status --lease sample")
    run("lease renew --lease sample --ttl 300")
    run("lease release --lease sample")
    run("lease release --lease sample")
    seed()
    run("pool release --lease sample")
    run("pool release --lease sample")
    seed()
    run("lease release --udid SIM-A --force")
    seed()
    request = run("handoff request --udid SIM-A --note next", guest=True)
    run("handoff list")
    run("handoff notices --owner holder")
    run("handoff decline " + request["id"] + " --note busy")
    run("handoff request --udid SIM-A --note next", guest=True)
    run("handoff release --lease sample --recipient guest")

    seed()
    run("lease status --lease sample", plain=True)
    run("lease renew --lease sample --ttl 300", plain=True)
    run("lease release --lease sample", plain=True)
    seed()
    run("pool release --lease sample", plain=True)
    seed()
    run("handoff request --udid SIM-A --note next", guest=True, plain=True)

    seed()
    assert "sessions" in isolated("--lease=sample", "sessions")
    assert isolated("lease", "status", "--udid=Fixture")["udid"] == "SIM-A"
    refused("sessions", "--lease=secret")
    refused("protect", "--", "--not-a-simulator")

    preview = "AAAA1111-2222-3333-4444-555555555555"
    # A live lease of an unrelated simulator must not select it for a named read.
    original = registry.read_bytes()
    state = json.loads(original)
    state["leases"]["SIM-B"] = dict(state["leases"]["SIM-A"], udid="SIM-B", token="unrelated")
    registry.write_text(json.dumps(state))
    for inherited in ("sample", "unrelated", "ended"):
        settings = {"GESTUREHUB_LEASE": inherited}
        assert isolated("lease", "status", "--udid", "Fixture", **settings)["udid"] == "SIM-A"
        for command in ("sessions", "queue --udid Fixture",
                        "saved list", "pool list", "handoff list"):
            isolated(*command.split(), **settings)
        report = isolated("budget", "--would-boot", "--set", "previews", "--udid", preview, **settings)
        assert report["wouldBoot"]["udid"] == preview and report["wouldBoot"]["allowed"]
        full = isolated("budget", "--would-boot", "--set", "previews", "--udid", preview,
                        expected=3, GESTUREHUB_TEST_BUDGET="full", **settings)
        assert full["wouldBoot"]["udid"] == preview and not full["wouldBoot"]["allowed"]
    assert json.loads(registry.read_text())["leases"]["SIM-B"]["token"] == "unrelated"
    registry.write_bytes(b"unreadable")
    for expected in (0, 3):
        report = isolated("budget", "--would-boot", "--set", "previews", "--udid", preview,
                          expected=expected, GESTUREHUB_TEST_BUDGET="full" if expected else "")
        assert report["wouldBoot"]["allowed"] == (expected == 0)
        assert registry.read_bytes() == b"unreadable"
    registry.write_bytes(original)
    for command, expected in (("lease", False), ("pool", None)):
        assert isolated(command, "release", "--udid", "Fixture", "--lease", "ended")["released"] is expected
    assert json.loads(registry.read_text())["leases"]["SIM-A"]["token"] == "sample"

    # A fresh caller has a stable identity even without an orchestrator session ID.
    seed()
    pending = isolated("handoff", "request", "--udid", "Fixture", owner="guest-shell")
    assert pending["from"]["sessionID"] == "guest-shell"
    isolated("handoff", "decline", pending["id"], owner="holder")
    notices = isolated("handoff", "notices", owner="guest-shell")
    assert any(item["requestID"] == pending["id"] and item["kind"] == "declined" for item in notices)
    for command in ["pool", "lease"]:
        seed()
        isolated(command, "release", "--udid", "Fixture", "--force", GESTUREHUB_LEASE="other")
        assert not json.loads(registry.read_text())["leases"]
    seed()

    class Hub(BaseHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def do_GET(self):
            self.connection.settimeout(5)
            body = self.rfile.read(int(self.headers.get("Content-Length", 0)))
            requests.append(dict(path=self.path, token=self.headers.get("X-GestureHub-Token"),
                                 body=json.loads(body) if body else None))
            self.send_response(200)
            self.end_headers()
            if self.path.startswith("/api/status?"):
                answer = dict(ok=True, host="127.0.0.1", port=server.server_port,
                              localURL=f"http://127.0.0.1:{port}/?token=sample", lanURL=None)
            else:
                assert self.path == "/api/link"
                payload = json.loads(body)
                if not payload["udid"]:
                    self.wfile.write(b'{"ok":false,"error":"fixture link refusal"}')
                    return
                token = "ghs_sample"
                local = f"http://127.0.0.1:{port}/?token={token}&udid={payload['udid']}"
                answer = dict(ok=True, token=token, udid=payload["udid"], allowControl=payload["control"],
                              expiresAt=stamp(), localURL=local, lanURL=None)
            self.wfile.write(json.dumps(answer).encode())

        do_POST = do_GET

    with HTTPServer(("127.0.0.1", 0), Hub) as server:
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            port = str(server.server_port)
            for cmd in ["status", "link --device SIM-A --control --ttl 120", "link --udid SIM-A"]:
                run("serve " + cmd + " --token sample --port " + port)
            result = subprocess.run([binary, "--no-app", "serve", "link", "--port", port], cwd=root, timeout=10,
                                    env={"GESTUREHUB_STATE_DIR": str(root)}, capture_output=True)
            assert result.returncode == 1 and b"fixture link refusal" in result.stderr, result
        finally:
            server.shutdown()
            thread.join(timeout=5)
    return "\n".join(json.dumps(row, sort_keys=True, ensure_ascii=False).replace(str(root), "$ROOT")
                     .replace(f"127.0.0.1:{port}/", "127.0.0.1:$PORT/")
                     .replace('"--port", "' + port + '"', '"--port", "$PORT"') for row in calls) + "\n"


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("binary", type=Path)
    parser.add_argument("--record", type=Path)
    options = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="device-cli-") as directory:
        actual = replay(options.binary.resolve(), Path(directory).resolve())
    if options.record:
        options.record.write_text(actual)
    elif actual != Path(__file__).with_name("3c-cli.jsonl").read_text():
        expected = Path(__file__).with_name("3c-cli.jsonl").read_text().splitlines()
        for index, (old, new) in enumerate(zip(expected, actual.splitlines()), 1):
            if old != new:
                raise SystemExit(f"device command {index} changed: {old[:500]} != {new[:500]}")
        raise SystemExit("device command recording length changed")
    print(len(actual.splitlines()), "device commands")
    print("device-H8 error passed")
    print("device-H10 error passed")
    print("device-R1 same error passed")
    print("device-R3 result error passed")
