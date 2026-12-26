#!/usr/bin/env python3
"""Move this Mac's local installation to the one GestureHub.app: docs/unified/PLAN.md, "Migration".

  scripts/migrate-local.py --dry-run      list every step of --apply and everything that stops it; change nothing
  scripts/migrate-local.py --apply        steps 1 to 6: save, check the saved copies, then change
  scripts/migrate-local.py --one-server   step 10, on a later day: the agents get the one server with every tool
  scripts/migrate-local.py --undo apply | --undo one-server
                                          take back the newest run of that command

No agent may run meanwhile, and no app or service that the script replaces: it names each one and stops. It never
stops a process, never turns a plugin on or off and never reads the permission database. It prints no value of a
settings file but the command paths that it changes. A run that was interrupted can only go back.

The saved copies are in <home>/Library/Application Support/GestureHub-migration (owner only). Keep them.
"""
from __future__ import annotations

import argparse
import contextlib
import fcntl
import hashlib
import json
import os
import plistlib
import pwd
import re
import shlex
import shutil
import socket
import stat
import subprocess
import sys
import time
from pathlib import Path

try:
    import tomllib
except ImportError:
    sys.exit("migrate-local.py needs Python 3.11 or newer.")

APP_ID = "dev.gesturehub.GestureHub"
NEW_TEMP, OLD_TEMP = ".migrate-new", ".migrate-old"
ONE_AREA = ["--areas", "simulator"]
GLOW_MATCHER = "^mcp__(mac[-_]cu|gesturehub)__(act|get_app_state|browser|tutor)$"
UNDO = f"python3 {shlex.quote(str(Path(__file__).resolve()))} --undo"


class Stop(Exception):
    """A reason to change nothing (more)."""


@contextlib.contextmanager
def middle(advice: str):
    """Around the changes: whatever ends them, the person reads how to go on."""
    try:
        yield
    except (Exception, KeyboardInterrupt) as reason:
        # The message of a parser can quote the file; its name is enough.
        said = reason if isinstance(reason, (Stop, OSError)) else type(reason).__name__
        raise Stop(f"{said}\n{advice}") from None


# --- the Mac, or the test folders that stand for it -----------------------------------------------------------------

class Mac:
    def __init__(self, args: argparse.Namespace):
        real_home = Path(pwd.getpwuid(os.getuid()).pw_dir)
        real_apps = Path("/Applications")
        if (args.home is None) != (args.applications is None):
            raise Stop("Give --home and --applications together, or neither.")
        self.home = Path(args.home).resolve() if args.home else real_home
        self.apps = Path(args.applications).resolve() if args.applications else real_apps
        real = [same(self.home, real_home), same(self.apps, real_apps)]
        if real[0] != real[1]:
            raise Stop("One folder is real and the other is not. Give two test folders, or neither.")
        self.real = real[0]
        if self.real and (args.processes or args.stop_after):
            raise Stop("--processes and --stop-after are for test folders only.")
        self.processes_file = args.processes
        self.countdown = args.stop_after
        self.build = Path(args.app or Path(__file__).resolve().parents[1] / "build/GestureHub.app").resolve()
        self.app = self.apps / "GestureHub.app"
        self.links = {name: self.app / "Contents/MacOS" / name for name in ("mac-cu", "browserctl", "gesturectl")}
        self.support = self.home / "Library/Application Support"
        self.browserhub = self.home / ".local/share/browserhub"
        self.state = self.support / "GestureHub-migration"

    def checkpoint(self) -> None:
        """Test only: end the process after N changes on disk, as a crash would."""
        if self.countdown:
            self.countdown -= 1
            if not self.countdown:
                sys.stdout.flush()
                os._exit(75)

    def show(self, path: object) -> str:
        return str(path).replace(str(self.home), "~")

    def inside(self, path: Path) -> Path:
        """In a test, no link may lead the script out of the test folders."""
        if not self.real:
            where = path.parent.resolve() / path.name
            if not any(where.is_relative_to(root) for root in (self.home, self.apps)):
                raise Stop(f"{path} leads out of the test folders.")
        return path


def same(first: Path, second: Path) -> bool:
    try:
        return first.samefile(second)
    except OSError:
        return first == second


# --- files ----------------------------------------------------------------------------------------------------------

def present(path: Path) -> bool:
    return path.is_symlink() or path.exists()


def digest(path: Path) -> str | None:
    """Names, types, modes, link targets and contents of a file, link or folder; None when nothing is there."""
    if not present(path):
        return None
    total = hashlib.sha256()

    def add(item: Path, name: str) -> None:
        info = item.lstat()
        if stat.S_ISLNK(info.st_mode):
            total.update(f"L {name} {os.readlink(item)}\0".encode())
        elif stat.S_ISDIR(info.st_mode):
            total.update(f"D {name} {stat.S_IMODE(info.st_mode):o}\0".encode())
            for child in sorted(os.listdir(item)):
                add(item / child, f"{name}/{child}")
        elif stat.S_ISREG(info.st_mode):
            with item.open("rb") as stream:
                content = hashlib.file_digest(stream, "sha256").hexdigest()
            total.update(f"F {name} {stat.S_IMODE(info.st_mode):o} {content}\0".encode())
        # Sockets and pipes belong to a running process; there is nothing to save.

    add(path, "")
    return total.hexdigest()


def remove(path: Path) -> None:
    if path.is_symlink() or path.is_file():
        path.unlink()
    elif path.is_dir():
        shutil.rmtree(path)


def copy(source: Path, target: Path) -> None:
    """ditto keeps modes, times, links and extended attributes. `target` must not exist."""
    if source.is_symlink():
        link(os.readlink(source), source.lstat().st_mode)(target)
        return
    done = subprocess.run(["/usr/bin/ditto", str(source), str(target)], capture_output=True, text=True)
    if done.returncode:
        raise Stop(f"Could not copy {source}: {done.stderr.strip()}")


def sync(path: Path, how: int = fcntl.F_FULLFSYNC) -> None:
    fd = os.open(path, os.O_RDONLY)
    try:
        fcntl.fcntl(fd, how) if how else os.fsync(fd)
    finally:
        os.close(fd)


def flush(path: Path) -> None:
    """Hands a file, or a folder with everything in it, to the disk."""
    if path.is_symlink():
        return
    if path.is_dir():
        for child in path.iterdir():
            flush(child)
    if path.is_dir() or path.is_file():
        sync(path, 0)


def size(path: Path) -> int:
    """The bytes of a file or folder. Every file is opened, so one that macOS does not let us read is found here."""
    if path.is_dir() and not path.is_symlink():
        return sum(size(child) for child in path.iterdir())
    if path.is_symlink() or not path.is_file():
        return 0
    with path.open("rb"):
        return path.stat().st_size


def beside(path: Path, suffix: str) -> Path:
    return path.with_name(path.name + suffix)


