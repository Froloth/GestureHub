import Darwin
import Foundation

/// Global thread-safe runtime configuration registry for modular SDK and CLI/server consumers.
///
/// Defaults preserve 100% compatibility with GestureHub (`~/Library/Application Support/GestureHub`,
/// `GESTUREHUB_STATE_DIR`, `"GestureHub Pool"` prefix, `Bundle.main` locale, and companion app auto-launch),
/// while allowing external SwiftPM consumers to customize state paths, device naming, locale, and lifecycle hooks.
public final class EngineEnvironment: @unchecked Sendable {
    public static let shared = EngineEnvironment()

    private let lock = NSLock()
    private var _stateDirectoryOverride: URL?
    private var _poolDevicePrefix: String = "GestureHub Pool"
    private var _localeProvider: @Sendable () -> Locale = {
        Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en")
    }
    private var _beforeSimulatorCommand: (@Sendable (String) -> Void)?
    private var _companionAppBundleIdentifier: String = "dev.gesturehub.GestureHub"
    private var _companionAppName: String = "GestureHub"
    private var _companionAppAutoLauncher: (@Sendable () -> Void)?

    private let launchLock = NSLock()
    private var lastLaunchAttempt = Date.distantPast

    public init() {
        _companionAppAutoLauncher = { [weak self] in
            self?.ensureCompanionMenuBarAppRunning()
        }
    }

    /// Custom root state directory override. When `nil`, checks `GESTUREHUB_STATE_DIR` and falls back to
    /// `~/Library/Application Support/GestureHub`.
    public var stateDirectoryOverride: URL? {
        get { lock.withLock { _stateDirectoryOverride } }
        set { lock.withLock { _stateDirectoryOverride = newValue } }
    }

