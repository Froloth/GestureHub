import Foundation
import GestureCore

/// 활성 에이전트 세션이 지금 무엇을 하고 있는지 나타낸다.
public enum SessionActivityState: Codable, Hashable, Sendable {
    case idle
    case busy(tool: String, action: String, udid: String?)
    case waitingDevice(udid: String, position: Int, purpose: String?)
    case waitingBudget(position: Int, purpose: String?)

    public var kind: String {
        switch self {
        case .idle: return "idle"
        case .busy: return "busy"
        case .waitingDevice: return "waiting_device"
        case .waitingBudget: return "waiting_budget"
        }
    }

    public var summary: String {
        switch self {
        case .idle:
            return String(localized: "대기 중(유휴)")
        case .busy(let tool, let action, let udid):
            let op = action.isEmpty ? tool : "\(tool).\(action)"
            if let udid, !udid.isEmpty {
                return "\(op) · \(udid.prefix(8))"
            }
            return op
        case .waitingDevice(let udid, let position, let purpose):
            let suffix = purpose.map { " (\($0))" } ?? ""
            return String(localized: "기기 대기 #\(position) · \(udid.prefix(8))\(suffix)")
        case .waitingBudget(let position, let purpose):
            let suffix = purpose.map { " (\($0))" } ?? ""
            return String(localized: "예산 대기 #\(position)\(suffix)")
        }
    }
}

/// coordination/sessions/<id>.json에 기록되는 살아 있는 에이전트 세션 상태.
public struct AgentSessionRecord: Codable, Hashable, Sendable, Identifiable {
    public var identity: AgentIdentity
    public var owner: String
    public var pid: Int32
    public var processStart: Double?
    public var serverPID: Int32?
    public var serverStart: Double?
    public var startedAt: Date
    public var lastSeenAt: Date
    public var state: SessionActivityState
    public var leasedUDIDs: [String]

    public var connection: ConnectionID?
    public var id: String { connection?.string ?? "\(identity.sessionID)-\(pid)" }

    public init(identity: AgentIdentity, owner: String, pid: Int32, processStart: Double?,
                startedAt: Date, lastSeenAt: Date, state: SessionActivityState, leasedUDIDs: [String] = []) {
        self.identity = identity
        self.owner = owner
        self.pid = pid
        self.processStart = processStart
        self.startedAt = startedAt
        self.lastSeenAt = lastSeenAt
        self.state = state
        self.leasedUDIDs = leasedUDIDs
    }
}

/// 프로세스별 lock-free 하트비트 파일을 coordination/sessions/에 저장·조회한다.
public final class SessionPresenceStore: @unchecked Sendable {
    public static let shared = SessionPresenceStore(directory: LeaseStore.defaultDirectory)
    public static let staleTimeout: TimeInterval = 120

    public let directory: URL
    private let isAlive: @Sendable (Int32, Double?) -> Bool
    private var sessionsDirectory: URL { directory.appendingPathComponent("sessions", isDirectory: true) }

    public init(directory: URL, isAlive: (@Sendable (Int32, Double?) -> Bool)? = nil) {
        self.directory = directory
        self.isAlive = isAlive ?? { pid, start in ProcessLiveness.isAlive(pid: pid, start: start) }
    }

    private static func safeStem(_ sessionID: String, pid: Int32) -> String {
        let trimmed = sessionID.trimmingCharacters(in: .whitespacesAndNewlines)
        var encoded = ""
        encoded.reserveCapacity(trimmed.count)
        for byte in trimmed.utf8 {
            let isAllowed = (byte >= 0x30 && byte <= 0x39)
                || (byte >= 0x41 && byte <= 0x5A)
                || (byte >= 0x61 && byte <= 0x7A)
                || byte == 0x2D
                || byte == 0x5F
            if isAllowed {
                encoded.append(Character(UnicodeScalar(byte)))
            } else {
                encoded.append(String(format: "%%%02X", byte))
            }
        }
        let prefix = encoded.isEmpty ? "session" : String(encoded.prefix(120))
        return "\(prefix)-\(pid).json"
    }

    private func fileURL(sessionID: String, pid: Int32) -> URL? {
        let dir = sessionsDirectory.standardizedFileURL
        let url = dir.appendingPathComponent(Self.safeStem(sessionID, pid: pid)).standardizedFileURL
        guard url.deletingLastPathComponent() == dir else { return nil }
        return url
    }

    public func update(_ record: AgentSessionRecord) {
        let dir = sessionsDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let url = fileURL(sessionID: record.connection?.string ?? record.identity.sessionID, pid: record.pid),
              let data = try? Self.encoder.encode(record) else { return }
        try? data.write(to: url, options: .atomic)
    }

    public func remove(sessionID: String, pid: Int32) {
        guard let url = fileURL(sessionID: sessionID, pid: pid) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    public func activeSessions(now: Date = Date(), pruneDead: Bool = true) -> [AgentSessionRecord] {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: sessionsDirectory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        var records: [AgentSessionRecord] = []
        for url in files where url.pathExtension == "json" {
            guard let data = try? Data(contentsOf: url),
                  let record = try? Self.decoder.decode(AgentSessionRecord.self, from: data) else {
                if pruneDead { try? FileManager.default.removeItem(at: url) }
                continue
            }
            let alive = isAlive(record.pid, record.processStart)
            let fresh = now.timeIntervalSince(record.lastSeenAt) <= Self.staleTimeout
            let hosted = record.serverPID.map { isAlive($0, record.serverStart) } ?? true
            if alive && hosted && fresh {
                records.append(record)
            } else if pruneDead {
                try? FileManager.default.removeItem(at: url)
            }
        }
        return records.sorted {
            if $0.startedAt != $1.startedAt { return $0.startedAt < $1.startedAt }
            return $0.id < $1.id
        }
    }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}
