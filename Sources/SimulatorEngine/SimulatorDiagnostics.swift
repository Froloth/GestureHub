import Foundation
import GestureCore

/// App logs, console output, capability probing and photo seeding for a booted simulator.
public enum SimulatorDiagnostics {
    // MARK: - Pure helpers

    /// `log stream` predicate that matches one process name.
    public static func logPredicate(process: String) -> String {
        let escaped = process.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return "process == \"\(escaped)\""
    }

    /// `simctl` arguments for streaming one process's unified log.
    public static func logStreamArguments(udid: String, process: String, includeDebug: Bool) -> [String] {
        ["spawn", udid, "log", "stream", "--style", "compact", "--predicate", logPredicate(process: process)]
            + (includeDebug ? ["--level", "debug"] : [])
    }

    /// `CFBundleExecutable` from an `Info.plist` (XML or binary).
    public static func executableName(infoPlist data: Data) -> String? {
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let name = plist["CFBundleExecutable"] as? String, !name.isEmpty else { return nil }
        return name
    }

    /// Whether a streamed line is shown. Drops the `getpwuid_r did not find` noise that `simctl spawn` prints, and keeps
    /// only lines that contain `filter` (case-insensitive) when one is given.
    public static func shouldEmit(_ line: String, filter: String?) -> Bool {
        if line.hasPrefix("getpwuid_r did not find") { return false }
        guard let filter, !filter.isEmpty else { return true }
        return line.localizedCaseInsensitiveContains(filter)
    }

    /// Splits `paths` into `simctl addmedia` batches.
    public static func photoBatches(_ paths: [String], size: Int) -> [[String]] {
        let size = max(1, size)
        return stride(from: 0, to: paths.count, by: size).map { Array(paths[$0..<min($0 + size, paths.count)]) }
    }

    /// Capability rows: key → (CoreDevice feature without the `com.apple.coredevice.feature.` prefix, needs a hinge).
    static let capabilityRows: [(key: String, feature: String, needsFoldable: Bool)] = [
        ("faceID", "simulatefaceid", false),
        ("touchID", "simulatetouchid", false),
        ("orientation", "remote.devicecontrol.orientation", false),
        ("hinge", "remote.hid.vendordefined", true),
        ("hingeAngle", "monitormotion", true),
        ("touch", "remote.hid.digitizer", false),
        ("multiTouchGesture", "remote.universalhidservice", false),
        ("keyboard", "remote.hid.keyboard", false),
        ("hardwareButtons", "remote.hid.button", false),
        ("statusBar", "simulateStatusBar", false),
        ("location", "simulatelocation", false),
        ("screenshot", "capturescreenshot", false),
        ("screenRecording", "screenrecording", false),
        ("memoryWarning", "sendmemorywarningtoprocess", false),
        ("appearance", "customizeappearancesettings", false),
        ("voiceOver", "voiceover", false),
        ("standBy", "standby", false),
        ("appResize", "resizableappmanagement", false),
        ("watchPairing", "companiondevicepairing", false),
    ]

    /// Builds the capability matrix from `devicectl device info details` and `devicectl device info displays` JSON.
    /// Each argument may be the whole `--json-output` document or its `result` object.
    ///
    /// Keys: `features` (sorted feature names), `integratedDisplays`, `foldable`, `rotationRoute`
    /// (`vendorPicker` for foldables, which ignore `devicectl device orientation set`, otherwise `devicectl`),
    /// and `supports` (capability key → Bool).
    public static func capabilityMatrix(details: [String: Any], displays: [String: Any]?) -> [String: Any] {
        func result(_ json: [String: Any]) -> [String: Any] { json["result"] as? [String: Any] ?? json }
        let prefix = "com.apple.coredevice.feature."
        let list = result(details)["capabilities"] as? [[String: Any]] ?? []
        let features = Set(list.compactMap { ($0["featureIdentifier"] as? String).map {
            $0.hasPrefix(prefix) ? String($0.dropFirst(prefix.count)) : $0
        } })
        let screens = (displays.map(result)?["displays"] as? [[String: Any]] ?? [])
            .filter { ($0["type"] as? [String: Any])?["integrated"] != nil }.count
        let foldable = screens > 1
        var supports: [String: Bool] = [:]
        for row in capabilityRows {
            if row.key == "orientation" && foldable {
                supports[row.key] = features.contains("remote.hid.vendordefined")
            } else {
                supports[row.key] = (!row.needsFoldable || foldable) && features.contains(row.feature)
            }
        }
        return [
            "features": features.sorted(),
            "integratedDisplays": screens,
            "foldable": foldable,
            "rotationRoute": foldable ? "vendorPicker" : "devicectl",
            "supports": supports,
        ]
    }

