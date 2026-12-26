"""R12. Check the client with no network, host inventory, environment or credentials."""
import contextlib
import io
import os
from pathlib import Path
import runpy
from unittest.mock import patch

main = runpy.run_path(str(Path(__file__).parents[1] / "gesturectl-remote"))["main"]
requests = []
owners = []


class FakeClient:
    def __init__(self, base_url, token, owner):
        assert token == "auth"
        owners.append(owner)

    def request_json(self, method, path, body=None, **kwargs):
        if method == "GET":
            assert path == "/api/devices"
            return {"devices": [{"udid": "A", "booted": True, "in_use": True}, {"udid": "B", "booted": True}]}
        assert method == "POST"
        if path == "/api/mcp":
            assert body == {"method": "gesturehub/close"}
        elif path == "/api/link":
            assert body["udid"] == "A" and "lease" not in body
        else:
            assert path == ("/api/action" if "op" in body else "/api/v1/exec")
        requests.append(body)
        return {"ok": True}


def run(*args, **env):
    with patch.dict(os.environ, {"GESTUREHUB_TOKEN": "auth", **env}, clear=True):
        with contextlib.redirect_stdout(io.StringIO()):
            assert main(list(args)) == 0


def refused(*args):
    try:
        run(*args)
    except RuntimeError:
        assert not requests
        return
    raise AssertionError(args)


real = main.__globals__["RemoteClient"]("http://127.0.0.1", "auth", "fixture")
real.lease, real.inherited = "private-lease", True
with patch("urllib.request.urlopen") as send:
    real.request_bytes("/api/screenshot", {"default_udid": "A"})
    req = send.call_args.args[0]
    assert "private-lease" not in req.full_url
    assert dict(req.header_items())["X-gesturehub-lease"] == "private-lease"

main.__globals__["RemoteClient"] = FakeClient
refused("ocr", "--exact")
run("ocr", "tap", "Save", "--exact", "--json")
assert requests.pop() == {"cmd": "ocr_tap", "text": "Save", "exact": True, "udid": ""}
for command in ("boot", "shutdown", "restart", "thaw"):
    refused(command)
    run(command, "--udid", "A")
    assert requests.pop() == {"op": command, "udid": "A"}
run("freeze")
assert requests.pop() == {"cmd": "freeze"}
refused("saved", "save", "copy")
for op, target in (("save", {"udid": "A"}), ("restore", {"target": "A"})):
    for opts in ([], ["--replace"]):
        run("saved", op, "copy", "--udid", "A", *opts)
        assert requests.pop() == {"cmd": "saved_" + op, "name": "copy", **target, **({"replace": True} if opts else {})}
run("saved", "restore", "copy", GESTUREHUB_UDID="ignored")
assert requests.pop() == {"cmd": "saved_restore", "name": "copy"}
refused("pool", "release", "--udid", "A", "--force")
refused("pool", "release")
for sub in ("down", "prune"):
    refused("pool", sub, "--udid", "A")
refused("pool", "down", "--udid", "A", "--delete")
run("pool", "down", GESTUREHUB_UDID="ignored")
assert requests.pop() == {"cmd": "pool_down", "delete": False}
for args in [("env", "--keychain-reset"), ("env", "--grant", "photos=x"), ("pool", "take", "--family", "iPad"),
             ("pool", "up", "2", "--family", "iPad"), ("pool", "down", "--model", "phone"), ("pairs", "--unknown")]:
    refused(*args)
refused("type", "--udid", "A", "hello")
run("type", "--", "--udid", "A", "hello")
assert requests.pop()["text"] == "--udid A hello"
for key in ("--lease", "--token"):
    run("pool", "release", key, "T", GESTUREHUB_UDID="ignored")
    assert requests.pop() == {"cmd": "pool_release", "token": "T"}
with patch("sys.stdin", io.StringIO()):
    for _ in range(2):
        run("mcp", "--owner", "agent")
assert owners[-1] != owners[-2]
assert requests == [{"method": "gesturehub/close"}] * 2
requests.clear()
run("type", "--", "--json", "-h", "--owner", "agent")
assert requests.pop() == {"op": "type", "udid": "B", "text": "--json -h --owner agent"}
run("--lease", "T", "type", "--", "--token")
assert requests.pop() == {"op": "type", "udid": "", "lease": "T", "text": "--token"}
run("restart", "--udid", "A", GESTUREHUB_LEASE="T")
assert requests.pop() == {"op": "restart", "udid": "A", "lease": "T"}
run("pool", "take", GESTUREHUB_LEASE="stale")
assert "lease" not in requests.pop()
run("pool", "down", GESTUREHUB_LEASE="foreign")
assert requests.pop()["lease"] == {"default": "foreign"}
run("pool", "down", "--lease", "T")
assert requests.pop()["lease"] == "T"
run("drag", "0", "0", "1", "1", GESTUREHUB_LEASE="T")
assert requests.pop()["lease"] == "T"
run("--lease", "T", "env", "--appearance", "dark")
assert requests.pop()["lease"] == "T"
run("--json", "link", GESTUREHUB_LEASE="ended", GESTUREHUB_UDID="A")
assert requests.pop()["udid"] == "A"
for option in ("--udid", "--lease", "--url", "--token", "--json", "--owner", "--token=T"):
    refused("type", "hello", option, "A")
    run("type", "--", "hello", option, "A")
    assert requests.pop()["text"] == f"hello {option} A"
for name in ("list", "pool", "saved", "telemetry", "mcp", "link"):
    refused("--lease", "T", name)
run("ax", GESTUREHUB_LEASE="expired", GESTUREHUB_UDID="A")
assert requests.pop()["lease"] == {"default": "expired", "udid": "A"}
usage = main.__globals__["USAGE"]
assert "save <name> --udid U [--replace]" in usage and "restore <name> [target] [--replace]" in usage
print("device-R12 error text passed")
print("Remote device requests passed")
