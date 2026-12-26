import Foundation
import Darwin
import GestureCore
import SimBridge
import SimulatorEngine

// 호스트(Mac) 자원에 맞춘 시뮬레이터 부팅 예산과, 다른 도구가 쓰는 기기를 알아보는 점검기.
//
// - 부팅 한도(천장)는 RAM과 남은 디스크로 정한다: min(max(1, RAM GiB / 8), 디스크 15GiB 미만 1 · 30GiB 미만 2 · 그 외 12, 12).
//   천장에서 한 칸(max(1, 천장 - 1))을 뺀 만큼만 일반 부팅에 쓰고, 한 칸은 Xcode Previews 몫으로 남긴다.
// - 사람이 정한 값(천장 덮어쓰기 1...12, 유휴 종료 시간)은 coordination/budget.json에 둔다.
// - 주인 판별은 실패하면 "쓰는 중일 수 있다"로 본다(fail-safe): 읽지 못한 claim 파일, 실패한 ps는 기기를 점유로 친다.
// - 유휴 종료는 Previews·보호 기기·임대 중인 기기·다른 도구가 쓰는 기기를 절대 끄지 않는다.

// MARK: 정책

public struct SimulatorBudgetLimits: Equatable, Sendable {
    /// 켜 둘 수 있는 기기 전체 수(Previews 포함).
    public var ceiling: Int
    /// 일반(Previews가 아닌) 기기를 켤 수 있는 수. 한 칸은 Previews 몫으로 남긴다.
    public var maxBooted: Int
    public var memoryGiB: Int
    /// 남은 디스크(GiB). 알 수 없으면 nil.
    public var freeDiskGiB: Int?
    /// budget.json으로 덮어쓰지 않고 호스트 자원으로 정했으면 true.
    public var automatic: Bool
}

public struct SimulatorBudgetPolicy: Codable, Equatable, Sendable {
    public static let overrideRange = 1...12
    public static let maximumCeiling = 12
    public static let minimumIdleShutdownSeconds: TimeInterval = 60

    /// 호스트 자원으로 정한 천장 대신 쓸 값(1...12로 맞춘다). nil이면 자동.
    public var ceilingOverride: Int? { didSet { ceilingOverride = Self.clampOverride(ceilingOverride) } }
    /// 이만큼 놀고 있는 기기를 끈다(60초 이상으로 맞춘다). nil이면 끄지 않는다.
    public var idleShutdownSeconds: TimeInterval? { didSet { idleShutdownSeconds = Self.clampIdle(idleShutdownSeconds) } }

    public init(ceilingOverride: Int? = nil, idleShutdownSeconds: TimeInterval? = nil) {
        self.ceilingOverride = Self.clampOverride(ceilingOverride)
        self.idleShutdownSeconds = Self.clampIdle(idleShutdownSeconds)
    }

    static func clampOverride(_ value: Int?) -> Int? {
        value.map { min(max($0, overrideRange.lowerBound), overrideRange.upperBound) }
    }

    static func clampIdle(_ value: TimeInterval?) -> TimeInterval? {
        guard let value, value.isFinite else { return nil }
        return min(max(value, minimumIdleShutdownSeconds), 7 * 24 * 3600)
    }

    private enum CodingKeys: String, CodingKey { case schemaVersion, ceilingOverride, idleShutdownSeconds }

