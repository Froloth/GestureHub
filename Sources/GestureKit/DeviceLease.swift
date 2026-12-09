import Foundation
import Darwin

// 여러 에이전트(그리고 GestureHub 앱을 쓰는 사람)가 같은 시뮬레이터를 동시에 조작하지 않게 하는 기기 임대(lease) 관리.
//
// - 기록은 한 파일(registry.json)에 모으고, 읽고 쓸 때마다 registry.lock에 flock을 걸어 프로세스 사이에서도 원자적으로 바꾼다.
// - 임대는 만료 시각(TTL)을 가진다. 프로세스에 묶은 임대는 그 프로세스가 끝나면(시작 시각까지 비교해 PID 재사용을 가린다) 곧바로 풀린다.
// - 기다리는 쪽은 줄(queue)에 표를 넣고, 앞 사람부터 차례로 받는다.
// - 보호 기기: 사람이 지정한 기기는 에이전트가 임대할 수 없다(개인 작업용 시뮬레이터 보호).

public enum LeaseKind: String, Codable, Sendable {
    /// 에이전트가 명시적으로 빌린 임대(gesturectl lease acquire, MCP acquire_device).
    case agent
    /// 명령 하나를 실행하는 동안만 자동으로 잡는 임대.
    case command
    /// GestureHub 앱에서 사람이 조작하는 동안 잡는 임대.
    case human
}

public struct DeviceLease: Codable, Hashable, Sendable, Identifiable {
    public var udid: String
    public var token: String
    public var owner: String
    public var purpose: String?
    public var kind: LeaseKind
    /// 이 임대를 붙잡고 있는 프로세스. 0이면 프로세스와 묶지 않고 만료 시각으로만 관리한다.
    public var pid: Int32
    /// pid의 시작 시각(PID 재사용 판별용).
    public var processStart: Double?
    public var acquiredAt: Date
    public var expiresAt: Date
    public var renewedAt: Date
    /// 임대한 에이전트의 도구·프로젝트·세션. 예전 기록에는 없다(nil).
    public var identity: AgentIdentity?

    public var id: String { token }

    public var remaining: TimeInterval { expiresAt.timeIntervalSinceNow }
}

public struct DeviceProtection: Codable, Hashable, Sendable {
    public var udid: String
    public var note: String?
    public var since: Date
}

/// GestureHub가 직접 만든 풀(pool) 기기. 필요 없으면 지울 수 있다.
public struct PoolDevice: Codable, Hashable, Sendable {
    public var udid: String
    public var name: String
    public var createdAt: Date
    public var createdBy: String
}

struct LeaseTicket: Codable, Hashable, Sendable {
    var token: String
    var owner: String
    var pid: Int32
    var processStart: Double?
    var enqueuedAt: Date
    var deadline: Date
    var identity: AgentIdentity?
    var purpose: String?
}

public struct LeaseQueueEntry: Codable, Hashable, Sendable, Identifiable {
    public var udid: String
    public var token: String
    public var owner: String
    public var identity: AgentIdentity?
    public var purpose: String?
    public var pid: Int32
    public var processStart: Double?
    public var position: Int
    public var enqueuedAt: Date
    public var deadline: Date

    public var id: String { token }
    public var label: String { identity?.label ?? owner }
}

struct LeaseRegistry: Codable {
    var version = 1
    var leases: [String: DeviceLease] = [:]
    var protected: [String: DeviceProtection] = [:]
    var queues: [String: [LeaseTicket]] = [:]
    var pool: [String: PoolDevice] = [:]
}

public enum LeaseError: LocalizedError, Sendable {
    case busy(DeviceLease)
    case protected(DeviceProtection)
    case unknownToken(String)
    case wrongDevice(token: String, leased: String, requested: String)
    case noMatchingDevice(String)
    case storage(String)
    /// 호스트 자원에 맞춘 부팅 한도가 찼다(SimulatorBudgetInspector).
    case budgetExceeded(booted: Int, limit: Int, detail: String)