    // MARK: - devicectl

    /// Runs `devicectl device <args> --device <udid>` and returns the `result` object of its JSON output.
    public static func devicectlResult(udid: String, _ args: [String]) -> [String: Any]? {
        devicectlResult(udid: udid, args, gate: nil)
    }

    // The functions with a `gate` start their children for a controller: none after it is closed.

    static func devicectlResult(udid: String, _ args: [String], gate: SpawnGate?) -> [String: Any]? {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("gesturehub-devicectl-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        guard (try? gate.run("/usr/bin/xcrun", ["devicectl", "device"] + args + ["--device", udid, "--quiet", "--json-output", file.path])) != nil,
              let data = try? Data(contentsOf: file),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return json["result"] as? [String: Any]
    }

    /// The `displays` array of `devicectl device info displays`.
    public static func displays(udid: String) -> [[String: Any]]? { displays(udid: udid, gate: nil) }

    static func displays(udid: String, gate: SpawnGate?) -> [[String: Any]]? {
        devicectlResult(udid: udid, ["info", "displays"], gate: gate)?["displays"] as? [[String: Any]]
    }

    /// Capability matrix of a booted simulator (see `capabilityMatrix(details:displays:)`).
    public static func probeCapabilities(udid: String) throws -> [String: Any] { try probeCapabilities(udid: udid, gate: nil) }

    static func probeCapabilities(udid: String, gate: SpawnGate?) throws -> [String: Any] {
        guard let details = devicectlResult(udid: udid, ["info", "details"], gate: gate), details["capabilities"] != nil else {
            try gate?.check()
            throw GestureHubError("devicectl gave no capability list for \(udid).")
        }
        let displays = devicectlResult(udid: udid, ["info", "displays"], gate: gate)
        try gate?.check()
        return capabilityMatrix(details: details, displays: displays)
    }

    // MARK: - Logs and console

    /// `CFBundleExecutable` of an installed app, from `simctl get_app_container <udid> <bundleID> app`.
    public static func executableName(udid: String, bundleID: String) throws -> String {
        try executableName(udid: udid, bundleID: bundleID, gate: nil)
    }

    static func executableName(udid: String, bundleID: String, gate: SpawnGate?) throws -> String {
        let container: String
        do {
            container = try gate.run(Shell.simctl, ["get_app_container", udid, bundleID, "app"])
                .trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            try gate?.check()
            throw GestureHubError("\(bundleID) is not installed on \(udid).")
        }
        let plist = URL(fileURLWithPath: container).appendingPathComponent("Info.plist")
        guard let data = try? Data(contentsOf: plist), let name = executableName(infoPlist: data) else {
            throw GestureHubError("\(plist.path) has no CFBundleExecutable.")
        }
        return name
    }

    /// Streams the app's unified log (`simctl spawn <udid> log stream`) for `seconds` (≤ 0: until `cancel`).
    /// Returns the `simctl` exit status.
    @discardableResult
    public static func streamAppLogs(udid: String, bundleID: String, filter: String? = nil, seconds: TimeInterval = 30,
                                     includeDebug: Bool = false, cancel: CancellationFlag? = nil,
                                     onLine: @escaping (String) -> Void) throws -> Int32 {
        try streamAppLogs(udid: udid, bundleID: bundleID, filter: filter, seconds: seconds, includeDebug: includeDebug,
                          gate: nil, cancel: cancel, onLine: onLine)
    }

    static func streamAppLogs(udid: String, bundleID: String, filter: String?, seconds: TimeInterval, includeDebug: Bool,
                              gate: SpawnGate?, cancel: CancellationFlag?, onLine: @escaping (String) -> Void) throws -> Int32 {
        let process = try executableName(udid: udid, bundleID: bundleID, gate: gate)
        return try streamLines(logStreamArguments(udid: udid, process: process, includeDebug: includeDebug),
                               filter: filter, seconds: seconds, gate: gate, cancel: cancel, onLine: onLine)
    }

    /// Relaunches the app with `simctl launch --console-pty` and streams its stdout/stderr (including `os_log`, through
    /// `OS_ACTIVITY_DT_MODE`) for `seconds` (≤ 0: until the app exits or `cancel`). The app is terminated afterwards.
    @discardableResult
    public static func launchWithConsolePTY(udid: String, bundleID: String, args: [String] = [], seconds: TimeInterval = 30,
                                            filter: String? = nil, cancel: CancellationFlag? = nil,
                                            onLine: @escaping (String) -> Void) throws -> Int32 {
        try launchWithConsolePTY(udid: udid, bundleID: bundleID, args: args, seconds: seconds, filter: filter, gate: nil,
                                 cancel: cancel, onLine: onLine)
    }

    static func launchWithConsolePTY(udid: String, bundleID: String, args: [String], seconds: TimeInterval, filter: String?,
                                     gate: SpawnGate?, cancel: CancellationFlag?, onLine: @escaping (String) -> Void) throws -> Int32 {
        guard cancel?.isCancelled != true else { return 0 }
        _ = try? gate.run(Shell.simctl, ["terminate", udid, bundleID])
        defer { _ = try? gate.run(Shell.simctl, ["terminate", udid, bundleID]) }
        return try streamLines(["launch", "--console-pty", udid, bundleID] + args, filter: filter, seconds: seconds,
                               environment: ["SIMCTL_CHILD_OS_ACTIVITY_DT_MODE": "YES"], gate: gate, cancel: cancel, onLine: onLine)
    }

    /// Runs `simctl` and calls `onLine` for each output line that passes `shouldEmit`.
    static func streamLines(_ args: [String], filter: String?, seconds: TimeInterval, environment: [String: String] = [:],
                            gate: SpawnGate? = nil, cancel: CancellationFlag?, onLine: @escaping (String) -> Void) throws -> Int32 {
        guard cancel?.isCancelled != true else { return 0 }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: Shell.simctl)
        task.arguments = args
        var env = ProcessInfo.processInfo.environment
        env["LANG"] = "en_US.UTF-8"
        env["LC_ALL"] = "en_US.UTF-8"
        env.merge(environment) { $1 }
        task.environment = env
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = pipe
        defer {
            try? pipe.fileHandleForReading.close()
            try? pipe.fileHandleForWriting.close()
        }
        try gate.start(task)
        try? pipe.fileHandleForWriting.close()

        let readFD = pipe.fileHandleForReading.fileDescriptor
        let flags = fcntl(readFD, F_GETFL)
        if flags >= 0 { _ = fcntl(readFD, F_SETFL, flags | O_NONBLOCK) }

        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        func emit(_ bytes: Data) {
            let line = String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
            if shouldEmit(line, filter: filter) { onLine(line) }
        }
        func drainAvailable() -> Bool {
            while true {
                let n = Darwin.read(readFD, &chunk, chunk.count)
                if n > 0 {
                    buffer.append(chunk, count: n)
                    while let newline = buffer.firstIndex(of: 0x0A) {
                        emit(buffer[buffer.startIndex..<newline])
                        buffer.removeSubrange(buffer.startIndex...newline)
                    }
                } else if n == 0 {
                    return true // EOF
                } else if errno == EINTR {
                    continue
                } else {
                    return false // EAGAIN / error
                }
            }
        }

        let deadline = seconds > 0 ? Date().addingTimeInterval(seconds) : nil
        var eof = false
        var terminated = false
        while task.isRunning {
            if cancel?.isCancelled == true || deadline.map({ Date() >= $0 }) == true {
                task.terminate()
                terminated = true
                break
            }
            var pfd = pollfd(fd: readFD, events: Int16(POLLIN), revents: 0)
            let pr = poll(&pfd, 1, 50)
            if pr > 0 {
                if drainAvailable() { eof = true; break }
            }
        }
        if terminated {
            let killDeadline = Date().addingTimeInterval(1.5)
            while task.isRunning && Date() < killDeadline {
                var pfd = pollfd(fd: readFD, events: Int16(POLLIN), revents: 0)
                if poll(&pfd, 1, 50) > 0, !eof { eof = drainAvailable() }
            }
            if task.isRunning {
                _ = Darwin.kill(task.processIdentifier, SIGKILL)
            }
        }
        task.waitUntilExit()
        // Do not read to EOF indefinitely: a process spawned inside the simulator can inherit the pipe and keep it open.
        if !eof {
            var pfd = pollfd(fd: readFD, events: Int16(POLLIN), revents: 0)
            if poll(&pfd, 1, 50) > 0 { _ = drainAvailable() }
        }
        if !buffer.isEmpty { emit(buffer) }
        buffer.removeAll()
        return task.terminationStatus
    }