def build(mac: Mac, target: Path, make) -> Path:
    """The new item, complete, beside the target."""
    mac.inside(target)
    target.parent.mkdir(parents=True, exist_ok=True)
    new = beside(target, NEW_TEMP)
    if present(new):
        raise Stop(f"{mac.show(new)} appeared meanwhile.")
    try:
        make(new)
        flush(new)
    except BaseException:
        remove(new)  # A full disk gets its space back.
        raise
    mac.checkpoint()
    return new


def put(mac: Mac, target: Path, make, aside=None) -> None:
    """Builds the new item first. Only then the old one makes way: `aside` keeps it, otherwise it is removed."""
    old = beside(target, OLD_TEMP)
    new = build(mac, target, make)
    if aside and present(target):
        aside(target)
        mac.checkpoint()
    elif target.is_dir() and not target.is_symlink():
        target.rename(old)  # An item of that name that is not ours makes this fail.
        mac.checkpoint()
        os.replace(new, target)
        mac.checkpoint()
        return remove(old)
    os.replace(new, target)
    mac.checkpoint()


def edit(mac: Mac, target: Path, make_from) -> None:
    """Replaces a settings file. `make_from` gets the newest content and returns how to make the new file, or None
    when nothing is to do. A write in between starts it again."""
    for _ in range(3):
        content = read(target)
        make = make_from(content)
        if make is None:
            return
        new = build(mac, target, make)
        if read(target) == content:
            os.replace(new, target)
            mac.checkpoint()
            return
        remove(new)
        time.sleep(0.2)
    raise Stop(f"{mac.show(target)} changed three times while it was edited. Close the session that writes it.")


def write_file(content: bytes, mode: int):
    def make(path: Path) -> None:
        fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        with os.fdopen(fd, "wb") as stream:
            stream.write(content)
        os.chmod(path, mode)
    return make


def link(to: str, mode: int | None = None):
    def make(path: Path) -> None:
        path.symlink_to(to)
        if mode is not None:
            os.chmod(path, stat.S_IMODE(mode), follow_symlinks=False)
    return make


def read(path: Path) -> bytes | None:
    return path.read_bytes() if path.is_file() else None


# --- settings: only named keys change -------------------------------------------------------------------------------

def dump_json(data: object, like: bytes | None) -> bytes:
    """Writes with the indent and the last newline of the file it replaces."""
    indent = re.search(rb"\n([ \t]+)\S", like or b"")
    text = json.dumps(data, indent=indent.group(1).decode() if indent else 2, ensure_ascii=False)
    if like is None or like.endswith(b"\n"):
        text += "\n"
    return text.encode("utf-8", "surrogatepass")


def runs(entry: object, program: str) -> bool:
    return isinstance(entry, dict) and Path(str(entry.get("command", ""))).name == program


def differs(entry: dict, fields: dict) -> bool:
    """A server without `args` has an empty list."""
    return any((entry.get(field) or [] if field == "args" else entry.get(field)) != value
               for field, value in fields.items())


class Json:
    """An agent's JSON settings with `mcpServers`."""

    def servers(self, content: bytes) -> dict:
        found = json.loads(content).get("mcpServers")
        return found if isinstance(found, dict) else {}

    def change(self, content: bytes, changes: dict, saved: bytes = b"") -> bytes:
        """The content with other fields of some servers. None deletes a server; a missing one comes from `saved`."""
        data, servers, changed = json.loads(content), self.servers(content), False
        for name, fields in changes.items():
            if fields is None:
                del servers[name]
            elif name not in servers:
                servers[name] = self.servers(saved)[name]
            elif differs(servers[name], fields):
                servers[name].update(fields)
            else:
                continue
            changed = True
        return dump_json({**data, "mcpServers": servers}, content) if changed else content


class Toml:
    """Codex's config.toml. The standard library cannot write TOML, so only the lines of the change are touched, and
    the result must parse to the old content with exactly that change."""

    def servers(self, content: bytes) -> dict:
        return tomllib.loads(content.decode()).get("mcp_servers") or {}

    def change(self, content: bytes, changes: dict, saved: bytes = b"") -> bytes:
        lines, expected = content.decode().splitlines(keepends=True), tomllib.loads(content.decode())
        servers = expected.setdefault("mcp_servers", {})
        for name, fields in changes.items():
            if fields is None:
                del servers[name]
                own = self.tables(lines, name)
                lines = [line for number, line in enumerate(lines) if number not in own]
            elif name not in servers:  # It comes back at the end of the file, as its lines were.
                servers[name] = self.servers(saved)[name]
                old = saved.decode().splitlines(keepends=True)
                if lines and not lines[-1].endswith("\n"):
                    lines[-1] += "\n"
                lines += ["\n", *(old[number] for number in self.tables(old, name))]
            elif differs(servers[name], fields):
                for field, value in fields.items():
                    self.replace(lines, name, field, value)
                servers[name].update(fields)
        text = "".join(lines)
        if text == content.decode():
            return content
        if tomllib.loads(text) != expected:
            raise Stop("config.toml has a form that the script cannot edit safely. Change the entries by hand.")
        return text.encode()

    @staticmethod
    def tables(lines: list[str], server: str) -> list[int]:
        """The lines of a server's table and of the tables below it, without what stands before the next table."""
        own = re.compile(rf"\s*\[mcp_servers\.(\"{re.escape(server)}\"|{re.escape(server)})[.\]]")
        found, inside, last = [], False, -1
        for number, line in enumerate(lines):
            if line.lstrip().startswith("["):
                inside = bool(own.match(line))
                last = number if inside else last
            if inside and line.strip() and not line.lstrip().startswith("#"):
                found += range(last, number + 1)
                last = number + 1
        return found

    @staticmethod
    def replace(lines: list[str], server: str, field: str, value: object) -> None:
        header = re.compile(rf"\s*\[mcp_servers\.(\"{re.escape(server)}\"|{re.escape(server)})\]\s*(#.*)?$")
        start = next((i for i, line in enumerate(lines) if header.match(line.rstrip("\r\n"))), None)
        if start is None:
            raise Stop(f"config.toml has no [mcp_servers.{server}] table that the script can edit.")
        end = next((i for i in range(start + 1, len(lines)) if lines[i].lstrip().startswith("[")), len(lines))
        def new(like: str) -> str:  # TOML knows no surrogate pairs.
            return f"{field} = {json.dumps(value, ensure_ascii=False)}" + like[len(like.rstrip("\r\n")):]
        first = next((i for i in range(start + 1, end) if re.match(rf"\s*{field}\s*=", lines[i])), None)
        if first is None:
            lines.insert(start + 1, new(lines[start]))
            return
        for last in range(first, end):  # A list may take several lines.
            old = "".join(lines[first:last + 1])
            try:
                tomllib.loads(old)
            except tomllib.TOMLDecodeError:
                continue
            if "#" in re.sub(r""""(?:[^"\\]|\\.)*"|'[^']*'""", "", old):
                raise Stop(f"config.toml: {field} in [mcp_servers.{server}] has a comment that would be lost. "
                           "Move it to a line of its own above the table.")
            lines[first:last + 1] = [new(lines[last])]
            return
        raise Stop(f"config.toml: cannot read the value of {field} in [mcp_servers.{server}].")


