internal import ABChromium
public import ABCore
public import ABDaemon
public import ABProtocol
public import BrowserKit
internal import Darwin
internal import Foundation
internal import HubCatalog
internal import Synchronization

/// What the `automated_chrome` engine needs from the daemon. `HostedDaemon` provides it; tests use a fake.
public protocol AutomatedChromeBackend: Sendable {
    /// Runs one JSON-RPC command in process: navigation, tabs and sessions keep the router's policy, lease, journal
    /// and gate checks.
    func command(_ method: RPCMethod, _ params: [String: JSONValue]) async throws(ABError) -> JSONValue
    /// Opens `session` headless when it is not open.
    func openIfNeeded(session: SessionID, action: String) async throws(ABError) -> PageInteraction
    func checkAfterInteraction(session: SessionID, mark: PageInteraction) async throws(ABError)
    /// Refuses a page write while a person controls `session`.
    func admitPageWrite(session: SessionID) async throws(ABError)
    /// Fails with `human_required` when a gate is on the page after a write.
    func pauseAtGate(session: SessionID) async throws(ABError)
    /// Sends one CDP command of `CDPEngine` to the active tab of `session`.
    func pageCommand(
        session: SessionID, checkingLease: Bool, method: String, params: JSONValue
    ) async throws(ABError) -> JSONValue
    /// The requests recorded on the active tab of `session`, credentials masked.
    func networkRecords(session: SessionID) async throws(ABError) -> [NetworkRecord]
    /// The control lease of `session`: whether a person holds it and how often it changed hands.
    func leaseEpoch(session: SessionID) async -> LeaseEpoch
    /// Calls `action` with each session whose browser ended or was replaced.
    func onBrowserChange(_ action: @escaping @Sendable (SessionID) -> Void)
    /// `command`, refused when the lease changed hands since `expectedEpoch`.
    func command(
        _ method: RPCMethod, _ params: [String: JSONValue], expectedEpoch: UInt64?
    ) async throws(ABError) -> JSONValue
    /// `pageCommand`, refused inside the session's queue when the lease changed hands since `expectedEpoch`.
    func pageCommand(
        session: SessionID, checkingLease: Bool, expectedEpoch: UInt64?, method: String, params: JSONValue
    ) async throws(ABError) -> JSONValue
}

extension AutomatedChromeBackend {
    public func onBrowserChange(_: @Sendable (SessionID) -> Void) {}

    public func leaseEpoch(session _: SessionID) -> LeaseEpoch { LeaseEpoch(human: false, epoch: 0) }

    public func command(
        _ method: RPCMethod, _ params: [String: JSONValue], expectedEpoch _: UInt64?
    ) async throws(ABError) -> JSONValue {
        try await command(method, params)
    }

    public func pageCommand(
        session: SessionID, checkingLease: Bool, expectedEpoch _: UInt64?, method: String, params: JSONValue
    ) async throws(ABError) -> JSONValue {
        try await pageCommand(session: session, checkingLease: checkingLease, method: method, params: params)
    }
}

extension HostedDaemon: AutomatedChromeBackend {
    public func pageCommand(
        session: SessionID, checkingLease: Bool, method: String, params: JSONValue
    ) async throws(ABError) -> JSONValue {
        try await pageCommand(
            session: session, checkingLease: checkingLease, expectedEpoch: nil, method: method, params: params)
    }

    public func networkRecords(session: SessionID) async throws(ABError) -> [NetworkRecord] {
        try await withActivePage(session: session, checkingLease: false) { page async throws(ABError) in
            try await page.networkRecords(NetworkFilter()).records
        }
    }
}

/// The `browser` tool's `automated_chrome` engine: BrowserKit's `CDPEngine` on the active tab of one automated Chrome
/// session. Page reads run in BrowserHub's isolated world and input goes through `Input.*`, as with `devtools`.
public final class AutomatedChromeEngine: HostedEngine, Sendable {
    /// Actions that send input to the page itself. Navigation and tab actions run as router commands, which check
    /// the lease and the gate on their own.
    static let pageWrites: Set<String> = ["click", "fill", "key"]
    /// Actions after which the page is looked at for a gate: the page writes, and the `page` read. A page that
    /// shows its challenge only after it loaded (a slider a script adds) is found by the next read, so the agent
    /// is paused with `human_required` there and does not go on working on a page that waits for a person.
    static let gateChecked: Set<String> = pageWrites.union(["page"])