    // MARK: - Photos

    /// Adds images or videos to the Photos library with `simctl addmedia`, `batchSize` files per call.
    /// Returns how many files were added.
    @discardableResult
    public static func seedPhotos(udid: String, imagePaths: [String], batchSize: Int = 50) throws -> Int {
        try seedPhotos(udid: udid, imagePaths: imagePaths, batchSize: batchSize, gate: nil)
    }

    static func seedPhotos(udid: String, imagePaths: [String], batchSize: Int, gate: SpawnGate?) throws -> Int {
        var missing: [String] = []
        var resolved: [String] = []
        for path in imagePaths {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: path, isDirectory: &isDir), !isDir.boolValue {
                resolved.append(URL(fileURLWithPath: path).path)
            } else {
                missing.append(path)
            }
        }
        guard missing.isEmpty else { throw GestureHubError("Media files not found: \(missing.joined(separator: ", "))") }
        var added = 0
        for batch in photoBatches(resolved, size: batchSize) {
            do {
                try gate.run(Shell.simctl, ["addmedia", udid] + batch)
            } catch {
                throw GestureHubError("addmedia failed after \(added) files: \(error.localizedDescription)")
            }
            added += batch.count
        }
        return added
    }
}

extension DeviceController {
    /// See `SimulatorDiagnostics.streamAppLogs`.
    @discardableResult
    public func streamAppLogs(bundleID: String, filter: String? = nil, seconds: TimeInterval = 30, includeDebug: Bool = false,
                              cancel: CancellationFlag? = nil, onLine: @escaping (String) -> Void) throws -> Int32 {
        try gate.check()
        return try SimulatorDiagnostics.streamAppLogs(udid: udid, bundleID: bundleID, filter: filter, seconds: seconds,
                                                      includeDebug: includeDebug, gate: gate, cancel: cancel, onLine: onLine)
    }

