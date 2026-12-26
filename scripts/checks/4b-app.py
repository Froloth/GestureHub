"""Static AppKit integration checks. These branches require a real window for a live test."""
from pathlib import Path

app = Path("Sources/GestureHub")
lifecycle = (app / "GestureHubApp.swift").read_text()
relaunch = lifecycle.split("static func relaunch() {", 1)[1].split("\n    }", 1)[0]
assert 'while kill -0 "$1"' in relaunch and 'String(getpid())' in relaunch, "relaunch pid"
assert '"/bin/sh"' in relaunch and ' -lt 100 ' in relaunch and "sleep 0.1" in relaunch, "relaunch limit"
assert relaunch.index("done") < relaunch.index('/usr/bin/open "$0"')
assert "RunLoop.main.perform { MainActor.assumeIsolated { ThemeStore.shared.importFiles(files)" in lifecycle, "theme import"
theme = Path("Sources/SimulatorPanel/ThemeStore.swift").read_text().split("private func presentProblem(", 1)[1].split("\n    }", 1)[0]
assert "RunLoop.main.perform { MainActor.assumeIsolated { _ = alert.runModal()" in theme, "theme alert"
identifier = '"GestureHub.MacApproval"'
panel = "".join(path.read_text() for path in Path("Sources/HubApproval").glob("ApprovalPanel*.swift"))
assert f" identifier = NSUserInterfaceItemIdentifier({identifier})" in panel, "panel identifier"
assert "orderFrontRegardless()" in panel, "panel order"
assert not any(word in panel for word in (".activate()", "ignoringOtherApps", "makeKey")), "a panel leaves the app in front"
policy = (app / "WorkspaceCoordinator.swift").read_text().split("func refreshActivationPolicy()", 1)[1]
assert f"window.identifier?.rawValue != {identifier} else {{ return false }}" in policy, "accessory policy"
launch = (app / "HubLaunch.swift").read_text()
assert "[SIGTERM, SIGINT, SIGHUP]" in launch and "RunLoop.main.perform" in launch, "signal delivery"
client = Path("Sources/gesturectl/MacClient.swift").read_text()
assert "try autoreleasepool {" in client and "\n        autoreleasepool {" in client, "per-message pools"
print("PASS Mac app and helper integration points")

# Closing a descriptor is insufficient during a concurrent fork, even with O_CLOEXEC.
leases = Path("Sources/SimulatorCoordination/ConnectionLeases.swift").read_text()
for start, end in [("static func fenced", "package func isUnbound"), ("package func forget", "private func abandoned"),
                   ("private func abandoned", "package func resume")]:
    assert "Self.unlockAndClose(" in leases.split(start, 1)[1].split(end, 1)[0], start
assert "flock(fd, LOCK_UN)" in leases, "marker unlock"
listener = Path("Sources/HubIPC/FramedChannels.swift").read_text()
assert listener.count("flock(lock, LOCK_UN)") == 2, "listener unlock"
assert "flock(lock, LOCK_UN)" in Path("Sources/gesturectl/AppHost.swift").read_text(), "launch unlock"
print("PASS explicit release on close-only lock paths")