    private let backend = Mutex<(any AutomatedChromeBackend)?>(nil)
    /// BrowserHub's isolated world per session, kept between calls. `CDPEngine` makes a new one when it is stale.
    private let worlds = Mutex<[String: IsolatedWorld]>([:])

    public init(backend: (any AutomatedChromeBackend)? = nil) {
        if let backend { attach(backend) }
    }

    func clearWorlds() { worlds.withLock { $0.removeAll() } }

    func detach() {
        clearWorlds()
        backend.withLock { $0 = nil }
    }

    /// Set once the daemon has started.
    func attach(_ started: any AutomatedChromeBackend) {
        backend.withLock { $0 = started }
        // The next browser gives the same context numbers to other worlds, also to the page's own.
        started.onBrowserChange { [weak self] session in self?.setWorld(nil, of: session) }
    }

    public var enforcesLimits: Bool { true }

    public func resource(_ args: [String: Any]) -> String {
        AutomatedChrome.resource(session: args["session"] as? String ?? SessionID.default.rawValue)
    }

    public func engine(action: String, args: [String: Any]) throws -> any BrowserEngine {
        try engine(action: action, args: args, expectedEpoch: nil)
    }

    /// The engine for one call. With `expectedEpoch` every command of the call is refused, also inside the session's
    /// queue, when the control lease changed hands since that epoch. Reads that can show what a person types are
    /// refused while a person controls the session.
    func engine(action: String, args: [String: Any], expectedEpoch: UInt64?) throws -> any BrowserEngine {
        let started = try currentBackend(), session = try Self.session(args)
        var expectedEpoch = expectedEpoch
        if BackendActions.privateReads.contains(action) {
            let lease = try blocking { () async in await started.leaseEpoch(session: session) }
            // A script can write. It never runs after a takeover that came between this look and its dispatch.
            if action == "js" { expectedEpoch = expectedEpoch ?? lease.epoch }
            if lease.human {
                throw BrowserError(
                    .refused, "A person controls session \(session); reading the page is refused until the handback.",
                    code: "human_required")
            }
        }
        let transport = AutomatedChromeTransport(
            owner: self, backend: started, session: session, writes: Self.pageWrites.contains(action),
            expectedEpoch: expectedEpoch)
        guard action != "quit" else { return CDPEngine(transport) }
        if transport.writes {
            try blocking { () async throws(ABError) in try await started.admitPageWrite(session: session) }
        }
        let mark = try blocking { () async throws(ABError) in
            try await started.openIfNeeded(session: session, action: action)
        }
        let policy = mark.policy
        if action == "js" {
            do throws(ABError) {
                try policy.checkEval()
            } catch {
                throw browserError(error)
            }
        }
        guard policy.restrictsDomains else { return CDPEngine(transport) }
        return CDPEngine(transport) {
            try blocking { () async throws(ABError) in
                try await started.checkAfterInteraction(session: session, mark: mark)
            }
        }
    }

    public func lease(_ args: [String: Any]) throws -> SessionLease? {
        let started = try currentBackend(), session = try Self.session(args)
        let lease = try blocking { () async in await started.leaseEpoch(session: session) }
        return SessionLease(human: lease.human, generation: String(lease.epoch))
    }

    public func finished(action: String, args: [String: Any]) throws {
        guard Self.gateChecked.contains(action) else { return }
        let started = try currentBackend(), session = try Self.session(args)
        try blocking { () async throws(ABError) in try await started.pauseAtGate(session: session) }
    }

    public func temporaryBrowser(_ args: [String: Any]) -> String? {
        guard let started = try? currentBackend(), let session = try? Self.session(args),
            let listed = try? blocking({ () async throws(ABError) in try await started.command(.sessionList, [:]) }),
            let open = listed["sessions"]?.arrayValue?.first(where: { $0["id"]?.stringValue == session.rawValue }),
            // A connected browser belongs to somebody else, so its profile stays.
            open["profile"]?.stringValue == nil, let pid = open["browser"]?["pid"]?.intValue, pid > 0
        else { return nil }
        return "chromium/\(session)/\(pid)"
    }

    public func label(_ args: [String: Any]) -> String? {
        let session = args["session"] as? String ?? SessionID.default.rawValue
        return "automated_chrome session \"\(session)\""
    }