    /// 값 하나가 잘못돼도 나머지는 살린다. 파일이 깨졌으면 기본값(자동)이 된다.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let override = (try? c.decodeIfPresent(Int.self, forKey: .ceilingOverride)) ?? nil
        let idle = (try? c.decodeIfPresent(Double.self, forKey: .idleShutdownSeconds)) ?? nil
        self.init(ceilingOverride: override, idleShutdownSeconds: idle)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(1, forKey: .schemaVersion)
        try c.encodeIfPresent(Self.clampOverride(ceilingOverride), forKey: .ceilingOverride)
        try c.encodeIfPresent(Self.clampIdle(idleShutdownSeconds), forKey: .idleShutdownSeconds)
    }

    // MARK: 계산

    /// min(max(1, RAM GiB / 8), 디스크 < 15GiB ? 1 : < 30GiB ? 2 : 12, 12). 디스크를 모르면 디스크 조건은 건너뛴다.
    public static func hardwareCeiling(memoryGiB: Int, freeDiskGiB: Int?) -> Int {
        let byMemory = max(1, memoryGiB / 8)
        let byDisk = freeDiskGiB.map { $0 < 15 ? 1 : $0 < 30 ? 2 : maximumCeiling } ?? maximumCeiling
        return min(byMemory, byDisk, maximumCeiling)
    }

    /// 한 칸은 Xcode Previews 몫.
    public static func defaultMaxBooted(hardwareCeiling: Int) -> Int { max(1, hardwareCeiling - 1) }

    public func limits(memoryBytes: UInt64, freeDiskBytes: Int64?) -> SimulatorBudgetLimits {
        let gib: UInt64 = 1 << 30
        let memory = Int((memoryBytes + gib / 2) / gib)
        let disk = freeDiskBytes.map { Int(max($0, 0) / Int64(gib)) }
        let automatic = Self.hardwareCeiling(memoryGiB: memory, freeDiskGiB: disk)
        let ceiling = Self.clampOverride(ceilingOverride) ?? automatic
        return SimulatorBudgetLimits(ceiling: ceiling, maxBooted: Self.defaultMaxBooted(hardwareCeiling: ceiling),
                                     memoryGiB: memory, freeDiskGiB: disk, automatic: ceilingOverride == nil)
    }

    // MARK: 저장

    public static func fileURL(in directory: URL) -> URL { directory.appendingPathComponent("budget.json") }

    /// 파일이 없거나 깨졌으면 기본값.
    public static func load(from url: URL) -> SimulatorBudgetPolicy {
        guard let data = try? Data(contentsOf: url), !data.isEmpty,
              let policy = try? JSONDecoder().decode(SimulatorBudgetPolicy.self, from: data) else { return SimulatorBudgetPolicy() }
        return policy
    }

    public func save(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: url, options: .atomic)
    }
}

// MARK: 기기·주인 신호

/// 점검기가 보는 기기 한 대.
public struct SimulatorBudgetDevice: Hashable, Sendable {
    public var udid: String
    public var name: String
    public var isBooted: Bool
    /// Xcode Previews용 기기(프로세스 목록에서만 보인다).
    public var isPreviews: Bool

    public init(udid: String, name: String, isBooted: Bool, isPreviews: Bool = false) {
        self.udid = udid
        self.name = name
        self.isBooted = isBooted
        self.isPreviews = isPreviews
    }

    public init(_ info: GHSimDeviceInfo) {
        self.init(udid: info.udid, name: info.name, isBooted: info.isBooted)
    }
}

/// 기기를 쓰고 있을 수 있는 쪽에 대한 단서 하나.
public struct SimulatorOwnerSignal: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable {
        /// GestureHub 임대(LeaseStore).
        case lease
        /// 사람이 지정한 보호 기기.
        case protection
        /// UDID를 인자로 가진 프로세스(xcodebuild, simctl 등).
        case process
        /// 기기 안에서 도는 UI 테스트 러너(-Runner.app).
        case testRunner
        /// ~/.agent-device/device-claims의 claim.
        case agentDevice
        /// 읽지 못한 claim 파일. 어느 기기인지 모르니 모든 기기를 점유로 본다(fail-safe).
        case unreadableClaim
        /// 프로세스 목록을 읽지 못했다. 모든 기기를 점유로 본다(fail-safe).
        case processScanFailed
    }

    public var kind: Kind
    public var by: String
    public var pid: Int32?

    public init(kind: Kind, by: String, pid: Int32? = nil) {
        self.kind = kind
        self.by = by
        self.pid = pid
    }

    /// GestureHub가 직접 아는 주인(임대·보호)이라 이 점검기가 판단을 바꿀 수 없는 신호.
    public var isInternal: Bool { kind == .lease || kind == .protection }
}

public struct SimulatorProcess: Equatable, Sendable {
    public var pid: Int32
    public var parent: Int32
    public var command: String

    public init(pid: Int32, parent: Int32, command: String) {
        self.pid = pid
        self.parent = parent
        self.command = command
    }

    /// 실행 파일 이름.
    public var name: String { String(command.split(separator: " ", maxSplits: 1).first?.split(separator: "/").last ?? "") }
}

// MARK: 스냅샷

