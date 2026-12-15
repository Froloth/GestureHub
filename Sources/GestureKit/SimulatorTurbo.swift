import Foundation
import CoreGraphics
import Darwin
import IOSurface
import SimBridge

// MARK: - Process Tree & Telemetry (Zero-Overhead Background Inspection)

/// 부팅된 시뮬레이터 한 대의 실시간 자원·화면 지표.
public struct SimulatorDeviceMetrics: Codable, Equatable, Sendable {
    public var udid: String
    public var memoryMB: Double
    public var cpuPercent: Double
    public var processCount: Int
    public var uptime: String
    public var isFrozen: Bool
    public var bufferMode: String

    public init(udid: String, memoryMB: Double = 0, cpuPercent: Double = 0, processCount: Int = 0,
                uptime: String = "—", isFrozen: Bool = false, bufferMode: String = "Shared · IOSurface") {
        self.udid = udid
        self.memoryMB = memoryMB
        self.cpuPercent = cpuPercent
        self.processCount = processCount
        self.uptime = uptime
        self.isFrozen = isFrozen
        self.bufferMode = bufferMode
    }

    public var memoryLabel: String {
        if memoryMB >= 1024 {
            return String(format: "%.2f GB", memoryMB / 1024.0)
        }
        return String(format: "%.0f MB", memoryMB)
    }

    public var cpuLabel: String {
        isFrozen ? "0.0%" : String(format: "%.1f%%", cpuPercent)
    }
}

/// 호스트 전체 시뮬레이터 실행·메모리 요약(사이드바 하단·웹 허브·CLI 표시용).
public struct SimulatorFleetSummary: Codable, Equatable, Sendable {
    public var runningCount: Int
    public var frozenCount: Int
    public var totalMemoryMB: Double
    public var byUDID: [String: SimulatorDeviceMetrics]

    public init(runningCount: Int = 0, frozenCount: Int = 0, totalMemoryMB: Double = 0,
                byUDID: [String: SimulatorDeviceMetrics] = [:]) {
        self.runningCount = runningCount
        self.frozenCount = frozenCount
        self.totalMemoryMB = totalMemoryMB
        self.byUDID = byUDID
    }

    public var totalMemoryLabel: String {
        if totalMemoryMB >= 1024 {
            return String(format: "%.1f GB", totalMemoryMB / 1024.0)
        }
        return String(format: "%.0f MB", totalMemoryMB)
    }
}

struct HostProcEntry {
    let pid: Int32
    let ppid: Int32
    let state: String
    let rssKB: Double
    let cpu: Double
    let etime: String
    let command: String
}

/// 모든 부팅된 시뮬레이터의 `launchd_sim` 하위 프로세스 트리를 한 번의 `ps` 호출로 수집한다.
public final class SimulatorTelemetry: @unchecked Sendable {
    public static let shared = SimulatorTelemetry()

    private let lock = NSLock()
    private var cachedSummary = SimulatorFleetSummary()
    private var cachedAt = Date.distantPast
    private var cachedBootedSet: Set<String> = []

    private init() {}