    public func quitText(_ args: [String: Any]) -> String {
        "Closed automated_chrome session \"\(args["session"] as? String ?? SessionID.default.rawValue)\"."
    }

    func world(of session: SessionID) -> IsolatedWorld? {
        worlds.withLock { $0[session.rawValue] }
    }

    func setWorld(_ world: IsolatedWorld?, of session: SessionID) {
        worlds.withLock { $0[session.rawValue] = world }
    }

    func currentBackend() throws -> any AutomatedChromeBackend {
        guard let started = backend.withLock({ $0 }) else {
            throw BrowserError(.browser, "The automated Chrome engine has not started yet. Retry.")
        }
        return started
    }

    private static func session(_ args: [String: Any]) throws -> SessionID {
        let name = args["session"] as? String ?? SessionID.default.rawValue
        do throws(ABError) {
            return try SessionID(name)
        } catch {
            throw BrowserError(.invalidRequest, "session \"\(name)\" is not a session name: \(error.message)")
        }
    }
}

/// One call's view of the session for `CDPEngine`.
final class AutomatedChromeTransport: CDPTransport {
    let owner: AutomatedChromeEngine
    let backend: any AutomatedChromeBackend
    let session: SessionID
    /// True for click, fill and key: every CDP command checks the lease again once the session's queue reaches it.
    let writes: Bool
    /// A backend route's write: the lease epoch when the call arrived. Every command refuses when it changed.
    let expectedEpoch: UInt64?

    init(
        owner: AutomatedChromeEngine, backend: any AutomatedChromeBackend, session: SessionID, writes: Bool,
        expectedEpoch: UInt64? = nil
    ) {
        (self.owner, self.backend, self.session, self.writes) = (owner, backend, session, writes)
        self.expectedEpoch = expectedEpoch
    }

    var world: IsolatedWorld? {
        get { owner.world(of: session) }
        set { owner.setWorld(newValue, of: session) }
    }
    var appName: String { "Automated Chrome" }
    var pid: pid_t? { nil }

    func cdp(_ method: String, _ params: [String: Any]) throws -> [String: Any] {
        let encoded = try JSONBridge.value(params)
        let reply = try blocking { [backend, session, writes, expectedEpoch] () async throws(ABError) in
            if let expectedEpoch {
                return try await backend.pageCommand(
                    session: session, checkingLease: writes, expectedEpoch: expectedEpoch, method: method,
                    params: encoded)
            }
            return try await backend.pageCommand(
                session: session, checkingLease: writes, method: method, params: encoded)
        }
        return JSONBridge.object(reply)
    }

    func requests() throws -> [[String: Any]] {
        let records = try blocking { [backend, session] () async throws(ABError) in
            try await backend.networkRecords(session: session)
        }
        return records.map { record in
            var row: [String: Any] = ["id": record.requestId, "method": record.method, "url": record.url]
            if let status = record.status { row["status"] = status }
            if let failed = record.errorText { row["failed"] = failed }
            if let type = record.resourceType { row["type"] = type }
            if let mime = record.mimeType { row["mime"] = mime }
            return row
        }
    }

    func tabs() throws -> String {
        let result = try command(.tabList, [:])
        let lines = (result["tabs"]?.arrayValue ?? []).map { tab in
            let id = tab["id"]?.stringValue ?? "", active = tab["active"] == .bool(true) ? " *" : ""
            return "\(id)\(active) \(tab["title"]?.stringValue ?? "") — \(tab["url"]?.stringValue ?? "")"
        }
        return "Tabs (id, * = the tab BrowserHub works on):\n" + lines.joined(separator: "\n")
    }

    func nav(_ action: String, _ argument: String) throws {
        let result: JSONValue
        do {
            switch action {
            case "open": result = try command(.tabNew, ["url": .string(argument)])
            case "navigate": result = try command(.pageOpen, ["url": .string(argument)])
            case "select_tab": result = try command(.tabSwitch, ["tab": .string(argument)])
            case "close_tab": result = try command(.tabClose, ["tab": .string(argument)])
            case "back", "forward": result = try command(action == "back" ? .pageBack : .pageForward, [:])
            case "reload": result = try command(.pageReload, [:])
            default: throw BrowserError(.invalidRequest, "Unknown navigation \"\(action)\".")
            }
        } catch let error as BrowserError where error.commandDispatched {
            world = nil
            throw BrowserError(error.kind, error.message, sent: [action], code: error.code)
        }
        world = nil
        if let kind = result["dialog"]?["kind"]?.stringValue {
            throw BrowserError(
                .browser, "A \(kind) dialog interrupted navigation.", sent: [action], code: "action_failed")
        }
        if action == "back" || action == "forward", result["navigated"] == .bool(false) {
            throw BrowserError.noHistory(action)
        }
    }

