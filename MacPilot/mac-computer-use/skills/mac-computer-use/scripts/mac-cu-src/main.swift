import AppKit

// Chrome starts mac-cu as the native messaging host of the mac-cu extension, with the extension's origin.
if CommandLine.arguments.dropFirst().first?.hasPrefix("chrome-extension://") == true { runNativeHost() }

func arguments(after flag: String) -> ArraySlice<String>? {
    CommandLine.arguments.firstIndex(of: flag).map { CommandLine.arguments.dropFirst($0 + 1) }
}
let cliArgs = CommandLine.arguments
if let settings = arguments(after: "--mode") { runModeCommand(Array(settings)) }
if cliArgs.contains("--request-accessibility") { print(requestAccessibility() ? "The accessibility API is allowed." : accessibilityHelp); exit(0) }
if cliArgs.contains("--request-screen-recording") { print(requestScreenRecording() ? "Screen Recording is allowed." : screenRecordingHelp); exit(0) }
if CommandLine.arguments.contains("--check-screen-recording") { exit(CGPreflightScreenCaptureAccess() ? 0 : 1) }
if let r = arguments(after: "--approve"), let name = r.first { runApprovalDialog(name: name, bundleID: r.dropFirst().first) }
for p in [Permission.accessibility, .screenRecording] {
    if let paths = arguments(after: p.rawValue)?.map({ URL(fileURLWithPath: $0) }) { runPermissionGuide(p, app: paths.first, iconApp: paths.dropFirst().first) }
}
if cliArgs.contains("--daemon") || (getppid() == 1 && Bundle.main.bundleIdentifier == daemonBundleID) { runDaemon() }
if cliArgs.contains("--status") { runStatusCommand(json: cliArgs.contains("--json")) }
if cliArgs.contains("--quit-daemon") { runQuitDaemonCommand() }
if cliArgs.contains("--update") { runUpdateCommand() }
runClient()