    public func summary(bootedUDIDs: [String], maxAge: TimeInterval = 1.2) -> SimulatorFleetSummary {
        let wanted = Set(bootedUDIDs.map { $0.uppercased() })
        if wanted.isEmpty {
            return SimulatorFleetSummary()
        }
        lock.lock()
        if Date().timeIntervalSince(cachedAt) < maxAge, cachedBootedSet == wanted {
            let hit = cachedSummary
            lock.unlock()
            return hit
        }
        lock.unlock()

        let entries = Self.scanProcesses()
        var childrenByParent: [Int32: [Int32]] = [:]
        var byPID: [Int32: HostProcEntry] = [:]
        for e in entries {
            byPID[e.pid] = e
            childrenByParent[e.ppid, default: []].append(e.pid)
        }

        // UDID -> launchd_sim root PID
        var roots: [String: HostProcEntry] = [:]
        for e in entries where e.command.contains("launchd_sim") {
            let upper = e.command.uppercased()
            for udid in wanted where upper.contains(udid) {
                roots[udid] = e
            }
        }

        let frozenSet = SimulatorFreezeManager.shared.frozenUDIDs()
        var byUDID: [String: SimulatorDeviceMetrics] = [:]
        var totalMem = 0.0
        var frozenCount = 0

        for rawUDID in bootedUDIDs {
            let upper = rawUDID.uppercased()
            guard let root = roots[upper] else {
                let isFrozen = frozenSet.contains(upper)
                if isFrozen { frozenCount += 1 }
                byUDID[rawUDID] = SimulatorDeviceMetrics(udid: rawUDID, isFrozen: isFrozen)
                continue
            }
            let treePIDs = Self.collectTree(root: root.pid, children: childrenByParent)
            var rssKB = 0.0
            var cpu = 0.0
            var stoppedCount = 0
            for pid in treePIDs {
                if let info = byPID[pid] {
                    rssKB += info.rssKB
                    cpu += info.cpu
                    if info.state.hasPrefix("T") { stoppedCount += 1 }
                }
            }
            let memMB = rssKB / 1024.0
            let isFrozen = frozenSet.contains(upper) || (stoppedCount > 0 && stoppedCount >= treePIDs.count / 2)
            if isFrozen { frozenCount += 1 }
            totalMem += memMB
            byUDID[rawUDID] = SimulatorDeviceMetrics(
                udid: rawUDID,
                memoryMB: memMB,
                cpuPercent: isFrozen ? 0.0 : cpu,
                processCount: treePIDs.count,
                uptime: Self.compactEtime(root.etime),
                isFrozen: isFrozen,
                bufferMode: "Shared · IOSurface"
            )
        }

        let summary = SimulatorFleetSummary(
            runningCount: bootedUDIDs.count,
            frozenCount: frozenCount,
            totalMemoryMB: totalMem,
            byUDID: byUDID
        )
        lock.lock()
        cachedSummary = summary
        cachedAt = Date()
        cachedBootedSet = wanted
        lock.unlock()
        return summary
    }

    public func invalidate() {
        lock.lock()
        cachedAt = .distantPast
        lock.unlock()
    }

    static func collectTree(root: Int32, children: [Int32: [Int32]]) -> [Int32] {
        var result: [Int32] = []
        var stack: [Int32] = [root]
        var visited: Set<Int32> = []
        while let current = stack.popLast() {
            guard visited.insert(current).inserted else { continue }
            result.append(current)
            if let kids = children[current] {
                stack.append(contentsOf: kids)
            }
        }
        return result
    }

    static func scanProcesses() -> [HostProcEntry] {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/ps")
        proc.arguments = ["-axo", "pid=,ppid=,state=,rss=,%cpu=,etime=,command="]
        var env = ProcessInfo.processInfo.environment
        env["LC_ALL"] = "C"
        proc.environment = env
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
        } catch {
            return []
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        guard let text = String(data: data, encoding: .utf8) else { return [] }
        var out: [HostProcEntry] = []
        out.reserveCapacity(256)
        for line in text.split(separator: "\n") {
            let trimmed = line.drop(while: { $0 == " " || $0 == "\t" })
            guard !trimmed.isEmpty else { continue }
            var parts: [Substring] = []
            parts.reserveCapacity(7)
            var idx = trimmed.startIndex
            for _ in 0..<6 {
                while idx < trimmed.endIndex && (trimmed[idx] == " " || trimmed[idx] == "\t") {
                    idx = trimmed.index(after: idx)
                }
                let start = idx
                while idx < trimmed.endIndex && trimmed[idx] != " " && trimmed[idx] != "\t" {
                    idx = trimmed.index(after: idx)
                }
                guard start < idx else { break }
                parts.append(trimmed[start..<idx])
            }
            guard parts.count == 6 else { continue }
            while idx < trimmed.endIndex && (trimmed[idx] == " " || trimmed[idx] == "\t") {
                idx = trimmed.index(after: idx)
            }
            guard let pid = Int32(parts[0]), let ppid = Int32(parts[1]) else { continue }
            let state = String(parts[2])
            let rss = Double(parts[3]) ?? 0
            let cpu = Double(parts[4]) ?? 0
            let etime = String(parts[5])
            let cmd = idx < trimmed.endIndex ? String(trimmed[idx...]) : ""
            out.append(HostProcEntry(pid: pid, ppid: ppid, state: state, rssKB: rss, cpu: cpu, etime: etime, command: cmd))
        }
        return out
    }