public struct SimulatorBudgetSnapshot: Equatable, Sendable {
    public var limits: SimulatorBudgetLimits
    /// 켜져 있는 일반 기기.
    public var booted: [SimulatorBudgetDevice]
    /// 켜져 있는 Previews 기기.
    public var previews: [SimulatorBudgetDevice]
    /// 대문자 UDID → 단서.
    public var owners: [String: [SimulatorOwnerSignal]]
    /// 읽지 못한(깨진) claim 파일 수.
    public var unreadableClaims: Int
    public var processScanFailed: Bool

    /// Leased simulators that are off, without the one that is to start. Each can take a boot slot at any moment.
    public var leasedOff: [String] = []

    public var totalBooted: Int { booted.count + previews.count }

    /// Whether one more simulator may start. The same rule as `SimulatorBudgetInspector.checkCanBoot`.
    public var canBoot: Bool { binding.booted < binding.limit }

    /// 막고 있는 쪽의 (켜진 수, 한도). Counts the leased simulators that are off.
    public var binding: (booted: Int, limit: Int) {
        let (total, normal) = (totalBooted + leasedOff.count, booted.count + leasedOff.count)
        return total >= limits.ceiling ? (total, limits.ceiling) : (normal, limits.maxBooted)
    }

    /// Names the leased simulators that are off, for a person who sees fewer booted ones than the limit.
    public var leasedOffText: String? {
        leasedOff.isEmpty ? nil : "Off simulators with leases: " + leasedOff.joined(separator: ", ")
    }

    /// 이 기기에 대한 모든 단서. 읽지 못한 claim·ps 실패는 모든 기기에 붙는다.
    public func signals(for udid: String) -> [SimulatorOwnerSignal] {
        var out = owners[udid.uppercased()] ?? []
        if unreadableClaims > 0 { out.append(SimulatorOwnerSignal(kind: .unreadableClaim, by: "\(unreadableClaims)")) }
        if processScanFailed { out.append(SimulatorOwnerSignal(kind: .processScanFailed, by: "ps")) }
        return out
    }

    public func isOccupied(_ udid: String) -> Bool { !signals(for: udid).isEmpty }

    /// 한도를 넘었을 때 사용자에게 보여 줄 설명.
    public var detail: String {
        let lines = (booted + previews).map { d -> String in
            let who = d.isPreviews ? "Xcode Previews" : signals(for: d.udid).map { "\($0.kind.rawValue):\($0.by)" }.joined(separator: ", ")
            return "- \(d.name) (\(d.udid))" + (who.isEmpty ? " — idle" : " — \(who)")
        }
        let hint = limits.automatic
            ? String(localized: "한도는 RAM \(limits.memoryGiB)GiB·남은 디스크\(limits.freeDiskGiB.map { " \($0)GiB" } ?? "")로 정했습니다")
            : String(localized: "한도는 budget.json으로 정했습니다")
        return ([hint] + lines).joined(separator: "\n")
    }
}

// MARK: 환경(시험에서 바꿔 끼운다)

public struct SimulatorBudgetEnvironment: Sendable {
    public var memoryBytes: @Sendable () -> UInt64
    public var freeDiskBytes: @Sendable () -> Int64?
    /// nil이면 읽지 못한 것.
    public var processes: @Sendable () -> [SimulatorProcess]?
    /// claim 파일 하나당 한 칸. 읽지 못한 파일은 nil.
    public var claimFiles: @Sendable () -> [Data?]
    public var isProcessAlive: @Sendable (Int32) -> Bool
    public var ownPID: Int32

    public init(memoryBytes: @escaping @Sendable () -> UInt64, freeDiskBytes: @escaping @Sendable () -> Int64?,
                processes: @escaping @Sendable () -> [SimulatorProcess]?, claimFiles: @escaping @Sendable () -> [Data?],
                isProcessAlive: @escaping @Sendable (Int32) -> Bool, ownPID: Int32) {
        self.memoryBytes = memoryBytes
        self.freeDiskBytes = freeDiskBytes
        self.processes = processes
        self.claimFiles = claimFiles
        self.isProcessAlive = isProcessAlive
        self.ownPID = ownPID
    }

    public static var live: SimulatorBudgetEnvironment { live(claimsDirectory: SimulatorBudgetInspector.defaultClaimsDirectory) }