    public var errorDescription: String? {
        switch self {
        case .busy(let lease):
            let who = lease.kind == .human ? String(localized: "GestureHub에서 사람(\(lease.owner))") : lease.owner
            let remaining = max(0, lease.remaining).formatted(.number.precision(.fractionLength(0)))
            if let purpose = lease.purpose {
                return String(localized: "\(lease.udid) 기기는 \(who)이(가) 사용 중입니다 (\(purpose)). 남은 시간 \(remaining)초")
            }
            return String(localized: "\(lease.udid) 기기는 \(who)이(가) 사용 중입니다. 남은 시간 \(remaining)초")
        case .protected(let p):
            if let note = p.note {
                return String(localized: "\(p.udid) 기기는 보호 기기라 에이전트가 쓸 수 없습니다 (\(note))")
            }
            return String(localized: "\(p.udid) 기기는 보호 기기라 에이전트가 쓸 수 없습니다")
        case .unknownToken(let token):
            return String(localized: "임대 \(token)를 찾지 못했습니다(이미 풀렸거나 만료됨)")
        case .wrongDevice(let token, let leased, let requested):
            return String(localized: "임대 \(token)는 \(leased) 기기용인데 \(requested) 기기에 쓰려고 했습니다")
        case .noMatchingDevice(let query):
            return String(localized: "조건에 맞는 빈 기기가 없습니다: \(query)")
        case .storage(let message):
            return String(localized: "임대 기록을 읽고 쓰지 못했습니다: \(message)")
        case .budgetExceeded(let booted, let limit, let detail):
            return String(localized: "부팅 한도를 넘어 기기를 더 켤 수 없습니다 (켜진 기기 \(booted)대, 한도 \(limit)대).\n\(detail)")
        }
    }
}

/// 프로세스 생존 확인.
public enum ProcessLiveness {
    /// 프로세스 시작 시각(1970 기준 초). 없으면 nil.
    public static func startTime(of pid: Int32) -> Double? {
        guard pid > 0 else { return nil }
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        let tv = info.kp_proc.p_un.__p_starttime
        let value = Double(tv.tv_sec) + Double(tv.tv_usec) / 1_000_000
        return value > 0 ? value : nil
    }

    public static func isAlive(pid: Int32, start: Double?) -> Bool {
        guard pid > 0 else { return true }
        if kill(pid, 0) != 0 && errno == ESRCH { return false }
        guard let start, let now = startTime(of: pid) else { return true }
        return abs(now - start) < 0.5
    }
}

/// 기기 임대 기록. 여러 프로세스가 같은 파일을 함께 쓴다.
public final class LeaseStore: @unchecked Sendable {
    public let directory: URL
    private var registryURL: URL { directory.appendingPathComponent("registry.json") }
    private var lockURL: URL { directory.appendingPathComponent("registry.lock") }

    /// 기본 위치: ~/Library/Application Support/GestureHub/coordination. GESTUREHUB_STATE_DIR로 바꿀 수 있다(시험용).
    public static var defaultDirectory: URL {
        if let custom = ProcessInfo.processInfo.environment["GESTUREHUB_STATE_DIR"], !custom.isEmpty {
            return URL(fileURLWithPath: custom, isDirectory: true)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("GestureHub/coordination", isDirectory: true)
    }

    public static let shared = LeaseStore(directory: LeaseStore.defaultDirectory)

    public init(directory: URL) {
        self.directory = directory
    }

    // MARK: 잠금과 읽기·쓰기

    func withRegistry<T>(_ body: (inout LeaseRegistry) throws -> T) throws -> T {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            throw LeaseError.storage(error.localizedDescription)
        }
        let fd = open(lockURL.path, O_RDWR | O_CREAT, 0o644)
        guard fd >= 0 else { throw LeaseError.storage(String(cString: strerror(errno))) }
        defer { close(fd) }
        guard flock(fd, LOCK_EX) == 0 else { throw LeaseError.storage(String(cString: strerror(errno))) }
        defer { flock(fd, LOCK_UN) }

        var registry = LeaseRegistry()
        if let data = try? Data(contentsOf: registryURL), !data.isEmpty {
            registry = (try? Self.decoder.decode(LeaseRegistry.self, from: data)) ?? LeaseRegistry()
        }
        Self.prune(&registry)
        let before = registry
        let result = try body(&registry)
        if !Self.same(before, registry) || !FileManager.default.fileExists(atPath: registryURL.path) {
            do {
                let data = try Self.encoder.encode(registry)
                try data.write(to: registryURL, options: .atomic)
            } catch {
                throw LeaseError.storage(error.localizedDescription)
            }
        }
        return result
    }