    /// `ps` etime (`[[dd-]hh:]mm:ss`)을 읽기 쉬운 짧은 형태(`48s`, `21m`, `2h 14m`)로 바꾼다.
    static func compactEtime(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return "—" }
        var days = 0
        var rest = trimmed
        if let dash = rest.firstIndex(of: "-") {
            days = Int(rest[..<dash]) ?? 0
            rest = String(rest[rest.index(after: dash)...])
        }
        let nums = rest.split(separator: ":").compactMap { Int($0) }
        let hours: Int, mins: Int, secs: Int
        switch nums.count {
        case 3: (hours, mins, secs) = (nums[0], nums[1], nums[2])
        case 2: (hours, mins, secs) = (0, nums[0], nums[1])
        case 1: (hours, mins, secs) = (0, 0, nums[0])
        default: return trimmed
        }
        let totalHours = days * 24 + hours
        if totalHours > 0 { return "\(totalHours)h \(mins)m" }
        if mins > 0 { return "\(mins)m" }
        return "\(secs)s"
    }
}

// MARK: - Zero-CPU Freeze / Thaw (<10ms Instant Wake)

public struct FrozenProcessEntry: Codable, Equatable, Sendable {
    public var pid: Int32
    public var startSec: Int
}

public struct FrozenSimulatorRecord: Codable, Equatable, Sendable {
    public var udid: String
    public var frozenAt: Date
    public var rootPID: Int32
    public var processes: [FrozenProcessEntry]
}

public struct FreezeThawReport: Codable, Equatable, Sendable {
    public var udid: String
    public var frozen: Bool
    public var affectedProcesses: Int
    public var elapsedMs: Double
}

/// 부팅된 시뮬레이터 프로세스 트리에 `SIGSTOP` / `SIGCONT`를 보내 유휴 CPU를 0.0%로 만들고 <10ms 안에 즉시 깨운다.
/// PID 재사용을 막기 위해 현재 사용자 UID와 `sysctl` 프로세스 시작 시각을 함께 검증한다.
public final class SimulatorFreezeManager: @unchecked Sendable {
    public static let shared = SimulatorFreezeManager()

    private let lock = NSLock()
    private let fileURL: URL

    private init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = appSupport.appendingPathComponent("GestureHub/coordination", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.fileURL = dir.appendingPathComponent("frozen.json")
    }

    public func frozenUDIDs() -> Set<String> {
        lock.lock()
        defer { lock.unlock() }
        let records = loadUnlocked()
        var valid: Set<String> = []
        var changed = false
        var kept: [String: FrozenSimulatorRecord] = [:]
        let myUID = getuid()
        for (key, rec) in records {
            if let info = Self.processIdentity(pid: rec.rootPID), info.uid == myUID,
               (rec.processes.first(where: { $0.pid == rec.rootPID })?.startSec ?? info.startSec) == info.startSec {
                valid.insert(key.uppercased())
                kept[key.uppercased()] = rec
            } else {
                changed = true
            }
        }
        if changed { saveUnlocked(kept) }
        return valid
    }

    public func isFrozen(udid: String) -> Bool {
        frozenUDIDs().contains(udid.uppercased())
    }

    @discardableResult
    public func thawIfNeeded(udid: String) -> FreezeThawReport? {
        guard isFrozen(udid: udid) else { return nil }
        return try? thaw(udid: udid)
    }