def to_app(mac: Mac, agent: str, servers: dict) -> dict:
    """Step 4: the old name leads to the app, and `gesturehub` leaves the Mac tools to it."""
    changes = {}
    if runs(servers.get("mac-cu"), "mac-cu"):
        changes["mac-cu"] = {"command": str(mac.links["mac-cu"])}
        # Without a mac-cu entry (after --one-server) the one server has to list the Mac tools too.
        if runs(servers.get("gesturehub"), "gesturectl"):
            args = servers["gesturehub"].get("args") or []
            changes["gesturehub"] = {"args": args if "--areas" in args else [*args, *ONE_AREA]}
    return changes


def to_one_server(mac: Mac, agent: str, servers: dict) -> dict:
    """Step 10: `gesturehub` lists every tool, and the old names go."""
    if not runs(servers.get("gesturehub"), "gesturectl"):
        return {}
    args = list(servers["gesturehub"].get("args") or [])
    if "mcp" not in args:  # gesturectl prints its help then, and ends: no other server may go.
        raise Stop(f"~/{AGENTS[agent]}: 'gesturehub' does not start the server, because its args have no 'mcp'. "
                   "Correct the entry first.")
    at = next((i for i in range(len(args)) if args[i:i + 2] == ONE_AREA), None)
    if at is not None:
        del args[at:at + 2]
    changes = {"gesturehub": {"args": args}}
    if runs(servers.get("mac-cu"), "mac-cu"):
        changes["mac-cu"] = None
    if agent == "gemini" and runs(servers.get("browserhub"), "browserctl"):
        changes["browserhub"] = None  # Claude and Codex have it from a plugin, which the person turns off.
    return changes


class Agent:
    """The servers of one agent: how a run changes them, and how they go back when the agent wrote its file since."""

    def __init__(self, mac: Mac, name: str, command: str):
        self.mac, self.name = mac, name
        self.wish = {"apply": to_app, "one-server": to_one_server}[command]
        self.form = Toml() if name == "codex" else Json()

    def forward(self, content: bytes) -> bytes:
        return self.form.change(content, self.wish(self.mac, self.name, self.form.servers(content)))

    def back(self, content: bytes, saved: bytes) -> bytes:
        here, old, changes = self.form.servers(content), self.form.servers(saved), {}
        for name, fields in self.wish(self.mac, self.name, old).items():
            if name not in here:
                changes[name] = old[name]
            elif fields is not None:
                changes[name] = {field: old[name].get(field) or [] if field == "args" else old[name][field]
                                 for field in fields}
        return self.form.change(content, changes, saved)


class Glow:
    """The matcher of the one hook in Codex's hooks.json that shows the glow. Its place in the list stays, because
    Codex ties the person's trust of every hook to the place."""

    @staticmethod
    def entry(data: dict) -> dict | None:
        found = [entry for entry in (data.get("hooks") or {}).get("PostToolUse") or []
                 if any("focus.py" in str(hook.get("command")) for hook in entry.get("hooks") or [])]
        return found[0] if len(found) == 1 and len(found[0]["hooks"]) == 1 and "matcher" in found[0] else None

    def change(self, content: bytes, matcher: str) -> bytes:
        data = json.loads(content)
        entry = self.entry(data)
        if entry is None or entry.get("matcher") == matcher:
            return content
        entry["matcher"] = matcher
        return dump_json(data, content)

    def forward(self, content: bytes) -> bytes:
        return self.change(content, GLOW_MATCHER)

    def back(self, content: bytes, saved: bytes) -> bytes:
        return self.change(content, self.entry(json.loads(saved))["matcher"])


AGENTS = {"claude": ".claude.json", "codex": ".codex/config.toml", "gemini": ".gemini/config/mcp_config.json"}
CODEX_HOOKS = ".codex/hooks.json"
SHELL_WORD = re.compile(r"""'([^']*)'|"((?:[^"\\`]|\\.)*)"|((?:[^\s'"\\`;&|<>()]|\\.)+)""")


def shell_word(text: str, known: dict[str, str]) -> str:
    """One word as the shell reads it, with `known` as the only variables. Nothing runs."""
    def expand(match: re.Match) -> str:
        if match[1] is not None:
            return match[1]
        return known[match[2] or match[3] or ""]  # KeyError: another variable, or a command.
    result, at = "", 0
    while at < len(text):
        part = SHELL_WORD.match(text, at)
        if not part:
            raise ValueError("not one plain word")
        literal, double, bare = part.groups()
        if literal is not None:
            result += literal
        else:
            escaped = r"\\(.)" if double is None else r"\\([$`\"\\])"
            result += re.sub(escaped + r"|\$(?:\{(\w+)\}|(\w+)|)", expand, bare if double is None else double)
        at = part.end()
    return result


# --- steps ----------------------------------------------------------------------------------------------------------

class Step:
    """One place that is changed: how to see that it is done, and how to do it. `kind` names an agent's settings."""

    def __init__(self, number: int, title: str, path: Path, done, change, kind: str | None = None):
        self.number, self.title, self.path, self.done, self.change, self.kind = number, title, path, done, change, kind


