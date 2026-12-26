"""The hosted browser area cannot own process lifetime or read launcher settings."""
import re
from browser_order import ordered
from pathlib import Path

shells = {
    "BrowserKit/Daemon.swift", "BrowserKit/ExtensionHost.swift", "BrowserKit/ClientSettings.swift",
    "BrowserKit/BrowserCLI.swift",
    "HubDaemon/DaemonShell.swift", "BrowserHub/BrowserMenu.swift", "BrowserHub/AccessPanels.swift", "ABPortal/PortalApp.swift",
    "ABClient/DaemonClient.swift", "HubRemote/RemoteCLI.swift", "browserctl/main.swift",
}
pattern = re.compile(
    r"(?<![\w.])(?:Darwin\s*\.\s*)?(?:exit|_exit|signal|getenv)\s*\("
    r"|\b(?:BrowserHome\s*\.\s*standard|SessionIdentity\s*\.\s*detect\s*\(|(?:DevTools|Extension)Engines\s*\(\s*\))"
    r"|\b(?:ProcessInfo\s*\.\s*processInfo|CurrentProcess)\s*\.\s*environment\b"
)
exceptions = {
    ("ABSystem/Descriptors.swift", "public static var environment: [String: String] { ProcessInfo.processInfo.environment }"),
    ("ABSystem/ChildProcess.swift", "public func signal(_ signal: Int32, group: Bool = false) {"),
    ("ABPortal/PortalModels.swift", "case signal(Int32)"),
    ("ABTUI/BrowserTUIView.swift", "case .quit: exit()"),  # closure supplied by the terminal
}


def violations(name, source):
    if name in shells:
        return
    code = re.sub(r"//[^\n]*", "", source)
    for match in pattern.finditer(code):
        line = code.count("\n", 0, match.start()) + 1
        text = code.splitlines()[line - 1].strip()
        if (name, text) not in exceptions:
            yield f"{name}:{line}: {text}"


root = Path("Sources")
targets = {"BrowserKit", "BrowserHub", "HubDaemon", "HubRemote", "HubServer", "browserctl"}
files = [p for p in root.glob("*/**/*.swift") if p.parts[1] in targets or p.parts[1].startswith("AB")]
area = "BrowserKit/BrowserArea.swift"
assert root / area in files
for plant in ["BrowserHome.standard", "DevToolsEngines()", "ExtensionEngines()", "SessionIdentity.detect()",
              "exit(1)", "Darwin.exit (0)", "signal(SIGPIPE, SIG_IGN)", "CurrentProcess.environment",
              "ProcessInfo.processInfo\n.environment", 'getenv("PATH")']:
    for target in [area, "HubServer/HubListener.swift"]:
        assert list(violations(target, (root / target).read_text() + "\n" + plant)), plant
errors = [issue for p in files for issue in violations(str(p.relative_to(root)), p.read_text())]
if errors:
    raise SystemExit("\n".join(errors))
print("Browser process boundary checked, including planted violations")

ordered("HubDaemon/AutomatedChromeExtension.swift", "public func stop()", [
    "await daemon.stop()", "webKitRoute.closeAll()", "hosted.withLock { $0 = nil }"])
ordered("HubDaemon/AutomatedChromeExtension.swift", "func stop(until deadline:", [
    "Thread.detachNewThread", "webKitRoute.closeAll(seconds:", "await daemon.stop(until: deadline)", "web.wait()",
    "hosted.withLock { $0 = nil }"])
ordered("BrowserKit/BrowserArea.swift", "public func closeSessions(until deadline:", [
    "engines.lifetime.stop(until: deadline)", "reset.withLock", "if deadline == nil { service?.closeSessions() }",
    "engines.reset()", "engines.lifetime.expire()", "extensions.reset()", "appleEvents.reset()"])
ordered("HubDaemon/HostedBrowser.swift", "package func stop(until deadline:", [
    "Thread.detachNewThread", "area.closeSessions(until: deadline)", "service.stop(until: deadline)", "engines.wait()"])
ordered("BrowserKit/DevTools.swift", "static func launch(home:", [
    "try process.run()", "try lifetime.record(pid, start: start)", "try chrome.connect()"])
ordered("ABDaemon/SessionManager+Shutdown.swift", "public func closeAll(", ["launch.task.cancel()", "await launch.task.value"])
ordered("ABDaemon/SessionManager+Shutdown.swift", "func retire(_ entry:", [
    "let task = CallerConnection.withoutCaller", "await control.beginRetirement(id)", "await entry.queue.finish()",
    "await control.reset(id)", "closing[id] = Closing", "await task.value"])
ordered("BrowserKit/ExtensionHost.swift", "func refusal(of client:", [
    "getpeereid", "guard let host else", "FrameChannel.verifiedPeer"])
ordered("BrowserKit/Extension.swift", "private func connection()", [
    "connect(s,", "refusal(of: s,", "(fd, reader) = (s, BoundedLineReader"])
assert "if peer == host" not in (root / "BrowserKit/ExtensionHost.swift").read_text()
print("Checked reset and peer ordering with omitted operations")
