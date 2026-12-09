import Foundation
import Darwin

// 에이전트끼리 기기를 협력해서 넘기는 장치.
//
// - AgentIdentity: 임대 주인이 어느 도구·프로젝트·세션인지(임대 기록에 함께 남는다).
// - HandoffStore: "그 기기 쓰고 싶습니다" 요청, 거절, 넘김을 coordination/handoffs.json에 모은다.
//   LeaseStore와 같은 방식으로 handoffs.lock에 flock을 걸어 프로세스 사이에서도 원자적으로 바꾼다.
// - 강제로 빼앗지 않는다. 주인이 보고 풀어 주거나(releaseTo) 이유를 적어 거절한다(declineHandoff).

// MARK: 신원

public struct AgentIdentity: Codable, Hashable, Sendable {
    /// 도구 이름(예: "Claude Code", "Codex", "Antigravity", "Paseo", "terminal").
    public var agentName: String
    /// 모델 제공자(예: "Anthropic", "OpenAI", "Google"). 모르면 "local".
    public var provider: String
    /// git 저장소 폴더 이름(개인 경로는 담지 않는다). 모르면 빈 문자열.
    public var project: String
    public var sessionID: String

    public init(agentName: String, provider: String, project: String = "", sessionID: String) {
        self.agentName = agentName
        self.provider = provider
        self.project = project
        self.sessionID = sessionID
    }

    public var label: String { project.isEmpty ? agentName : "\(agentName) · \(project)" }

    /// 임대 owner 문자열이 이 신원을 가리키는지(세션, 도구 이름, 라벨 중 하나가 같으면).
    public func matches(owner: String) -> Bool {
        !owner.isEmpty && (owner == sessionID || owner == agentName || owner == label)
    }

    /// 환경변수와 작업 폴더로 신원을 알아낸다.
    /// Claude Code(CLAUDECODE, CLAUDE_CODE_*), Codex(CODEX_*), Antigravity(ANTIGRAVITY_*, AGY_*), Paseo(PASEO_AGENT_ID), Orca(ORCA_AGENT_ID)를 가린다.
    /// Paseo나 Orca 안에서 도는 에이전트는 "<도구> via Paseo|Orca"가 되고, 세션 ID는 각 오케스트레이터의 ID를 쓴다.
    public static func detectedFromEnvironment(env: [String: String] = ProcessInfo.processInfo.environment,
                                               cwd: String = FileManager.default.currentDirectoryPath) -> AgentIdentity {
        func has(_ prefixes: String...) -> Bool { env.keys.contains { key in prefixes.contains { key.hasPrefix($0) } } }
        func first(_ keys: String...) -> String? { keys.lazy.compactMap { env[$0] }.first { !$0.isEmpty } }

        var name: String?, provider = "local", session: String?
        if env["CLAUDECODE"] != nil || has("CLAUDE_CODE_") {
            (name, provider) = ("Claude Code", "Anthropic")
            session = first("CLAUDE_CODE_HOST_SESSION_ID", "CLAUDE_CODE_SESSION_ID")
        } else if has("CODEX_") {
            (name, provider) = ("Codex", "OpenAI")
            session = first("CODEX_SESSION_ID", "CODEX_THREAD_ID")
        } else if has("ANTIGRAVITY_", "AGY_") {
            (name, provider) = ("Antigravity", "Google")
            session = first("ANTIGRAVITY_SESSION_ID", "AGY_SESSION_ID")
        }
        if let paseo = first("PASEO_AGENT_ID") {
            name = name.map { "\($0) via Paseo" } ?? "Paseo"
            session = paseo
        } else if let orca = first("ORCA_AGENT_ID") {
            name = name.map { "\($0) via Orca" } ?? "Orca"
            session = session ?? orca
        }
        let directory = first("CLAUDE_PROJECT_DIR", "PASEO_AGENT_CWD", "ORCA_WORKTREE") ?? cwd
        return AgentIdentity(agentName: name ?? "terminal", provider: provider, project: projectName(directory: directory),
                             sessionID: session ?? "pid-\(ProcessInfo.processInfo.processIdentifier)")
    }

    /// 위로 올라가며 .git(폴더나 워크트리 파일)이 있는 곳의 이름. 없으면 작업 폴더 이름(홈·루트면 빈 문자열).
    static func projectName(directory: String) -> String {
        let start = URL(fileURLWithPath: directory).standardizedFileURL
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        var url = start
        for _ in 0..<32 where url.path != "/" && url.path != home {
            if FileManager.default.fileExists(atPath: url.appendingPathComponent(".git").path) { return url.lastPathComponent }
            url = url.deletingLastPathComponent()
        }
        return start.path == "/" || start.path == home ? "" : start.lastPathComponent
    }
}

// MARK: 요청·알림

public struct HandoffRequest: Codable, Hashable, Sendable, Identifiable {
    public enum Status: String, Codable, Sendable { case pending, declined, released }

    public var id: String
    public var udid: String
    public var from: AgentIdentity
    public var reason: String?
    /// 요청했을 때 기기를 쥐고 있던 임대 주인.
    public var holderOwner: String
    public var status: Status
    public var requestedAt: Date
    public var resolvedAt: Date?
    /// 거절·넘김을 한 쪽과 남긴 말.
    public var resolvedBy: AgentIdentity?
    public var note: String?
}