class Plan:
    def __init__(self, mac: Mac, command: str = "apply"):
        self.mac, self.command = mac, command
        self.steps: list[Step] = []
        self.keep: list[Path] = []      # Saved in step 1 and not changed by this script.
        self.blockers: list[str] = []
        self.notes: list[str] = []
        self.blockers += links(mac, settings_files(mac))
        parts = {"apply": (self.install, self.settings, self.agents, self.glow, self.launcher, self.manifests,
                           self.webkit, self.saved_only),
                 "one-server": (self.agents, self.saved_only)}
        for part in parts[command]:
            try:
                part()
            except Stop as reason:
                self.blockers.append(str(reason))
            except (OSError, ValueError, KeyError, TypeError, AttributeError) as error:
                # The message of a parser can quote the file; its position is enough.
                where = f"line {error.lineno}" if hasattr(error, "lineno") else type(error).__name__
                self.blockers.append(f"Step part '{part.__name__}' could not be read: {where}.")

    def file_step(self, number: int, title: str, path: Path, forward, kind: str | None = None) -> None:
        """A step that rewrites a part of one file. A file that cannot be edited is found here."""
        def make_from(content: bytes | None):
            new = forward(content)
            return None if new == content else write_file(new, stat.S_IMODE(path.stat().st_mode))
        forward(read(path))
        self.steps.append(Step(number, title, path, lambda: forward(read(path)) == read(path),
                               lambda: edit(self.mac, path, make_from), kind))

    # Step 3: the local build, and the browser home and Chromium of the old launcher as settings of the app.
    def install(self) -> None:
        mac = self.mac
        self.steps.append(Step(
            3, f"Install the local build as {mac.show(mac.app)}", mac.app,
            lambda: digest(mac.build) is not None and digest(mac.app) == digest(mac.build),
            lambda: put(mac, mac.app, lambda new: copy(mac.build, new))))
        info = mac.build / "Contents/Info.plist"
        if not info.is_file():
            raise Stop(f"No build at {mac.show(mac.build)}. Run scripts/build-app.sh without --dev.")
        identifier = plistlib.loads(info.read_bytes()).get("CFBundleIdentifier")
        if identifier != APP_ID:
            raise Stop(f"The build has the identifier {identifier}; only {APP_ID} is installed.")
        programs = [f"MacOS/{name}" for name in ("GestureHub", *mac.links)] + ["Helpers/focus-overlay"]
        missing = [name for name in programs if not os.access(mac.build / "Contents" / name, os.X_OK)]
        if missing:
            raise Stop(f"The build lacks {', '.join(missing)} in Contents.")
        if mac.real:
            self.notes.append(check_signature(mac.build, mac.apps / "RemoteSudo.app"))

    def launcher_values(self) -> dict[str, str] | None:
        """The three exports of the BrowserHub launcher, as the shell would expand them."""
        mac = self.mac
        launcher = mac.browserhub / "bin/browserctl"
        if not launcher.is_file():
            return None
        text = launcher.read_text()
        values = {}
        for name in ("BROWSERHUB_HOME", "BROWSERHUB_AUTOMATED_CHROME"):
            line = re.search(rf"^export {name}=(.+)$", text, re.M)
            try:
                values[name] = shell_word(line[1].strip(), {"root": str(mac.browserhub), "HOME": str(mac.home)})
            except (TypeError, ValueError, KeyError):
                raise Stop(f"{mac.show(launcher)} does not set {name} in the known form.") from None
        backend = re.search(r"^export BROWSERHUB_DEFAULT_BACKEND=.*:-([a-z_]+)\}\"?$", text, re.M)
        if not backend:
            raise Stop(f"{mac.show(launcher)} does not set BROWSERHUB_DEFAULT_BACKEND in the known form.")
        values["BROWSERHUB_DEFAULT_BACKEND"] = backend.group(1)
        return values

    def settings(self) -> None:
        mac = self.mac
        values = self.launcher_values()
        if values is None:
            self.notes.append("No BrowserHub launcher: the app gets no browser home or Chromium, and no launcher step.")
            return
        home, pin = values["BROWSERHUB_HOME"], values["BROWSERHUB_AUTOMATED_CHROME"]
        if not os.access(pin, os.X_OK):
            raise Stop(f"The pinned Chromium of the launcher is missing: {mac.show(pin)}")
        if not os.path.isdir(home):
            raise Stop(f"The browser home of the launcher is missing: {mac.show(home)}")
        path = mac.support / "GestureHub/browser.json"  # BrowserSettings reads it, and wants it owner only.
        def result() -> bytes:
            content = read(path)
            data = json.loads(content) if content else {}
            if data.get("home") == home and data.get("pin") == pin:
                return content
            return dump_json({**data, "home": home, "pin": pin}, content)
        result()
        self.steps.append(Step(
            3, f"Import into {mac.show(path)}: home {mac.show(home)}, pin {mac.show(pin)}", path,
            lambda: result() == read(path) and stat.S_IMODE(path.stat().st_mode) == 0o600,
            lambda: put(mac, path, write_file(result(), 0o600))))

    # Step 4: the old names lead to the app. Step 10: they go.
    def agents(self) -> None:
        mac, one = self.mac, self.command == "one-server"
        if one and not os.access(mac.links["mac-cu"], os.X_OK):
            raise Stop("The new app is not installed. --apply comes first.")
        for agent, relative in AGENTS.items():
            path = mac.home / relative
            if not path.is_file():
                self.notes.append(f"No ~/{relative}: nothing to change for {agent}.")
                continue
            settings = Agent(mac, agent, self.command)
            servers = settings.form.servers(read(path))
            changes = settings.wish(mac, agent, servers)
            self.notes += [f"~/{relative}: '{name}' stays as it is." for name in ("mac-cu", "gesturehub")
                           if name not in changes and (name in servers or not one)]
            if changes:
                parts = [f"{name} ({', '.join(fields or ['goes'])})" for name, fields in changes.items()]
                self.file_step(10 if one else 4, f"~/{relative}: {', '.join(parts)}", path, settings.forward, agent)
        if one:
            return
        claude = read(mac.home / ".claude.json")
        projects = json.loads(claude).get("projects", {}) if claude else {}
        other = sum(1 for p in projects.values() if "mac-cu" in (p.get("mcpServers") or {}))
        if other:
            self.notes.append(f"{other} project(s) have their own 'mac-cu' entry in ~/.claude.json: not changed.")
        stray = mac.home / ".local/bin/browserctl"
        if stray.is_symlink() and os.readlink(stray) != str(mac.links["browserctl"]):
            self.notes.append(f"~/.local/bin/browserctl -> {mac.show(os.readlink(stray))}: an older copy with its own "
                              "browser home, not changed. Decide whether it goes.")

    def glow(self) -> None:
        path = self.mac.home / CODEX_HOOKS
        content = read(path)
        if content is None or Glow.entry(json.loads(content)) is None:
            self.notes.append("~/.codex/hooks.json has no single hook of its own that runs focus.py: Codex shows no "
                              "glow for the new names.")
            return
        self.file_step(4, "~/.codex/hooks.json: the glow hook also answers to the new names. Trust it again with "
                          "/hooks in Codex", path, Glow().forward, "glow")

    def launcher(self) -> None:
        mac = self.mac
        values = self.launcher_values()
        if values is None:
            return
        bin_link = mac.browserhub / "bin"
        if not bin_link.is_symlink():
            raise Stop(f"{mac.show(bin_link)} is not the link of the standalone installer.")
        folder = mac.browserhub / "releases/gesturehub"
        script = folder / "browserctl"
        pin = values["BROWSERHUB_AUTOMATED_CHROME"]
        content = (
            "#!/bin/sh\nset -eu\n"
            'root="$HOME/.local/share/browserhub"\n'
            'export BROWSERHUB_HOME="$root/state"\n'
            f"export BROWSERHUB_AUTOMATED_CHROME={shlex.quote(pin)}\n"
            'export BROWSERHUB_DEFAULT_BACKEND="${BROWSERHUB_DEFAULT_BACKEND:-'
            f'{values["BROWSERHUB_DEFAULT_BACKEND"]}}}"\n'
            f'exec {shlex.quote(str(mac.links["browserctl"]))} "$@"\n'
        ).encode()
        if values["BROWSERHUB_HOME"] != str(mac.browserhub / "state"):
            raise Stop("The launcher names another browser home than its own state folder.")

        def make(new: Path) -> None:
            new.mkdir(mode=0o700)
            write_file(content, 0o700)(new / "browserctl")

        self.steps.append(Step(
            4, f"New launcher {mac.show(script)} (same three variables, runs the app's browserctl)", folder,
            lambda: read(script) == content and os.access(script, os.X_OK),
            lambda: put(mac, folder, make)))
        self.steps.append(Step(
            4, f"Point {mac.show(bin_link)} to releases/gesturehub", bin_link,
            lambda: bin_link.is_symlink() and os.readlink(bin_link) == "releases/gesturehub",
            lambda: put(mac, bin_link, link("releases/gesturehub"))))

    # Step 5: Chrome starts the native hosts from the app. A host is known by the program it names, not by its name.
    def manifests(self) -> None:
        mac = self.mac
        old = {
            "/mac-cu/mac-cu.app/Contents/MacOS/mac-cu": "mac-cu",
            "/BrowserHub/bin/browserctl": "browserctl",
            "/.local/share/browserhub/bin/browserctl": "browserctl",
        }
        found = set()
        candidates = [*mac.support.glob("*/NativeMessagingHosts/*.json"),
                      *mac.support.glob("*/*/NativeMessagingHosts/*.json")]
        for path in sorted(candidates):
            try:
                program = str(json.loads(path.read_bytes()).get("path", ""))
            except (OSError, ValueError, AttributeError):
                continue  # Another program's file.
            name = next((n for end, n in old.items() if program.endswith(end)), None)
            name = name or next((n for n in ("mac-cu", "browserctl") if program == str(mac.links[n])), None)
            if name is None:
                continue
            found.add(name)
            target = str(mac.links[name])
            def forward(content: bytes, target: str = target) -> bytes:
                data = json.loads(content)
                return content if data["path"] == target else dump_json({**data, "path": target}, content)
            self.file_step(5, f"{mac.show(path)}: path -> {mac.show(target)}", path, forward)
        for name in {"mac-cu", "browserctl"} - found:
            self.notes.append(f"No native host manifest names the old {name}.")

    # Step 6: WebKit keeps the profiles outside the browser home, in a folder for each app.
    def webkit(self) -> None:
        mac = self.mac
        stores = mac.home / "Library/WebKit/browserctl/WebsiteDataStore"
        target = mac.home / f"Library/WebKit/{APP_ID}/WebsiteDataStore"
        sources = sorted(p for p in stores.glob("*") if p.is_dir() and not p.name.endswith((NEW_TEMP, OLD_TEMP)))
        for source in sources:
            into = target / source.name
            self.steps.append(Step(
                6, f"Copy WebKit store {source.name} to the folder of {APP_ID}", into,
                lambda into=into: into.is_dir(),
                lambda into=into, source=source: put(mac, into, lambda new: copy(source, new))))
        if not sources:
            self.notes.append("No WebKit store of browserctl: nothing to copy.")

    def saved_only(self) -> None:
        mac = self.mac
        claude, codex = mac.home / ".claude", mac.home / ".codex"
        # The plugin commands of the person change or delete these. Codex reads its marketplace from Claude's folder.
        paths = [claude / "settings.json", claude / "plugins/installed_plugins.json",
                 claude / "plugins/known_marketplaces.json", claude / "plugins/marketplaces/gesturehub",
                 claude / "plugins/cache/gesturehub", claude / "plugins/data/gesturehub-gesturehub",
                 codex / "config.toml", codex / "hooks.json",
                 *(codex / "plugins/cache" / name for name in ("gesturehub", "mac-pilot", "browserhub")),
                 mac.support / "mac-cu/mac-cu.app", mac.support / "mac-cu/chrome-extension",
                 mac.support / "BrowserHub/chrome-extension"]
        link = mac.browserhub / "bin"
        if link.is_symlink() and os.readlink(link) != "releases/gesturehub":
            paths += [link / "browserctl", link / "release.json"]
        for path in paths:
            path = path.parent.resolve() / path.name if path.parent.is_symlink() else path
            path = mac.inside(path.resolve() if path.is_symlink() else path)
            if all(step.path != path for step in self.steps):
                self.keep.append(path)

    def pending(self) -> list[Step]:
        return [step for step in self.steps if self.linked(step) or not step.done()]

    def linked(self, step: Step) -> bool:
        """A link where a real item belongs: the app, browser.json (the app refuses a link), a store."""
        return step.path.is_symlink() and step.path != self.mac.browserhub / "bin"

    def saved_paths(self, pending: list[Step]) -> list[tuple[Path, str | None, bool]]:
        """Step 1: every place of a step, and what is only kept. --undo puts back what this run changes."""
        places = [(step.path, step.kind, step in pending) for step in self.steps]
        return places + [(path, None, False) for path in self.keep]

    def barred(self, pending: list[Step]) -> list[str]:
        """Links in the wrong place, missing permissions and a full disk, before the first change."""
        mac = self.mac
        reasons = links(mac, [step.path for step in pending if self.linked(step)])
        for step in pending:
            reasons += unwritable(mac, step.path)
            reasons += [f"{mac.show(rest)} is there already. Look what it is, and move it away." for rest in
                        (beside(step.path, NEW_TEMP), beside(step.path, OLD_TEMP)) if present(rest)]
        needed = 0
        stores = mac.home / "Library/WebKit/browserctl/WebsiteDataStore"
        own = [mac.build, stores] if self.command == "apply" else []
        for path in [*own, *(path for path, _, _ in self.saved_paths(pending))]:
            try:
                needed += size(path)
            except OSError as error:
                reasons.append(f"Cannot read {mac.show(error.filename or path)}: {error.strerror}.")
        return reasons + no_room(mac, 2 * needed)