    /// Active root state directory (`stateDirectoryOverride` > `GESTUREHUB_STATE_DIR` > `~/Library/Application Support/GestureHub`).
    public var stateDirectory: URL {
        if let override = stateDirectoryOverride {
            return override
        }
        if let custom = ProcessInfo.processInfo.environment["GESTUREHUB_STATE_DIR"], !custom.isEmpty {
            return URL(fileURLWithPath: custom, isDirectory: true)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent("GestureHub", isDirectory: true)
    }

    public var hubSocketPath: String { stateDirectory.appendingPathComponent("hub.sock").path }

    /// Coordination state folder (`<stateDirectory>/coordination`).
    public var coordinationDirectory: URL {
        stateDirectory.appendingPathComponent("coordination", isDirectory: true)
    }

    /// Device catalog cache folder (`<stateDirectory>/Devices`).
    public var devicesDirectory: URL {
        stateDirectory.appendingPathComponent("Devices", isDirectory: true)
    }

    /// Vision camera persistence folder (`<stateDirectory>/Vision`).
    public var visionDirectory: URL {
        stateDirectory.appendingPathComponent("Vision", isDirectory: true)
    }

    /// Prefix used when creating or matching pooled simulator devices. Defaults to `"GestureHub Pool"`.
    public var poolDevicePrefix: String {
        get { lock.withLock { _poolDevicePrefix } }
        set { lock.withLock { _poolDevicePrefix = newValue } }
    }

    /// Provider returning the active locale for localized formatting and keyboard labels.
    public var localeProvider: @Sendable () -> Locale {
        get { lock.withLock { _localeProvider } }
        set { lock.withLock { _localeProvider = newValue } }
    }

    /// Current locale resolved via `localeProvider`.
    public var locale: Locale {
        localeProvider()
    }

    /// Optional pre-command hook invoked before simulator operations (for example thawing a frozen simulator).
    public var beforeSimulatorCommand: (@Sendable (String) -> Void)? {
        get { lock.withLock { _beforeSimulatorCommand } }
        set { lock.withLock { _beforeSimulatorCommand = newValue } }
    }

    /// Bundle identifier of the optional companion menu-bar app.
    public var companionAppBundleIdentifier: String {
        get { lock.withLock { _companionAppBundleIdentifier } }
        set { lock.withLock { _companionAppBundleIdentifier = newValue } }
    }

    /// Executable / `.app` base name of the optional companion menu-bar app.
    public var companionAppName: String {
        get { lock.withLock { _companionAppName } }
        set { lock.withLock { _companionAppName = newValue } }
    }

    /// Optional launcher hook invoked when `GestureMCPServer` or CLI starts simulator work.
    /// External SDK consumers can set this to `nil` to disable companion app launching completely.
    public var companionAppAutoLauncher: (@Sendable () -> Void)? {
        get { lock.withLock { _companionAppAutoLauncher } }
        set { lock.withLock { _companionAppAutoLauncher = newValue } }
    }

    // MARK: - Companion App Launch Helpers

    package func shouldAutoLaunchCompanionApp(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Bool {
        if stateDirectoryOverride != nil { return false }
        if let xctest = environment["XCTestConfigurationFilePath"], !xctest.isEmpty { return false }
        if environment["GESTUREHUB_NO_AUTO_LAUNCH"] == "1" { return false }
        if let stateDir = environment["GESTUREHUB_STATE_DIR"], !stateDir.isEmpty { return false }
        if environment["CI"] == "1" || environment["CI"]?.lowercased() == "true" { return false }
        if ProcessInfo.processInfo.processName.hasSuffix("xctest") { return false }
        if Bundle.main.bundlePath.hasSuffix(".xctest") { return false }
        return true
    }

    package func companionAppBundleURL(
        executablePath: String = CommandLine.arguments.first ?? ""
    ) -> URL? {
        let appName = companionAppName
        let bundleFileName = "\(appName).app"
        let relExec = "Contents/MacOS/\(appName)"
        let fm = FileManager.default
        if !executablePath.isEmpty {
            var current = URL(fileURLWithPath: executablePath).resolvingSymlinksInPath().standardizedFileURL
            for _ in 0..<8 {
                if current.pathExtension == "app", current.lastPathComponent == bundleFileName,
                   fm.isExecutableFile(atPath: current.appendingPathComponent(relExec).path) {
                    return current
                }
                let parent = current.deletingLastPathComponent()
                if parent == current { break }
                current = parent
            }
        }
        let homeApps = fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications/\(bundleFileName)", isDirectory: true)
        for candidate in [URL(fileURLWithPath: "/Applications/\(bundleFileName)", isDirectory: true), homeApps] {
            if fm.isExecutableFile(atPath: candidate.appendingPathComponent(relExec).path) {
                return candidate
            }
        }
        return nil
    }

    package func isCompanionAppRunning() -> Bool {
        let targetName = companionAppName
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        var size = 0
        guard sysctl(&mib, 4, nil, &size, nil, 0) == 0, size > 0 else { return false }
        let stride = MemoryLayout<kinfo_proc>.stride
        let count = size / stride + 16
        var list = [kinfo_proc](repeating: kinfo_proc(), count: count)
        var byteCount = count * stride
        guard sysctl(&mib, 4, &list, &byteCount, nil, 0) == 0 else { return false }
        let actualCount = byteCount / stride
        let truncatedTarget = String(targetName.prefix(Int(MAXCOMLEN)))
        for i in 0..<actualCount {
            var comm = list[i].kp_proc.p_comm
            let name = withUnsafePointer(to: &comm) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXCOMLEN) + 1) { String(cString: $0) }
            }
            if name == targetName || (!truncatedTarget.isEmpty && name == truncatedTarget) { return true }
        }
        return false
    }

    /// In the background and without a window. Not hidden (`-j`): the panels of a hidden app stay off the screen, and
    /// the person never sees a question or a guide.
    package static func launchArguments(_ app: String) -> [String] { ["-g", "-a", app, "--args", "--menubar"] }

    package func ensureCompanionMenuBarAppRunning(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        executablePath: String = CommandLine.arguments.first ?? ""
    ) {
        guard shouldAutoLaunchCompanionApp(environment: environment) else { return }
        guard !isCompanionAppRunning() else { return }
        let allowed = launchLock.withLock { () -> Bool in
            let now = Date()
            guard now.timeIntervalSince(lastLaunchAttempt) >= 5 else { return false }
            lastLaunchAttempt = now
            return true
        }
        guard allowed, let appURL = companionAppBundleURL(executablePath: executablePath) else { return }
        DispatchQueue.global(qos: .utility).async {
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            task.arguments = Self.launchArguments(appURL.path)
            task.standardInput = FileHandle.nullDevice
            task.standardOutput = FileHandle.nullDevice
            task.standardError = FileHandle.nullDevice
            try? task.run()
        }
    }
}