public struct HandoffNotice: Codable, Hashable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable {
        /// (주인에게) 다른 에이전트가 기기를 달라고 한다.
        case requested
        /// (요청자에게) 거절당했다.
        case declined
        /// (요청자에게) 기기가 풀렸다. 지금 빌리면 된다.
        case released
    }

    public var requestID: String
    public var udid: String
    public var kind: Kind
    /// 상대 쪽: requested면 요청자, declined·released면 주인.
    public var counterpart: AgentIdentity?
    public var message: String
    public var at: Date

    public var id: String { "\(requestID):\(kind.rawValue)" }
}

public enum HandoffError: LocalizedError, Sendable {
    case notLeased(String)
    case ownDevice(String)
    case notHolder(String)
    case unknownRequest(String)
    case notPending(String)

    public var errorDescription: String? {
        switch self {
        case .notLeased(let udid): return String(localized: "\(udid) 기기는 아무도 빌리지 않았습니다. 바로 빌리면 됩니다")
        case .ownDevice(let udid): return String(localized: "\(udid) 기기는 이미 요청자가 빌리고 있습니다")
        case .notHolder(let udid): return String(localized: "\(udid) 기기의 현재 임대 주인만 요청을 거절할 수 있습니다")
        case .unknownRequest(let id): return String(localized: "넘김 요청 \(id)를 찾지 못했습니다(이미 지났거나 없음)")
        case .notPending(let id): return String(localized: "넘김 요청 \(id)는 이미 처리됐습니다")
        }
    }
}

struct HandoffState: Codable {
    var version = 1
    var requests: [HandoffRequest] = []
}

// MARK: 저장소

public final class HandoffStore: @unchecked Sendable {
    public static let requestLifetime: TimeInterval = 30 * 60

    public let directory: URL
    /// 주인 확인에 쓰는 임대 기록. 기본은 같은 폴더.
    public let leases: LeaseStore
    private var stateURL: URL { directory.appendingPathComponent("handoffs.json") }
    private var lockURL: URL { directory.appendingPathComponent("handoffs.lock") }

    public static let shared = HandoffStore(directory: LeaseStore.defaultDirectory)

    public init(directory: URL, leases: LeaseStore? = nil) {
        self.directory = directory
        self.leases = leases ?? LeaseStore(directory: directory)
    }

    func withState<T>(now: Date = Date(), _ body: (inout HandoffState) throws -> T) throws -> T {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            throw LeaseError.storage(error.localizedDescription)
        }
        let fd = open(lockURL.path, O_RDWR | O_CREAT, 0o600)
        guard fd >= 0 else { throw LeaseError.storage(String(cString: strerror(errno))) }
        defer { close(fd) }
        while flock(fd, LOCK_EX) != 0 {
            if errno == EINTR { continue }
            throw LeaseError.storage(String(cString: strerror(errno)))
        }
        defer { flock(fd, LOCK_UN) }

        var state = HandoffState()
        if let data = try? Data(contentsOf: stateURL), !data.isEmpty {
            state = (try? Self.decoder.decode(HandoffState.self, from: data)) ?? HandoffState()
        }
        // 오래된 요청·알림은 버린다.
        state.requests.removeAll { now.timeIntervalSince($0.resolvedAt ?? $0.requestedAt) > Self.requestLifetime }
        let before = (try? Self.encoder.encode(state))
        let result = try body(&state)
        let after = try? Self.encoder.encode(state)
        if before != after || !FileManager.default.fileExists(atPath: stateURL.path) {
            do {
                try (after ?? Self.encoder.encode(state)).write(to: stateURL, options: .atomic)
            } catch {
                throw LeaseError.storage(error.localizedDescription)
            }
        }
        return result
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

    // MARK: 조회

    public func requests() -> [HandoffRequest] {
        (try? withState { $0.requests })?.sorted { $0.requestedAt < $1.requestedAt } ?? []
    }

    // MARK: 요청·거절·넘김

    private static func isSameHolder(_ identity: AgentIdentity, lease: DeviceLease) -> Bool {
        if let holderIdentity = lease.identity {
            return holderIdentity.sessionID == identity.sessionID
        }
        return identity.matches(owner: lease.owner)
    }

    /// 다른 에이전트가 빌리고 있는 기기를 달라고 요청한다. 같은 요청자의 대기 중 요청이 있으면 그것을 갱신해 돌려준다.
    @discardableResult
    public func requestHandoff(udid: String, from: AgentIdentity, reason: String? = nil) throws -> HandoffRequest {
        guard let holder = leases.lease(for: udid) else { throw HandoffError.notLeased(udid) }
        if Self.isSameHolder(from, lease: holder) { throw HandoffError.ownDevice(udid) }
        let now = Date()
        return try withState(now: now) { state in
            if let i = state.requests.firstIndex(where: { $0.udid == udid && $0.status == .pending && $0.from.sessionID == from.sessionID }) {
                state.requests[i].from = from
                state.requests[i].reason = reason ?? state.requests[i].reason
                state.requests[i].holderOwner = holder.owner
                state.requests[i].requestedAt = now
                return state.requests[i]
            }
            let request = HandoffRequest(id: UUID().uuidString.lowercased(), udid: udid, from: from, reason: reason,
                                         holderOwner: holder.owner, status: .pending, requestedAt: now)
            state.requests.append(request)
            return request
        }
    }