# --- what must be possible, what must be stopped, and what must be new enough ----------------------------------------

def settings_files(mac: Mac) -> list[Path]:
    return [mac.home / name for name in (*AGENTS.values(), CODEX_HOOKS)]


def links(mac: Mac, paths: list[Path]) -> list[str]:
    return [f"{mac.show(path)} is a symbolic link. Put the real file there first." for path in paths
            if path.is_symlink()]


def unwritable(mac: Mac, path: Path) -> list[str]:
    parent = path.parent
    while not present(parent):
        parent = parent.parent
    places = [parent] if path.is_symlink() or not path.exists() else [parent, path]
    return [f"No permission to change {mac.show(place)}." for place in places if not os.access(place, os.W_OK)]


def no_room(mac: Mac, needed: int) -> list[str]:
    return [f"The disk of {mac.show(folder)} has {free >> 20} MB free; {(needed >> 20) + 1} MB are needed."
            for folder in (mac.home, mac.apps) if (free := shutil.disk_usage(folder).free) < needed]


def codesign(*words: str) -> tuple[bool, str]:
    done = subprocess.run(["/usr/bin/codesign", *words], capture_output=True, text=True)
    return done.returncode == 0, done.stdout + done.stderr


def check_signature(app: Path, remotesudo_app: Path) -> str:
    """Stops on a build that would lose its permissions or be refused by RemoteSudo; else names the team."""
    def team(shown: str) -> str:
        found = re.search(r"^TeamIdentifier=(.+)$", shown, re.M)
        return found[1] if found else "not set"
    whole, _ = codesign("--verify", "--strict", "--deep", str(app))
    read_well, shown = codesign("-dv", str(app))
    if not whole or not read_well or team(shown) == "not set":
        raise Stop("The build is not signed with a certificate, so no permission would stay. "
                   "Run scripts/build-app.sh with a local certificate.")
    if not re.search(rf"^Identifier={re.escape(APP_ID)}$", shown, re.M):
        raise Stop(f"The signature of the build does not name {APP_ID}.")
    if not re.search(r"^CodeDirectory .*flags=0x[0-9a-f]+\([^)]*\bruntime\b", shown, re.M):
        raise Stop("The build has no hardened runtime.")
    _, rights = codesign("-d", "--entitlements", "-", "--xml", str(app))
    if not re.search(r"<key>com\.apple\.security\.automation\.apple-events</key>\s*<true\s*/>", rights):
        raise Stop("The build lacks the entitlement for Apple events, so it could not ask to control a browser.")
    if not remotesudo_app.exists():  # It accepts callers of its own team only.
        return f"The build is signed by team {team(shown)}."
    accepted = team(codesign("-dv", str(remotesudo_app))[1])
    if accepted != team(shown):
        raise Stop(f"The build is signed by team {team(shown)}, but RemoteSudo accepts team {accepted}.")
    return f"The build is signed by team {accepted}, which RemoteSudo accepts."