    public static func live(claimsDirectory: URL) -> SimulatorBudgetEnvironment {
        SimulatorBudgetEnvironment(
            memoryBytes: { ProcessInfo.processInfo.physicalMemory },
            freeDiskBytes: {
                let home = FileManager.default.homeDirectoryForCurrentUser
                let coreSim = home.appendingPathComponent("Library/Developer/CoreSimulator/Devices", isDirectory: true)
                let probe = FileManager.default.fileExists(atPath: coreSim.path) ? coreSim : home
                if let bytes = try? probe.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage {
                    return bytes
                }
                var info = statfs()
                return statfs(probe.path, &info) == 0 ? Int64(info.f_bavail) * Int64(info.f_bsize) : nil
            },
            processes: { SimulatorBudgetInspector.readProcesses() },
            claimFiles: { SimulatorBudgetInspector.readClaimFiles(in: claimsDirectory) },
            isProcessAlive: { ProcessLiveness.isAlive(pid: $0, start: nil) },
            ownPID: ProcessInfo.processInfo.processIdentifier)
    }
}

// MARK: 점검기

public struct SimulatorBudgetInspector: Sendable {
    public let directory: URL
    public var clientPID: Int32?
    public var environment: SimulatorBudgetEnvironment

    public static var defaultClaimsDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".agent-device/device-claims", isDirectory: true)
    }

    /// 임대 기록과 같은 coordination 폴더를 쓴다(budget.json, idle-since.json).
    public static let shared = SimulatorBudgetInspector()

    public init(directory: URL = LeaseStore.defaultDirectory, environment: SimulatorBudgetEnvironment = .live, clientPID: Int32? = nil) {
        self.clientPID = clientPID
        self.directory = directory
        self.environment = environment
    }

    public var policyURL: URL { SimulatorBudgetPolicy.fileURL(in: directory) }
    private var idleURL: URL { directory.appendingPathComponent("idle-since.json") }
    private var lockURL: URL { directory.appendingPathComponent("budget.lock") }

    public func policy() -> SimulatorBudgetPolicy { SimulatorBudgetPolicy.load(from: policyURL) }

    // MARK: 스냅샷·검사

    public func snapshot(devices: [SimulatorBudgetDevice], store: LeaseStore) -> SimulatorBudgetSnapshot {
        let limits = policy().limits(memoryBytes: environment.memoryBytes(), freeDiskBytes: environment.freeDiskBytes())
        let processes = environment.processes()
        var previews = processes.map(Self.bootedPreviewDevices) ?? []
        var previewIDs = Set(previews.map { $0.udid.uppercased() })
        for d in devices where d.isBooted && d.isPreviews && !previewIDs.contains(d.udid.uppercased()) {
            previews.append(d)
            previewIDs.insert(d.udid.uppercased())
        }
        let booted = devices.filter { $0.isBooted && !$0.isPreviews && !previewIDs.contains($0.udid.uppercased()) }
        let udids = booted.map { $0.udid.uppercased() }

        var owners: [String: [SimulatorOwnerSignal]] = [:]
        for lease in store.leases() {
            let by = lease.identity?.label ?? lease.owner
            owners[lease.udid.uppercased(), default: []].append(
                SimulatorOwnerSignal(kind: .lease, by: by, pid: lease.pid > 0 ? lease.pid : nil))
        }
        for protection in store.protections() {
            owners[protection.udid.uppercased(), default: []].append(
                SimulatorOwnerSignal(kind: .protection, by: protection.note ?? "protected"))
        }
        if let processes {
            for (udid, signals) in Self.processSignals(udids: udids, processes: processes, ownPID: environment.ownPID, clientPID: clientPID) {
                owners[udid, default: []] += signals
            }
        }
        let claims = Self.agentDeviceOwners(files: environment.claimFiles(), isAlive: environment.isProcessAlive)
        for (udid, signals) in claims.owners { owners[udid, default: []] += signals }

        let on = Set(udids).union(previewIDs), known = Set(devices.map { $0.udid.uppercased() })
        let leasedOff = Set(store.leases().map { $0.udid.uppercased() }).intersection(known).subtracting(on)
        return SimulatorBudgetSnapshot(limits: limits, booted: booted, previews: previews, owners: owners,
                                       unreadableClaims: claims.unreadable, processScanFailed: processes == nil,
                                       leasedOff: leasedOff.sorted())
    }

    public func snapshot(hub: SimulatorHub, store: LeaseStore) -> SimulatorBudgetSnapshot {
        snapshot(devices: hub.devices().map(SimulatorBudgetDevice.init), store: store)
    }

    /// 새 기기를 켜도 되는지. 꽉 찼으면 LeaseError.budgetExceeded.
    /// `excludingUDID`가 주어지면 다른 미부팅 임대 기기(동시 부팅 진행 중)도 슬롯에 합산해 TOCTOU를 막는다.
    public func checkCanBoot(devices: [SimulatorBudgetDevice], store: LeaseStore, excludingUDID: String? = nil) throws {
        let excluded = excludingUDID?.uppercased()
        // Only a call that names its device counts the leased ones that are off: without a name one of them may be meant.
        var snap = snapshot(devices: devices.filter { $0.udid.uppercased() != excluded }, store: store)
        if excluded == nil { snap.leasedOff = [] }
        guard snap.canBoot else {
            throw LeaseError.budgetExceeded(booted: snap.binding.booted, limit: snap.binding.limit,
                                            detail: snap.detail + (snap.leasedOffText.map { " " + $0 } ?? ""))
        }
    }

    public func checkCanBoot(hub: SimulatorHub, store: LeaseStore = .shared) throws {
        try checkCanBoot(devices: hub.devices().map(SimulatorBudgetDevice.init), store: store)
    }

    // MARK: 유휴 종료

    /// idleShutdownSeconds 넘게 놀고 있는 기기를 끈다. 정책이 없으면(nil) 아무것도 하지 않는다.
    /// Previews, 보호 기기, 임대 중인 기기, 다른 도구가 쓰는(또는 쓰는지 알 수 없는) 기기는 끄지 않는다.
    @discardableResult
    public func shutdownIdleDevices(devices: [SimulatorBudgetDevice], store: LeaseStore, now: Date = Date(),
                                    shutdown: (String) throws -> Void) -> [SimulatorBudgetDevice] {
        guard let idle = policy().idleShutdownSeconds else { return [] }
        let snap = snapshot(devices: devices, store: store)
        let previewIDs = Set(snap.previews.map { $0.udid.uppercased() })
        let candidates = snap.booted.filter { !$0.isPreviews && !previewIDs.contains($0.udid.uppercased()) && !snap.isOccupied($0.udid) }

        guard let expired: [SimulatorBudgetDevice] = withIdleState({ since in
            let ids = Set(candidates.map { $0.udid.uppercased() })
            since = since.filter { ids.contains($0.key) }   // 더는 놀지 않는 기기는 시계를 되돌린다.
            for id in ids where since[id] == nil { since[id] = now }
            return candidates.filter { now.timeIntervalSince(since[$0.udid.uppercased()] ?? now) >= idle }
        }) else { return [] }
        var stopped: [SimulatorBudgetDevice] = []
        for device in expired {
            // 종료 직전 짧은 배타 임대를 잡아 방금 임대·보호된 기기나 동시 종료 경합을 막는다.
            guard let guardLease = try? store.acquire(.init(udid: device.udid, owner: "gesturehub-idle-reaper",
                                                            kind: .command, ttl: 30, pid: environment.ownPID, wait: 0)) else {
                continue
            }
            defer { _ = try? store.release(token: guardLease.token) }
            do { try shutdown(device.udid); stopped.append(device) } catch { continue }
        }
        if !stopped.isEmpty {
            _ = withIdleState { since in for d in stopped { since[d.udid.uppercased()] = nil } }
        }
        return stopped
    }

    @discardableResult
    public func shutdownIdleDevices(hub: SimulatorHub, store: LeaseStore = .shared, now: Date = Date()) -> [SimulatorBudgetDevice] {
        shutdownIdleDevices(devices: hub.devices().map(SimulatorBudgetDevice.init), store: store, now: now) { udid in
            try Shell.run("/usr/bin/xcrun", ["simctl", "shutdown", udid])
        }
    }

    /// idle-since.json(UDID → 놀기 시작한 시각)을 flock으로 감싸 고친다. 락을 못 잡으면 fail-safe로 nil.
    @discardableResult
    private func withIdleState<T>(_ body: (inout [String: Date]) -> T) -> T? {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fd = open(lockURL.path, O_RDWR | O_CREAT, 0o600)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        while flock(fd, LOCK_EX) != 0 {
            if errno == EINTR { continue }
            return nil
        }
        defer { flock(fd, LOCK_UN) }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var state = (try? Data(contentsOf: idleURL)).flatMap { try? decoder.decode([String: Date].self, from: $0) } ?? [:]
        let before = state
        let result = body(&state)
        if state != before {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? encoder.encode(state) { try? data.write(to: idleURL, options: .atomic) }
        }
        return result
    }

    // MARK: 순수 함수(시험 대상)

    /// `ps -axww -o pid=,ppid=,command=` 출력을 읽는다.
    public static func parseProcesses(_ text: String) -> [SimulatorProcess] {
        text.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            guard parts.count == 3, let pid = Int32(parts[0]), let ppid = Int32(parts[1]) else { return nil }
            return SimulatorProcess(pid: pid, parent: ppid, command: String(parts[2]))
        }
    }

    /// 실행하지 못하면 nil.
    public static func readProcesses() -> [SimulatorProcess]? {
        autoreleasepool {
            let task = Process()
            let pipe = Pipe()
            task.executableURL = URL(fileURLWithPath: "/bin/ps")
            task.arguments = ["-axww", "-o", "pid=,ppid=,command="]
            task.standardOutput = pipe
            task.standardError = FileHandle.nullDevice
            guard (try? task.run()) != nil else { return nil }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            task.waitUntilExit()
            guard task.terminationStatus == 0 else { return nil }
            return parseProcesses(String(decoding: data, as: UTF8.self))
        }
    }

    /// 켜져 있는 Xcode Previews 기기(`launchd_sim ... /Previews/Simulator Devices/<UDID>/...`).
    public static func bootedPreviewDevices(_ processes: [SimulatorProcess]) -> [SimulatorBudgetDevice] {
        let marker = "/Previews/Simulator Devices/"
        var seen = Set<String>()
        return processes.compactMap { p -> SimulatorBudgetDevice? in
            guard p.name == "launchd_sim", let range = p.command.range(of: marker),
                  let udid = p.command[range.upperBound...].split(separator: "/").first.map(String.init),
                  UUID(uuidString: udid) != nil, seen.insert(udid.uppercased()).inserted else { return nil }
            return SimulatorBudgetDevice(udid: udid.uppercased(), name: "Xcode Previews", isBooted: true, isPreviews: true)
        }.sorted { $0.udid < $1.udid }
    }

    /// launchd_sim 뿌리, `-Runner.app/` 테스트 러너, UDID를 인자로 가진 프로세스(xcodebuild·simctl 등)를 기기별 단서로 모은다.
    /// 이 프로세스 자신과 조상·자손은 무시한다(자기 명령줄에 든 UDID를 점유로 오해하지 않게).
    public static func processSignals(udids: [String], processes: [SimulatorProcess], ownPID: Int32, clientPID: Int32? = nil) -> [String: [SimulatorOwnerSignal]] {
        let byPID = Dictionary(processes.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        func contains(_ command: String, _ udid: String) -> Bool { command.range(of: udid, options: .caseInsensitive) != nil }

        var roots: [Int32: String] = [:]
        for p in processes where p.name == "launchd_sim" {
            if let id = udids.first(where: { contains(p.command, $0) }) { roots[p.pid] = id }
        }
        // 무시할 프로세스: 나, 내 조상, 내 자손.
        let callers = Set([ownPID, clientPID].compactMap { $0 })
        var ignored = Set<Int32>()
        for pid in callers {
            var cur = pid
            while ignored.insert(cur).inserted, let p = byPID[cur], p.parent > 1 { cur = p.parent }
        }
        func origin(_ p: SimulatorProcess) -> (device: String?, ignored: Bool) {
            var node = p
            var device: String?
            for _ in 0..<64 {
                if callers.contains(node.pid) { return (nil, true) }
                device = device ?? roots[node.pid]
                guard node.parent > 1, let parent = byPID[node.parent] else { break }
                node = parent
            }
            return (device, false)
        }

        var out: [String: [SimulatorOwnerSignal]] = [:]
        for p in processes where roots[p.pid] == nil && !ignored.contains(p.pid) {
            let from = origin(p)
            if let id = from.device {
                if p.command.contains("-Runner.app/") {
                    out[id, default: []].append(SimulatorOwnerSignal(kind: .testRunner, by: p.name, pid: p.pid))
                }
            } else if !from.ignored, !p.command.contains("devicectl device info ") {
                for id in udids where contains(p.command, id) {
                    out[id, default: []].append(SimulatorOwnerSignal(kind: .process, by: p.name, pid: p.pid))
                }
            }
        }
        return out
    }

    /// 폴더 안의 *.json을 하나씩 읽는다. 읽지 못한 파일은 nil로 남긴다. 폴더가 있는데 목록을 못 얻어도 nil 하나를 돌려준다(fail-safe).
    public static func readClaimFiles(in directory: URL) -> [Data?] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: directory.path) else { return [] }
        guard let urls = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return [nil] }
        return urls.filter { $0.pathExtension == "json" }.sorted { $0.path < $1.path }.map { try? Data(contentsOf: $0) }
    }

    /// agent-device claim 파일에서 기기별 주인을 뽑는다.
    /// 읽지 못한 것(nil), JSON이 아닌 것, `device.id`·`ownerPid`가 없거나 형식이 틀린 것은 unreadable로 센다(fail-safe).
    /// 주인 프로세스가 이미 끝났으면 낡은 claim이라 무시하고, 시뮬레이터가 아닌 기기 claim도 무시한다.
    public static func agentDeviceOwners(files: [Data?], isAlive: (Int32) -> Bool) -> (owners: [String: [SimulatorOwnerSignal]], unreadable: Int) {
        var owners: [String: [SimulatorOwnerSignal]] = [:]
        var unreadable = 0
        for file in files {
            guard let data = file,
                  let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let device = json["device"] as? [String: Any],
                  let udid = device["id"] as? String, !udid.isEmpty,
                  let number = json["ownerPid"] as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), number.int32Value > 0 else {
                unreadable += 1
                continue
            }
            if let kind = device["kind"] as? String, kind != "simulator" { continue }
            let pid = number.int32Value
            guard isAlive(pid) else { continue }
            let by = [json["session"] as? String, (json["workspace"] as? String).map { ($0 as NSString).lastPathComponent }]
                .compactMap { $0 }.joined(separator: " · ")
            owners[udid.uppercased(), default: []].append(
                SimulatorOwnerSignal(kind: .agentDevice, by: by.isEmpty ? "agent-device" : by, pid: pid))
        }
        return (owners, unreadable)
    }
}