    /// 주인이 이유를 적어 거절한다.
    @discardableResult
    public func declineHandoff(requestID: String, by: AgentIdentity, note: String? = nil) throws -> HandoffRequest {
        try withState { state in
            guard let i = state.requests.firstIndex(where: { $0.id == requestID }) else { throw HandoffError.unknownRequest(requestID) }
            guard state.requests[i].status == .pending else { throw HandoffError.notPending(requestID) }
            let udid = state.requests[i].udid
            guard let held = leases.lease(for: udid), Self.isSameHolder(by, lease: held) else {
                throw HandoffError.notHolder(udid)
            }
            state.requests[i].status = .declined
            state.requests[i].resolvedAt = Date()
            state.requests[i].resolvedBy = by
            state.requests[i].note = note
            return state.requests[i]
        }
    }

    /// 임대를 풀고 받을 쪽(recipientOwner)에게 풀렸다고 알린다. 받을 쪽의 대기 중 요청이 없으면 직접 넘김 기록을 새로 남긴다.
    /// 받을 쪽이 직접 다시 빌려야 하며(대기열 순서가 지켜진다), 풀린 임대를 돌려준다.
    @discardableResult
    public func releaseTo(token: String, recipientOwner: String, store: LeaseStore? = nil) throws -> DeviceLease {
        let store = store ?? leases
        guard let released = try store.release(token: token) else { throw LeaseError.unknownToken(token) }
        let recipient = recipientOwner.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !recipient.isEmpty else { return released }
        let now = Date()
        try withState(now: now) { state in
            let exactIndices = state.requests.indices.filter {
                state.requests[$0].udid == released.udid && state.requests[$0].status == .pending && state.requests[$0].from.sessionID == recipient
            }
            let matchedIndices = exactIndices.isEmpty
                ? state.requests.indices.filter {
                    state.requests[$0].udid == released.udid && state.requests[$0].status == .pending && state.requests[$0].from.matches(owner: recipient)
                }
                : exactIndices
            for i in matchedIndices {
                state.requests[i].status = .released
                state.requests[i].resolvedAt = now
                state.requests[i].resolvedBy = released.identity
            }
            if matchedIndices.isEmpty {
                state.requests.append(HandoffRequest(
                    id: UUID().uuidString.lowercased(), udid: released.udid,
                    from: AgentIdentity(agentName: recipient, provider: "local", sessionID: recipient),
                    reason: nil, holderOwner: released.owner, status: .released, requestedAt: now,
                    resolvedAt: now, resolvedBy: released.identity, note: nil))
            }
        }
        return released
    }

    // MARK: 알림

    /// owner(임대 주인 문자열, 세션 ID, 도구 이름)에게 전할 알림.
    /// 주인에게는 아직 기기를 쥐고 있는 동안의 대기 중 요청이, 요청자에게는 거절·넘김 결과가 간다.
    public func pendingNotices(forOwner owner: String) -> [HandoffNotice] {
        let all = requests()
        let activeByUDID = Dictionary(leases.leases().map { ($0.udid, $0) }) { _, new in new }
        var notices: [HandoffNotice] = []
        for r in all {
            switch r.status {
            case .pending:
                guard let held = activeByUDID[r.udid],
                      held.owner == r.holderOwner,
                      held.identity?.sessionID != r.from.sessionID,
                      held.owner == owner || held.identity?.matches(owner: owner) == true else { continue }
                notices.append(HandoffNotice(
                    requestID: r.id, udid: r.udid, kind: .requested, counterpart: r.from,
                    message: String(localized: "\(r.from.label)이(가) \(r.udid) 기기를 달라고 합니다\(r.reason.map { " (\($0))" } ?? ""). 다 썼으면 풀어 주고, 계속 써야 하면 이유를 적어 거절하세요"),
                    at: r.requestedAt))
            case .declined where r.from.matches(owner: owner):
                notices.append(HandoffNotice(
                    requestID: r.id, udid: r.udid, kind: .declined, counterpart: r.resolvedBy,
                    message: String(localized: "\(r.udid) 기기 요청이 거절됐습니다\(r.note.map { ": \($0)" } ?? "")"),
                    at: r.resolvedAt ?? r.requestedAt))
            case .released where r.from.matches(owner: owner) && activeByUDID[r.udid] == nil:
                notices.append(HandoffNotice(
                    requestID: r.id, udid: r.udid, kind: .released, counterpart: r.resolvedBy,
                    message: String(localized: "\(r.udid) 기기가 풀렸습니다. 지금 빌릴 수 있습니다"),
                    at: r.resolvedAt ?? r.requestedAt))
            default:
                continue
            }
        }
        return notices.sorted { $0.at < $1.at }
    }
}