    /// See `SimulatorDiagnostics.launchWithConsolePTY`.
    @discardableResult
    public func launchWithConsolePTY(bundleID: String, args: [String] = [], seconds: TimeInterval = 30, filter: String? = nil,
                                     cancel: CancellationFlag? = nil, onLine: @escaping (String) -> Void) throws -> Int32 {
        try gate.check()
        return try SimulatorDiagnostics.launchWithConsolePTY(udid: udid, bundleID: bundleID, args: args, seconds: seconds,
                                                             filter: filter, gate: gate, cancel: cancel, onLine: onLine)
    }

    /// See `SimulatorDiagnostics.probeCapabilities`.
    public func probeCapabilities() throws -> [String: Any] {
        try gate.check()
        return try SimulatorDiagnostics.probeCapabilities(udid: udid, gate: gate)
    }

    /// See `SimulatorDiagnostics.seedPhotos`.
    @discardableResult
    public func seedPhotos(imagePaths: [String], batchSize: Int = 50) throws -> Int {
        try gate.check()
        return try SimulatorDiagnostics.seedPhotos(udid: udid, imagePaths: imagePaths, batchSize: batchSize, gate: gate)
    }
}

// MARK: - Built app discovery (install before launch)

/// One built simulator `.app` found under a build folder (DerivedData or a custom build root).
public struct SimulatorBuiltApp: Equatable, Sendable {
    public var path: URL
    public var bundleID: String
    /// Product name: the `.app` folder name without the extension.
    public var name: String
    /// Build configuration from the products folder, e.g. `Debug` for `Debug-iphonesimulator`.
    public var configuration: String
    public var modified: Date

    public init(path: URL, bundleID: String, name: String, configuration: String, modified: Date) {
        self.path = path
        self.bundleID = bundleID
        self.name = name
        self.configuration = configuration
        self.modified = modified
    }
}

extension SimulatorDiagnostics {
    /// Folders never searched for built apps (large and never hold a simulator product folder).
    static let skippedBuildFolders: Set<String> = [
        "Intermediates.noindex", "Index.noindex", "ModuleCache.noindex", "SourcePackages", "Logs", "node_modules",
        "checkouts", "repositories", "artifacts", "TextIndex", "SDKStatCaches.noindex",
    ]
    static let skippedBuildSuffixes = [".build", ".app", ".appex", ".framework", ".dSYM", ".xcarchive", ".swiftmodule", ".bundle", ".xctest"]

    /// Default search roots: `~/Library/Developer/Xcode/DerivedData` and every folder in `GESTUREHUB_BUILD_ROOTS`
    /// (colon-separated), so a custom build volume can be searched without hard-coding it.
    public static func defaultBuildRoots(environment: [String: String] = ProcessInfo.processInfo.environment) -> [URL] {
        let custom = (environment["GESTUREHUB_BUILD_ROOTS"] ?? "").split(separator: ":").map { URL(fileURLWithPath: String($0), isDirectory: true) }
        let derived = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Developer/Xcode/DerivedData", isDirectory: true)
        return custom + [derived]
    }