// MARK: 전역 예산 훅 호환(`gesturectl budget --would-boot`)

/// 부팅하려는 기기 세트. 기본 세트(default)와 Xcode Previews 세트(previews).
public enum SimulatorBootSet: String, Sendable, CaseIterable {
    case `default`
    case previews
}

/// `budget --would-boot` 판정. 호스트 PreToolUse 예산 훅이 종료 코드와 `wouldBoot` 객체를 읽는다.
public struct SimulatorWouldBootReport: Equatable, Sendable {
    /// 켜도 된다(또는 이미 켜져 있다).
    public static let exitAllowed: Int32 = 0
    /// 한도가 찼다. 훅은 이 코드일 때만 막는다.
    public static let exitBudgetFull: Int32 = 3

    public var set: SimulatorBootSet
    /// 대문자 UDID. 지정하지 않았으면 nil.
    public var udid: String?
    public var alreadyBooted: Bool
    public var allowed: Bool
    public var reason: String

    public var exitCode: Int32 { allowed ? Self.exitAllowed : Self.exitBudgetFull }

    public var json: [String: Any] {
        var out: [String: Any] = ["set": set.rawValue, "alreadyBooted": alreadyBooted, "allowed": allowed, "reason": reason]
        if let udid { out["udid"] = udid }
        return out
    }
}

