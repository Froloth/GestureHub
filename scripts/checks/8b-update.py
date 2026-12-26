"""Stage 8b: chromium_runtime.py --update against install-standalone.py --update-runtime.

Usage: 8b-update.py <folder with chromium_runtime.py>
Runs both in a scratch HOME. Only the external tools are stubs (download, disk image, signature), so nothing is
downloaded and no real installation is touched.
"""

import contextlib
import fcntl
import hashlib
import importlib.util
import io
import json
import os
import platform
import plistlib
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

sys.dont_write_bytecode = True
CHECKOUT = Path(__file__).resolve().parents[2]
SCRIPTS = Path(sys.argv[1]).resolve()
OLD, NEW = "159.0.8154.58-1.1", "160.0.8200.10-1.1"


def load(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    sys.modules[name] = module
    spec.loader.exec_module(module)
    return module


runtime = load("chromium_runtime", SCRIPTS / "chromium_runtime.py")
standalone = load("install_standalone", CHECKOUT / "Imported/BrowserHub/scripts/install-standalone.py")
latest, damaged = OLD, False


def make_chromium(app, tag):
    binary = app / "Contents/MacOS/Chromium"
    binary.parent.mkdir(parents=True)
    binary.write_text(f"#!/bin/sh\necho {tag}\n")
    binary.chmod(0o755)
    info = dict(CFBundleIdentifier=runtime.IDENTIFIER, CFBundleExecutable="Chromium",
                CFBundleShortVersionString=tag.split("-")[0])
    (app / "Contents/Info.plist").write_bytes(plistlib.dumps(info))
    return binary


def tools(*command, timeout=90):
    """Stands for runtime.run: the external tools."""
    name = Path(command[0]).name
    if name == "curl":
        target, url = Path(command[command.index("--output") + 1]), command[-1]
        image = f"image {latest}".encode()
        if url != runtime.LATEST:
            target.write_bytes(image.upper() if damaged else image)
            return
        asset = f"ungoogled-chromium_{latest}_{platform.machine()}-macos.dmg"
        target.write_text(json.dumps(dict(tag_name=latest, draft=False, prerelease=False, assets=[dict(
            name=asset, size=len(image), digest="sha256:" + hashlib.sha256(image).hexdigest(),
            browser_download_url=f"https://github.com/{runtime.REPO}/releases/download/{latest}/{asset}")])))
    elif "attach" in command:
        make_chromium(next(Path(part) for part in command if Path(part).name == "mount") / "Chromium.app", latest)
    elif name == "ditto":
        shutil.copytree(command[1], command[2])
    else:
        assert name in ("lipo", "codesign", "spctl", "xattr"), command


runtime.run = tools


def tree(folder):
    result = {}
    for path in sorted(folder.rglob("*")):
        data = os.readlink(path) if path.is_symlink() else path.read_bytes() if path.is_file() else None
        result[str(path.relative_to(folder))] = (oct(path.lstat().st_mode), data)
    return result


def call(function, *arguments):
    out, err = io.StringIO(), io.StringIO()
    with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
        code = function(*arguments)
    return code, out.getvalue(), err.getvalue()


def replace_release(root, change):
    """Make a changed copy of the active release and activate it. change(info) returns the launcher for the new ID."""
    prior = root / os.readlink(root / "bin")
    info = json.loads((prior / "release.json").read_bytes())
    launcher = change(info)
    record = json.dumps(info, sort_keys=True).encode()
    name = hashlib.sha256(record).hexdigest()
    release = root / "releases" / name
    shutil.copytree(prior, release)
    (release / "release.json").write_bytes(record)
    (release / "browserctl").write_text(launcher(name))
    (root / "bin").unlink()
    (root / "bin").symlink_to(Path("releases") / name)
    return name


def with_default(default):
    """A release with another default backend. None: a record from before that key; its launcher says required."""
    def change(info):
        info["default_backend"] = default
        if default is None:
            del info["default_backend"]
        return lambda name: standalone.wrapper(info["chromium"], name, default or "required")
    return change


def same_update(root, first):
    """Both commands on the same installation. Returns the new release ID."""
    before = root.parent / "before"
    shutil.copytree(root, before, symlinks=True)
    expected = install_standalone("--update-runtime")
    wanted = tree(root)
    shutil.rmtree(root)
    before.rename(root)
    code, out, err = call(runtime.main, ["--update"])
    assert code == 0, err
    assert json.loads(out) == expected and expected["previous"] == first != expected["active"], (out, expected)
    assert tree(root) == wanted, "the result differs from install-standalone.py --update-runtime"
    info = standalone.check(root / "bin", expected["active"])
    assert info["runtime_tag"] == NEW and NEW in subprocess.check_output([info["chromium"]], text=True)
    return expected["active"]


class ClosedOutput(io.StringIO):
    def write(self, text):
        raise OSError("closed output")


def install_standalone(*arguments):
    sys.argv = ["install-standalone.py", *map(str, arguments)]
    return json.loads(call(standalone.main)[1])


def refused(root, reason):
    before = tree(root)
    code, out, err = call(runtime.main, ["--update"])
    assert code == 1 and not out and reason in err, (reason, code, out, err)
    assert tree(root) == before, f"{reason}: the installation changed"


# Each script must turn bytecode off by itself. This process and its caller must not do it for them.
clean = {key: value for key, value in os.environ.items() if not key.startswith("PYTHON")}
for script in ("chromium_runtime.py", "provision-chromium.py"):
    probe = "import runpy, sys; runpy.run_path(sys.argv[1]); sys.exit(not sys.dont_write_bytecode)"
    assert not subprocess.run([sys.executable, "-c", probe, SCRIPTS / script], env=clean).returncode, \
        f"{script} lets Python write bytecode"

# A short path: install-standalone.py limits the length of the socket path.
with tempfile.TemporaryDirectory(prefix="8b.", dir="/tmp") as scratch:
    home = Path(scratch).resolve() / "home"
    home.mkdir()
    os.environ["HOME"] = str(home)
    root = home / ".local/share/browserhub"
    cli = home / "browserctl"
    cli.write_text("#!/bin/sh\n")
    cli.chmod(0o755)
    checksum = hashlib.sha256(cli.read_bytes()).hexdigest()
    first = install_standalone("--binary", cli, "--sha256", checksum, "--managed")["active"]

    latest, damaged = NEW, True
    refused(root, "Runtime SHA-256 mismatch")
    damaged = False
    with (root / "state/daemon.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        refused(root, "The standalone daemon is active")

    launcher = root / "bin/browserctl"
    text = launcher.read_text()
    launcher.write_text(text.replace('exec "$release/libexec/browserctl" "$@"', "exit 73"))
    assert launcher.read_text() != text
    refused(root, "Unexpected launcher")
    launcher.write_text(text)

    second = same_update(root, first)
    latest = OLD
    refused(root, "Refusing automatic downgrade")
    latest = NEW

    # The new release is there already, but as a link to a good release folder.
    install_standalone("--activate", first)
    (root / "releases" / second).rename(home / "moved")
    (root / "releases" / second).symlink_to(home / "moved")
    refused(root, "Not a release folder")
    (root / "releases" / second).unlink()
    copy = shutil.copy2
    shutil.copy2 = lambda source, target: Path(target).write_text("damaged")
    refused(root, "Missing executable")
    shutil.copy2 = lambda source, target: (copy(source, target), Path(target).open("a").write("damaged"))
    refused(root, "Checksum mismatch")
    shutil.copy2 = copy
    (home / "moved").rename(root / "releases" / second)

    for default in ("required", None):
        assert same_update(root, replace_release(root, with_default(default))) == second
        install_standalone("--activate", first)
    replace_release(root, with_default("other"))
    refused(root, "Invalid launcher default")
    install_standalone("--activate", first)

    err = io.StringIO()
    try:
        with contextlib.redirect_stdout(ClosedOutput()), contextlib.redirect_stderr(err):
            runtime.main(["--update"])
        raise AssertionError("the output was not closed")
    except OSError:
        pass
    assert os.readlink(root / "bin") == f"releases/{second}" and "stays active" not in err.getvalue(), err.getvalue()

    pinned = make_chromium(home / "Chromium.app", OLD)
    install_standalone("--binary", cli, "--sha256", checksum, "--chromium", pinned)
    refused(root, "no automatically managed runtime")
    shutil.rmtree(root)
    refused(home, "No standalone installation")
    for folder in ("releases", "state"):
        (root / folder).mkdir(parents=True, mode=0o700)
    refused(home, "No standalone installation")

print("  ok: --update gives the same files as install-standalone.py --update-runtime; a wrong checksum, an active "
      "daemon, a changed launcher, a linked release, a downgrade and a pinned Chromium change nothing")
