import Darwin
import Foundation

/// MCP/CLI가 시뮬레이터 작업을 시작할 때 GestureHub 메뉴바 상주 앱을 조용히 띄운다.
public enum GestureHubLauncher {
    public static let bundleIdentifier = "dev.gesturehub.GestureHub"

    private static let launchLock = NSLock()
    private static var lastLaunchAttempt = Date.distantPast

    public static func shouldAutoLaunch(environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        if let xctest = environment["XCTestConfigurationFilePath"], !xctest.isEmpty { return false }
        if environment["GESTUREHUB_NO_AUTO_LAUNCH"] == "1" { return false }
        if let stateDir = environment["GESTUREHUB_STATE_DIR"], !stateDir.isEmpty { return false }
        if environment["CI"] == "1" || environment["CI"]?.lowercased() == "true" { return false }
        if ProcessInfo.processInfo.processName.hasSuffix("xctest") { return false }
        if Bundle.main.bundlePath.hasSuffix(".xctest") { return false }
        return true
    }

    public static func appBundleURL(executablePath: String = CommandLine.arguments.first ?? "") -> URL? {
        let fm = FileManager.default
        if !executablePath.isEmpty {
            var current = URL(fileURLWithPath: executablePath).resolvingSymlinksInPath().standardizedFileURL
            for _ in 0..<8 {
                if current.pathExtension == "app", current.lastPathComponent == "GestureHub.app",
                   fm.isExecutableFile(atPath: current.appendingPathComponent("Contents/MacOS/GestureHub").path) {
                    return current
                }
                let parent = current.deletingLastPathComponent()
                if parent == current { break }
                current = parent
            }
        }
        let homeApps = fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications/GestureHub.app", isDirectory: true)
        for candidate in [URL(fileURLWithPath: "/Applications/GestureHub.app", isDirectory: true), homeApps] {
            if fm.isExecutableFile(atPath: candidate.appendingPathComponent("Contents/MacOS/GestureHub").path) {
                return candidate
            }
        }
        return nil
    }

    public static func isAppRunning() -> Bool {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        var size = 0
        guard sysctl(&mib, 4, nil, &size, nil, 0) == 0, size > 0 else { return false }
        let stride = MemoryLayout<kinfo_proc>.stride
        let count = size / stride + 16
        var list = [kinfo_proc](repeating: kinfo_proc(), count: count)
        var byteCount = count * stride
        guard sysctl(&mib, 4, &list, &byteCount, nil, 0) == 0 else { return false }
        let actualCount = byteCount / stride
        for i in 0..<actualCount {
            var comm = list[i].kp_proc.p_comm
            let name = withUnsafePointer(to: &comm) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXCOMLEN) + 1) { String(cString: $0) }
            }
            if name == "GestureHub" { return true }
        }
        return false
    }

    public static func ensureMenuBarAppRunning(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        executablePath: String = CommandLine.arguments.first ?? ""
    ) {
        guard shouldAutoLaunch(environment: environment) else { return }
        guard !isAppRunning() else { return }
        let allowed = launchLock.withLock { () -> Bool in
            let now = Date()
            guard now.timeIntervalSince(lastLaunchAttempt) >= 5 else { return false }
            lastLaunchAttempt = now
            return true
        }
        guard allowed, let appURL = appBundleURL(executablePath: executablePath) else { return }
        DispatchQueue.global(qos: .utility).async {
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            task.arguments = ["-g", "-j", "-a", appURL.path, "--args", "--menubar"]
            task.standardInput = FileHandle.nullDevice
            task.standardOutput = FileHandle.nullDevice
            task.standardError = FileHandle.nullDevice
            try? task.run()
        }
    }
}