extension SimulatorBudgetSnapshot {
    /// 이 세트에 한 대를 더 켤 자리가 있는지. Previews는 전체 천장만, 기본 세트는 천장과 일반 한도를 함께 본다.
    public func fits(_ set: SimulatorBootSet) -> Bool {
        totalBooted < limits.ceiling && (set == .previews || booted.count < limits.maxBooted)
    }

    /// 기기 한 대(또는 지정 없이 새 기기 한 대)를 켜도 되는지 판정한다.
    /// - set이 nil이면 udid가 켜진 Previews 기기일 때 previews, 그 밖에는 default로 본다.
    /// - 이미 켜진 기기(두 세트 중 어디든)는 한도와 상관없이 허용한다.
    public func wouldBoot(udid: String?, set: SimulatorBootSet?) -> SimulatorWouldBootReport {
        let id = udid.flatMap { $0.isEmpty ? nil : $0.uppercased() }
        let previewIDs = Set(previews.map { $0.udid.uppercased() })
        let bootedIDs = Set(booted.map { $0.udid.uppercased() }).union(previewIDs)
        let resolved = set ?? (id.map { previewIDs.contains($0) } == true ? .previews : .default)
        let alreadyBooted = id.map { bootedIDs.contains($0) } ?? false
        let allowed = alreadyBooted || fits(resolved)
        let reason: String
        if alreadyBooted {
            reason = "The device is already booted."
        } else if allowed {
            reason = "There is room to boot one more simulator."
        } else {
            reason = "Booted simulators: \(totalBooted) (default set \(booted.count)); limit \(limits.ceiling) "
                + "(default set \(limits.maxBooted)). Reuse a booted device with owned: false, wait for its session to finish, "
                + "or tell the user."
        }
        return SimulatorWouldBootReport(set: resolved, udid: id, alreadyBooted: alreadyBooted, allowed: allowed, reason: reason)
    }