    private static func same(_ a: LeaseRegistry, _ b: LeaseRegistry) -> Bool {
        (try? encoder.encode(a)) == (try? encoder.encode(b))
    }

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    /// 만료됐거나 주인 프로세스가 끝난 임대·표를 지운다.
    static func prune(_ registry: inout LeaseRegistry, now: Date = Date()) {
        registry.leases = registry.leases.filter { _, lease in
            lease.expiresAt > now && ProcessLiveness.isAlive(pid: lease.pid, start: lease.processStart)
        }
        for (udid, tickets) in registry.queues {
            let alive = tickets.filter { $0.deadline > now && ProcessLiveness.isAlive(pid: $0.pid, start: $0.processStart) }
            registry.queues[udid] = alive.isEmpty ? nil : alive
        }
    }

    // MARK: 조회

    public func leases() -> [DeviceLease] {
        (try? withRegistry { Array($0.leases.values) })?.sorted { $0.acquiredAt < $1.acquiredAt } ?? []
    }

    public func lease(for udid: String) -> DeviceLease? {
        try? withRegistry { $0.leases[udid] }
    }

    public func lease(token: String) -> DeviceLease? {
        try? withRegistry { reg in reg.leases.values.first { $0.token == token } }
    }

    public func protections() -> [DeviceProtection] {
        (try? withRegistry { Array($0.protected.values) })?.sorted { $0.since < $1.since } ?? []
    }

    public func isProtected(_ udid: String) -> Bool {
        (try? withRegistry { $0.protected[udid] != nil }) ?? false
    }

    public func waiting(for udid: String) -> Int {
        (try? withRegistry { $0.queues[udid]?.count ?? 0 }) ?? 0
    }

    private static func queueEntries(udid: String, tickets: [LeaseTicket]) -> [LeaseQueueEntry] {
        tickets.enumerated().map { index, t in
            LeaseQueueEntry(udid: udid, token: t.token, owner: t.owner, identity: t.identity,
                            purpose: t.purpose, pid: t.pid, processStart: t.processStart,
                            position: index + 1, enqueuedAt: t.enqueuedAt, deadline: t.deadline)
        }
    }

    public func queue(for udid: String) -> [LeaseQueueEntry] {
        (try? withRegistry { reg in
            Self.queueEntries(udid: udid, tickets: reg.queues[udid] ?? [])
        }) ?? []
    }

    public func allQueues() -> [String: [LeaseQueueEntry]] {
        (try? withRegistry { reg in
            var out: [String: [LeaseQueueEntry]] = [:]
            for (udid, tickets) in reg.queues where !tickets.isEmpty {
                out[udid] = Self.queueEntries(udid: udid, tickets: tickets)
            }
            return out
        }) ?? [:]
    }

    public func poolDevices() -> [PoolDevice] {
        (try? withRegistry { Array($0.pool.values) }) ?? []
    }

    // MARK: 임대

    // MARK: 경계값

    /// 임대 길이의 허용 구간(초). LeaseKeeper는 ttl / 3마다 늘리므로 0·음수·비유한값이 타이머 폭주나 즉시 만료를 만들지 않게 막는다.
    public static let ttlRange: ClosedRange<TimeInterval> = 5...86_400
    /// 비유한값(NaN, ±Infinity)이 들어왔을 때 쓰는 임대 길이.
    public static let defaultTTL: TimeInterval = 900
    /// 차례를 기다리는 시간의 허용 구간(초).
    public static let waitRange: ClosedRange<TimeInterval> = 0...3_600

