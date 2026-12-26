#!/usr/bin/env python3
"""Show focus glow overlays for windows mac-cu works on (post, stop, subagent-stop, selftest)."""
import contextlib, fcntl, hashlib, json, os, re, shlex, signal, subprocess, sys, tempfile, time
from pathlib import Path

SUPPORT = Path.home() / "Library/Application Support/mac-cu"
# The app ships the overlay; the plugin ships no binary. One built beside this script wins over the app's.
OVERLAYS = (Path(__file__).resolve().parent / "focus-overlay",
            Path("/Applications/GestureHub.app/Contents/Helpers/focus-overlay"),
            SUPPORT / "focus-overlay")
OVERLAY = next((p for p in OVERLAYS if p.is_file() and os.access(p, os.X_OK)), None)
STATES = Path(tempfile.gettempdir()) / "codex-cu-focus"
MODES = SUPPORT / "modes.json"
TARGET = re.compile(r'Window: "(?P<title>.*?)"(?:, App: (?P<app>.+?)\.$|\.$| with ~)', re.MULTILINE)
LOCK_SECONDS = 1.0  # A tool call never waits longer for the glow of another one.
COLORS = ["339cff", "34c759", "ff9f0a", "bf5af2", "ff375f", "64d2ff"]

def texts(value):
    if isinstance(value, str): yield value
    elif isinstance(value, (dict, list)):
        for item in (value.values() if isinstance(value, dict) else value): yield from texts(item)

def targets(response) -> list: return list(dict.fromkeys(m.group("title", "app") for t in texts(response) for m in TARGET.finditer(t)))
def safe(text: str) -> str: return re.sub(r"[^A-Za-z0-9_-]", "_", text or "unknown")
def owner_prefix(session_id: str, agent_id: str = "") -> str: return f"{safe(session_id)}__{safe(agent_id or 'main')}__"
def load(path: Path) -> dict:
    try: return json.loads(path.read_text())
    except (OSError, ValueError): return {}
def is_overlay(pid) -> bool:
    return isinstance(pid, int) and subprocess.run(["ps", "-p", str(pid), "-o", "comm="], capture_output=True, text=True, timeout=1).stdout.strip().endswith("focus-overlay")
def end(pid: int) -> None:
    with contextlib.suppress(ProcessLookupError, PermissionError): os.kill(pid, signal.SIGTERM)  # It can be gone already.

@contextlib.contextmanager
def locked():
    """One hook at a time: two for one result must not start two overlays, and a stop must see the pid of a new one.
    Yields False when another hook keeps the lock too long."""
    STATES.mkdir(parents=True, exist_ok=True)
    with (STATES / "lock").open("w") as lock:
        last = time.monotonic() + LOCK_SECONDS
        while True:
            try: fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError:
                if time.monotonic() >= last: yield False; return
                time.sleep(0.02)
            else: yield True; return

def stop_overlays(prefix: str) -> None:
    for path in (STATES.glob(prefix + "*.json") if STATES.is_dir() else ()):
        with contextlib.suppress(subprocess.TimeoutExpired):
            if is_overlay(pid := load(path).get("pid")): end(pid)
            path.unlink(missing_ok=True)

def covered(tool: str, settings: Path = Path.home() / ".claude/settings.json") -> bool:
    """Whether a focus.py hook of the person's own settings already runs for this tool. The old setup wrote such
    hooks; a second glow for the same window would be left behind, so this copy then does nothing."""
    try: entries = list(load(settings).get("hooks", {}).get("PostToolUse", []))
    except (AttributeError, TypeError): return False
    for entry in entries:
        try:  # A broken entry of another tool must not hide this one.
            words = [w for h in entry["hooks"] for w in shlex.shlex(h.get("command", ""), posix=True, punctuation_chars=True)]
            files = [Path(os.path.expandvars(w)).expanduser() for w in words if w.endswith("focus.py")]
            matcher = entry.get("matcher") or "*"
            # As Claude Code reads it: "*" is every tool, a plain name is exact, anything else is searched for.
            fits = matcher == "*" or (re.fullmatch if re.fullmatch(r"[\w|]+", matcher) else re.search)(matcher, tool)
            if fits and any(f.is_file() and not f.samefile(__file__) for f in files): return True
        except (AttributeError, KeyError, TypeError, ValueError, OSError, re.error): continue
    return False