    /// `budget --would-boot --json` 출력. 호스트 예산 훅(sim-budget-gate)이 읽는 키를 모두 담는다:
    /// `devices[{name, udid, set, owned, mine, owners[{kind, by, pid}]}]`, `booted{total, default, previews}`, `limits`, `wouldBoot`.
    /// - mine: 이 호출을 한 세션이 쥔 기기(대문자 UDID).
    public func hookJSON(mine: Set<String>, wouldBoot: SimulatorWouldBootReport? = nil) -> [String: Any] {
        let mineIDs = Set(mine.map { $0.uppercased() })
        func row(_ d: SimulatorBudgetDevice, _ set: SimulatorBootSet) -> [String: Any] {
            let signals = signals(for: d.udid)
            return ["name": d.name, "udid": d.udid.uppercased(), "set": set.rawValue,
                    "owned": !signals.isEmpty, "mine": mineIDs.contains(d.udid.uppercased()),
                    "owners": signals.map { s -> [String: Any] in
                        ["kind": s.kind.rawValue, "by": s.by, "pid": s.pid.map { Int($0) as Any } ?? NSNull()]
                    }]
        }
        var out: [String: Any] = [
            "devices": booted.map { row($0, .default) } + previews.map { row($0, .previews) },
            "booted": ["total": totalBooted, "default": booted.count, "defaultSet": booted.count, "previews": previews.count],
            "limits": ["ceiling": limits.ceiling, "maxBooted": limits.maxBooted, "total": limits.ceiling, "defaultSet": limits.maxBooted,
                       "memoryGiB": limits.memoryGiB, "freeDiskGiB": limits.freeDiskGiB.map { $0 as Any } ?? NSNull(),
                       "automatic": limits.automatic] as [String: Any],
            "canBoot": ["default": fits(.default), "previews": fits(.previews)],
            "unreadableClaims": unreadableClaims,
            "processScanFailed": processScanFailed,
        ]
        if let wouldBoot { out["wouldBoot"] = wouldBoot.json }
        return out
    }

    /// 이 세션이 쥔 기기: 임대의 세션 ID가 같거나(`pid-`로 시작하는 임시 ID는 빼고), 임대를 쥔 프로세스가 이 프로세스나 그 조상인 기기.
    public static func mine(leases: [DeviceLease], identity: AgentIdentity, ancestors: Set<Int32>) -> Set<String> {
        let session = identity.sessionID.hasPrefix("pid-") ? nil : identity.sessionID
        return Set(leases.filter { lease in
            (session != nil && lease.identity?.sessionID == session) || (lease.pid > 0 && ancestors.contains(lease.pid))
        }.map { $0.udid.uppercased() })
    }
}

extension SimulatorBudgetInspector {
    /// `pid`와 그 조상(launchd 1 제외). 프로세스 목록을 읽지 못하면 `pid`만.
    public static func ancestors(of pid: Int32, in processes: [SimulatorProcess]?) -> Set<Int32> {
        var out: Set<Int32> = [pid]
        guard let processes else { return out }
        let byPID = Dictionary(processes.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        var cur = pid
        while let p = byPID[cur], p.parent > 1, out.insert(p.parent).inserted { cur = p.parent }
        return out
    }
}