    /// 비유한값은 `fallback`(기본 900초)으로 바꾸고, 유한값은 5...86_400초로 자른다.
    public static func clampTTL(_ ttl: TimeInterval, fallback: TimeInterval = defaultTTL) -> TimeInterval {
        let value = ttl.isFinite ? ttl : (fallback.isFinite ? fallback : defaultTTL)
        return min(max(value, ttlRange.lowerBound), ttlRange.upperBound)
    }

    /// 비유한값은 `fallback`(기본 0초, 기다리지 않음)으로 바꾸고, 유한값은 0...3_600초로 자른다.
    public static func clampWait(_ wait: TimeInterval, fallback: TimeInterval = 0) -> TimeInterval {
        let value = wait.isFinite ? wait : (fallback.isFinite ? fallback : 0)
        return min(max(value, waitRange.lowerBound), waitRange.upperBound)
    }

    public struct Request: Sendable {
        public var udid: String
        public var owner: String
        public var purpose: String?
        public var kind: LeaseKind
        /// 임대 길이. 쓸 때마다 renew로 늘린다. 언제나 5...86_400초로 맞춘다(비유한값은 900초).
        public var ttl: TimeInterval { didSet { ttl = LeaseStore.clampTTL(ttl) } }
        /// 0이면 프로세스와 묶지 않는다.
        public var pid: Int32
        /// 다른 사람이 쓰고 있으면 이만큼 기다린다. 0이면 바로 실패. 언제나 0...3_600초로 맞춘다(비유한값은 0초).
        public var wait: TimeInterval { didSet { wait = LeaseStore.clampWait(wait) } }
        /// 사람만 쓴다: 다른 임대를 빼앗는다.
        public var force: Bool
        /// 보호 기기라도 빌린다(사람이 앱에서 쓸 때).
        public var ignoreProtection: Bool
        /// 임대한 에이전트의 신원. 만들어지거나 늘어나는 임대에 그대로 남는다.
        public var identity: AgentIdentity?

        public init(udid: String, owner: String, purpose: String? = nil, kind: LeaseKind = .agent, ttl: TimeInterval = 900,
                    pid: Int32 = 0, wait: TimeInterval = 0, force: Bool = false, ignoreProtection: Bool = false,
                    identity: AgentIdentity? = nil) {
            self.udid = udid
            self.owner = owner
            self.purpose = purpose
            self.kind = kind
            self.ttl = LeaseStore.clampTTL(ttl)
            self.pid = pid
            self.wait = LeaseStore.clampWait(wait)
            self.force = force
            self.ignoreProtection = ignoreProtection
            self.identity = identity
        }
    }