    public func freeze(udid: String) throws -> FreezeThawReport {
        let start = CFAbsoluteTimeGetCurrent()
        let upper = udid.uppercased()
        let tree = Self.discoverSimulatorTree(udid: upper)
        guard let rootPID = tree.rootPID, !tree.pids.isEmpty else {
            throw GestureHubError(String(localized: "실행 중인 시뮬레이터 프로세스를 찾지 못했습니다: \(udid)"))
        }
        let myUID = getuid()
        var frozenEntries: [FrozenProcessEntry] = []
        // launchd_sim부터 먼저 멈춰 자식 재생성을 막은 뒤 하위 프로세스를 멈춘다.
        for pid in tree.pids where pid > 1 && pid != getpid() {
            guard let id = Self.processIdentity(pid: pid), id.uid == myUID else { continue }
            if Darwin.kill(pid, SIGSTOP) == 0 {
                frozenEntries.append(FrozenProcessEntry(pid: pid, startSec: id.startSec))
            }
        }
        guard !frozenEntries.isEmpty else {
            throw GestureHubError(String(localized: "시뮬레이터를 일시정지하지 못했습니다: \(udid)"))
        }
        let record = FrozenSimulatorRecord(udid: udid, frozenAt: Date(), rootPID: rootPID, processes: frozenEntries)
        lock.lock()
        var records = loadUnlocked()
        records[upper] = record
        saveUnlocked(records)
        lock.unlock()
        SimulatorTelemetry.shared.invalidate()
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
        return FreezeThawReport(udid: udid, frozen: true, affectedProcesses: frozenEntries.count, elapsedMs: elapsedMs)
    }

    public func thaw(udid: String) throws -> FreezeThawReport {
        let start = CFAbsoluteTimeGetCurrent()
        let upper = udid.uppercased()
        lock.lock()
        var records = loadUnlocked()
        let saved = records.removeValue(forKey: upper)
        saveUnlocked(records)
        lock.unlock()

        let myUID = getuid()
        var candidates: [Int32: Int?] = [:]
        if let saved {
            for p in saved.processes { candidates[p.pid] = p.startSec }
        }
        let liveTree = Self.discoverSimulatorTree(udid: upper)
        for pid in liveTree.pids where candidates[pid] == nil {
            candidates[pid] = nil
        }

        var count = 0
        // 자식부터 깨우고 launchd_sim도 함께 깨운다.
        for (pid, expectedStart) in candidates where pid > 1 && pid != getpid() {
            guard let id = Self.processIdentity(pid: pid), id.uid == myUID else { continue }
            if let expectedStart, id.startSec != expectedStart { continue }
            if Darwin.kill(pid, SIGCONT) == 0 { count += 1 }
        }
        SimulatorTelemetry.shared.invalidate()
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
        return FreezeThawReport(udid: udid, frozen: false, affectedProcesses: count, elapsedMs: elapsedMs)
    }

    private static func discoverSimulatorTree(udid: String) -> (rootPID: Int32?, pids: [Int32]) {
        let entries = SimulatorTelemetry.scanProcesses()
        var children: [Int32: [Int32]] = [:]
        var root: Int32?
        for e in entries {
            children[e.ppid, default: []].append(e.pid)
            if e.command.contains("launchd_sim") && e.command.uppercased().contains(udid) {
                root = e.pid
            }
        }
        guard let root else { return (nil, []) }
        return (root, SimulatorTelemetry.collectTree(root: root, children: children))
    }

    static func processIdentity(pid: Int32) -> (uid: uid_t, startSec: Int)? {
        guard pid > 1 else { return nil }
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return (info.kp_eproc.e_ucred.cr_uid, Int(info.kp_proc.p_un.__p_starttime.tv_sec))
    }

    private func loadUnlocked() -> [String: FrozenSimulatorRecord] {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([String: FrozenSimulatorRecord].self, from: data) else {
            return [:]
        }
        return decoded
    }

    private func saveUnlocked(_ records: [String: FrozenSimulatorRecord]) {
        guard let data = try? JSONEncoder().encode(records) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}

// MARK: - Simulator Lifecycle (Boot / Shutdown / Restart)

public enum SimulatorLifecycle {
    public static func boot(udid: String) throws {
        try DevicePool.boot(udid: udid)
        SimulatorTelemetry.shared.invalidate()
    }

