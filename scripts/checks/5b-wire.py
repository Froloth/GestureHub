"""Trace valid browserctl commands at the daemon boundary, without launching an app.

The stand-in replies with the smallest typed fixture each command consumes. The
separate BrowserOldCLI test exercises actual session effects and both transports.
6b owns help, error probes, and the old words. No help or failure calls here.
"""
import json
import os
from pathlib import Path
import shlex
import socket
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor


def reply(method, p):
    url = "http://127.0.0.1/form"
    tab = {"id": "t1", "url": url, "title": "Form", "active": True}
    session = {"id": "work", "state": "running", "browser": {
        "product": "Fake/1", "protocolVersion": "1.3", "pid": 1, "headless": True}}
    page = dict(tab="t1", url=url, title="Form", generation=2, navigated=False,
                domChanged=False, nodes=[], matched=True, value="Form", property=p.get("property", "title"),
                bytes=3, files=["input.txt"])
    if method == "page.read":
        return dict(schema_version=4, session="work", tab="t1", url=url, title="Form", generation=2,
                    lease=dict(state="agentControl"), media=[])
    if method == "page.media":
        return dict(tab="t1", url=url, generation=2, media=[])
    if method == "page.transcript":
        return dict(tab="t1", url=url, source="none", available_tracks=[], chapters=[], cues=[])
    if method == "page.frames":
        return dict(tab="t1", url=url, frames=[])
    if method == "page.feed":
        return dict(tab="t1", url=url, generation=2, items=[], scrolls_performed=0,
                    expanded_count=0, has_more=False, cursor="c0")
    if method == "download.start":
        return dict(strategy="browser", url=url, path="out.txt", bytes=4, sha256="0" * 64, files=["out.txt"])
    if method.startswith("permissions."):
        return dict(ok=True, origin="http://127.0.0.1", permissions=p.get("permissions"), cleared=p.get("clear"))
    if method.startswith("clipboard."):
        return dict(tab="t1", origin="http://127.0.0.1", text="copied", written=method.endswith("write"))
    if method == "history.list":
        return dict(scope=p.get("scope", "tab"), entries=[])
    if method == "bookmarks.list":
        return dict(bookmarks=[])
    if method.startswith("bookmarks."):
        return dict(removed=1 if method.endswith("remove") else 0)
    if method == "page.pdf":
        return dict(tab="t1", url=url, bytes=3, path="page.pdf", base64="YWJj" if p.get("inline") else None)
    if method.startswith("page."):
        return page
    if method.startswith("control."):
        return dict(session="work", state="humanControl" if method.endswith("takeover") else "agentControl",
                    changed=True, relaunched=False, headless=True, urlChanged=False, forced=False,
                    clearedTabs=0, waited=False)
    if method.startswith("dialog."):
        return dict(tab="t1", url=url, generation=2, accepted=method.endswith("accept"),
                    handled=dict(kind="prompt", message="Name", url=url))
    if method.startswith("storage."):
        return dict(tab="t1", scope="session", origin="http://127.0.0.1")
    if method.startswith("cookie."):
        return dict(cookies=[], valuesShown=False, action=method.split(".")[1])
    if method == "emulate.reset":
        return dict(tab="t1", cleared=2)
    if method.startswith("emulate."):
        return dict(tab="t1", emulation={})
    if method == "route.clear":
        return dict(tab="t1", cleared=1)
    if method.startswith("route."):
        return dict(tab="t1", routes=[])
    return {
        "session.open": dict(session=session, created=True),
        "session.connect": dict(session=session, created=True),
        "session.resume": dict(session=session, restored=True, tabs=[tab], skipped=[]),
        "session.relaunch": dict(session=session, restored=True, tabs=[tab], skipped=[]),
        "tab.list": dict(tabs=[tab]),
        "tab.new": dict(tab=tab, generation=2, navigated=True),
        "tab.switch": dict(tab=tab),
        "tab.close": dict(closedTab="t2", activeTab="t1"),
        "download.list": dict(downloads=[]),
        "download.wait": dict(download=dict(id="d1", url=url, state="completed",
                                            suggestedFilename="file.txt", receivedBytes=4, path="file.txt")),
        "events.list": dict(session="work", events=[], nextSeq=3),
        "events.subscribe": dict(session="work", nextSeq=3),
        "network.list": dict(tab="t1", records=[], dropped=0, sensitiveShown=False),
        "network.clear": dict(tab="t1", cleared=1),
        "network.har": dict(tab="t1", entries=0, dropped=0, sensitiveShown=False, path="file.har"),
        "console.list": dict(tab="t1", entries=[], dropped=0),
        "console.capture": dict(tab="t1", capturing=True, changed=True, detectable=[]),
        "console.clear": dict(tab="t1", cleared=1),
        "trace.start": dict(session="work", categories=["devtools.timeline"]),
        "trace.stop": dict(session="work", path="trace.json", events=2, bytes=15),
        "record.start": dict(session="work", started=True),
        "record.stop": dict(session="work", path="record.json", steps=1, redactedSteps=0),
        "record.status": dict(session="work", recording=True, steps=1),
    }[method]


