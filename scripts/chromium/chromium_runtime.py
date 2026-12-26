#!/usr/bin/env python3
"""Resolve and install notarized Chromium for the standalone macOS launcher.

--update installs the latest release beside the current one in ~/.local/share/browserhub and switches the launcher
to it. The command line tool, the profiles and the previous release stay. If a step fails, the current launcher
stays active.
"""

import argparse
import fcntl
import hashlib
import json
import os
import platform
import plistlib
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

# This script also runs from the signed app. A __pycache__ folder there breaks its signature. A script that imports
# this file must set the same before the import.
sys.dont_write_bytecode = True

REPO = "ungoogled-software/ungoogled-chromium-macos"
LATEST = f"https://api.github.com/repos/{REPO}/releases/latest"
IDENTIFIER = "io.ungoogled-software.ungoogled-chromium"
REQUIREMENT = (
    f'anchor apple generic and identifier "{IDENTIFIER}" and certificate leaf[subject.OU] = "B9A88FL5XJ"'
)
MINIMUM = "159.0.8154.58-1.1"


def require(condition, reason):
    if not condition:
        raise ValueError(reason)


def run(*command, timeout=90):
    subprocess.run(command, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, check=True, timeout=timeout)


def download(url, target, limit):
    run(
        "/usr/bin/curl",
        "-q",
        "--proto",
        "=https",
        "--proto-redir",
        "=https",
        "--max-redirs",
        "4",
        "--max-time",
        "240",
        "--connect-timeout",
        "15",
        "--max-filesize",
        str(limit),
        "-fsSL",
        "--output",
        target,
        url,
        timeout=250,
    )


def version(tag):
    require(
        isinstance(tag, str) and re.fullmatch(r"[0-9]+(?:\.[0-9]+){3}-[0-9]+\.[0-9]+", tag),
        "Invalid Chromium release tag",
    )
    return tuple(map(int, re.split(r"[.-]", tag)))


def select(release, arch, previous):
    require(arch in ("arm64", "x86_64"), "Unsupported Mac architecture")
    require(not release["draft"] and not release["prerelease"], "Expected a stable release")
    tag = release["tag_name"]
    require(
        version(tag) >= max(version(MINIMUM), version(previous or MINIMUM)), "Refusing automatic downgrade"
    )
    name = f"ungoogled-chromium_{tag}_{arch}-macos.dmg"
    url = f"https://github.com/{REPO}/releases/download/{tag}/{name}"
    matches = [a for a in release["assets"] if a["name"] == name]
    require(len(matches) == 1, f"Expected one release asset named {name}, found {len(matches)}")
    asset = matches[0]
    require(asset["browser_download_url"] == url, "Unexpected download URL")
    require(re.fullmatch(r"sha256:[a-f0-9]{64}", asset["digest"] or ""), "Missing SHA-256")
    require(0 < asset["size"] <= 512 * 1024 * 1024, "Unexpected image size")
    return tag, url, asset["digest"][7:], asset["size"]


def verify(app, tag, arch):
    binary = app / "Contents/MacOS/Chromium"
    require(
        not app.is_symlink() and binary.resolve(strict=True) == binary and os.access(binary, os.X_OK),
        "Invalid Chromium executable path",
    )
    with (app / "Contents/Info.plist").open("rb") as stream:
        info = plistlib.load(stream)
    require(
        info["CFBundleIdentifier"] == IDENTIFIER
        and info["CFBundleExecutable"] == "Chromium"
        and info["CFBundleShortVersionString"] == tag.split("-")[0],
        "Unexpected browser identity",
    )
    run("/usr/bin/lipo", binary, "-verify_arch", arch)
    run("/usr/bin/codesign", "--verify", "--deep", "--strict", "-R=" + REQUIREMENT, app)
    run("/usr/sbin/spctl", "-a", "-t", "execute", app)
    return binary


def extract(image, staging):
    mount = staging / "mount"
    mount.mkdir()
    app = staging / "Chromium.app"
    try:
        if int(platform.mac_ver()[0].split(".")[0]) >= 27:
            run(
                "/usr/sbin/diskutil",
                "image",
                "attach",
                "--readOnly",
                "--nobrowse",
                "--mountPoint",
                mount,
                image,
            )
        else:
            run(
                "/usr/bin/hdiutil",
                "attach",
                "-readonly",
                "-nobrowse",
                "-noautoopen",
                "-mountpoint",
                mount,
                image,
            )
        source = mount / app.name
        require(source.is_dir() and not source.is_symlink(), "Missing Chromium.app")
        run("/usr/bin/ditto", source, app)
    finally:
        if os.path.ismount(mount):
            run("/usr/sbin/diskutil", "eject", mount)
    # The HFS image carries FinderInfo on nested helpers. Keep quarantine and all signing data.
    run("/usr/bin/xattr", "-r", "-s", "-d", "com.apple.FinderInfo", app)
    return app