def processes(mac: Mac) -> list[tuple[int, str, str]]:
    """(pid, program, arguments). The arguments are never printed: they can hold a token."""
    if mac.processes_file:
        rows = [line.split("\t") for line in Path(mac.processes_file).read_text().splitlines() if line]
        return [(int(row[0]), row[1], " " + row[2] if len(row) > 2 and row[2] else "") for row in rows]
    if not mac.real:
        raise Stop("Test folders need --processes, so that no real process is judged.")
    def column(name: str) -> dict[int, str]:
        out = subprocess.run(["ps", "-axww", "-o", f"pid=,{name}="], capture_output=True, text=True, check=True).stdout
        rows = (line.split(None, 1) for line in out.splitlines())
        return {int(row[0]): row[1] for row in rows if len(row) > 1}
    programs, commands = column("comm"), column("command")
    def arguments(command: str, program: str) -> str:
        return command[len(program):] if command.startswith(program) else command.partition(" ")[2]
    return [(pid, program, arguments(commands.get(pid, ""), program)) for pid, program in programs.items()]


def accepts_connections(path: Path) -> bool:
    before = os.getcwd()
    client = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    try:
        client.settimeout(3)
        os.chdir(path.parent)  # A socket path has at most 103 bytes.
        client.connect(path.name)
        return True
    except OSError:
        return False
    finally:
        client.close()
        os.chdir(before)


def locked(path: Path) -> bool:
    if not path.is_file():
        return False
    with path.open("rb") as stream:
        try:
            fcntl.flock(stream, fcntl.LOCK_SH | fcntl.LOCK_NB)
        except BlockingIOError:
            return True
    return False


def browser_homes(mac: Mac) -> list[Path]:
    """Every browser home the script knows: of the launcher, of the older copy, and of the app's settings."""
    homes = [mac.browserhub / "state", mac.support / "BrowserHub"]
    with contextlib.suppress(OSError, ValueError, KeyError, TypeError):
        homes.append(Path(json.loads((mac.support / "GestureHub/browser.json").read_bytes())["home"]))
    return list(dict.fromkeys(homes))


AGENT_PROGRAMS = ("claude", "codex", "agy", "gemini", "Antigravity", "Orca", "Orca Agents", "orca-provider-exec")


def running(mac: Mac) -> list[str]:
    """Everything that must end before a change: the services, and whoever writes the files or starts a service."""
    blockers, sessions = [], {}
    app = str(mac.app / "Contents/MacOS/GestureHub")
    for pid, program, arguments in processes(mac):
        name, words = Path(program).name, arguments.split()
        if program == app:
            blockers.append(f"GestureHub runs from {mac.show(mac.app)} (pid {pid}). Quit it.")
        elif name == "mac-cu" and "--daemon" in words:
            blockers.append(f"The mac-cu daemon runs (pid {pid}). Quit it from its menu bar item.")
        elif name == "browserctl" and {"remote", "serve"} <= set(words):
            blockers.append(f"'browserctl remote serve' runs (pid {pid}). Stop it with Control-C in its terminal.")
        elif name == "browserctl" and "daemon" in words and not {"stop", "status"} & set(words):
            blockers.append(f"A BrowserHub daemon runs (pid {pid}). Stop it with 'browserctl daemon stop'.")
        elif name == "focus-overlay":
            blockers.append(f"The glow of an agent's window is on the screen (pid {pid}). End that agent's turn.")
        elif name in ("mac-cu", "browserctl", "gesturectl") and (not words or "mcp" in words):
            sessions.setdefault(f"The tool client {name}", []).append(pid)
        elif name in AGENT_PROGRAMS or name == "node" and any(Path(word).name == "gemini" for word in words):
            sessions.setdefault("gemini" if name == "node" else name, []).append(pid)
    for name, pids in sorted(sessions.items()):
        blockers.append(f"{name} runs (pid {', '.join(map(str, pids))}). End every agent session, and quit Orca.")
    if accepts_connections(mac.support / "mac-cu/daemon.sock"):
        blockers.append("The mac-cu daemon socket answers. Quit mac-cu.")
    for home in browser_homes(mac):
        for name, holder in (("daemon.lock", "the browser daemon"), ("remote-swiftail.lock", "'remote serve'")):
            if locked(home / name):
                blockers.append(f"{mac.show(home / name)} is held. Stop {holder} of that home.")
    return blockers


def still_quiet(mac: Mac, path: Path, kind: str | None) -> None:
    """Asked again right before the app or an agent's file is replaced."""
    if (path == mac.app or kind) and (blockers := running(mac)):
        raise Stop("Something started meanwhile.\n" + "\n".join(f"  - {line}" for line in blockers))


def remotesudo(mac: Mac) -> tuple[list[str], list[str]]:
    """Its rules must name the app. No version number is known for that, so the installed binary itself is asked."""
    app, version = mac.apps / "RemoteSudo.app", "?"
    if not app.exists():
        return [], ["RemoteSudo is not installed: the Mac dialog approves."]
    with contextlib.suppress(OSError, ValueError):
        info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
        version = f"{info.get('CFBundleShortVersionString')} ({info.get('CFBundleVersion')})"
        if APP_ID.encode() in (app / "Contents/MacOS/RemoteSudo").read_bytes():
            return [], []
    return [f"RemoteSudo {version} does not know {APP_ID}. Install the version with that rule, and reopen it."], []


# --- the saved copies -----------------------------------------------------------------------------------------------

