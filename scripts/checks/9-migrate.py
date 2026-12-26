#!/usr/bin/env python3
"""scripts/migrate-local.py, only in test folders that this file makes: no content of a real home is read or copied.

  9-migrate.py               run all checks
  9-migrate.py --make DIR    make one test home in DIR, to try the script by hand
"""
import contextlib
import fcntl
import hashlib
import importlib.util
import io
import json
import os
import plistlib
import pwd
import shlex
import shutil
import socket
import stat
import subprocess
import sys
import tempfile
import tomllib
import unittest
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from unittest import mock

SCRIPT = Path(__file__).resolve().parents[1] / "migrate-local.py"
# The browser.json of the test home, with /HOME for the home. A Swift test reads the same file with the app's
# BrowserSettings (Tests/HubDaemonTests/MigratedBrowserSettingsTests.swift).
BROWSER_JSON = Path(__file__).resolve().parents[2] / "Tests/Fixtures/migrate-browser.json"
APP_ID = "dev.gesturehub.GestureHub"
SECRET = "test-only-secret-that-must-not-be-printed"
OLD_TIME = 1_700_000_000
AWKWARD = """a b 'one' "two" $HOME `x` 한글 😀"""


def load_script():
    spec = importlib.util.spec_from_file_location("migrate_local", SCRIPT)
    module = importlib.util.module_from_spec(spec)
    sys.modules[spec.name] = module
    spec.loader.exec_module(module)
    return module


# The same script in this process: only so can a test write a file, or fill the disk, in the middle of a run.
script = load_script()


class Home:
    """A home, an application folder and a new build with the structure that the script meets."""

    def __init__(self, root: Path):
        self.root = root.resolve()
        self.home, self.apps, self.build = self.root / "home", self.root / "apps", self.root / "build/GestureHub.app"
        self.support = self.home / "Library/Application Support"
        self.browserhub = self.home / ".local/share/browserhub"
        self.app = self.apps / "GestureHub.app"
        self.processes = self.root / "processes"
        self.state = self.support / "GestureHub-migration"
        self.make()

    def file(self, path: Path, content: object = "x", mode: int = 0o644) -> Path:
        path.parent.mkdir(parents=True, exist_ok=True)
        if isinstance(content, (dict, list)):
            content = json.dumps(content, indent=2) + "\n"
        path.write_bytes(content if isinstance(content, bytes) else content.encode())
        path.chmod(mode)
        os.utime(path, (OLD_TIME, OLD_TIME))
        return path

    def bundle(self, path: Path, version: str, links: bool) -> None:
        info = {"CFBundleIdentifier": APP_ID, "CFBundleShortVersionString": version}
        self.file(path / "Contents/Info.plist", plistlib.dumps(info))
        for name in ("GestureHub", "gesturectl"):
            self.file(path / "Contents/MacOS" / name, f"#!/bin/sh\n# {version} {name}\n", 0o755)
        if links:
            for name in ("mac-cu", "browserctl"):
                (path / "Contents/MacOS" / name).symlink_to("gesturectl")
            self.file(path / "Contents/Helpers/focus-overlay", "glow", 0o755)
        self.file(path / "Contents/Resources/data", version)

    def make(self) -> None:
        home, support = self.home, self.support
        old_mac = support / "mac-cu/mac-cu.app/Contents/MacOS/mac-cu"
        gesturectl = str(self.app / "Contents/MacOS/gesturectl")
        servers = {
            "mac-cu": {"type": "stdio", "command": str(old_mac), "args": []},
            "gesturehub": {"type": "stdio", "command": gesturectl, "args": ["mcp"], "env": {"KEEP": "1"},
                           "timeout": 9},
            "other": {"type": "stdio", "command": "other-server", "env": {"API_TOKEN": SECRET}},
        }
        self.file(home / ".claude.json", {"numStartups": 3, "title": "한글", "mcpServers": servers, "projects": {}},
                  0o600)
        scripts = home / "develop/mac-pilot/mac-computer-use/skills/mac-computer-use/scripts"
        hook = f'if [ -f "{scripts}/focus.py" ]; then python3 "{scripts}/focus.py" post; fi'
        self.file(home / ".claude/settings.json", {"hooks": {"PostToolUse": [
            {"matcher": "mcp__mac-cu__.*", "hooks": [{"type": "command", "command": hook}]}]}}, 0o600)
        self.file(home / ".claude/plugins/installed_plugins.json", {"version": 2, "plugins": {}})
        self.file(home / ".claude/plugins/known_marketplaces.json", {})
        self.file(home / ".codex/config.toml", f'''# a comment
model = "m"

[mcp_servers.gesturehub]
command = {json.dumps(gesturectl, ensure_ascii=False)}
args = [
  "mcp",
]
startup_timeout_sec = 9

[mcp_servers.gesturehub.env]
KEEP = "1"

[mcp_servers.mac-cu]
command = {json.dumps(str(old_mac), ensure_ascii=False)}

[mcp_servers.mac-cu.env]
MODE = "m"

# about the next one

[mcp_servers.other]
command = "other-server"
env = {{ API_TOKEN = "{SECRET}" }}
''', 0o600)
        glow = {"type": "command", "command": f'python3 "{scripts}/focus.py" post'}
        other = {"type": "command", "command": "other-hook"}
        self.file(home / ".codex/hooks.json", {"hooks": {
            "PostToolUse": [{"matcher": "mcp__mac-cu__.*", "hooks": [glow]}, {"matcher": "x", "hooks": [other]}],
            "Stop": [{"hooks": [{"type": "command", "command": f'python3 "{scripts}/focus.py" stop'}]}]}})
        for name in (".codex/plugins/cache/gesturehub/gesturehub/2.3.0/plugin.json",
                     ".codex/plugins/cache/mac-pilot/mac-computer-use/3.3.0/plugin.json",
                     ".codex/plugins/cache/browserhub/plugin.json", ".claude/plugins/data/gesturehub-gesturehub/x",
                     ".claude/plugins/marketplaces/gesturehub/marketplace.json"):
            self.file(home / name, name)
        browser = {"command": str(self.browserhub / "bin/browserctl"), "args": ["mcp"]}
        self.file(home / ".gemini/config/mcp_config.json", {"mcpServers": {**servers, "browserhub": browser}}, 0o600)

        pin = self.file(self.browserhub / "runtimes/1-arm64/Chromium.app/Contents/MacOS/Chromium", "chromium", 0o755)
        release = self.browserhub / "releases" / ("a" * 64)
        self.file(release / "libexec/browserctl", "old browserctl", 0o755)
        self.file(release / "release.json", {"chromium": str(pin)}, 0o600)
        self.file(release / "browserctl", f'''#!/bin/sh
set -eu
root="$HOME/.local/share/browserhub"
release="$root/releases/{"a" * 64}"
export BROWSERHUB_HOME="$root/state"
export BROWSERHUB_AUTOMATED_CHROME={shlex.quote(str(pin))}
export BROWSERHUB_DEFAULT_BACKEND="${{BROWSERHUB_DEFAULT_BACKEND:-chromium}}"
exec "$release/libexec/browserctl" "$@"
''', 0o700)
        (self.browserhub / "bin").symlink_to(Path("releases") / ("a" * 64))
        for name in ("daemon.lock", "profiles/work/Preferences", "remote-devices.json"):
            self.file(self.browserhub / "state" / name, "state", 0o600)

        for name in ("mac-cu/modes.json", "mac-cu/always-allow.txt", "mac-cu/chrome-extension/manifest.json",
                     "BrowserHub/chrome-extension/manifest.json", "GestureHub/coordination/registry.json"):
            self.file(support / name, "{}")
        self.file(old_mac, "old mac-cu", 0o755)
        self.file(support / "BrowserHub/bin/browserctl", "old copy", 0o755)
        (home / ".local/bin").mkdir(parents=True)
        (home / ".local/bin/browserctl").symlink_to(support / "BrowserHub/bin/browserctl")

        hosts = support / "Google/Chrome/NativeMessagingHosts"
        self.file(hosts / "com.example.mac_cu.json", {"name": "com.example.mac_cu", "path": str(old_mac)})
        self.file(hosts / "dev.browserhub.host.json",
                  {"name": "dev.browserhub.host", "path": str(support / "BrowserHub/bin/browserctl")}, 0o600)
        self.file(hosts / "com.example.other.json", {"name": "com.example.other", "path": "/usr/bin/true"})

        for store in ("11111111-0000-0000-0000-000000000000", "22222222-0000-0000-0000-000000000000"):
            folder = home / "Library/WebKit/browserctl/WebsiteDataStore" / store
            self.file(folder / "Cookies/Cookies.binarycookies", store)
            self.file(folder / "LocalStorage/data", store)

        self.bundle(self.app, "2.3.0", links=False)
        self.bundle(self.build, "3.0.0", links=True)
        self.remotesudo(f"rule {APP_ID} rule")
        self.running()

    def remotesudo(self, binary: str) -> None:
        app = self.apps / "RemoteSudo.app/Contents"
        self.file(app / "Info.plist", plistlib.dumps({"CFBundleShortVersionString": "0.7.0", "CFBundleVersion": "70"}))
        self.file(app / "MacOS/RemoteSudo", binary, 0o755)

    def running(self, *rows: tuple[str, str]) -> None:
        self.processes.write_text("".join(f"{100 + i}\t{program}\t{args}\n" for i, (program, args) in enumerate(rows)))

    def run(self, *args: str) -> subprocess.CompletedProcess:
        command = [sys.executable, "-B", str(SCRIPT), "--home", str(self.home), "--applications", str(self.apps),
                   "--app", str(self.build), "--processes", str(self.processes), *args]
        return subprocess.run(command, capture_output=True, text=True, timeout=120)

    def call(self, *args: str, **replaced) -> subprocess.CompletedProcess:
        """As run(), in this process, with functions of the script replaced."""
        command = [str(SCRIPT), "--home", str(self.home), "--applications", str(self.apps), "--app", str(self.build),
                   "--processes", str(self.processes), *args]
        out, err, mask = io.StringIO(), io.StringIO(), os.umask(0o022)
        try:
            with mock.patch.object(sys, "argv", command), mock.patch.multiple(script, main=script.main, **replaced), \
                    contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
                code = script.main()
        finally:
            os.umask(mask)
        return subprocess.CompletedProcess(command, code, out.getvalue(), err.getvalue())

    def agents(self) -> list[Path]:
        return [self.home / name for name in (".claude.json", ".codex/config.toml", ".gemini/config/mcp_config.json")]

    def servers(self, path: Path) -> dict:
        text = path.read_text()
        return tomllib.loads(text)["mcp_servers"] if path.suffix == ".toml" else json.loads(text)["mcpServers"]

    def runs(self) -> list[str]:
        return sorted(p.name for p in self.state.iterdir())

    def tree(self, state: bool = False) -> dict:
        """Every file, link and folder of the home and the applications: type, mode, content, and a file's time."""
        found = {}
        for top in (self.home, self.apps):
            for folder, names, files in os.walk(top):
                if not state:
                    names[:] = [n for n in names if Path(folder, n) != self.state]
                for name in names + files:
                    path = Path(folder, name)
                    info = path.lstat()
                    mode = stat.S_IMODE(info.st_mode)
                    key = str(path.relative_to(self.root))
                    if stat.S_ISLNK(info.st_mode):
                        found[key] = ("link", mode, os.readlink(path))
                    elif stat.S_ISDIR(info.st_mode):
                        found[key] = ("folder", mode)
                    elif stat.S_ISREG(info.st_mode):
                        content = hashlib.sha256(path.read_bytes()).hexdigest()
                        found[key] = ("file", mode, content, int(info.st_mtime))
                    else:
                        found[key] = ("other", mode)
        return found


