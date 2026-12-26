import AppKit
#if canImport(HubCore)
import HubCore
#endif

struct MacServices {
    let companion: CompanionBridge
    let tutor: TutorRuntime
}

extension MacServices {
    init() {
        let companion = CompanionBridge()
        self.init(companion: companion, tutor: TutorRuntime(companion: companion))
    }
}

public final class AgentSession {
    let desktop = DesktopState()
    let pages = BrowserPages()
    private let label: String?
    /// The list of the client. It decides the names of the parameters and the words of the answers.
    let list: CallerList
    public let activityID: UUID
    let connectedAt = Date()
    let services: MacServices
    let statusLock = NSLock()
    let changed: () -> Void
    let closed: () -> Void
    let inbound = DispatchGroup()
    private let writer: ([String: Any]) -> Void
    let dispatchQueue = DispatchQueue(label: "mac-cu.session")
    private var endedChain: (id: String, app: NSRunningApplication)?
    var lastEndedDesktopChain: (id: String, app: NSRunningApplication)? {
        get { lock.withLock { endedChain } }
        set { lock.withLock { endedChain = newValue } }
    }
    var agent = "?", version = ""
    /// Only the worker of the connection changes these two. `help` reads them beside it.
    private var consents: (apps: Set<String>, leases: [String: RemoteAppLease]) = ([], [:])
    var approvedApps: Set<String> {
        get { lock.withLock { consents.apps } }
        set { lock.withLock { consents.apps = newValue } }
    }
    var remoteLeases: [String: RemoteAppLease] {
        get { lock.withLock { consents.leases } }
        set { lock.withLock { consents.leases = newValue } }
    }
    private var peerIdentity: MacAgentIdentity?
    var identity: MacAgentIdentity? {
        get { lock.withLock { peerIdentity } }
        set { lock.withLock { peerIdentity = newValue } }
    }
    var approvalLabel: String { label ?? identity?.label ?? "mac-cu · \(activityID.uuidString)" }
    var current: (tool: String, target: String, started: Date)?
    var queuedState: (resource: String, position: Int, since: Date)?
    private let lock = NSLock()
    let waits = DispatchGroup()
    let scripts = DispatchGroup()
    var pendingWaitStarted: (() -> Void)?
    var pendingTurn: MacTurn? // Only on dispatchQueue.
    private let running = NSHashTable<MacCall>.weakObjects()
    private var disconnected = false, requestID = "", cancelledIDs: Set<String> = []

    init(services: MacServices = MacServices(), activityID: UUID = UUID(), label: String? = nil,
         identity: MacAgentIdentity? = nil, version: String = "", list: CallerList = .old, changed: @escaping () -> Void = {},
         closed: @escaping () -> Void = {}, writer: @escaping ([String: Any]) -> Void = { _ in }) {
        self.activityID = activityID
        self.label = label
        self.services = services
        peerIdentity = identity
        agent = identity?.agent ?? "?"
        self.version = version
        self.list = list
        self.changed = changed
        self.closed = closed
        self.writer = writer
    }

    private let writeLock = NSLock()
    /// Tutor wait can reply from a separate queue. Never interleave replies.
    func write(_ message: [String: Any]) { writeLock.withLock { if !isDisconnected { writer(message) } } }
    // Only the acknowledgement of a hosted quit may be sent after the fence.
    func replyToQuit(_ message: [String: Any]) { writeLock.withLock { writer(message) } }
    func beginRequest(_ id: Any?) { lock.withLock { requestID = id.map { String(reflecting: $0) } ?? "" } }
    func register(_ call: MacCall) {
        let closed = lock.withLock {
            running.add(call)
            return disconnected || cancelledIDs.contains(call.requestKey)
        }
        if closed { call.closeInput() }
    }

    func cancelRequest(_ id: Any) {
        let key = String(reflecting: id)
        let calls = lock.withLock {
            cancelledIDs.insert(key)
            return running.allObjects.filter { $0.requestKey == key }
        }
        wakeAndFence(calls)
    }

    // Event delivery holds its call lock before checking the connection, never the reverse.
    private func wakeAndFence(_ calls: [MacCall]) {
        coordination.wakeWaiters()
        macSections.wakeWaiters()
        services.tutor.wakeWaiters()
        for call in calls { call.closeInput() }
    }
    func endRequest() { lock.withLock { cancelledIDs.remove(requestID); requestID = "" } }
    var isDisconnected: Bool { lock.withLock { disconnected } }
    func disconnect() {
        let calls = lock.withLock {
            disconnected = true
            return running.allObjects
        }
        wakeAndFence(calls)
    }
    var requestCancelled: Bool { lock.withLock { disconnected || cancelledIDs.contains(requestID) } }
    /// A cancel/disconnect and the last live event have a single ordering.
    func withActiveRequest(_ body: () -> Void) throws {
        try lock.withLock {
            try axCheck(!disconnected && !cancelledIDs.contains(requestID), "Desktop input cancelled.", reason: .cancelled)
            body()
        }
    }
    var activityRequestID: String { lock.withLock { requestID } }
    /// Cancellation of one request served off the connection worker (tutor wait).
    func isCancelled(_ id: Any) -> Bool { lock.withLock { disconnected || cancelledIDs.contains(String(reflecting: id)) } }
    func forget(_ id: Any) { lock.withLock { _ = cancelledIDs.remove(String(reflecting: id)) } }
    func coordinationHolder(tool: String, purpose: String? = nil) -> CoordinationHolder {
        CoordinationHolder(
            sessionID: activityID.uuidString, label: approvalLabel,
            agent: identity?.agent ?? statusLock.withLock { agent }, project: identity?.project ?? "",
            pid: identity?.pid ?? getpid(), processStart: identity?.processStart,
            tool: tool, acquiredAt: Date(), purpose: purpose
        )
    }
}
