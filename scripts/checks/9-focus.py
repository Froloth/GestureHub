#!/usr/bin/env python3
"""hooks/focus.py as Claude Code runs it, with a stand-in for the overlay, in its own home and temporary folder."""
import fcntl
import json
import os
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import types
from pathlib import Path

root = Path(tempfile.mkdtemp(prefix="gh9-hook-"))
states, script = root / "tmp/codex-cu-focus", root / "hooks/focus.py"
env = {**os.environ, "HOME": str(root / "home"), "TMPDIR": str(root / "tmp")}
pids = []


def hook(mode: str, event: object) -> float:
    begin = time.monotonic()
    done = subprocess.run([sys.executable, "-B", str(script), mode], env=env, capture_output=True, text=True,
                          input=event if isinstance(event, str) else json.dumps(event), timeout=20)
    assert (done.returncode, done.stdout, done.stderr) == (0, "", ""), done
    return time.monotonic() - begin


def result(title: str) -> dict:
    return {"session_id": "s", "tool_name": "mcp__mac-cu__act", "tool_response": f'Window: "{title}", App: Notes.'}


def runs(pid: int) -> bool:
    shown = subprocess.run(["ps", "-p", str(pid), "-o", "comm="], capture_output=True, text=True).stdout
    return shown.strip().endswith("focus-overlay")


def soon(what, words: str) -> None:
    for _ in range(100):
        if what():
            return
        time.sleep(0.05)
    raise AssertionError(words)


try:
    for folder in ("home", "tmp", "hooks"):
        (root / folder).mkdir()
    shutil.copy("hooks/focus.py", script)
    overlay = root / "hooks/focus-overlay"
    overlay.write_text(f"""#!{sys.executable}
import json, os, sys
with open({str(root / 'started')!r}, "a") as log:
    log.write(json.dumps(sys.argv[1:]) + "\\n")
os.execv("/bin/sleep", ["focus-overlay", "60"])
""")
    hook("post", result("No program"))  # It cannot run yet, so nothing starts.
    assert not list(states.glob("*.json")), "an overlay that cannot run is used"
    overlay.chmod(0o755)

    for event in ("", "{", "null", "[]", '{"tool_response": 5}'):
        hook("post", event)
        hook("stop", event)
    hook("post", result("--state"))
    soon((root / "started").exists, "no overlay started")
    words = json.loads((root / "started").read_text())
    assert words[words.index("--state") + 1].endswith(".json"), f"a title is taken for an option: {words}"
    state = next(states.glob("s__*.json"))
    pids.append(json.loads(state.read_text())["pid"])
    soon(lambda: runs(pids[0]), "the stand-in does not run")

    with (states / "lock").open("w") as lock:  # The hook of another session hangs.
        fcntl.flock(lock, fcntl.LOCK_EX)
        assert hook("post", result("Other")) < 5, "a hook waits for the lock of another one"
        hook("stop", {"session_id": "s"})
    soon(lambda: not runs(pids[0]), "the glow stays")
    assert not list(states.glob("s__*.json"))

    # An overlay that ends between the look and the signal.
    sys.path.insert(0, str(root / "hooks"))
    os.environ.update(env)
    tempfile.tempdir = env["TMPDIR"]
    sys.dont_write_bytecode = True
    import focus
    focus.is_overlay = lambda pid: True
    for name in "ab":
        (states / f"s__main__{name}.json").write_text('{"pid": 99999999}')
    focus.stop_overlays("s__")
    assert not list(states.glob("s__*.json")), "a dead overlay stops the clean-up"

    # A stop comes while post starts the overlay, before its pid is written.
    focus.is_overlay = runs
    start = subprocess.Popen
    def held(*words, **options):
        process = start(*words, **options)
        pids.append(process.pid)
        soon(lambda: runs(process.pid), "the stand-in does not run")
        focus.stop_overlays("s__")
        return process
    focus.subprocess = types.SimpleNamespace(**{**vars(subprocess), "Popen": held})
    focus.show("s__main__", [("Held", "Notes")])
    assert not list(states.glob("s__*.json")), "the state of a stopped overlay came back"
    soon(lambda: not runs(pids[-1]), "the glow stays after a stop during the start")
    print("ok: focus.py with broken input, a held lock, a dead overlay, a stop during the start, an odd title")
finally:
    for pid in pids:
        if runs(pid):
            os.kill(pid, signal.SIGTERM)
    shutil.rmtree(root)