    public static func shutdown(udid: String) throws {
        // SIGSTOP으로 멈춘 시뮬레이터는 먼저 깨워야 simctl shutdown이 멈추지 않고 곧바로 끝난다.
        SimulatorFreezeManager.shared.thawIfNeeded(udid: udid)
        _ = try Shell.run("/usr/bin/xcrun", ["simctl", "shutdown", udid])
        SimulatorTelemetry.shared.invalidate()
    }

    public static func restart(udid: String) throws {
        SimulatorFreezeManager.shared.thawIfNeeded(udid: udid)
        _ = try? Shell.run("/usr/bin/xcrun", ["simctl", "shutdown", udid])
        try DevicePool.boot(udid: udid)
        SimulatorTelemetry.shared.invalidate()
    }
}

// MARK: - Biometrics (Face ID / Touch ID / Optic ID)

public enum BiometricKind: String, Codable, CaseIterable, Sendable, Identifiable {
    case face
    case touch
    case optic

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .face: return "Face ID"
        case .touch: return "Touch ID"
        case .optic: return "Optic ID"
        }
    }
}

public enum BiometricAction: String, Codable, CaseIterable, Sendable, Identifiable {
    case enroll
    case unenroll
    case match
    case noMatch = "nomatch"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .enroll: return String(localized: "생체인증 등록")
        case .unenroll: return String(localized: "등록 해제")
        case .match: return String(localized: "일치")
        case .noMatch: return String(localized: "불일치")
        }
    }
}

public enum SimulatorBiometrics {
    public static func perform(udid: String, session: GHDeviceSession? = nil, action: BiometricAction, kind: BiometricKind = .face) throws {
        SimulatorFreezeManager.shared.thawIfNeeded(udid: udid)
        switch action {
        case .enroll, .unenroll:
            let val = action == .enroll ? "1" : "0"
            _ = try Shell.run("/usr/bin/xcrun", ["simctl", "spawn", udid, "notifyutil", "-s", "com.apple.BiometricKit.enrollmentChanged", val])
            if let session {
                try? session.postDarwinNotification("com.apple.BiometricKit.enrollmentChanged")
            } else {
                _ = try Shell.run("/usr/bin/xcrun", ["simctl", "spawn", udid, "notifyutil", "-p", "com.apple.BiometricKit.enrollmentChanged"])
            }
        case .match:
            let names = kind == .touch
                ? ["com.apple.BiometricKit_Sim.fingerTouch.match"]
                : ["com.apple.BiometricKit_Sim.pearl.match", "com.apple.BiometricKit_Sim.fingerTouch.match"]
            try postNotifications(names, udid: udid, session: session)
        case .noMatch:
            let names = kind == .touch
                ? ["com.apple.BiometricKit_Sim.fingerTouch.nomatch"]
                : ["com.apple.BiometricKit_Sim.pearl.nomatch", "com.apple.BiometricKit_Sim.fingerTouch.nomatch"]
            try postNotifications(names, udid: udid, session: session)
        }
    }

    private static func postNotifications(_ names: [String], udid: String, session: GHDeviceSession?) throws {
        if let session {
            var delivered = false
            for name in names {
                if (try? session.postDarwinNotification(name)) != nil {
                    delivered = true
                }
            }
            if delivered { return }
        }
        for name in names {
            _ = try Shell.run("/usr/bin/xcrun", ["simctl", "spawn", udid, "notifyutil", "-p", name])
        }
    }
}

// MARK: - Apple Watch <-> iPhone Pairing

public struct SimDevicePairInfo: Codable, Equatable, Identifiable, Sendable {
    public var pairUDID: String
    public var watchUDID: String
    public var watchName: String
    public var watchState: String
    public var phoneUDID: String
    public var phoneName: String
    public var phoneState: String
    public var isActive: Bool

    public var id: String { pairUDID }
}