class Run:
    """One migration: the list of what was saved, from before the first change until it is undone."""

    def __init__(self, mac: Mac, folder: Path, data: dict):
        self.mac, self.folder, self.data = mac, folder, data

    @staticmethod
    def open(mac: Mac) -> list[Run]:
        """The runs that are not undone, the newest first."""
        runs = []
        for folder in sorted(mac.state.glob("run-*"), key=lambda p: int(p.name[4:]), reverse=True):
            record = folder / "manifest.json"
            try:
                data = json.loads(record.read_text())
                data["command"], data["state"], data["items"], data["created"]
            except (OSError, ValueError, KeyError, TypeError):
                # A run that just began has no copies yet. With copies, never treat it as not begun.
                if record.exists() or (folder / "saved").exists():
                    raise Stop(f"{mac.show(record)} is missing or damaged, so the saved copies beside it cannot be "
                               "used. Nothing was changed. Put them back by hand.") from None
                data = {"command": None, "state": "saving", "items": [], "created": []}
            if data["state"] != "undone":
                runs.append(Run(mac, folder, data))
        return runs

    @staticmethod
    def new(mac: Mac, command: str) -> Run:
        mac.state.mkdir(mode=0o700, parents=True, exist_ok=True)
        number = 1 + max((int(p.name.rpartition("-")[2]) for p in mac.state.glob("*-[0-9]*")), default=0)
        folder = mac.state / f"run-{number}"
        folder.mkdir(mode=0o700)
        run = Run(mac, folder, {"command": command, "state": "saving", "items": [], "created": []})
        run.write()
        return run

    def leave(self) -> None:
        """It says that it ended before the first change. Its copies are still never deleted by this script."""
        kept = self.folder.rename(self.folder.with_name("unfinished-" + self.folder.name[4:]))
        print(f"Undone: this run ended before its first change. Its folder stays as {self.mac.show(kept)}.")

    def write(self) -> None:
        """On the disk, with everything written before it, when this returns: also after a power loss."""
        record = self.folder / "manifest.json"
        new = beside(record, NEW_TEMP)
        remove(new)
        write_file(json.dumps(self.data, indent=2).encode(), 0o600)(new)
        os.replace(new, record)
        for place in (record, self.folder, self.folder.parent):
            sync(place)

    def state(self, value: str) -> None:
        self.data["state"] = value
        self.write()
        self.mac.checkpoint()

    def save(self, paths: list[tuple[Path, str | None, bool]]) -> None:
        """The list goes to the disk after the copies, and before the first change."""
        mac = self.mac
        (self.folder / "saved").mkdir(mode=0o700)
        for path, kind, restore in paths:
            item = {"path": str(path), "kind": kind, "restore": restore, "digest": digest(path),
                    "link": os.readlink(path) if path.is_symlink() else None, "copy": None,
                    "mode": path.lstat().st_mode if path.is_symlink() else None}
            if item["digest"] is not None and item["link"] is None:
                item["copy"] = f"saved/{len(self.data['items']):02d}"
                copy(path, self.folder / item["copy"])
                mac.checkpoint()
            if restore:
                parent = path.parent
                while not present(parent):
                    if str(parent) not in self.data["created"]:
                        self.data["created"].append(str(parent))
                    parent = parent.parent
            self.data["items"].append(item)
        self.verify()
        flush(self.folder)
        self.state("saved")

    def verify(self) -> None:
        for item in self.data["items"]:
            if item["copy"] and digest(self.folder / item["copy"]) != item["digest"]:
                raise Stop(f"The saved copy of {self.mac.show(item['path'])} is missing or changed "
                           f"({self.mac.show(self.folder / item['copy'])}). Nothing was changed by this command.")

    def changed_items(self) -> list[tuple[int, dict]]:
        return [(number, item) for number, item in enumerate(self.data["items"]) if item["restore"]]

    def aside(self, number: int):
        """Undo deletes nothing: what it replaces is kept here, under the number of its item."""
        def move(path: Path, content: bytes | None = None) -> None:
            folder = self.folder / "displaced"
            folder.mkdir(mode=0o700, exist_ok=True)
            again = len(list(folder.glob(f"{number:02d}*")))
            to = folder / (f"{number:02d}" + (f".{again}" if again else "") + f"-{path.name}")
            shutil.move(path, to) if content is None else to.write_bytes(content)
        return move

    def settings(self, item: dict) -> tuple[Path, bytes | None]:
        """A settings file of an agent, and its saved content when only this run's change goes back."""
        path = Path(item["path"])
        if not item["kind"] or not path.is_file():
            return path, None
        return path, (self.folder / item["copy"]).read_bytes()

    def form(self, item: dict) -> Agent | Glow:
        return Glow() if item["kind"] == "glow" else Agent(self.mac, item["kind"], self.data["command"])

    def barred(self) -> list[str]:
        """What stops the undo, found before its first change."""
        mac, needed = self.mac, 0
        reasons = links(mac, settings_files(mac))
        for _, item in self.changed_items():
            path, saved = self.settings(item)
            reasons += unwritable(mac, path)
            needed += size(self.folder / item["copy"]) if item["copy"] else 0
            if saved is not None:
                try:
                    self.form(item).back(path.read_bytes(), saved)
                except (Stop, OSError, ValueError, KeyError, TypeError, AttributeError):
                    reasons.append(f"{mac.show(path)} cannot be read or edited. Repair it, or move it away: then the "
                                   "saved copy takes its place.")
        return reasons + no_room(mac, needed)

    def restore(self, number: int, item: dict) -> str | None:
        mac, (path, saved) = self.mac, self.settings(item)
        mac.inside(path)
        for rest in (beside(path, NEW_TEMP), beside(path, OLD_TEMP)):
            if present(rest):  # Of the interrupted run, or not ours at all.
                self.aside(number)(rest)
                mac.checkpoint()
        if digest(path) == item["digest"]:
            return None
        original = self.folder / item["copy"] if item["copy"] else None
        if saved is not None:
            settings, said = self.form(item), []
            untouched = settings.forward(saved)
            def make_from(content: bytes | None):
                if content is None or content == untouched:
                    said[:] = ["put back"]
                    return lambda new: copy(original, new)
                reverted = settings.back(content, saved)  # Keeps what the agent wrote since.
                if reverted == content:
                    said[:] = ["changed since; what this run changed is already as before"]
                    return None
                said[:] = ["changed since; only what this run changed was put back"]
                self.aside(number)(path, content)
                return write_file(reverted, stat.S_IMODE(path.stat().st_mode))
            edit(mac, path, make_from)
            return f"{mac.show(path)}: {said[0]}"
        if item["link"] is not None:
            put(mac, path, link(item["link"], item["mode"]), self.aside(number))
        elif original:
            put(mac, path, lambda new: copy(original, new), self.aside(number))
        else:
            self.aside(number)(path)
            return f"{mac.show(path)}: moved away (it was not there before)"
        return f"{mac.show(path)}: put back"

    def report(self) -> None:
        """What the undo left for the person."""
        mac, items = self.mac, self.data["items"]
        kept = sorted((self.folder / "displaced").glob("*"))
        if kept:
            print("\nNot deleted. This is what was in each place before the undo:")
            for path in kept:
                place = Path(items[int(path.name[:2])]["path"]).with_name(path.name.partition("-")[2])
                print(f"  {mac.show(place)}\n    -> {mac.show(path)}")
        print("\nThe undo does not bring back:\n"
              "  - web sign-ins made in the new app with WebKit. They are in the WebKit stores named above, if any.\n"
              "  - the extensions in Chrome. Reload each one at chrome://extensions.\n"
              "  - the trust of a changed hook in Codex. Look at /hooks there.\n"
              "  - the plugins of Claude Code and Codex. Set them back with their own commands. Copies from before:")
        for item in items:
            if item["copy"] and "/plugins/" in item["path"]:
                print(f"      {mac.show(item['path'])}\n        -> {mac.show(self.folder / item['copy'])}")