class MigrateLocal(unittest.TestCase):
    maxDiff = None

    def setUp(self) -> None:
        self.folder = Path(tempfile.mkdtemp(prefix="gh9-"))
        self.addCleanup(shutil.rmtree, self.folder, True)
        self.count = 0

    def new(self, name: str = "") -> Home:
        self.count += 1
        return Home(self.folder / f"h{self.count}{name}")

    def ok(self, done: subprocess.CompletedProcess) -> str:
        self.assertEqual(done.returncode, 0, done.stdout + done.stderr)
        self.assertNotIn(SECRET, done.stdout + done.stderr)
        return done.stdout

    def stops(self, home: Home, words: str, *args: str, **replaced) -> None:
        before = home.tree(state=True)
        done = home.call(*args, **replaced) if replaced else home.run(*args)
        self.assertEqual(done.returncode, 1, done.stdout + done.stderr)
        self.assertIn(words, done.stderr)
        self.assertNotIn(SECRET, done.stdout + done.stderr)
        self.assertEqual(home.tree(state=True), before)

    def test_nothing_without_a_word(self) -> None:
        home = self.new()
        self.stops(home, "--apply changes")
        real = pwd.getpwuid(os.getuid()).pw_dir
        for extra in (["--processes", "x"], ["--stop-after", "1"]):
            done = subprocess.run([sys.executable, "-B", str(SCRIPT), "--dry-run", *extra],
                                  capture_output=True, text=True)
            self.assertIn("for test folders only", done.stderr)
        for pair in (["--home", str(home.home)], ["--home", real, "--applications", str(home.apps)]):
            done = subprocess.run([sys.executable, "-B", str(SCRIPT), "--dry-run", *pair],
                                  capture_output=True, text=True)
            self.assertEqual(done.returncode, 1, done.stdout)

    def test_dry_run_lists_every_step_and_changes_nothing(self) -> None:
        home = self.new()
        before = home.tree(state=True)
        listed = self.ok(home.run("--dry-run"))
        self.assertEqual(home.tree(state=True), before)
        self.assertNotIn("--apply would stop", listed)
        planned = [line.split("] ", 1)[1] for line in listed.splitlines() if "[will change]" in line]
        applied = self.ok(home.run("--apply"))
        done = [line.split(": ", 1)[1] for line in applied.splitlines() if line.startswith("step ")]
        self.assertEqual(done, planned)
        self.assertEqual(len(done), 12, listed)

    def test_apply_does_the_steps(self) -> None:
        for name in ("", AWKWARD):
            with self.subTest(name):
                self.applied(self.new(name))

    def applied(self, home: Home) -> None:
        before = home.tree()
        self.ok(home.run("--apply"))
        after = home.tree()
        links = home.app / "Contents/MacOS"
        for path in (home.home / ".claude.json", home.home / ".gemini/config/mcp_config.json"):
            servers = json.loads(path.read_text())["mcpServers"]
            self.assertEqual(servers["mac-cu"]["command"], str(links / "mac-cu"))
            self.assertEqual(servers["gesturehub"]["args"], ["mcp", "--areas", "simulator"])
            self.assertEqual(servers["other"]["env"], {"API_TOKEN": SECRET})
        toml = (home.home / ".codex/config.toml").read_text()
        servers = tomllib.loads(toml)["mcp_servers"]
        self.assertEqual(servers["mac-cu"]["command"], str(links / "mac-cu"))
        self.assertEqual(servers["gesturehub"]["args"], ["mcp", "--areas", "simulator"])
        self.assertIn("# a comment", toml)
        hooks = json.loads((home.home / ".codex/hooks.json").read_text())["hooks"]
        self.assertEqual([entry["matcher"] for entry in hooks["PostToolUse"]], [script.GLOW_MATCHER, "x"])
        for tool in ("mcp__mac_cu__act", "mcp__mac-cu__act", "mcp__gesturehub__browser"):
            self.assertRegex(tool, script.GLOW_MATCHER)
        self.assertNotRegex("mcp__gesturehub__gesture", script.GLOW_MATCHER)

        settings = home.support / "GestureHub/browser.json"
        pin = home.browserhub / "runtimes/1-arm64/Chromium.app/Contents/MacOS/Chromium"
        self.assertEqual(settings.read_bytes(), BROWSER_JSON.read_bytes().replace(
            b"/HOME", json.dumps(str(home.home), ensure_ascii=False)[1:-1].encode()))
        self.assertEqual(stat.S_IMODE(settings.stat().st_mode), 0o600)

        self.assertEqual(os.readlink(home.browserhub / "bin"), "releases/gesturehub")
        # The new launcher, run as the old plugin runs it, with a stand-in for the app's link.
        (links / "browserctl").unlink()
        stand_in = links / "browserctl"
        stand_in.write_text('#!/bin/sh\necho "$BROWSERHUB_HOME|$BROWSERHUB_AUTOMATED_CHROME|'
                            '$BROWSERHUB_DEFAULT_BACKEND|$*"\n')
        stand_in.chmod(0o755)
        said = subprocess.run([str(home.browserhub / "bin/browserctl"), "mcp"], capture_output=True, text=True,
                              env={"HOME": str(home.home), "PATH": "/usr/bin:/bin"}).stdout
        self.assertEqual(said, f"{home.browserhub}/state|{pin}|chromium|mcp\n")

        hosts = home.support / "Google/Chrome/NativeMessagingHosts"
        self.assertEqual(json.loads((hosts / "com.example.mac_cu.json").read_text())["path"], str(links / "mac-cu"))
        self.assertEqual(json.loads((hosts / "dev.browserhub.host.json").read_text())["path"],
                         str(links / "browserctl"))
        self.assertEqual(json.loads((hosts / "com.example.other.json").read_text())["path"], "/usr/bin/true")
        copied = home.home / f"Library/WebKit/{APP_ID}/WebsiteDataStore"
        self.assertEqual(len(list(copied.glob("*/Cookies/Cookies.binarycookies"))), 2)
        self.assertEqual(stat.S_IMODE(home.state.stat().st_mode), 0o700)
        # The files that the plugin commands of the next step change are saved too.
        items = json.loads((home.state / "run-1/manifest.json").read_text())["items"]
        saved = {item["path"] for item in items if item["copy"]}
        for name in (".codex/config.toml", ".codex/plugins/cache/gesturehub", ".codex/plugins/cache/mac-pilot",
                     ".codex/plugins/cache/browserhub", ".claude/plugins/data/gesturehub-gesturehub",
                     ".claude/plugins/marketplaces/gesturehub"):
            self.assertIn(str(home.home / name), saved)
        stand_in.unlink()
        stand_in.symlink_to("gesturectl")
        self.assertEqual(home.tree().keys(), after.keys())
        self.ok(home.run("--undo", "apply"))
        self.assertEqual(home.tree(), before)

    def test_apply_then_undo_gives_the_same_tree_and_a_second_apply_changes_nothing(self) -> None:
        home = self.new()
        before = home.tree()
        self.ok(home.run("--apply"))
        after = home.tree(state=True)
        self.assertIn("Nothing was changed", self.ok(home.run("--apply")))
        self.assertEqual(home.tree(state=True), after)
        # Also while the new app runs, which is normal after the migration.
        home.running((str(home.app / "Contents/MacOS/GestureHub"), "--menubar"))
        self.assertIn("Nothing was changed", self.ok(home.run("--apply")))
        self.stops(home, "Quit it", "--undo", "apply")
        home.running()
        self.ok(home.run("--undo", "apply"))
        self.assertEqual(home.tree(), before)
        self.assertIn("nothing to undo", self.ok(home.run("--undo", "apply")))
        # A new migration after an undo keeps the first saved copies.
        self.ok(home.run("--apply"))
        self.assertEqual(sorted(p.name for p in home.state.iterdir()), ["run-1", "run-2"])

    def interrupted(self, attempt) -> int:
        """Calls attempt(home, n) for n = 1, 2, … until it says that the command ended before n changes."""
        def one(stop: int) -> bool:
            home = Home(self.folder / f"stop{stop}")
            ended = attempt(home, stop)
            shutil.rmtree(home.root)
            return ended
        with ThreadPoolExecutor(4) as pool:
            for first in range(1, 200, 8):
                for stop, ended in enumerate(pool.map(one, range(first, first + 8)), first):
                    if ended:
                        return stop - 1
        self.fail("the command did not end")

    def test_an_interrupted_run_can_only_go_back(self) -> None:
        def attempt(home: Home, stop: int) -> bool:
            before = home.tree()
            done = home.run("--apply", "--stop-after", str(stop))
            if done.returncode == 0:
                return True
            self.assertEqual(done.returncode, 75, f"after {stop}: {done.stderr}")
            if json.loads((home.state / "run-1/manifest.json").read_text())["state"] != "applied":
                self.stops(home, "It can only go back", "--apply")
                self.stops(home, "It can only go back", "--one-server")
            self.ok(home.run("--undo", "apply"))
            self.assertEqual(home.tree(), before, f"interrupted after change {stop}")
            return False
        self.assertGreater(self.interrupted(attempt), 40)

    def test_an_interrupted_undo_can_only_go_on(self) -> None:
        def attempt(home: Home, stop: int) -> bool:
            before = home.tree()
            self.ok(home.run("--apply"))
            done = home.run("--undo", "apply", "--stop-after", str(stop))
            if done.returncode == 0:
                return True
            self.assertEqual(done.returncode, 75, f"after {stop}: {done.stderr}")
            if json.loads((home.state / "run-1/manifest.json").read_text())["state"] != "undone":
                self.stops(home, "It can only go back", "--apply")
            self.ok(home.run("--undo", "apply"))
            self.assertEqual(home.tree(), before, f"undo interrupted after change {stop}")
            return False
        self.assertGreater(self.interrupted(attempt), 20)

    def test_an_interrupted_step_to_one_server_can_only_go_back(self) -> None:
        def attempt(home: Home, stop: int) -> bool:
            self.ok(home.run("--apply"))
            before = home.tree()
            done = home.run("--one-server", "--stop-after", str(stop))
            if done.returncode == 0:
                return True
            if json.loads((home.state / "run-2/manifest.json").read_text())["state"] != "applied":
                self.stops(home, "It can only go back", "--one-server")
            for _ in range(2):  # The second time nothing is left of it, and the older run stays.
                self.ok(home.run("--undo", "one-server"))
            self.assertEqual(home.tree(), before, f"interrupted after change {stop}")
            return False
        self.assertGreater(self.interrupted(attempt), 15)

    # Somebody writes a settings file between the reading and the replacement.
    def writes(self, home: Home, times: int):
        """script.build, but an agent counts its starts in each settings file, `times` times."""
        seen: dict[Path, int] = {}
        real = script.build
        def build(mac, target, make):
            new = real(mac, target, make)
            if target in home.agents() and seen.get(target, 0) < times:
                seen[target] = seen.get(target, 0) + 1
                text = target.read_text()
                target.write_text(f"starts = {seen[target]}\n" + text.partition("\n")[2] if target.suffix == ".toml"
                                  else json.dumps({**json.loads(text), "starts": seen[target]}))
            return new
        return build

    def starts(self, home: Home) -> list[int]:
        return [tomllib.loads(path.read_text())["starts"] if path.suffix == ".toml"
                else json.loads(path.read_text())["starts"] for path in home.agents()]

    def test_a_write_in_the_middle_is_not_lost(self) -> None:
        home = self.new()
        old = [home.servers(path) for path in home.agents()]
        self.ok(home.call("--apply", build=self.writes(home, 2)))
        self.assertEqual(self.starts(home), [2, 2, 2])
        for path in home.agents():
            self.assertIn("Contents/MacOS/mac-cu", home.servers(path)["mac-cu"]["command"])
            self.assertEqual(home.servers(path)["gesturehub"]["args"], ["mcp", "--areas", "simulator"])
        for path in home.agents():  # The undo meets them in the middle too.
            path.write_text(path.read_text().replace("starts = 2", "starts = 0").replace('"starts": 2', '"starts": 0'))
        self.ok(home.call("--undo", "apply", build=self.writes(home, 2)))
        self.assertEqual(self.starts(home), [2, 2, 2])
        self.assertEqual([home.servers(path) for path in home.agents()], old)

        home = self.new()
        done = home.call("--apply", build=self.writes(home, 99))
        self.assertEqual(done.returncode, 1)
        self.assertIn("changed three times", done.stderr)
        self.assertIn("--undo", done.stderr)
        self.assertEqual(json.loads(home.agents()[0].read_text())["starts"], 3)

    def test_no_agent_may_run(self) -> None:
        home = self.new()
        mac_cu = str(home.support / "mac-cu/mac-cu.app/Contents/MacOS/mac-cu")
        clients = ((mac_cu, ""), ("/x/browserctl", "mcp"), ("/x/gesturectl", "mcp --areas simulator"))
        agents = (("/x/bin/claude", "--resume 1"), ("codex", "--no-daemon"), ("/x/agy", "acp"),
                  ("node", "/x/bin/gemini"),
                  ("/Applications/Orca.app/Contents/MacOS/Orca", ""),
                  ("/x/Orca Agents.app/Contents/MacOS/Orca Agents", ""))
        for command in (["--apply"], ["--one-server"], ["--undo", "one-server"], ["--undo", "apply"]):
            for program, words in clients + agents:
                home.running((program, words))
                name = "gemini" if program == "node" else Path(program).name
                self.stops(home, f"{name} runs (pid 100)", *command)
            home.running(("/x/browserctl", "daemon status"), ("/x/gesturectl", "list"))
            self.ok(home.run(*command))
        # Asked again right before every file of an agent.
        real = script.running
        for command, asked in ((["--apply"], 6), (["--undo", "apply"], 6)):
            count = []
            def running(mac):
                count.append(1)
                return real(mac)
            self.ok(home.call(*command, running=running))
            self.assertEqual(len(count), asked, command)  # Once for all, the app, four files.

    def test_a_full_disk(self) -> None:
        small = shutil.disk_usage("/")._replace(free=1000)
        home = self.new()
        before = home.tree()
        with mock.patch.object(script.shutil, "disk_usage", lambda _: small):
            self.stops(home, "MB are needed", "--apply", APP_ID=APP_ID)
        def full(at: Path):
            def copy(source, target):
                if source == at or at in target.parents or target.name.startswith(at.name + ".migrate"):
                    target.mkdir()
                    (target / "half").write_text("half")
                    raise script.Stop(f"Could not copy {source}: No space left on device")
                real(source, target)
            real = script.copy
            return copy
        done = home.call("--apply", copy=full(home.build))  # The first change.
        self.assertEqual(done.returncode, 1)
        self.assertIn("No space left", done.stderr)
        self.assertIn(f"{SCRIPT}", done.stderr)
        self.assertIn("--undo", done.stderr)
        self.assertEqual(home.tree(), before)  # Not even half a copy is left.
        self.ok(home.run("--undo", "apply"))
        self.ok(home.run("--apply"))
        with mock.patch.object(script.shutil, "disk_usage", lambda _: small):
            self.stops(home, "MB are needed", "--undo", "apply", APP_ID=APP_ID)
        installed = script.digest(home.app)
        done = home.call("--undo", "apply", copy=full(home.app))
        self.assertEqual(done.returncode, 1)
        self.assertIn("--undo", done.stderr)
        self.assertEqual(script.digest(home.app), installed)  # The old app was not there yet, so the new one stays.
        self.ok(home.run("--undo", "apply"))
        self.assertEqual(home.tree(), before)

    def test_a_second_apply_after_an_edit_has_its_own_copies(self) -> None:
        home = self.new()
        first = home.tree()
        self.ok(home.run("--apply"))
        settings = home.support / "GestureHub/browser.json"
        settings.write_text(json.dumps({"home": str(home.browserhub / "state"), "pin": "/edited", "language": "ko"}))
        home.file(home.build / "Contents/Resources/data", "3.0.1")
        edited = home.tree()
        self.ok(home.run("--apply"))
        self.assertEqual(json.loads(settings.read_text())["language"], "ko")
        self.assertEqual((home.app / "Contents/Resources/data").read_text(), "3.0.1")
        self.assertEqual(home.runs(), ["run-1", "run-2"])
        self.assertIn("Nothing was changed", self.ok(home.run("--apply")))
        said = self.ok(home.run("--undo", "apply"))
        self.assertIn("Another run of --apply is open: ~/Library/Application Support/GestureHub-migration/run-1.", said)
        self.assertEqual(home.tree(), edited)
        self.ok(home.run("--undo", "apply"))
        self.assertEqual(home.tree(), first)

    def test_one_server(self) -> None:
        home = self.new()
        self.stops(home, "--apply comes first", "--one-server")
        first, old = home.tree(), [home.servers(path) for path in home.agents()]
        self.ok(home.run("--apply"))
        applied, texts = home.tree(), [path.read_text() for path in home.agents()]
        self.ok(home.run("--one-server"))
        for path, before, text in zip(home.agents(), old, texts):
            for name in ("mac-cu", "browserhub"):
                before.pop(name, None)
            self.assertEqual(home.servers(path), before)  # Every key of gesturehub is still there.
            if path.suffix == ".toml":  # Only these lines are touched.
                gone = set(text.splitlines()) - set(path.read_text().splitlines())
                self.assertEqual(len(gone), 5, gone)
                self.assertIn("# about the next one", path.read_text())
        self.assertIn("Nothing was changed", self.ok(home.run("--one-server")))
        self.assertIn("Nothing was changed", self.ok(home.run("--apply")))  # It does not limit the one server again.
        config = home.home / ".claude.json"  # Claude Code writes its file every day.
        config.write_text(json.dumps({**json.loads(config.read_text()), "numStartups": 9}))
        self.stops(home, "--undo one-server", "--undo", "apply")
        self.ok(home.run("--undo", "one-server"))
        self.assertEqual(json.loads(config.read_text())["numStartups"], 9)
        self.assertEqual(home.servers(config), json.loads(texts[0])["mcpServers"])
        config.write_text(texts[0])
        os.utime(config, (applied["home/.claude.json"][3],) * 2)
        self.assertEqual(home.tree(), applied)
        for _ in range(2):  # The block of the owner pasted again.
            everything = home.tree(state=True)
            self.assertIn("No open run of --one-server", self.ok(home.run("--undo", "one-server")))
            self.assertEqual(home.tree(state=True), everything)
        self.ok(home.run("--undo", "apply"))
        self.assertEqual(home.tree().keys(), first.keys())

    def hint(self, home: Home, said: str) -> str:
        """Runs the command that the script printed, in the test home."""
        lines = [line for line in said.splitlines() if " --undo" in line]
        self.assertEqual(len(lines), 1, said)
        words = shlex.split(lines[0])
        self.assertEqual(words[:2], ["python3", str(SCRIPT)])
        return self.ok(home.run(*words[2:]))

    def test_an_undo_takes_back_only_the_run_it_names(self) -> None:
        home = self.new()
        first = home.tree()
        before = home.tree(state=True)
        done = home.run("--undo")
        self.assertEqual((done.returncode, home.tree(state=True)), (2, before))
        self.ok(home.run("--apply"))
        applied = home.tree()

        # The power goes, or Control-C comes, right after the state "undone" is on the disk.
        self.ok(home.run("--one-server"))
        real = script.sync
        def sync(path, *how):
            real(path, *how)
            if path.name == "manifest.json" and '"undone"' in path.read_text():
                raise KeyboardInterrupt
        done = home.call("--undo", "one-server", sync=sync)
        self.assertEqual(done.returncode, 1, done.stdout)
        self.assertIn("No open run of --one-server", self.hint(home, done.stderr))
        self.assertEqual(home.tree(), applied)

        # The second run ends before it has a list or a copy, and even before it has a folder.
        def write(run):
            raise KeyboardInterrupt
        def nothing(mac, command):
            raise KeyboardInterrupt
        for name, ends in (("new", staticmethod(nothing)), ("write", write)):
            with mock.patch.object(script.Run, name, ends):
                done = home.call("--one-server")
            self.assertEqual(done.returncode, 1, done.stdout)
            if name == "write":  # Every other command names the same way back.
                for command in ("--apply", "--one-server"):
                    self.stops(home, "--undo one-server", command)
                self.assertIn("(unknown, saving)", self.ok(home.run("--dry-run")))
            self.assertIn("No open run of --one-server", self.hint(home, done.stderr))
            self.assertEqual(home.tree(), applied)
        self.assertEqual(home.runs(), ["run-1", "run-2", "unfinished-3"])
        with mock.patch.object(script.Run, "write", write):
            home.call("--one-server")
        self.assertIn("Undone (--apply)", self.ok(home.run("--undo", "apply")))  # Past the one without a name.
        self.assertEqual(home.tree(), first)

        # Somebody else put every agent on the one server: no run, so nothing to take back.
        self.ok(home.run("--apply"))
        for path in home.agents():
            if path.suffix == ".toml":
                path.write_text('[mcp_servers.gesturehub]\ncommand = "/a/gesturectl"\nargs = ["mcp"]\n')
            else:
                one = {"command": "/a/gesturectl", "args": ["mcp"]}
                path.write_text(json.dumps({"mcpServers": {"gesturehub": one}}))
        before = home.tree(state=True)
        self.assertIn("Nothing was changed", self.ok(home.run("--one-server")))
        self.assertIn("No open run of --one-server", self.ok(home.run("--undo", "one-server")))
        self.assertEqual(home.tree(state=True), before)

    def test_one_server_needs_a_server_that_starts(self) -> None:
        entries = {".claude.json": '{"mcpServers": {"gesturehub": {"command": "/a/gesturectl"}, "mac-cu": '
                                   '{"command": "/a/mac-cu"}}}',
                   ".codex/config.toml": '[mcp_servers.gesturehub]\ncommand = "/a/gesturectl"\n',
                   ".gemini/config/mcp_config.json": '{"mcpServers": {"gesturehub": {"command": "/a/gesturectl", '
                                                     '"args": ["--areas", "simulator"]}}}'}
        home = self.new()
        self.ok(home.run("--apply"))
        for name, text in entries.items():
            path = home.home / name
            good = path.read_bytes()
            path.write_text(text)
            self.stops(home, f"~/{name}: 'gesturehub' does not start the server", "--one-server")
            path.write_bytes(good)
        self.ok(home.run("--one-server"))

    def test_undo_after_changes_by_hand(self) -> None:
        home = self.new()
        old = [home.servers(path) for path in home.agents()]
        self.ok(home.run("--apply"))
        def one_server(args: list[str]) -> None:
            for path in home.agents():
                if path.suffix == ".toml":
                    path.write_text(f"""model = "later"\n[mcp_servers.gesturehub]
command = {json.dumps(str(home.app / "Contents/MacOS/gesturectl"))}\nargs = {json.dumps(args)}
[mcp_servers.other]\ncommand = "other-server"\nenv = {{ API_TOKEN = "{SECRET}" }}""")
                    continue
                data = json.loads(path.read_text())
                data["mcpServers"].pop("mac-cu", None)
                data["mcpServers"]["gesturehub"]["args"] = args
                path.write_text(json.dumps(data))
        one_server(["mcp"])
        before = home.tree(state=True)
        self.assertIn("Nothing was changed", self.ok(home.run("--apply")))
        self.assertEqual(home.tree(state=True), before)
        one_server(["mcp", "--areas", "all"])
        toml = home.agents()[1]
        good = toml.read_text()
        toml.write_text(good + "\nbroken = [")  # Found before the first change.
        self.stops(home, "~/.codex/config.toml cannot be read or edited", "--undo", "apply")
        toml.write_text(good)
        said = self.ok(home.run("--undo", "apply"))
        for key in ("startup_timeout_sec", "env"):
            del old[1]["gesturehub"][key]  # Deleted by hand above, so it is not the script that brings it back.
        self.assertEqual([home.servers(path) for path in home.agents()], old)
        self.assertEqual(tomllib.loads(toml.read_text())["model"], "later")
        self.assertEqual(said.count("only what this run changed was put back"), 3)
        self.assertNotIn("already as before", said)

    def test_undo_names_what_it_moved_aside(self) -> None:
        home = self.new()
        self.ok(home.run("--apply"))
        store = home.home / f"Library/WebKit/{APP_ID}/WebsiteDataStore/11111111-0000-0000-0000-000000000000"
        (store / "Cookies/Cookies.binarycookies").write_text("a new sign-in")
        said = self.ok(home.run("--undo", "apply"))
        listed = said.partition("Not deleted")[2].partition("The undo does not bring back")[0].splitlines()
        places = {listed[i].strip(): listed[i + 1].partition("-> ")[2] for i in range(1, len(listed) - 1, 2)}
        kept = places[str(store).replace(str(home.home), "~")].replace("~", str(home.home))
        self.assertEqual((Path(kept) / "Cookies/Cookies.binarycookies").read_text(), "a new sign-in")
        self.assertEqual(len(places), len(list((home.state / "run-1/displaced").iterdir())))
        for words in ("sign-ins", "chrome://extensions", "plugins of Claude Code and Codex"):
            self.assertIn(words, said)

    def test_a_run_that_says_saving_is_never_deleted(self) -> None:
        home = self.new()
        self.ok(home.run("--apply"))
        record = home.state / "run-1/manifest.json"
        record.write_text(record.read_text().replace('"applied"', '"saving"'))  # What a power loss could leave.
        saved = script.digest(home.state / "run-1/saved")
        self.stops(home, "It can only go back", "--apply")
        self.assertIn("Undone", self.ok(home.run("--undo", "apply")))
        self.assertEqual(script.digest(home.state / "unfinished-1/saved"), saved)
        self.assertEqual(home.runs(), ["unfinished-1"])

    def test_nothing_is_deleted_that_the_run_did_not_make(self) -> None:
        home = self.new()
        for suffix in (".migrate-new", ".migrate-old"):
            for place in (home.app, home.home / ".claude.json"):
                rest = home.file(Path(f"{place}{suffix}") / "mine", "mine").parent
                self.stops(home, f"{place.name}{suffix} is there already", "--apply")
                shutil.rmtree(rest)
        self.ok(home.run("--apply"))
        for suffix in (".migrate-new", ".migrate-old"):
            home.file(Path(f"{home.app}{suffix}") / "mine", suffix)
        said = self.ok(home.run("--undo", "apply"))
        kept = sorted(path.read_text() for path in (home.state / "run-1/displaced").glob("*/mine"))
        self.assertEqual(kept, [".migrate-new", ".migrate-old"])
        self.assertIn("GestureHub.app.migrate-old\n", said)
        # One that appears after the check is not deleted either.
        self.ok(home.run("--apply"))
        self.ok(home.run("--undo", "apply"))
        real = script.Run.save
        for suffix in (".migrate-new", ".migrate-old"):
            mine = Path(f"{home.app}{suffix}") / "mine"
            def save(run, paths):
                real(run, paths)
                home.file(mine, "mine")
            with mock.patch.object(script.Run, "save", save):
                self.assertEqual(home.call("--apply").returncode, 1)
            self.assertEqual(mine.read_text(), "mine")
            self.ok(home.run("--undo", "apply"))

    def test_toml_forms(self) -> None:
        command = '[mcp_servers.mac-cu]\ncommand = "/a/mac-cu"\n'
        for text in ('[mcp_servers.mac-cu]\ncommand = "/a/mac-cu"  # mine\n',
                     '[ mcp_servers.mac-cu ]\ncommand = "/a/mac-cu"\n',
                     '[mcp_servers]\nmac-cu = { command = "/a/mac-cu" }\n',
                     command + '[mcp_servers.gesturehub]\ncommand = "/a/gesturectl"\nargs = [\n "mcp", # why\n]\n'):
            home = self.new()
            home.file(home.home / ".codex/config.toml", text)
            self.stops(home, "config.toml", "--apply")
        # A server without args, line ends of Windows, and a file that Codex wrote since.
        text = (command + '# "#" is no comment here\n[mcp_servers.gesturehub]\ncommand = "/a#/gesturectl"\n').replace(
            "\n", "\r\n")
        home = self.new()
        config = home.file(home.home / ".codex/config.toml", text)
        self.ok(home.run("--apply"))
        self.assertEqual(home.servers(config)["gesturehub"]["args"], ["--areas", "simulator"])
        self.assertEqual(config.read_bytes().count(b"\n"), config.read_bytes().count(b"\r\n"))
        config.write_bytes(config.read_bytes() + b'[later]\r\nx = 1\r\n')
        self.ok(home.run("--undo", "apply"))
        self.assertEqual(home.servers(config)["gesturehub"].get("args", []), [])
        self.assertEqual(home.servers(config)["mac-cu"]["command"], "/a/mac-cu")
        self.assertIn(b"[later]", config.read_bytes())
        self.assertEqual(config.read_bytes().count(b"\n"), config.read_bytes().count(b"\r\n"))
        self.ok(home.run("--apply"))
        config.write_bytes(text.encode() + b"[later]\r\n")
        self.ok(home.run("--undo", "apply"))
        self.assertEqual(config.read_bytes(), text.encode() + b"[later]\r\n")  # No args is the empty list already.

    def test_the_glow_hook_of_codex(self) -> None:
        home = self.new()
        path = home.home / ".codex/hooks.json"
        old = json.loads(path.read_text())
        self.ok(home.run("--apply"))
        now = json.loads(path.read_text())
        self.assertEqual(now["hooks"]["PostToolUse"][0].pop("matcher"),
                         "^mcp__(mac[-_]cu|gesturehub)__(act|get_app_state|browser|tutor)$")
        self.assertEqual(now, {**old, "hooks": {**old["hooks"], "PostToolUse": [
            {key: value for key, value in old["hooks"]["PostToolUse"][0].items() if key != "matcher"},
            *old["hooks"]["PostToolUse"][1:]]}})  # Nothing else, and no other place in the list.
        path.write_text(json.dumps({**json.loads(path.read_text()), "later": 1}))
        self.ok(home.run("--undo", "apply"))
        self.assertEqual(json.loads(path.read_text()), {**old, "later": 1})
        first = old["hooks"]["PostToolUse"][0]
        for hooks in ({}, {"PostToolUse": [first, first]}):  # None, and no single one.
            home.file(path, {"hooks": hooks})
            self.assertIn("Codex shows no glow", self.ok(home.run("--apply")))
            self.assertEqual(json.loads(path.read_text()), {"hooks": hooks})
            self.ok(home.run("--undo", "apply"))

    def test_the_copies_are_on_the_disk_before_the_first_change(self) -> None:
        home, events = self.new(), []
        real_sync, real_put, real_flush = fcntl.fcntl, script.put, script.flush
        def sync(fd, command, *rest):
            if command == fcntl.F_FULLFSYNC:
                record = home.state / "run-1/manifest.json"
                events.append("full sync, " + json.loads(record.read_text())["state"])
            return real_sync(fd, command, *rest)
        def flush(path):
            if path == home.state / "run-1":
                events.append("copies")
            real_flush(path)
        with mock.patch.object(script.fcntl, "fcntl", sync):
            self.ok(home.call("--apply", flush=flush,
                              put=lambda *all: (events.append("change"), real_put(*all))))
        before = events[:events.index("change")]
        self.assertIn("full sync, saved", before[before.index("copies"):])

    def test_a_link_as_target_stops(self) -> None:
        home = self.new()
        home.app.rename(home.root / "apps/Other.app")
        home.app.symlink_to("Other.app")
        self.stops(home, "GestureHub.app is a symbolic link", "--apply")
        home = self.new()
        home.file(home.root / "home/elsewhere.json", BROWSER_JSON.read_text().replace("/HOME", str(home.home)), 0o600)
        (home.support / "GestureHub/browser.json").symlink_to(home.home / "elsewhere.json")
        self.stops(home, "browser.json is a symbolic link", "--apply")
        # The settings of the agents: no link is followed, whether or not the file behind it needs a change.
        home, other = self.new(), "elsewhere"
        names = (".claude.json", ".codex/config.toml", ".codex/hooks.json", ".gemini/config/mcp_config.json")
        for commands in ((["--apply"],), (["--one-server"], ["--undo", "apply"]), (["--undo", "one-server"],)):
            for name in names:
                path = home.home / name
                path.rename(home.root / other)
                path.symlink_to(home.root / other)
                for command in commands:
                    self.stops(home, f"~/{name} is a symbolic link", *command)
                (home.root / other).rename(path)
            self.ok(home.run(*commands[0]))
        path.unlink()
        path.symlink_to(home.root / "nowhere")
        self.stops(home, f"~/{name} is a symbolic link", "--one-server")

    def test_missing_permissions_stop_before_the_first_change(self) -> None:
        home = self.new()
        hosts = home.support / "Google/Chrome/NativeMessagingHosts"
        cookie = next(home.home.glob("Library/WebKit/browserctl/WebsiteDataStore/1*/Cookies/*"))
        for place, mode, words in ((home.apps, 0o555, "No permission to change"),
                                   (hosts, 0o555, "No permission to change"), (cookie, 0o000, "Cannot read")):
            old = stat.S_IMODE(place.stat().st_mode)
            place.chmod(mode)
            try:
                done = home.run("--apply")
            finally:
                place.chmod(old)
            self.assertEqual(done.returncode, 1, done.stdout)
            self.assertIn(words, done.stderr)
            self.assertFalse(home.state.exists())
        self.ok(home.run("--apply"))
        home.apps.chmod(0o555)
        try:
            self.assertIn("No permission to change", home.run("--undo", "apply").stderr)
        finally:
            home.apps.chmod(0o755)

    def test_the_signature(self) -> None:
        home = self.new()
        remotesudo = home.apps / "RemoteSudo.app"
        def tool(whole=True, name=APP_ID, flags="0x10000(runtime)", team="AAAAAAAAAA", rights="<true/>", read=True):
            def codesign(*words):
                if "--verify" in words:
                    return whole, ""
                if "--entitlements" in words:
                    return True, f"<key>com.apple.security.automation.apple-events</key>\n\t{rights}"
                other = words[-1] == str(remotesudo)
                return read or other, f"Identifier={name}\nCodeDirectory v=20500 size=1 flags={flags} hashes=1\n" \
                                      f"TeamIdentifier={'AAAAAAAAAA' if other else team}\n"
            return codesign
        def check(**fault) -> str:
            with mock.patch.object(script, "codesign", tool(**fault)):
                return script.check_signature(home.build, remotesudo)
        self.assertIn("team AAAAAAAAAA, which RemoteSudo accepts", check())
        for fault, words in (({"whole": False}, "not signed"), ({"read": False}, "not signed"),
                             ({"team": "not set"}, "not signed"), ({"name": APP_ID + ".dev"}, "does not name"),
                             ({"flags": "0x0(none)"}, "hardened runtime"), ({"rights": "<false/>"}, "Apple events"),
                             ({"team": "BBBBBBBBBB"}, "BBBBBBBBBB, but RemoteSudo accepts team AAAAAAAAAA")):
            with self.subTest(fault), self.assertRaises(script.Stop) as stopped:
                check(**fault)
            self.assertIn(words, str(stopped.exception))
        # The real tool, with an ad-hoc signature.
        subprocess.run(["codesign", "-s", "-", str(home.build)], capture_output=True)
        with self.assertRaises(script.Stop):
            script.check_signature(home.build, remotesudo)

    def test_the_launcher_is_read_as_the_shell_reads_it(self) -> None:
        known = {"root": "/r 1", "HOME": "/h"}
        for text in ('"$root/state"', '"${HOME}/x"', "$HOME/x", "'/a/$HOME/x'", "'it'\"'\"'s'", '"a\\$b\\c"', "/a\\ b/한글"):
            told = subprocess.run(["/bin/sh", "-c", f"printf %s {text}"], capture_output=True, text=True, env=known)
            self.assertEqual(script.shell_word(text, known), told.stdout, text)
        for text in ("$(ls)", "`ls`", "${root:-x}", "$OTHER", "a b", "a;b"):
            with self.assertRaises((KeyError, ValueError), msg=text):
                script.shell_word(text, known)

    def test_the_real_process_list_is_read(self) -> None:
        mac = mock.Mock(processes_file=None, real=True)
        rows = {pid: (program, arguments) for pid, program, arguments in script.processes(mac)}
        self.assertIn("9-migrate.py", " ".join(rows[os.getpid()]))

    def test_asks_again_before_the_app_is_replaced(self) -> None:
        home = self.new()
        before = home.tree()
        real = script.Run.save
        def save(run, paths):
            real(run, paths)
            home.running((str(home.app / "Contents/MacOS/GestureHub"), "--menubar"))
        with mock.patch.object(script.Run, "save", save):
            done = home.call("--apply")
        self.assertEqual(done.returncode, 1)
        self.assertIn("started meanwhile", done.stderr)
        self.assertEqual(home.tree(), before)
        home.running()
        self.ok(home.run("--undo", "apply"))
        self.ok(home.run("--apply"))
        installed = script.digest(home.app)
        real_edit = script.edit
        def edit(mac, target, make):
            real_edit(mac, target, make)
            home.running((str(home.app / "Contents/MacOS/browserctl"), "--home /x daemon"))
        self.assertIn("started meanwhile", home.call("--undo", "apply", edit=edit).stderr)
        self.assertEqual(script.digest(home.app), installed)
        home.running()
        self.ok(home.run("--undo", "apply"))
        self.assertEqual(home.tree(), before)

    def test_stops_before_the_first_change(self) -> None:
        home = self.new()
        old = str(home.support / "mac-cu/mac-cu.app/Contents/MacOS/mac-cu")
        browserctl = str(home.browserhub / "releases/x/libexec/browserctl")
        for program, args, words in (
            (old, "--daemon", "mac-cu daemon"),
            (browserctl, "daemon", "BrowserHub daemon"),
            (browserctl, "remote serve", "remote serve"),
            (browserctl, "remote --hostname mac serve --port 1", "remote serve"),
            (browserctl, "--home /x y/z remote serve", "remote serve"),
            (browserctl, "--json daemon", "BrowserHub daemon"),
            (browserctl, "--home /x daemon --idle 5", "BrowserHub daemon"),
            (str(home.app / "Contents/MacOS/mac-cu"), "--log x --daemon", "mac-cu daemon"),
            (str(home.app / "Contents/Helpers/focus-overlay"), "--title x", "glow"),
            (str(home.app / "Contents/MacOS/GestureHub"), "--menubar", "Quit it"),
        ):
            home.running((program, args))
            self.stops(home, words, "--apply")
        other = home.home / "other home"
        home.file(home.support / "GestureHub/browser.json", {"home": str(other)}, 0o600)
        for held in (home.browserhub / "state/daemon.lock", home.browserhub / "state/remote-swiftail.lock",
                     home.support / "BrowserHub/remote-swiftail.lock", other / "daemon.lock"):
            home.file(held)
            with held.open("rb") as lock:
                fcntl.flock(lock, fcntl.LOCK_EX)
                self.stops(home, f"{held.name} is held", "--apply")
        before = os.getcwd()
        with socket.socket(socket.AF_UNIX) as server:
            os.chdir(home.support / "mac-cu")
            try:
                server.bind("daemon.sock")
            finally:
                os.chdir(before)
            server.listen()
            done = home.run("--apply")
            self.assertEqual(done.returncode, 1)
            self.assertIn("daemon socket answers", done.stderr)
        (home.support / "mac-cu/daemon.sock").unlink()

        home.remotesudo("rule com.example.browserctl rule")
        self.stops(home, "RemoteSudo 0.7.0 (70) does not know", "--apply")
        home.remotesudo(APP_ID)

        shutil.rmtree(home.build)
        self.stops(home, "No build", "--apply")
        self.assertFalse(home.state.exists())

    def test_stops_when_a_settings_file_cannot_be_edited(self) -> None:
        home = self.new()
        home.file(home.home / ".codex/config.toml", 'mcp_servers = { mac-cu = { command = "/a/mac-cu" } }\n')
        self.stops(home, "config.toml", "--apply")
        home = self.new()
        home.file(home.home / ".claude.json", f'{{"mcpServers": {{"x": "{SECRET}" BROKEN')
        self.stops(home, "could not be read", "--apply")

    def test_stops_when_a_saved_copy_is_missing(self) -> None:
        home = self.new()
        def quiet(*_):
            raise script.Stop("ends here")
        self.assertEqual(home.call("--apply", still_quiet=quiet).returncode, 1)  # All copies are saved.
        run = home.state / "run-1"
        saved = sorted((run / "saved").iterdir())
        shutil.rmtree(saved[0]) if saved[0].is_dir() else saved[0].unlink()
        self.stops(home, "is missing or changed", "--undo", "apply")
        (run / "manifest.json").unlink()  # The list is lost, the copies are not thrown away.
        self.stops(home, "is missing or damaged", "--apply")
        self.stops(home, "is missing or damaged", "--undo", "apply")

    def test_undo_keeps_what_changed_after_the_migration(self) -> None:
        home = self.new()
        config = home.home / ".claude.json"
        original = json.loads(config.read_text())
        self.ok(home.run("--apply"))
        later = json.loads(config.read_text())
        later["numStartups"] = 9
        config.write_text(json.dumps(later, indent=2))
        (home.support / "GestureHub/browser.json").write_text('{"added": 1}')
        said = self.ok(home.run("--undo", "apply"))
        self.assertIn("changed since; only what this run changed", said)
        now = json.loads(config.read_text())
        self.assertEqual(now["numStartups"], 9)
        self.assertEqual(now["mcpServers"], original["mcpServers"])
        # What undo replaced is kept, not deleted.
        kept = [p.read_text() for p in (home.state / "run-1/displaced").glob("*-browser.json")]
        self.assertEqual(kept, ['{"added": 1}'])


if __name__ == "__main__":
    if sys.argv[1:2] == ["--make"]:
        made = Home(Path(sys.argv[2]))
        print(f"--home {made.home} --applications {made.apps} --app {made.build} --processes {made.processes}")
        sys.exit(0)
    unittest.main(verbosity=2)