public enum SimulatorPairing {
    public static func listPairs() throws -> [SimDevicePairInfo] {
        let raw = try Shell.run("/usr/bin/xcrun", ["simctl", "list", "pairs", "-j"])
        guard let data = raw.data(using: .utf8),
              let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let pairs = root["pairs"] as? [String: [String: Any]] else {
            return []
        }
        var result: [SimDevicePairInfo] = []
        for (pairUDID, entry) in pairs {
            guard let watch = entry["watch"] as? [String: Any],
                  let phone = entry["phone"] as? [String: Any] else { continue }
            let stateText = (entry["state"] as? String) ?? ""
            let isActive = stateText.localizedCaseInsensitiveContains("active") && !stateText.localizedCaseInsensitiveContains("inactive")
            result.append(SimDevicePairInfo(
                pairUDID: pairUDID,
                watchUDID: watch["udid"] as? String ?? "",
                watchName: watch["name"] as? String ?? "",
                watchState: watch["state"] as? String ?? "",
                phoneUDID: phone["udid"] as? String ?? "",
                phoneName: phone["name"] as? String ?? "",
                phoneState: phone["state"] as? String ?? "",
                isActive: isActive
            ))
        }
        return result.sorted { ($0.watchName, $0.phoneName) < ($1.watchName, $1.phoneName) }
    }

    public static func pair(watchUDID: String, phoneUDID: String) throws -> String {
        let out = try Shell.run("/usr/bin/xcrun", ["simctl", "pair", watchUDID, phoneUDID])
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func unpair(pairUDID: String) throws {
        _ = try Shell.run("/usr/bin/xcrun", ["simctl", "unpair", pairUDID])
    }

    public static func activate(pairUDID: String) throws {
        _ = try Shell.run("/usr/bin/xcrun", ["simctl", "pair_activate", pairUDID])
    }
}

// MARK: - Interactive Video Recording Session (GUI & Web Hub)

public final class SimulatorVideoRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    public private(set) var outputURL: URL?
    public private(set) var startedAt: Date?

    public init() {}

    public var isRecording: Bool {
        lock.lock()
        defer { lock.unlock() }
        return process?.isRunning == true
    }

    public func start(udid: String, outputURL: URL, codec: String = "h264", display: String? = nil) throws {
        lock.lock()
        if process?.isRunning == true {
            lock.unlock()
            throw GestureHubError(String(localized: "이미 화면 비디오를 녹화하고 있습니다"))
        }
        lock.unlock()

        SimulatorFreezeManager.shared.thawIfNeeded(udid: udid)
        try? FileManager.default.removeItem(at: outputURL)
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        var argv = ["simctl", "io", udid, "recordVideo", "--codec=\(codec)", "--force"]
        if let display, !display.isEmpty {
            argv.append("--display=\(display)")
        }
        argv.append(outputURL.path)
        proc.arguments = argv
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        try proc.run()

        lock.lock()
        self.process = proc
        self.outputURL = outputURL
        self.startedAt = Date()
        lock.unlock()
    }

    @discardableResult
    public func stop() -> URL? {
        lock.lock()
        let proc = self.process
        let url = self.outputURL
        self.process = nil
        self.startedAt = nil
        lock.unlock()

        guard let proc else { return url }
        if proc.isRunning {
            Darwin.kill(proc.processIdentifier, SIGINT)
            let deadline = Date().addingTimeInterval(5.0)
            while proc.isRunning && Date() < deadline {
                Thread.sleep(forTimeInterval: 0.05)
            }
            if proc.isRunning { proc.terminate() }
        }
        return url
    }
}

// MARK: - Accessibility Audit (HIG 44pt Tap Target, Missing Labels, Clipping)

public enum SimulatorAXAuditSeverity: String, Codable, Sendable {
    case warning
    case error
}

public struct SimulatorAXAuditIssue: Codable, Equatable, Identifiable, Sendable {
    public var id: String { "\(kind)-\(elementIndex)" }
    public var elementIndex: Int
    public var severity: SimulatorAXAuditSeverity
    public var kind: String
    public var role: String
    public var title: String
    public var detail: String
}

public struct SimulatorAXAuditReport: Codable, Equatable, Sendable {
    public var score: Int
    public var checkedCount: Int
    public var issues: [SimulatorAXAuditIssue]