    func quit() throws {
        _ = try command(.sessionClose, [:])
        world = nil
    }

    private func command(_ method: RPCMethod, _ params: [String: JSONValue]) throws -> JSONValue {
        var request = params
        request["session"] = .string(session.rawValue)
        return try blocking { [backend, request, expectedEpoch] () async throws(ABError) in
            if let expectedEpoch { return try await backend.command(method, request, expectedEpoch: expectedEpoch) }
            return try await backend.command(method, request)
        }
    }
}

/// Runs async daemon work from the plain thread that BrowserKit calls the engine on, and turns its error into the
/// `browser` tool's.
///
/// The end of the caller's connection cancels the work, and the work asks the connection itself before each send.
/// Without an answer the effect of a write stays unknown. The steps of a person's control are not `limited`.
func blocking<T: Sendable>(
    limited: Bool = true, dispatch: CommandDispatch? = nil, _ work: @escaping @Sendable () async throws(ABError) -> T
) throws -> T {
    let caller = BrowserContext.current
    try caller.checkConnected()
    let limits: PolicyEngine?
    do throws(ABError) {
        limits = caller.policy.isPermissive || !limited ? nil : try PolicyEngine(caller.policy)
    } catch {
        throw browserError(error)
    }
    let result: Result<T, ABError>? = waitFor(cancelled: caller.cancelled) {
        await SessionLimits.$current.withValue(limits) {
            await CallerConnection.$ended.withValue(caller.cancelled) {
                await CommandDispatch.$current.withValue(dispatch) {
                    do throws(ABError) {
                        return .success(try await work())
                    } catch {
                        return .failure(error)
                    }
                }
            }
        }
    }
    guard let result else {
        var ended = BrowserError.connectionEnded
        ended.commandDispatched = dispatch?.started ?? true
        throw ended
    }
    switch result {
    case .success(let value): return value
    case .failure(let error): throw browserError(error)
    }
}

/// The `browser` tool's error for an engine error. The message keeps the engine's code and hint.
func browserError(_ error: ABError, of backend: BackendKind = .chromium) -> BrowserError {
    let kind: BrowserError.Kind =
        switch error.code {
        case .invalidArguments: .invalidRequest
        case .timeout: .timeout
        case .busy: .busy
        case .sessionNotFound, .targetNotFound, .staleRef: .missingTab
        case .policyBlocked, .humanRequired, .profileInUse, .interrupted: .refused
        default: .browser
        }
    var message = error.message + " [\(error.code.rawValue)]"
    if BrowserContext.current.list == .new, error.code == .humanRequired {
        message += "\n" + BackendArguments.humanAdvice(backend)
    } else if let hint = error.hint, BrowserContext.current.list != .new || !hint.contains("browserctl") {
        message += "\nhint: " + hint
    }
    if error.details?["tabClosed"] == .bool(true) { message = "Chromium closed the new tab. " + message }
    var failure = BrowserError(kind, message, code: error.code.rawValue)
    failure.commandDispatched = error.details?["sent"] != nil
    failure.contextMissing = error.contextMissing
    failure.detailsJSON = error.details.flatMap { try? JSONCoding.encode(JSONValue.object($0)) }.map { Data($0) }
    return failure
}

/// Converts between the tool's Foundation values and the engine's `JSONValue`.
enum JSONBridge {
    static func value(_ object: [String: Any]) throws -> JSONValue {
        guard JSONSerialization.isValidJSONObject(object),
            let data = try? JSONSerialization.data(withJSONObject: object),
            let value = try? JSONDecoder().decode(JSONValue.self, from: data)
        else { throw BrowserError(.invalidRequest, "The CDP parameters are not JSON.") }
        return value
    }

    static func object(_ value: JSONValue) -> [String: Any] {
        let data = try? JSONEncoder().encode(value)
        return data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
    }
}
