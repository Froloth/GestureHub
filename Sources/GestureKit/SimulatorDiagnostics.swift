import Foundation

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
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("gesturehub-devicectl-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        guard (try? Shell.run("/usr/bin/xcrun", ["devicectl", "device"] + args + ["--device", udid, "--quiet", "--json-output", file.path])) != nil,
              let data = try? Data(contentsOf: file),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return json["result"] as? [String: Any]
    }

    /// The `displays` array of `devicectl device info displays`.
    public static func displays(udid: String) -> [[String: Any]]? {
        devicectlResult(udid: udid, ["info", "displays"])?["displays"] as? [[String: Any]]
    }

    /// Capability matrix of a booted simulator (see `capabilityMatrix(details:displays:)`).
    public static func probeCapabilities(udid: String) throws -> [String: Any] {
        guard let details = devicectlResult(udid: udid, ["info", "details"]), details["capabilities"] != nil else {
            throw GestureHubError("devicectl gave no capability list for \(udid).")
        }
        return capabilityMatrix(details: details, displays: devicectlResult(udid: udid, ["info", "displays"]))
    }

    // MARK: - Logs and console

    /// `CFBundleExecutable` of an installed app, from `simctl get_app_container <udid> <bundleID> app`.
    public static func executableName(udid: String, bundleID: String) throws -> String {
        let container: String
        do {
            container = try Shell.run(Shell.simctl, ["get_app_container", udid, bundleID, "app"])
                .trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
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
        let process = try executableName(udid: udid, bundleID: bundleID)
        return try streamLines(logStreamArguments(udid: udid, process: process, includeDebug: includeDebug),
                               filter: filter, seconds: seconds, cancel: cancel, onLine: onLine)
    }

    /// Relaunches the app with `simctl launch --console-pty` and streams its stdout/stderr (including `os_log`, through
    /// `OS_ACTIVITY_DT_MODE`) for `seconds` (≤ 0: until the app exits or `cancel`). The app is terminated afterwards.
    @discardableResult
    public static func launchWithConsolePTY(udid: String, bundleID: String, args: [String] = [], seconds: TimeInterval = 30,
                                            filter: String? = nil, cancel: CancellationFlag? = nil,
                                            onLine: @escaping (String) -> Void) throws -> Int32 {
        guard cancel?.isCancelled != true else { return 0 }
        _ = try? Shell.run(Shell.simctl, ["terminate", udid, bundleID])
        defer { _ = try? Shell.run(Shell.simctl, ["terminate", udid, bundleID]) }
        return try streamLines(["launch", "--console-pty", udid, bundleID] + args, filter: filter, seconds: seconds,
                               environment: ["SIMCTL_CHILD_OS_ACTIVITY_DT_MODE": "YES"], cancel: cancel, onLine: onLine)
    }

    /// Runs `simctl` and calls `onLine` for each output line that passes `shouldEmit`.
    static func streamLines(_ args: [String], filter: String?, seconds: TimeInterval, environment: [String: String] = [:],
                            cancel: CancellationFlag?, onLine: @escaping (String) -> Void) throws -> Int32 {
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
        try task.run()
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
                try Shell.run(Shell.simctl, ["addmedia", udid] + batch)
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
        try SimulatorDiagnostics.streamAppLogs(udid: udid, bundleID: bundleID, filter: filter, seconds: seconds,
                                               includeDebug: includeDebug, cancel: cancel, onLine: onLine)
    }

    /// See `SimulatorDiagnostics.launchWithConsolePTY`.
    @discardableResult
    public func launchWithConsolePTY(bundleID: String, args: [String] = [], seconds: TimeInterval = 30, filter: String? = nil,
                                     cancel: CancellationFlag? = nil, onLine: @escaping (String) -> Void) throws -> Int32 {
        try SimulatorDiagnostics.launchWithConsolePTY(udid: udid, bundleID: bundleID, args: args, seconds: seconds,
                                                      filter: filter, cancel: cancel, onLine: onLine)
    }

    /// See `SimulatorDiagnostics.probeCapabilities`.
    public func probeCapabilities() throws -> [String: Any] {
        try SimulatorDiagnostics.probeCapabilities(udid: udid)
    }

    /// See `SimulatorDiagnostics.seedPhotos`.
    @discardableResult
    public func seedPhotos(imagePaths: [String], batchSize: Int = 50) throws -> Int {
        try SimulatorDiagnostics.seedPhotos(udid: udid, imagePaths: imagePaths, batchSize: batchSize)
    }
}