    public var passed: Bool { issues.isEmpty }
}

public enum SimulatorAXAuditor {
    private static let interactiveRoles: Set<String> = [
        "Button", "TextField", "SecureTextField", "Switch", "CheckBox",
        "RadioButton", "Slider", "Link", "Tab", "MenuItem", "PopUpButton", "SegmentedControl"
    ]

    public static func audit(elements: [SimulatorAXElement], screenSize: CGSize) -> SimulatorAXAuditReport {
        var issues: [SimulatorAXAuditIssue] = []
        var labelBuckets: [String: [SimulatorAXElement]] = [:]
        var checked = 0

        for e in elements where e.isVisible && e.enabled != false {
            let isInteractive = interactiveRoles.contains(e.role) || e.actions.contains("AXPress")
            guard isInteractive else { continue }
            checked += 1

            let w = e.frame.width.rounded()
            let h = e.frame.height.rounded()
            if w < 44 || h < 44 {
                issues.append(SimulatorAXAuditIssue(
                    elementIndex: e.index,
                    severity: (w < 28 || h < 28) ? .error : .warning,
                    kind: "small_tap_target",
                    role: e.role,
                    title: String(localized: "터치 영역 부족 (\(Int(w))×\(Int(h))pt)"),
                    detail: String(localized: "Apple HIG 최소 권장 크기(44×44pt)보다 작습니다.")
                ))
            }

            if e.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                e.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                issues.append(SimulatorAXAuditIssue(
                    elementIndex: e.index,
                    severity: .error,
                    kind: "missing_label",
                    role: e.role,
                    title: String(localized: "접근성 라벨 누락"),
                    detail: String(localized: "\(e.role) 요소에 VoiceOver·자동화용 이름(label)이 없습니다.")
                ))
            } else if !e.label.isEmpty && e.identifier.isEmpty {
                labelBuckets["\(e.role)|\(e.label)", default: []].append(e)
            }

            if screenSize.width > 0 && screenSize.height > 0 && !e.inside && !e.offScreen {
                issues.append(SimulatorAXAuditIssue(
                    elementIndex: e.index,
                    severity: .warning,
                    kind: "clipped_bounds",
                    role: e.role,
                    title: String(localized: "화면 가장자리 잘림"),
                    detail: String(localized: "요소 프레임 일부가 화면 밖으로 벗어났습니다.")
                ))
            }
        }

        for (_, group) in labelBuckets where group.count > 1 {
            for e in group {
                issues.append(SimulatorAXAuditIssue(
                    elementIndex: e.index,
                    severity: .warning,
                    kind: "duplicate_label",
                    role: e.role,
                    title: String(localized: "중복 라벨 “\(e.label)”"),
                    detail: String(localized: "같은 역할·라벨을 가진 요소가 \(group.count)개이며 고유 식별자(identifier)가 없습니다.")
                ))
            }
        }

        issues.sort { ($0.severity == .error ? 0 : 1, $0.elementIndex) < ($1.severity == .error ? 0 : 1, $1.elementIndex) }
        let penalty = issues.reduce(0) { $0 + ($1.severity == .error ? 12 : 5) }
        let score = max(0, 100 - penalty)
        return SimulatorAXAuditReport(score: score, checkedCount: checked, issues: issues)
    }
}

// MARK: - Live Performance Benchmark (Direct Zero-Copy IOSurface & In-Process AX)

public struct SimulatorBenchmarkReport: Codable, Equatable, Sendable {
    public var udid: String
    public var deviceName: String
    public var resolution: String
    public var samples: Int
    public var screenshotMedianMs: Double
    public var screenshotMinMs: Double
    public var jpegStreamMedianMs: Double
    public var axSnapshotMs: Double
    public var axElementCount: Int
    public var freezeMs: Double?
    public var thawMs: Double?
    public var metrics: SimulatorDeviceMetrics

