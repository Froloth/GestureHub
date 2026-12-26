"""Build only the client with a different list and catalog identifier in a disposable tree."""
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

work = Path(os.environ["EYEBUILD_DIR"])
app = Path(sys.argv[1]).resolve()
binary = app / "Contents/MacOS/gesturectl"


def change(path, old, new):
    text = path.read_text()
    assert old in text, path
    path.write_text(text.replace(old, new, 1))


with tempfile.TemporaryDirectory(dir=work, prefix="skew-") as folder:
    root = Path(folder)
    subprocess.run(["git", "checkout-index", "--all", "--prefix=" + folder + "/"], check=True, timeout=60)
    change(root / "Sources/gesturectl/MCPServer.swift", "hello.areas = areas",
           'hello.versions.catalog = "client-only"\n        hello.areas = areas')
    change(root / "Sources/GestureAutomationServer/GestureMCPServer.swift", 'tool("gesture", "Touch',
           'tool("gesture", "local-marker Touch')
    build = work / "skew-build"
    log = work / "evidence/logs/skew-build.log"
    with log.open("w") as output:
        subprocess.run(["swift", "build", "--product", "gesturectl", "--scratch-path", build,
                        "--disable-automatic-resolution"], cwd=root, stdout=output, stderr=subprocess.STDOUT,
                       check=True, timeout=600)
    # Replace the executable by rename. Never modify a signed image mapped by another process.
    temp = root / "new-client"
    shutil.copy2(build / "debug/gesturectl", temp)
    temp.replace(binary)
    for path, identifier in [(binary, "gesturectl"), (app, "dev.gesturehub.GestureHub.dev")]:
        subprocess.run(["codesign", "--force", "--sign", "-", "--identifier", identifier, path],
                       check=True, timeout=40)
    subprocess.run(["codesign", "--verify", "--strict", "--deep", app], check=True, timeout=40)
    subprocess.run([sys.executable, "-B", "scripts/checks/3-hosted.py", app, "--mismatch"], check=True, timeout=240)
