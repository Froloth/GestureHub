"""Run only against the dedicated dev copy started by scripts/run-dev.sh in a fresh state folder.

Set BROWSER_TEST_APP to that .app and GESTUREHUB_STATE_DIR to the printed directory.
The explicit crash step checks dev-app.pid and its executable immediately before every signal.
"""
import atexit
import json
import os
from pathlib import Path
import plistlib
import signal
import subprocess
import sys
import time

ROOT = Path(__file__).resolve().parents[2]


class Hosted:
    def __init__(self):
        self.app = Path(os.environ["BROWSER_TEST_APP"]).resolve(strict=True)
        self.state = Path(os.environ["GESTUREHUB_STATE_DIR"]).resolve(strict=True)
        self.home = self.state / "live-home"
        self.binary = self.app / "Contents/MacOS/browserctl"
        self.settings = self.state / "browser.json"
        self.pid = self.verify()
        if not self.binary.samefile(self.app / "Contents/MacOS/gesturectl"):
            raise RuntimeError("The browserctl link must point at this app's gesturectl")

    def verify(self):
        contents = self.app / "Contents"
        info = plistlib.loads((contents / "Info.plist").read_bytes())
        if info["CFBundleIdentifier"] != "dev.gesturehub.GestureHub.dev":
            raise RuntimeError("A development identifier is required")
        if self.state == (Path.home() / "Library/Application Support/GestureHub").resolve():
            raise RuntimeError("Use a separate state directory")
        pid = int((self.state / "dev-app.pid").read_text().strip())
        if pid <= 1 or pid != getattr(self, "pid", pid):
            raise RuntimeError("The test app changed")
        command = subprocess.check_output(["ps", "-p", str(pid), "-o", "comm="], text=True, timeout=3).strip()
        if Path(command).resolve() != (contents / "MacOS/GestureHub").resolve():
            raise RuntimeError("dev-app.pid belongs to another executable")
        return pid

    def prepare(self, pin=None):
        self.home.mkdir(mode=0o700)
        config = {"home": str(self.home)}
        if pin:
            config["pin"] = str(Path(pin).resolve(strict=True))
        descriptor = os.open(self.settings, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        with os.fdopen(descriptor, "w") as file:
            json.dump(config, file)
        return self

    def stop(self):
        self.verify()
        subprocess.run([self.binary, "daemon", "stop"], check=True, timeout=10,
                       env=dict(os.environ, BROWSERHUB_HOME=str(self.home)), capture_output=True)

    def crash(self):
        hub = self.state / "hub.sock"
        old = hub.stat().st_ctime_ns
        os.kill(self.verify(), signal.SIGKILL)
        for _ in range(50):
            if subprocess.run(["ps", "-p", str(self.pid)], capture_output=True).returncode:
                break
            time.sleep(0.1)
        else:
            raise RuntimeError("Development app did not exit")
        subprocess.run([ROOT / "scripts/run-dev.sh", "--app", self.app, "--state-dir", self.state],
                       check=True, timeout=20)
        del self.pid
        self.pid = self.verify()
        end = time.monotonic() + 10
        while not hub.is_socket() or hub.stat().st_ctime_ns == old:
            if time.monotonic() >= end:
                raise RuntimeError("Restarted app did not publish a new hub socket")
            time.sleep(0.05)


def start(pin=None):
    if not os.environ.get("BROWSER_TEST_APP"):
        return None
    run = Hosted().prepare(pin)
    atexit.register(run.stop)
    return run


if __name__ == "__main__":
    run = Hosted()
    if sys.argv[1:] == ["start"]:
        print(run.prepare(os.environ.get("BROWSERHUB_AUTOMATED_CHROME")).home)
    elif sys.argv[1:] == ["stop"]:
        run.stop()
    else:
        raise SystemExit("expected start or stop")
