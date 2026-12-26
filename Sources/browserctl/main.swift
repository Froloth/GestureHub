import ABPortal
import ABSystem
import AutomatedChromeCLI
import BrowserHub
import BrowserKit
import Foundation
import HubDaemon
import HubRemote

/// Keeps the real main thread in its run loop for the WebKit backend. dispatchMain() would end the main thread, and
/// WebKit initializes only on it. A timer keeps the run loop alive while nothing else is scheduled.
func runMainLoop() -> Never {
    precondition(Thread.isMainThread, "the daemon's main loop runs on the main thread")
    let keepAlive = Timer(timeInterval: 3600, repeats: true) { _ in }
    RunLoop.main.add(keepAlive, forMode: .default)
    while true { CFRunLoopRun() }
}

let executable = Bundle.main.executablePath ?? CommandLine.arguments[0]
let bundled = Bundle.main.bundleIdentifier == "dev.browserhub.BrowserHub" && Bundle.main.bundleURL.pathExtension == "app"
if bundled && (CommandLine.arguments.count == 1 || CommandLine.arguments.dropFirst() == ["daemon"]) {
    let activity = DaemonActivity()
    Thread.detachNewThread { runHubDaemon(executable: executable, menu: activity) }
    activity.waitUntilReady()
    BrowserMenu.run(activity: activity, version: BuildIdentity.version)
}
let client = DaemonClient(identity: SessionIdentity.detect(), executable: executable)
await browserMain(
    Array(CommandLine.arguments.dropFirst()),
    retiredError: { retiredEnvironmentError(ProcessInfo.processInfo.environment) },
    help: { BrowserHelp.page($0) },
    native: { runNativeHost() },
    remote: { await RemoteCLI.run($0) },
    portal: { PortalApp.run(arguments: $0) },
    daemon: {
        Thread.detachNewThread { runHubDaemon(executable: executable) }
        runMainLoop()
    },
    status: client.status,
    mcp: {
        if bundled { client.startSession() }
        let patience = Patience()
        runMCPServer(version: BuildIdentity.version, help: { BrowserHelp.answer($0, BrowserHelp.standalone(patience)) },
                     call: client.call)
        exit(0)
    },
    automated: { await AutomatedChromeCLI.run($0) },
    call: client.call)