def install(root, previous=None):
    directory = root.resolve() / "runtimes"
    directory.mkdir(mode=0o700, exist_ok=True)
    require(
        not directory.is_symlink()
        and directory.stat().st_uid == os.getuid()
        and not directory.stat().st_mode & 0o022,
        "Unsafe runtime directory",
    )
    arch = platform.machine()
    with tempfile.TemporaryDirectory(dir=directory) as tmp:
        staging = Path(tmp)
        meta = staging / "release.json"
        download(LATEST, meta, 1024 * 1024)
        tag, url, checksum, size = select(json.loads(meta.read_bytes()), arch, previous)
        folder = directory / f"{tag}-{arch}-{checksum}"
        require(not folder.is_symlink(), "Linked runtime directory")
        if not folder.exists():
            image = staging / "chromium.dmg"
            download(url, image, size)
            require(image.stat().st_size == size, "Incomplete runtime download")
            digest = hashlib.sha256()
            with image.open("rb") as stream:
                for block in iter(lambda: stream.read(1024 * 1024), b""):
                    digest.update(block)
            require(digest.hexdigest() == checksum, "Runtime SHA-256 mismatch")
            app = extract(image, staging)
            verify(app, tag, arch)
            payload = staging / "payload"
            payload.mkdir()
            app.rename(payload / app.name)
            payload.rename(folder)
        return verify(folder / "Chromium.app", tag, arch), tag


def checksum(path):
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def wrapper(chromium, release_id, default="chromium"):
    """The launcher, byte for byte as install-standalone.py writes it."""
    return f"""#!/bin/sh
set -eu
root="$HOME/.local/share/browserhub"
release="$root/releases/{release_id}"
export BROWSERHUB_HOME="$root/state"
export BROWSERHUB_AUTOMATED_CHROME={shlex.quote(chromium)}
export BROWSERHUB_DEFAULT_BACKEND="${{BROWSERHUB_DEFAULT_BACKEND:-{default}}}"
exec "$release/libexec/browserctl" "$@"
"""


def check_release(folder, release_id):
    """The record of a release, after its files and its whole launcher match it."""
    require(folder.is_dir() and not folder.is_symlink(), f"Not a release folder: {folder}")
    record = (folder / "release.json").read_bytes()
    require(hashlib.sha256(record).hexdigest() == release_id, "Release record changed")
    info = json.loads(record)
    runtime, launcher = Path(info["chromium"]), folder / "browserctl"
    for binary, expected in ((folder / "libexec/browserctl", info["cli_sha256"]), (runtime, info["chromium_sha256"])):
        require(not binary.is_symlink() and binary.is_file() and os.access(binary, os.X_OK),
                f"Missing executable: {binary}")
        require(checksum(binary) == expected, f"Checksum mismatch: {binary}")
    default = info.get("default_backend", "required")
    require(default in ("chromium", "required"), "Invalid launcher default")
    require(info.get("runtime_tag"), "This installation has no automatically managed runtime")
    verify(runtime.parents[2], info["runtime_tag"], platform.machine())
    require(
        not launcher.is_symlink()
        and os.access(launcher, os.X_OK)
        and launcher.read_text() == wrapper(str(runtime), release_id, default),
        "Unexpected launcher",
    )
    return info


def active_release(root):
    link = root / "bin"
    target = os.readlink(link) if link.is_symlink() else ""
    require(re.fullmatch(r"releases/[0-9a-f]{64}", target), f"No standalone installation: {root}")
    return root / target


def update(root):
    """Update the managed Chromium of the installation in root, as install-standalone.py --update-runtime does."""
    releases = root / "releases"
    for folder in (root, releases, root / "state"):
        require(folder.is_dir() and not folder.is_symlink(), f"No standalone installation: {folder}")
        require(folder.stat().st_uid == os.getuid() and not folder.stat().st_mode & 0o022, f"Unsafe directory: {folder}")
    active_release(root)  # Before the lock file is made.
    require(not (root / "state/daemon.lock").is_symlink(), "Unexpected linked daemon lock")
    with (root / "state/daemon.lock").open("a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise ValueError("The standalone daemon is active. Close its sessions and stop it first.") from None
        prior = active_release(root)
        info = check_release(prior, prior.name)
        runtime, tag = install(root, info["runtime_tag"])
        record = json.dumps(
            dict(
                chromium=str(runtime),
                chromium_sha256=checksum(runtime),
                cli_sha256=info["cli_sha256"],
                default_backend="chromium",
                runtime_tag=tag,
            ),
            sort_keys=True,
        ).encode()
        release_id = hashlib.sha256(record).hexdigest()
        release = releases / release_id
        with tempfile.TemporaryDirectory(dir=root) as tmp:
            staged = Path(tmp)
            new = staged / "new"
            (new / "libexec").mkdir(parents=True)
            shutil.copy2(prior / "libexec/browserctl", new / "libexec/browserctl")
            (new / "release.json").write_bytes(record)
            (new / "browserctl").write_text(wrapper(str(runtime), release_id))
            (new / "browserctl").chmod(0o700)
            check_release(new, release_id)
            if not os.path.lexists(release):
                new.rename(release)
            check_release(release, release_id)
            (staged / "bin").symlink_to(Path("releases") / release_id)
            os.replace(staged / "bin", root / "bin")
    return {"active": release_id, "previous": prior.name}


def main(arguments=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--update", action="store_true", help="install the latest release and switch the launcher to it")
    args = parser.parse_args(arguments)
    if not args.update:
        parser.print_help(sys.stderr)
        return 64
    os.umask(0o077)
    try:
        result = update(Path.home() / ".local/share/browserhub")
    except (ValueError, KeyError, TypeError, OSError, subprocess.SubprocessError) as exc:
        print(f"Chromium update failed. The current launcher stays active: {exc}", file=sys.stderr)
        return 1
    print(json.dumps(result))
    return 0


if __name__ == "__main__":
    sys.exit(main())
