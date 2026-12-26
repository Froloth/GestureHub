import Foundation
import Darwin
import GestureCore

// 에이전트끼리 기기를 협력해서 넘기는 장치.
//
// - AgentIdentity: 임대 주인이 어느 도구·프로젝트·세션인지(임대 기록에 함께 남는다).
// - HandoffStore: "그 기기 쓰고 싶습니다" 요청, 거절, 넘김을 coordination/handoffs.json에 모은다.
//   LeaseStore와 같은 방식으로 handoffs.lock에 flock을 걸어 프로세스 사이에서도 원자적으로 바꾼다.
// - 강제로 빼앗지 않는다. 주인이 보고 풀어 주거나(releaseTo) 이유를 적어 거절한다(declineHandoff).

// MARK: 요청·알림

public struct HandoffRequest: Codable, Hashable, Sendable, Identifiable {
    public enum Status: String, Codable, Sendable { case pending, declined, released }

    public var id: String
    public var udid: String
    public var connection: ConnectionID?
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
        let before = try? Self.encoder.encode(state)
        let spellings = Dictionary(state.requests.map { ($0.id, $0.udid) }, uniquingKeysWith: { first, _ in first })
        for i in state.requests.indices { state.requests[i].udid = state.requests[i].udid.uppercased() }
        // 오래된 요청·알림은 버린다.
        state.requests.removeAll { now.timeIntervalSince($0.resolvedAt ?? $0.requestedAt) > Self.requestLifetime }
        let result = try body(&state)
        for i in state.requests.indices {
            if let spelling = spellings[state.requests[i].id] { state.requests[i].udid = spelling }
        }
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

    private static func isSameHolder(_ identity: AgentIdentity, lease: DeviceLease, ownership: ConnectionLeases?) -> Bool {
        if lease.pid != 0, let ownership, !ownership.isUnbound(lease) { return ownership.owns(lease) }
        if let holderIdentity = lease.identity {
            return holderIdentity.sessionID == identity.sessionID
        }
        return identity.matches(owner: lease.owner)
    }

    /// 다른 에이전트가 빌리고 있는 기기를 달라고 요청한다. 같은 요청자의 대기 중 요청이 있으면 그것을 갱신해 돌려준다.
    @discardableResult
    public func requestHandoff(udid: String, from: AgentIdentity, reason: String? = nil) throws -> HandoffRequest {
        try requestHandoff(udid: udid, from: from, reason: reason, ownership: nil)
    }

    package func requestHandoff(udid: String, from: AgentIdentity, reason: String? = nil,
                               ownership: ConnectionLeases?) throws -> HandoffRequest {
        let udid = udid.uppercased()
        guard let holder = leases.lease(for: udid) else { throw HandoffError.notLeased(udid) }
        if Self.isSameHolder(from, lease: holder, ownership: ownership) { throw HandoffError.ownDevice(udid) }
        let now = Date()
        let active = Set(SessionPresenceStore(directory: directory).activeSessions().compactMap(\.connection))
        return try withState(now: now) { state in
            if let i = state.requests.firstIndex(where: {
                $0.udid == udid && $0.status == .pending && $0.from.sessionID == from.sessionID
                    && ($0.connection == ownership?.client.id || $0.connection.map(active.contains) != true)
            }) {
                state.requests[i].connection = ownership?.client.id
                state.requests[i].from = from
                state.requests[i].reason = reason ?? state.requests[i].reason
                state.requests[i].holderOwner = holder.owner
                state.requests[i].requestedAt = now
                return state.requests[i]
            }
            let request = HandoffRequest(id: UUID().uuidString.lowercased(), udid: udid, connection: ownership?.client.id, from: from, reason: reason,
                                         holderOwner: holder.owner, status: .pending, requestedAt: now)
            state.requests.append(request)
            return request
        }
    }

    /// 주인이 이유를 적어 거절한다.
    @discardableResult
    public func declineHandoff(requestID: String, by: AgentIdentity, note: String? = nil) throws -> HandoffRequest {
        try declineHandoff(requestID: requestID, by: by, note: note, ownership: nil)
    }

    package func declineHandoff(requestID: String, by: AgentIdentity, note: String? = nil, ownership: ConnectionLeases?) throws -> HandoffRequest {
        try withState { state in
            guard let i = state.requests.firstIndex(where: { $0.id == requestID }) else { throw HandoffError.unknownRequest(requestID) }
            guard state.requests[i].status == .pending else { throw HandoffError.notPending(requestID) }
            let udid = state.requests[i].udid
            guard let held = leases.lease(for: udid), Self.isSameHolder(by, lease: held, ownership: ownership) else {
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
        let recipient = recipientOwner.trimmingCharacters(in: .whitespacesAndNewlines)
        let now = Date()
        return try withState(now: now) { state in
            guard let lease = try store.checkedLease(token: token) else { throw LeaseError.unknownToken(token) }
            let open = state.requests.indices.filter {
                let request = state.requests[$0]
                return request.udid == lease.udid && request.status == .pending && request.holderOwner == lease.owner
            }
            let exact = open.filter { state.requests[$0].from.sessionID == recipient }
            let matches = exact.isEmpty ? open.filter { state.requests[$0].from.matches(owner: recipient) } : exact
            guard !recipient.isEmpty, !matches.isEmpty else {
                let names = open.map { state.requests[$0].from.sessionID }.sorted()
                throw GestureHubError("Lease kept. Open requests for \(lease.udid): " + (names.isEmpty ? "none" : names.joined(separator: ", ")))
            }
            guard let released = try store.release(token: token) else { throw LeaseError.unknownToken(token) }
            for i in matches {
                state.requests[i].status = .released
                state.requests[i].resolvedAt = now
                state.requests[i].resolvedBy = released.identity
            }
            return released
        }
    }

    // MARK: 알림

    /// owner(임대 주인 문자열, 세션 ID, 도구 이름)에게 전할 알림.
    /// 주인에게는 아직 기기를 쥐고 있는 동안의 대기 중 요청이, 요청자에게는 거절·넘김 결과가 간다.
    public func pendingNotices(forOwner owner: String) -> [HandoffNotice] {
        pendingNotices(forOwner: owner, ownership: nil)
    }

    package func pendingNotices(forOwner owner: String, ownership: ConnectionLeases?) -> [HandoffNotice] {
        let all = requests()
        let activeByUDID = Dictionary(leases.leases().map { ($0.udid, $0) }) { _, new in new }
        let active = Set(SessionPresenceStore(directory: directory).activeSessions().compactMap(\.connection))
        var notices: [HandoffNotice] = []
        for r in all {
            if r.status != .pending, r.connection == nil,
               r.from.sessionID != (ownership?.client.identity.sessionID ?? owner) { continue }
            if r.status != .pending, let id = r.connection, let ownership, id != ownership.client.id {
                guard !active.contains(id), ownership.client.identity.sessionID == r.from.sessionID else { continue }
            }
            switch r.status {
            case .pending:
                guard let held = activeByUDID[r.udid],
                      held.owner == r.holderOwner,
                      held.owner == owner || held.identity?.matches(owner: owner) == true else { continue }
                if let ownership, !Self.isSameHolder(ownership.client.identity, lease: held, ownership: ownership) {
                    continue
                }
                // Two live connections can share a session. Once the requester leaves, compare sessions again.
                if let sender = r.connection, sender == ownership?.client.id || sender == held.connection { continue }
                if r.connection.map(active.contains) != true, held.identity?.sessionID == r.from.sessionID { continue }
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