# --- the three commands ---------------------------------------------------------------------------------------------

def preflight(mac: Mac, plan: Plan) -> tuple[list[str], list[str]]:
    blockers, notes = list(plan.blockers), list(plan.notes)
    try:
        blockers += plan.barred(plan.pending())
    except (OSError, ValueError, Stop) as error:
        blockers.append(str(error) if isinstance(error, (OSError, Stop)) else type(error).__name__)
    blockers += running(mac)
    if plan.command == "apply":
        found = remotesudo(mac)
        blockers += found[0]
        notes += found[1]
    return list(dict.fromkeys(blockers)), notes


def dry_run(mac: Mac) -> int:
    plan = Plan(mac)
    blockers, notes = preflight(mac, plan)
    print(f"Dry run: home {mac.home if not mac.real else '~'}, applications {mac.apps}. Nothing is changed.\n")
    print(f"Step 1  Save into {mac.show(mac.state)}:")
    for path, _, restore in plan.saved_paths(plan.steps):
        mark = "" if present(path) else "  (not there)"
        print(f"          {mac.show(path)}{'' if restore else '  [kept, not changed]'}{mark}")
    print("Step 2  Agents, old daemons and 'remote serve' must be stopped (checked before the first change).")
    for step in plan.steps:
        print(f"Step {step.number}  [{'done' if step.done() else 'will change'}] {step.title}")
    print("\nBy hand, not by this script: step 7 (plugin), 8 (permissions), 9 (checks).")
    for run in Run.open(mac):
        print(f"A run is open: {mac.show(run.folder)} ({run.data['command'] or 'unknown'}, {run.data['state']}).")
    for title, lines in (("--apply would stop now", blockers), ("Notes", notes)):
        if lines:
            print(f"\n{title}:")
            print("\n".join(f"  - {line}" for line in lines))
    return 0


def go(mac: Mac, command: str) -> int:
    """--apply and --one-server."""
    newest = next(iter(Run.open(mac)), None)
    if newest and newest.data["state"] != "applied":
        # Without a name it changed nothing: --undo one-server sets it aside and leaves an older --apply alone.
        name = newest.data["command"] or "one-server"
        raise Stop(f"{mac.show(newest.folder)} was interrupted ({newest.data['state']}). It can only go back. Nothing "
                   f"was changed now.\n  {UNDO} {name}")
    plan = Plan(mac, command)
    pending = [] if plan.blockers else plan.pending()
    if not plan.blockers and not pending:
        print("Already as it should be. Nothing was changed.")
        return 0
    blockers, notes = preflight(mac, plan)
    for line in notes:
        print(f"note: {line}")
    if blockers:
        raise Stop("Nothing was changed.\n" + "\n".join(f"  - {line}" for line in blockers))
    with middle(f"This run is not complete. Go back with:\n  {UNDO} {command}"):
        run = Run.new(mac, command)
        run.save(plan.saved_paths(pending))
        print(f"Saved copies are in {mac.show(run.folder)}.")
        for step in pending:
            still_quiet(mac, step.path, step.kind)
            step.change()
            mac.checkpoint()
            if not step.done():
                raise Stop(f"Step {step.number} did not take effect: {step.title}.")
            print(f"step {step.number}: {step.title}")
        run.state("applied")
    print(f"\nDone. The plugins, permissions and checks are next. To go back:\n  {UNDO} {command}")
    return 0


def undo(mac: Mac, command: str) -> int:
    runs = Run.open(mac)
    while runs and not runs[0].data["command"]:  # It ended before it had a name or a copy.
        runs.pop(0).leave()
    named = [run for run in runs if run.data["command"] == command]
    if not named:
        print(f"No open run of --{command}: nothing to undo.")
        return 0
    run, first = runs[0], runs[0].data["command"]
    if first != command:
        raise Stop(f"{mac.show(run.folder)} (--{first}) is newer and goes back first. Nothing was changed.\n"
                   f"  {UNDO} {first}")
    if run.data["state"] == "saving":
        run.leave()
    else:
        blockers = running(mac) + run.barred()
        if blockers:
            raise Stop("Nothing was changed.\n" + "\n".join(f"  - {line}" for line in blockers))
        run.verify()
        with middle(f"The undo is not complete. Go on with:\n  {UNDO} {command}"):
            run.state("undoing")
            for number, item in reversed(run.changed_items()):
                still_quiet(mac, Path(item["path"]), item["kind"])
                said = run.restore(number, item)
                mac.checkpoint()
                if said:
                    print(said)
            for folder in sorted(run.data["created"], key=len, reverse=True):
                path = Path(folder)
                if path.is_dir() and not any(path.iterdir()):
                    path.rmdir()
            run.state("undone")
        run.report()
        print(f"\nUndone (--{command}). The saved copies stay in {mac.show(run.folder)}.")
    if named[1:]:
        print(f"Another run of --{command} is open: {mac.show(named[1].folder)}. To take it back too:\n"
              f"  {UNDO} {command}")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter,
                                     allow_abbrev=False)
    action = parser.add_mutually_exclusive_group()
    action.add_argument("--dry-run", action="store_true", help="list every step; change nothing")
    action.add_argument("--apply", action="store_true", help="do steps 1 to 6 of the migration")
    action.add_argument("--one-server", action="store_true", help="do step 10: one server for every tool")
    action.add_argument("--undo", choices=("apply", "one-server"), help="take back the newest run of that command")
    parser.add_argument("--home", help="a test home folder (with --applications)")
    parser.add_argument("--applications", help="a test application folder (with --home)")
    parser.add_argument("--app", help="the built app to install (default: build/GestureHub.app of this checkout)")
    parser.add_argument("--processes", help="test only: a file with 'pid<TAB>program<TAB>arguments' lines")
    parser.add_argument("--stop-after", type=int, help="test only: end after this many changes, as a crash would")
    args = parser.parse_args()
    try:
        mac = Mac(args)
        if not (args.dry_run or args.apply or args.one_server or args.undo):
            raise Stop(f"Nothing was done. Say what you want: --dry-run only lists; --apply changes {mac.home} and "
                       f"{mac.apps}; --undo apply goes back.")
        os.umask(0o077)
        if args.dry_run:
            return dry_run(mac)
        return undo(mac, args.undo) if args.undo else go(mac, "apply" if args.apply else "one-server")
    except (Stop, OSError) as reason:
        more = "" if isinstance(reason, Stop) else ". Nothing was changed by this command."
        print(f"Stopped: {reason}{more}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