    /// 기기를 빌린다. 이미 같은 주인(같은 pid·owner)이 빌린 기기면 그 임대를 늘려 돌려준다.
    public func acquire(_ request: Request, cancel: CancellationFlag? = nil, onWait: ((Int) -> Void)? = nil) throws -> DeviceLease {
        let token = UUID().uuidString.lowercased()
        let start = request.pid > 0 ? ProcessLiveness.startTime(of: request.pid) : nil
        let ttl = Self.clampTTL(request.ttl)
        let deadline = Date().addingTimeInterval(Self.clampWait(request.wait))
        var enqueued = false
        var lastReportedPosition = 0
        defer {
            if enqueued { _ = try? withRegistry { $0.queues[request.udid]?.removeAll { $0.token == token } } }
        }
        while true {
            var waitPosition: Int?
            let outcome: Result<DeviceLease, LeaseError>? = try withRegistry { reg in
                if !request.ignoreProtection, let p = reg.protected[request.udid] { return .failure(.protected(p)) }
                let now = Date()
                if let current = reg.leases[request.udid] {
                    let sameHolder = current.owner == request.owner && current.pid == request.pid && current.kind == request.kind
                    if sameHolder {
                        var renewed = current
                        renewed.expiresAt = max(current.expiresAt, now.addingTimeInterval(ttl))
                        renewed.renewedAt = now
                        renewed.purpose = request.purpose ?? current.purpose
                        renewed.identity = request.identity ?? current.identity
                        reg.leases[request.udid] = renewed
                        return .success(renewed)
                    }
                    if !request.force {
                        if now >= deadline { return .failure(.busy(current)) }
                        if !enqueued {
                            reg.queues[request.udid, default: []].append(LeaseTicket(
                                token: token, owner: request.owner, pid: request.pid, processStart: start,
                                enqueuedAt: now, deadline: deadline.addingTimeInterval(5),
                                identity: request.identity, purpose: request.purpose))
                            enqueued = true
                        }
                        if let idx = reg.queues[request.udid]?.firstIndex(where: { $0.token == token }) {
                            waitPosition = idx + 1
                        }
                        return nil
                    }
                }
                // 비어 있다. 줄이 있으면 맨 앞 사람만 가져간다.
                if !request.force, let first = reg.queues[request.udid]?.first, first.token != token {
                    if now >= deadline {
                        return .failure(.busy(DeviceLease(udid: request.udid, token: first.token, owner: String(localized: "\(first.owner) (대기 1순위)"),
                                                          purpose: nil, kind: .agent, pid: first.pid, processStart: first.processStart,
                                                          acquiredAt: first.enqueuedAt, expiresAt: first.deadline, renewedAt: first.enqueuedAt)))
                    }
                    if !enqueued {
                        reg.queues[request.udid, default: []].append(LeaseTicket(
                            token: token, owner: request.owner, pid: request.pid, processStart: start,
                            enqueuedAt: now, deadline: deadline.addingTimeInterval(5),
                            identity: request.identity, purpose: request.purpose))
                        enqueued = true
                    }
                    if let idx = reg.queues[request.udid]?.firstIndex(where: { $0.token == token }) {
                        waitPosition = idx + 1
                    }
                    return nil
                }
                reg.queues[request.udid]?.removeAll { $0.token == token }
                if reg.queues[request.udid]?.isEmpty == true { reg.queues[request.udid] = nil }
                let lease = DeviceLease(udid: request.udid, token: token, owner: request.owner, purpose: request.purpose,
                                        kind: request.kind, pid: request.pid, processStart: start,
                                        acquiredAt: now, expiresAt: now.addingTimeInterval(ttl), renewedAt: now,
                                        identity: request.identity)
                reg.leases[request.udid] = lease
                return .success(lease)
            }
            switch outcome {
            case .success(let lease):
                enqueued = false
                return lease
            case .failure(let error):
                throw error
            case nil:
                if let pos = waitPosition, pos != lastReportedPosition {
                    lastReportedPosition = pos
                    onWait?(pos)
                }
                if cancel?.isCancelled == true {
                    throw LeaseError.busy(lease(for: request.udid) ?? DeviceLease(
                        udid: request.udid, token: "", owner: String(localized: "알 수 없음"), purpose: nil, kind: .agent, pid: 0, processStart: nil,
                        acquiredAt: Date(), expiresAt: Date(), renewedAt: Date()))
                }
                usleep(150_000)
            }
        }
    }

    /// 임대를 늘린다. 기기가 다른 사람에게 넘어갔으면 unknownToken. ttl은 5...86_400초로 맞춘다.
    @discardableResult
    public func renew(token: String, ttl: TimeInterval) throws -> DeviceLease {
        let ttl = Self.clampTTL(ttl)
        return try withRegistry { reg in
            guard let (udid, lease) = reg.leases.first(where: { $0.value.token == token }) else { throw LeaseError.unknownToken(token) }
            var renewed = lease
            renewed.expiresAt = max(lease.expiresAt, Date().addingTimeInterval(ttl))
            renewed.renewedAt = Date()
            reg.leases[udid] = renewed
            return renewed
        }
    }