def on_post(event: dict) -> None:
    if not OVERLAY or covered(event.get("tool_name", "")): return
    prefix = owner_prefix(event.get("session_id", ""), event.get("agent_id", ""))
    with locked() as mine:
        if load(MODES).get("show") == "off": stop_overlays(prefix)
        elif mine: show(prefix, targets(event.get("tool_response")))

def show(prefix: str, windows: list) -> None:
    sha1 = lambda s: hashlib.sha1(s.encode()).hexdigest()
    color = COLORS[int(sha1(prefix), 16) % len(COLORS)]
    for title, app in windows:
        path = STATES / f"{prefix}{sha1(title)[:10]}.json"
        state = load(path)
        if is_overlay(pid := state.get("pid")):
            if app is None or state.get("app") in (app, None): path.touch(); continue
            end(pid)
        resolved = app or state.get("app")
        meta = {"app": resolved, "title": title}
        path.write_text(json.dumps(meta))
        # The title is last: the overlay takes the first word that is an option's name, and a title can be one.
        cmd = [str(OVERLAY), "--color", color, "--state", str(path), *(["--owner", resolved] if resolved else []), "--title", title]
        proc = subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
        try:  # A stop that did not get the lock can have taken the file away: it must not come back.
            with path.open("r+") as file: file.write(json.dumps({**meta, "pid": proc.pid}))
        except FileNotFoundError: pass
        if not path.exists(): end(proc.pid)

def selftest() -> None:
    assert targets([{"type": "text", "text": 'docs\nWindow: "계산기", App: 계산기.\n0 window'}]) == [("계산기", "계산기")]
    assert targets('There has been no change in the accessibility tree for Window: "A "q" b".') == [('A "q" b', None)]
    assert targets({"c": ['Window: "One", App: X.', 'Window: "Two", App: Y Z.', 'Window: "One", App: X.']}) == [("One", "X"), ("Two", "Y Z")]
    assert targets('The following is a diff from the previous accessibility tree for Window: "계산기" with ~ and +') == [("계산기", None)]
    assert targets("nothing here") == []
    assert owner_prefix("s-1", "") == "s-1__main__" and owner_prefix("s-1", "a/2") == "s-1__a_2__"
    with tempfile.TemporaryDirectory() as folder:
        old, settings = Path(folder, "focus.py"), Path(folder, "settings.json")
        old.touch()
        def hooked(path, matcher):
            command = {"type": "command", "command": f'if [ -f "{path}" ]; then python3 "{path}" post; fi'}
            settings.write_text(json.dumps({"hooks": {"PostToolUse": [{"matcher": matcher, "hooks": [command]}]}}))
            return lambda tool: covered(tool, settings)
        assert hooked(old, "mcp__mac-cu__.*")("mcp__mac-cu__act")
        assert not hooked(old, "mcp__mac-cu__.*")("mcp__gesturehub__act")
        assert not hooked(Path(folder, "gone/focus.py"), ".*")("mcp__mac-cu__act")
        assert not hooked(Path(__file__).resolve(), ".*")("mcp__mac-cu__act")
        assert hooked(old, "*")("mcp__mac-cu__act") and hooked(old, "mcp__mac-cu")("mcp__mac-cu__act")
        for command in (f"python3 '{old}' post", f"python3 {old} post;"):
            entry = {"matcher": "mcp__mac-cu__.*", "hooks": [{"type": "command", "command": command}]}
            settings.write_text(json.dumps({"hooks": {"PostToolUse": [{"hooks": [{"command": "'"}]}, None, entry]}}))
            assert covered("mcp__mac-cu__act", settings), command
        settings.write_text("[]")
        assert not covered("mcp__mac-cu__act", settings)
    print("ok")

def main() -> int:
    mode = sys.argv[1] if len(sys.argv) > 1 else ""
    if mode == "selftest": return selftest() or 0
    try:
        ev = json.load(sys.stdin); sid = ev.get("session_id", "")
        if mode == "post": on_post(ev)
        elif mode in ("stop", "subagent-stop"):
            with locked():  # Also when another hook keeps the lock: a glow must not stay.
                stop_overlays(f"{safe(sid)}__" if mode == "stop" else owner_prefix(sid, ev.get("agent_id", "")))
    except Exception: pass
    return 0

if __name__ == "__main__": sys.exit(main())
