"""The words of the built `gesturectl`, up to the choice of a device: no call here reaches a simulator.

No word that can be a value is repeated on any route, because it can be a token. Options of a command work before it.
"""
from pathlib import Path
import subprocess
import sys
import tempfile

binary = Path(sys.argv[1]).resolve()
secret = "SECRET-5b1c"
refused = [
    ["--lease=" + secret, "vision", "drga", "--no-app"],
    ["--udid", "--lease", secret, "vision", "drga", "--no-app"],
    ["--lease=" + secret, "acquire", "--bogus"],
    ["--lease", secret],
    ["--lease", secret, "--no-app"],
    [secret],
    [secret, "tap"],
    ["--lease", secret, "tpa", "0.5", "0.5"],
    ["--owner", "--lease", secret, "sessions"],
    ["--lease=" + secret, "--json=yes", "tap", "0.5", "0.5"],
    ["--lease", secret, "tap", "0.5"],
    ["--lease", secret, "--lease", secret, "tap", "0.5", "0.5"],
    ["tap", "0.5", "0.5", "--laese", secret],
    ["tap", "0.5", "0.5", "--laese=" + secret],
    ["--laese=" + secret, "list"],
    ["--ttl", secret, "list"],
    ["--ttl", "--lease", secret, "list"],
    ["--as"],
    ["--as", "--lease", secret, "vision", "drga", "--no-app"],
    ["--as", "--lease", secret, "sessions"],
    ["--lease=" + secret, "sessions"],
    ["--pid=2147483648", "sessions"],
    ["--pid", "2147483648", "sessions"],
    ["--lease", "a", "--lease", secret, "sessions"],
    ["runtime", "add", "--udid", "--lease", secret, "--no-app"],
]
# Nobody knows the command, so the error names those of the catalog and the others.
unknown = [["--lease=" + secret, "acquire", "--bogus"], [secret]]


def run(program, words, home):
    environment = dict(HOME=home, CFFIXED_USER_HOME=home, TMPDIR=home + "/", PATH="/usr/bin:/bin:/usr/sbin:/sbin",
                       LANG="en_US.UTF-8", GESTUREHUB_NO_AUTO_LAUNCH="1", GESTUREHUB_STATE_DIR=home + "/state")
    return subprocess.run([program, *words], stdin=subprocess.DEVNULL, capture_output=True, text=True, env=environment,
                          cwd=home, timeout=15)


def problems(program, calls):
    with tempfile.TemporaryDirectory() as home:
        for words in calls:
            done = run(program, words, home)
            if secret in done.stdout + done.stderr:
                yield f"{words} repeats the value"
            if done.returncode != 1 or not done.stderr.strip():
                yield f"{words} is not refused: status {done.returncode}, {done.stderr!r}"
            if words in unknown and not all(name in done.stderr for name in ("screenshot", "devices", "lease")):
                yield f"{words} does not name the commands: {done.stderr!r}"


def leading(program):
    """The same file from both orders."""
    with tempfile.TemporaryDirectory() as home:
        after = ["export-xctest", "demo.json", "--bundle", "com.example.app", "--out", "after.swift", "--no-app"]
        before = ["--out", "before.swift", "--no-app", "--bundle", "com.example.app", "export-xctest", "demo.json"]
        for words in (["example", "demo.json"], after, before):
            done = run(program, words, home)
            if done.returncode != 0:
                yield f"{words} is refused: {done.stderr!r}"
                return
        files = [Path(home) / name for name in ("after.swift", "before.swift")]
        texts = [file.read_text() if file.exists() else "" for file in files]
        if texts[0] != texts[1] or "com.example.app" not in texts[0]:
            yield "Options before the command write another file"


def terminator(program):
    """Behind `--` the name of a file may look like an option. Before it, `-h` asks for help."""
    with tempfile.TemporaryDirectory() as home:
        for words, writes in ((["example", "-h"], False), (["example", "--", "-h"], True)):
            done = run(program, words, home)
            if done.returncode != 0 or (Path(home) / "-h").exists() != writes:
                yield f"{words}: status {done.returncode}, {done.stderr!r}, file: {not writes}"


found = [*problems(binary, refused), *leading(binary), *terminator(binary)]
print(*found, sep="\n")
if found:
    sys.exit(1)
# Planted defects: a program that repeats its words, and one that ends without a word.
with tempfile.TemporaryDirectory() as folder:
    for name, text in {"repeats": 'echo "$@" >&2; exit 1', "silent": "exit 0"}.items():
        fake = Path(folder) / name
        fake.write_text(f"#!/bin/sh\n{text}\n")
        fake.chmod(0o755)
        reports = list(problems(fake, refused))
        # A program that repeats its words is wrong only for a call that has the secret.
        wrong = [words for words in refused if name == "silent" or any(secret in word for word in words)]
        unseen = [words for words in wrong if not any(line.startswith(f"{words} ") for line in reports)]
        if unseen or not list(leading(fake)) or not list(terminator(fake)):
            sys.exit(f"The planted defect was not found: {name}")
print(len(refused), "refused calls repeat no value; options before the command and names behind -- work")