    /// Built simulator apps under `roots` (newest first). A products folder is `…/Products/<Configuration>-<platform>simulator`.
    /// - bundleID: keep only apps with this `CFBundleIdentifier`.
    /// - scheme: keep only apps whose product name, `CFBundleName`, executable or configuration equals it, or that sit under a
    ///   folder named `<scheme>` or `<scheme>-…` (DerivedData names project folders `<Project>-<hash>`).
    /// - maxDepth: how many folder levels below each root to search.
    public static func findBuiltApps(roots: [URL], bundleID: String? = nil, scheme: String? = nil, maxDepth: Int = 7) -> [SimulatorBuiltApp] {
        let fm = FileManager.default
        var found: [SimulatorBuiltApp] = []
        var seen = Set<String>()

        func children(_ url: URL) -> [URL] {
            (try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
                                         options: [.skipsHiddenFiles])) ?? []
        }
        func isDirectory(_ url: URL) -> Bool { (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }

        func collect(products: URL, ancestors: [String]) {
            let configuration = products.lastPathComponent.components(separatedBy: "-").dropLast().joined(separator: "-")
            for app in children(products) where app.pathExtension == "app" {
                guard let data = try? Data(contentsOf: app.appendingPathComponent("Info.plist")),
                      let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                      let id = plist["CFBundleIdentifier"] as? String else { continue }
                if let bundleID, id != bundleID { continue }
                let name = app.deletingPathExtension().lastPathComponent
                if let scheme {
                    let names = [name, plist["CFBundleName"] as? String, plist["CFBundleExecutable"] as? String, configuration].compactMap { $0 }
                    let underScheme = ancestors.contains { $0 == scheme || $0.hasPrefix(scheme + "-") }
                    guard names.contains(scheme) || underScheme else { continue }
                }
                let path = app.standardizedFileURL
                guard seen.insert(path.path).inserted else { continue }
                let modified = (try? app.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                found.append(SimulatorBuiltApp(path: path, bundleID: id, name: name, configuration: configuration, modified: modified))
            }
        }

        func walk(_ url: URL, depth: Int, ancestors: [String]) {
            guard depth <= maxDepth else { return }
            for child in children(url) where isDirectory(child) {
                let name = child.lastPathComponent
                if skippedBuildFolders.contains(name) || skippedBuildSuffixes.contains(where: { name.hasSuffix($0) }) { continue }
                if url.lastPathComponent == "Products", name.hasSuffix("simulator") {
                    collect(products: child, ancestors: ancestors)
                } else {
                    walk(child, depth: depth + 1, ancestors: ancestors + [name])
                }
            }
        }

        for root in roots where isDirectory(root) { walk(root, depth: 1, ancestors: []) }
        return found.sorted { ($0.modified, $1.path.path) > ($1.modified, $0.path.path) }
    }

    /// Whether `bundleID` is installed on the simulator.
    public static func isInstalled(udid: String, bundleID: String) -> Bool {
        (try? Shell.run(Shell.simctl, ["get_app_container", udid, bundleID, "app"])) != nil
    }

    /// Installs the newest matching built app when `bundleID` is missing (or when `reinstall` is true), then launches it.
    /// Returns the installed app (nil when it was already installed) and `simctl launch` output (`<bundle>: <pid>`).
    @discardableResult
    public static func installIfNeededAndLaunch(udid: String, bundleID: String, scheme: String? = nil, roots: [URL]? = nil,
                                                reinstall: Bool = false) throws -> (installed: SimulatorBuiltApp?, launch: String) {
        var installed: SimulatorBuiltApp?
        if reinstall || !isInstalled(udid: udid, bundleID: bundleID) {
            let searched = roots ?? defaultBuildRoots()
            guard let app = findBuiltApps(roots: searched, bundleID: bundleID, scheme: scheme).first else {
                throw GestureHubError("\(bundleID) is not installed on \(udid) and no built simulator .app\(scheme.map { " for scheme \($0)" } ?? "") "
                    + "was found under \(searched.map(\.path).joined(separator: ", ")). Build it for the simulator first, "
                    + "or pass --build-root <folder> (or set GESTUREHUB_BUILD_ROOTS).")
            }
            try Shell.run(Shell.simctl, ["install", udid, app.path.path])
            installed = app
        }
        let output = try Shell.run(Shell.simctl, ["launch", udid, bundleID]).trimmingCharacters(in: .whitespacesAndNewlines)
        return (installed, output)
    }
}

// MARK: - Video recording

extension SimulatorDiagnostics {
    public static let recordingCodecs = ["hevc", "h264"]
    public static let recordingSecondsRange: ClosedRange<TimeInterval> = 0.5...600