def run(folder, binary, listener, command, lines=None, default=None):
    args = shlex.split(command)
    env = dict(HOME=str(folder), PATH="/usr/bin:/bin", BROWSERHUB_HOME=str(folder),
               BROWSERHUB_AUTOMATED_CHROME=str(binary.with_name("ab-fake-browser")),
               BROWSERHUB_NO_PORTAL="1", FIXTURE="sample")
    batch = "--batch" in args
    numbered = args[0] == "browser"
    if not batch and not numbered:
        index = args.index("--") if "--" in args else len(args)
        args[index:index] = (["--session", "work"] if "--session" not in args else []) + ["--json"]
    if default:
        env["BROWSERHUB_DEFAULT_BACKEND"] = default
    if lines:
        data = "".join(json.dumps(line) + "\n" for line in lines)
    elif batch:
        data = '{"action":"screenshot","session":"work"}\n'
    elif "--secret-stdin" in args:
        data = "sample\n"
    else:
        data = ""
    def client():
        return subprocess.run([binary, *args], timeout=12, env=env, cwd=folder, text=True, input=data,
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE)

    effects = []
    with ThreadPoolExecutor(max_workers=1) as pool:
        future = pool.submit(client)
        listener.settimeout(12)
        try:
            connection, _ = listener.accept()
        except socket.timeout:
            return future.result(), effects
        with connection, connection.makefile("r") as reader:
            connection.settimeout(12)
            for line in reader:
                request = json.loads(line)
                if batch or numbered:
                    response = {"ok": True}
                    if "args" in request:
                        effects.append(["batch", request["args"]])
                        response = {"result": {"content": [{"type": "text", "text": "Screenshot."},
                                                          {"type": "image", "data": "/9j/2Q=="}]}}
                    connection.sendall((json.dumps(response) + "\n").encode())
                    continue
                method, params = request["method"], request.get("params", {})
                if method == "hello":
                    stat = binary.stat()
                    build = f"{params['clientBuild']}+{stat.st_size}.{int(stat.st_mtime * 1000)}"
                    result = dict(daemonBuild=build, pid=1, protocolVersion=params["protocolVersion"], sessionCount=1)
                else:
                    effects.append([method, params])
                    result = reply(method, params)
                response = dict(jsonrpc="2.0", id=request["id"], result=result)
                connection.sendall((json.dumps(response) + "\n").encode())
                if method == "events.subscribe":
                    connection.sendall(b'{"end":{"reason":"timeout","delivered":0,"dropped":0}}\n')
        return future.result(), effects


def main(binary, source):
    errors, lines = [], []
    with tempfile.TemporaryDirectory(prefix="cmd-", dir="/tmp") as name, socket.socket(socket.AF_UNIX) as server:
        folder = Path(name)
        (folder / "input.txt").write_text("sample")
        (folder / "record.json").write_text(json.dumps({"version": 1, "steps": [
            {"method": "page.open", "url": "about:blank"}]}))
        server.bind(str(folder / "daemon.sock"))
        server.listen()
        output, effects = run(folder, binary, server, "--backend chromium --batch")
        batch = dict(command="--backend chromium --batch", stdin={"action": "screenshot", "session": "work"},
                     effects=effects, result=json.loads(output.stdout))
        if output.returncode or batch["result"].get("jpeg") != "/9j/2Q==" or effects != [
                ["batch", dict(action="screenshot", session="work", backend="chromium", _interface="terminal")]]:
            sys.exit(f"unexpected screenshot batch: {batch}")
        compare(source, "5b-batch.jsonl", json.dumps(batch, separators=(",", ":"), sort_keys=True) + "\n")
        batch_lines = [dict(action="tabs", **options) for options in
                 [{}, dict(engine="devtools"), dict(engine="apple_events"), dict(backend="webkit"), dict(browser="Other", engine="apple_events")]]
        for default in [None, "chromium"]:
            process, mixed = run(folder, binary, server, "--browser Safari --batch", batch_lines, default)
            if process.returncode or [item.get("browser") for _, item in mixed] != [
                    None if default else "Safari", None, "Safari", None, "Other"]:
                sys.exit(f"wrong browser in mixed batch: {mixed}")
        for action in ["control take", "key Enter"]:
            output, effects = run(folder, binary, server, f"browser --backend chromium {action} --wait 0.5")
            if output.returncode or len(effects) != 1 or effects[0][1].get("wait") != 0.5:
                sys.exit(f"expected a numeric queue wait: {effects} {output.stderr}")
        for command in source.read_text().splitlines():
            if not command or command.startswith("#"):
                continue
            output, effects = run(folder, binary, server, command)
            if output.returncode or not effects:
                errors.append((command, output.stderr, output.stdout, effects))
                continue
            row = dict(command=command, effects=effects, result=[json.loads(s) for s in output.stdout.splitlines()])
            lines.append(json.dumps(row, separators=(",", ":"), sort_keys=True).replace("/private" + str(folder), "HOME").replace(str(folder), "HOME"))
    for item in errors:
        print(item)
    text = "\n".join(lines) + "\n"
    compare(source, "5b-wire.jsonl", text)
    print(len(lines), "browserctl command traces and one batch screenshot")
    if errors:
        sys.exit(f"{len(errors)} CLI probes failed")


def compare(source, filename, text):
    if "RECORD_5B" in os.environ:
        (Path(os.environ["RECORD_5B"]) / filename).write_text(text)
    else:
        expected = source.with_name(filename).read_text()
        if expected != text:
            sys.exit("browserctl effect or result changed")


if __name__ == "__main__":
    main(Path(sys.argv[1]).resolve(), Path(__file__).with_suffix(".txt"))