    /// 이 임대로 udid 기기를 조작해도 되는지 확인하고, 되면 조금 늘린다.
    @discardableResult
    public func validate(token: String, udid: String, extend ttl: TimeInterval = 0) throws -> DeviceLease {
        try withRegistry { reg in
            guard let lease = reg.leases.values.first(where: { $0.token == token }) else { throw LeaseError.unknownToken(token) }
            guard lease.udid == udid else { throw LeaseError.wrongDevice(token: token, leased: lease.udid, requested: udid) }
            if ttl > 0 {
                let ttl = Self.clampTTL(ttl)
                var renewed = lease
                renewed.expiresAt = max(lease.expiresAt, Date().addingTimeInterval(ttl))
                renewed.renewedAt = Date()
                reg.leases[udid] = renewed
                return renewed
            }
            return lease
        }
    }

    @discardableResult
    public func release(token: String) throws -> DeviceLease? {
        try withRegistry { reg in
            guard let (udid, lease) = reg.leases.first(where: { $0.value.token == token }) else { return nil }
            reg.leases[udid] = nil
            return lease
        }
    }

    /// 기기의 임대를 주인과 상관없이 푼다(사람이 앱에서 가져올 때, 또는 관리 명령).
    @discardableResult
    public func forceRelease(udid: String) throws -> DeviceLease? {
        try withRegistry { reg in
            let lease = reg.leases[udid]
            reg.leases[udid] = nil
            return lease
        }
    }

    /// 이 프로세스가 잡은 임대를 모두 푼다(MCP 서버 종료 등).
    public func releaseAll(pid: Int32) {
        _ = try? withRegistry { reg in
            reg.leases = reg.leases.filter { $0.value.pid != pid }
            for (udid, tickets) in reg.queues {
                let rest = tickets.filter { $0.pid != pid }
                reg.queues[udid] = rest.isEmpty ? nil : rest
            }
        }
    }

    // MARK: 보호 기기

    public func protect(udid: String, note: String?) throws {
        try withRegistry { reg in reg.protected[udid] = DeviceProtection(udid: udid, note: note, since: Date()) }
    }

    public func unprotect(udid: String) throws {
        try withRegistry { reg in reg.protected[udid] = nil }
    }

    // MARK: 풀 기기

    public func registerPool(_ device: PoolDevice) throws {
        try withRegistry { reg in reg.pool[device.udid] = device }
    }

    public func unregisterPool(udid: String) throws {
        try withRegistry { reg in reg.pool[udid] = nil }
    }
}

/// 임대를 쥔 채로 일하는 동안 주기적으로 늘려 주는 도우미(긴 시나리오·MCP 세션용).
/// ttl은 LeaseStore.clampTTL로 5...86_400초에 맞추므로 타이머 간격(ttl / 3)은 언제나 유한한 양수다.
public final class LeaseKeeper: @unchecked Sendable {
    private let store: LeaseStore
    private let token: String
    /// 실제로 쓰는 임대 길이(5...86_400초).
    public let ttl: TimeInterval
    private let lock = NSLock()
    private var timer: DispatchSourceTimer?

    /// 임대를 늘리는 간격(ttl / 3).
    public var renewInterval: TimeInterval { ttl / 3 }

    public init(store: LeaseStore = .shared, token: String, ttl: TimeInterval) {
        self.store = store
        self.token = token
        let ttl = LeaseStore.clampTTL(ttl)
        self.ttl = ttl
        let interval = ttl / 3
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "GestureHub.LeaseKeeper", qos: .default))
        timer.schedule(deadline: .now() + interval, repeating: interval, leeway: .milliseconds(50))
        timer.setEventHandler { [store, token, ttl] in _ = try? store.renew(token: token, ttl: ttl) }
        timer.resume()
        self.timer = timer
    }

    public func stop() {
        let current: DispatchSourceTimer? = lock.withLock {
            defer { timer = nil }
            return timer
        }
        current?.cancel()
    }

    deinit { stop() }
}