    /// `simctl io <udid> recordVideo` arguments. `display` is a screen ID or name (foldables: the lit screen).
    public static func recordVideoArguments(udid: String, path: String, codec: String = "hevc", display: String? = nil,
                                            force: Bool = true) -> [String] {
        ["io", udid, "recordVideo", "--codec=\(codec)"] + (display.map { ["--display=\($0)"] } ?? []) + (force ? ["--force"] : []) + [path]
    }

    /// Recording needs a booted simulator. `isBooted` is nil when the UDID is not a known simulator.
    public static func requireBootedForRecording(udid: String, isBooted: Bool?) throws {
        guard let isBooted else { throw GestureHubError("No simulator with UDID \(udid). Choose a UDID from the simulator list.") }
        guard isBooted else {
            throw GestureHubError("Simulator \(udid) is not booted, so there is nothing to record. Boot it first (within the simulator budget) and retry.")
        }
    }

    /// Records the screen for `seconds` (0.5...600) or until `cancel` is set, then stops with SIGINT so simctl finalizes the movie.
    /// Fails when simctl exits before it reports `Recording started`, or when no movie file is left behind.
    @discardableResult
    public static func recordVideo(udid: String, path: String, seconds: TimeInterval, codec: String = "hevc", display: String? = nil,
                                   cancel: CancellationFlag? = nil, onStarted: (() -> Void)? = nil) throws -> URL {
        guard recordingCodecs.contains(codec) else { throw GestureHubError("codec must be one of: \(recordingCodecs.joined(separator: ", "))") }
        let duration = seconds.isFinite ? min(max(seconds, recordingSecondsRange.lowerBound), recordingSecondsRange.upperBound) : 10
        let url = URL(fileURLWithPath: path).standardizedFileURL
        let task = Process()
        task.executableURL = URL(fileURLWithPath: Shell.simctl)
        task.arguments = recordVideoArguments(udid: udid, path: url.path, codec: codec, display: display)
        task.standardOutput = FileHandle.nullDevice
        let err = Pipe()
        task.standardError = err

        final class Log: @unchecked Sendable {
            let lock = NSLock()
            var text = ""
            func append(_ s: String) { lock.withLock { text += s } }
            var value: String { lock.withLock { text } }
        }
        let log = Log()
        let started = DispatchSemaphore(value: 0)
        let startedFlag = CancellationFlag()
        err.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            log.append(String(decoding: data, as: UTF8.self))
            if !startedFlag.isCancelled, log.value.contains("Recording started") {
                startedFlag.cancel()
                started.signal()
            }
        }
        let exited = DispatchSemaphore(value: 0)
        task.terminationHandler = { _ in exited.signal(); started.signal() }
        try task.runTool()
        defer {
            err.fileHandleForReading.readabilityHandler = nil
            if task.isRunning { task.terminate() }
        }

        _ = started.wait(timeout: .now() + 20)
        guard task.isRunning, startedFlag.isCancelled else {
            if task.isRunning { task.interrupt() }
            _ = exited.wait(timeout: .now() + 5)
            let detail = log.value.trimmingCharacters(in: .whitespacesAndNewlines)
            throw GestureHubError("Recording did not start on \(udid)" + (detail.isEmpty ? "." : ": \(detail)"))
        }
        onStarted?()
        let deadline = Date().addingTimeInterval(duration)
        while Date() < deadline, task.isRunning, cancel?.isCancelled != true {
            Thread.sleep(forTimeInterval: min(0.1, max(0, deadline.timeIntervalSinceNow)))
        }
        if task.isRunning { task.interrupt() }
        guard exited.wait(timeout: .now() + 30) == .success else {
            throw GestureHubError("simctl did not finish the movie within 30 seconds: \(url.path)")
        }
        guard FileManager.default.fileExists(atPath: url.path) else {
            let detail = log.value.trimmingCharacters(in: .whitespacesAndNewlines)
            throw GestureHubError("No movie was written to \(url.path)" + (detail.isEmpty ? "." : ": \(detail)"))
        }
        return url
    }
}