    public func toJSON() -> [String: Any] {
        var dict: [String: Any] = [
            "udid": udid,
            "deviceName": deviceName,
            "resolution": resolution,
            "samples": samples,
            "screenshotMedianMs": (screenshotMedianMs * 100).rounded() / 100,
            "screenshotMinMs": (screenshotMinMs * 100).rounded() / 100,
            "jpegStreamMedianMs": (jpegStreamMedianMs * 100).rounded() / 100,
            "axSnapshotMs": (axSnapshotMs * 100).rounded() / 100,
            "axElementCount": axElementCount,
            "memoryMB": (metrics.memoryMB * 10).rounded() / 10,
            "cpuPercent": (metrics.cpuPercent * 10).rounded() / 10,
            "processes": metrics.processCount,
            "buffers": metrics.bufferMode
        ]
        if let freezeMs { dict["freezeMs"] = (freezeMs * 100).rounded() / 100 }
        if let thawMs { dict["thawMs"] = (thawMs * 100).rounded() / 100 }
        return dict
    }
}

public enum SimulatorBenchmark {
    public static func run(controller: DeviceController, samples: Int = 5, includeFreezeThaw: Bool = false) throws -> SimulatorBenchmarkReport {
        let count = max(1, min(20, samples))
        SimulatorFreezeManager.shared.thawIfNeeded(udid: controller.udid)

        var pngTimes: [Double] = []
        var jpegTimes: [Double] = []
        for _ in 0..<count {
            let t0 = CFAbsoluteTimeGetCurrent()
            _ = try controller.screenshotPNG()
            pngTimes.append((CFAbsoluteTimeGetCurrent() - t0) * 1000.0)

            let t1 = CFAbsoluteTimeGetCurrent()
            _ = try controller.fastStreamJPEG(maxSide: 960, quality: 0.72)
            jpegTimes.append((CFAbsoluteTimeGetCurrent() - t1) * 1000.0)
        }

        let axStart = CFAbsoluteTimeGetCurrent()
        let axSnap = try? controller.axElements()
        let axMs = (CFAbsoluteTimeGetCurrent() - axStart) * 1000.0

        var freezeMs: Double?
        var thawMs: Double?
        if includeFreezeThaw {
            if let f = try? SimulatorFreezeManager.shared.freeze(udid: controller.udid) {
                freezeMs = f.elapsedMs
                if let t = try? SimulatorFreezeManager.shared.thaw(udid: controller.udid) {
                    thawMs = t.elapsedMs
                }
            }
        }

        let sortedPNG = pngTimes.sorted()
        let sortedJPEG = jpegTimes.sorted()
        let fleet = SimulatorTelemetry.shared.summary(bootedUDIDs: [controller.udid], maxAge: 0)
        let metrics = fleet.byUDID[controller.udid] ?? SimulatorDeviceMetrics(udid: controller.udid)
        let px = controller.pixelSize

        return SimulatorBenchmarkReport(
            udid: controller.udid,
            deviceName: controller.name,
            resolution: "\(Int(px.width))×\(Int(px.height))",
            samples: count,
            screenshotMedianMs: sortedPNG[sortedPNG.count / 2],
            screenshotMinMs: sortedPNG.first ?? 0,
            jpegStreamMedianMs: sortedJPEG[sortedJPEG.count / 2],
            axSnapshotMs: axMs,
            axElementCount: axSnap?.elements.count ?? 0,
            freezeMs: freezeMs,
            thawMs: thawMs,
            metrics: metrics
        )
    }
}

extension DeviceController {
    /// 웹 스트리밍·고속 미리보기용 제로카피 IOSurface -> 리사이즈 JPEG 변환.
    public func fastStreamJPEG(maxSide: Int = 1080, quality: Double = 0.72) throws -> Data {
        guard let surface = session.copyFramebufferSurface(),
              let cg = SurfaceImage.cgImage(from: surface) else {
            throw GestureHubError(String(localized: "프레임버퍼를 읽지 못했습니다"))
        }
        let scaled = maxSide > 0 ? SurfaceImage.resized(cg, maxSide: maxSide) : cg
        return try SurfaceImage.jpeg(scaled, quality: quality)
    }
}
