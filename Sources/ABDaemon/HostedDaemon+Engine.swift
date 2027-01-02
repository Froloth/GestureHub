public import ABChromium
public import ABCore
public import ABProtocol
internal import Synchronization

/// What the `browser` tool's `automated_chrome` engine needs from the daemon. The tool call already holds the
/// session's write turn, so nothing here waits in the write queue; the control lease and the session's command
/// queue apply as for any JSON-RPC command.
extension HostedDaemon {
    /// Runs one JSON-RPC command in process, as a greeted connection without a turn holder. With `expectedEpoch` the
    /// command is refused when the control lease changed hands since that epoch, also once it is inside the queue.
    public func command(_ method: RPCMethod, _ params: [String: JSONValue]) async throws(ABError) -> JSONValue {
        try await command(method, params, expectedEpoch: nil)
    }

    public func command(
        _ method: RPCMethod, _ params: [String: JSONValue], expectedEpoch: UInt64?
    ) async throws(ABError) -> JSONValue {
        var connection = ConnectionState(greeted: true)
        connection.cancelled = CallerConnection.ended
        let request = RPCRequest(id: 0, method: method.rawValue, params: .object(params))
        var commands = router
        commands.reportOpenDialog = true
        if let expectedEpoch, let name = params["session"]?.stringValue, let session = try? SessionID(name) {
            try await requireEpoch(expectedEpoch, session: session)
            commands.expectedEpoch = expectedEpoch
        }
        return try await commands.respond(to: request, connection: &connection).response.get()
    }

    /// Calls `action` with each session whose browser ended or was replaced.
    public func onBrowserChange(_ action: @escaping @Sendable (SessionID) -> Void) {
        sessions.browserChanged.withLock { $0 = BrowserChangeAction(run: action) }
    }

    /// True when a saved persistent-profile journal exists for `session`.
    public func hasJournal(session: SessionID) async -> Bool {
        await sessions.hasJournal(session)
    }

    /// True when a saved persistent-profile journal exists whose policy matches the caller's policy.
    public func hasJournal(session: SessionID, matchingPolicy policy: PolicyConfig) async -> Bool {
        await sessions.hasJournal(session, matchingPolicy: policy)
    }

    /// Resolves a requested session/profile pair to the single serialized session owning that profile.
    public func resolveProfileSession(requested: SessionID?, profile: ProfileName?) async -> SessionID {
        await sessions.resolveSession(requested: requested, profile: profile)
    }

    /// The lease of `session` now: whether a person holds it and how often it changed hands.
    public func leaseEpoch(session: SessionID) async -> LeaseEpoch {
        let settled = await router.sessions.control.settled(session)
        var owner: String?
        if case .humanControl(let person, _) = settled.lease.state { owner = person.ownerToken }
        var found = LeaseEpoch(human: settled.lease.isHumanControlled, epoch: settled.epoch, owner: owner)
        if case .handoffRequested = settled.lease.state { found.asksForPerson = true }
        return found
    }

    /// Refuses when the lease of `session` changed since `expected`.
    public func requireEpoch(_ expected: UInt64, session: SessionID) async throws(ABError) {
        if await router.sessions.control.settled(session).epoch != expected { throw Self.staleIntention(session) }
    }

    /// The refusal of a write whose caller decided before control of the session changed hands.
    static func staleIntention(_ session: SessionID) -> ABError {
        ABError(
            .staleRef, "control of session \(session) changed hands while this write waited; nothing was sent",
            hint: "read the page again and decide anew")
    }

    /// Refuses a page write while a person controls `session`, as the router does before its own page writes.
    public func admitPageWrite(session: SessionID) async throws(ABError) {
        _ = try await router.admit(.pageClick, Self.request(session))
    }

    /// Runs `body` against the active tab of `session`, opening a headless session first when there is none. With
    /// `checkingLease`, the lease is checked again once the session's command queue reaches the call.
    public func withActivePage<T: Sendable>(
        session: SessionID, checkingLease: Bool, expectedEpoch: UInt64? = nil, input: Bool = false,
        timeout: Duration = .seconds(30), _ body: @escaping @Sendable (BrowserPage) async throws(ABError) -> T
    ) async throws(ABError) -> T {
        var commands = router
        commands.rechecksLease = checkingLease
        commands.expectedEpoch = expectedEpoch
        return try await commands.withPage(
            of: session, tab: nil, autoOpen: true, timeout: timeout, access: input ? .input : .content, body)
    }

    /// Sends one CDP command of `CDPEngine` to the active tab of `session`. A press is remembered with its page, and
    /// its release goes to that page.
    public func pageCommand(
        session: SessionID, checkingLease: Bool, expectedEpoch: UInt64?, method: String, params: JSONValue
    ) async throws(ABError) -> JSONValue {
        try await pageCommand(
            session: session, checkingLease: checkingLease, expectedEpoch: expectedEpoch, (method, params),
            timeout: .seconds(30))
    }

    func pageCommand(
        session: SessionID, checkingLease: Bool, expectedEpoch: UInt64?, _ command: (String, JSONValue),
        timeout: Duration
    ) async throws(ABError) -> JSONValue {
        let (method, params) = command
        // Checked before the session's queue is reached, so a refused command costs no wait.
        try BrowserPage.validateHostedEngineCommand(method, params: params)
        if BrowserPage.releases(method, params) {
            return try await release(session: session, method: method, params: params)
        }
        let sessions = self.sessions, presses = BrowserPage.presses(method, params), answered = Atomic(false)
        do throws(ABError) {
            return try await withActivePage(
                session: session, checkingLease: checkingLease, expectedEpoch: expectedEpoch,
                input: method.hasPrefix("Input."), timeout: timeout
            ) { page async throws(ABError) in
                if presses { sessions.pressed.withLock { $0[session, default: [:]][method] = page } }
                do throws(ABError) {
                    let reply = try await page.hostedEngineCommand(method, params: params)
                    answered.store(true, ordering: .releasing)
                    return reply
                } catch {
                    // A press that did not go out has no release.
                    if presses, error.details?["sent"] == nil {
                        sessions.pressed.withLock { $0[session]?[method] = nil }
                    }
                    throw error
                }
            }
        } catch {
            // A deadline or a later page check can hide the answer of a command that already ran.
            let effect = BrowserPage.effect(of: method, params)
            guard !effect.isEmpty, answered.load(ordering: .acquiring), error.details?["sent"] == nil else {
                throw error
            }
            var failure = error
            failure.details = (error.details ?? [:]).merging(["sent": .string(effect)]) { old, _ in old }
            throw failure
        }
    }

    /// Ends a press on the page where it began, also when the session shows another page by now, the page moved to a
    /// denied address or a person took over. Without a press nothing goes out.
    private func release(
        session: SessionID, method: String, params: JSONValue
    ) async throws(ABError) -> JSONValue {
        let sessions = self.sessions
        return try await sessions.withPage(of: session) { _, _ async throws(ABError) in
            guard let page = sessions.pressed.withLock({ $0[session]?.removeValue(forKey: method) }) else {
                return .object([:])
            }
            return try await page.hostedEngineCommand(method, params: params)
        }
    }

    /// Routing operations check their destination themselves. A denied current page must not trap the caller.
    public func openIfNeeded(session: SessionID, action: String) async throws(ABError) -> PageInteraction {
        try await router.withTabs(
            of: session, autoOpen: true, timeout: .seconds(30)
        ) { tabs, policy async throws(ABError) in
            let page = try await tabs.activePage()
            switch action {
            case "open", "navigate", "back", "forward", "reload", "tabs", "select_tab", "close_tab":
                return PageInteraction(policy: policy)
            default:
                let epoch = policy.restrictsDomains ? await self.leaseEpoch(session: session).epoch : nil
                var mark = try await Router.checkPage(page, in: tabs, policy: policy)
                mark.epoch = epoch
                return mark
            }
        }
    }

    public func checkAfterInteraction(session: SessionID, mark: PageInteraction) async throws(ABError) {
        guard mark.policy.restrictsDomains else { return }
        try await router.withTabs(of: session, timeout: .seconds(10)) { tabs, _ async throws(ABError) in
            try await self.router.checkAfterInteraction(mark, session: session, in: tabs)
        }
    }

    /// Fails with `human_required` when a gate (a CAPTCHA or a human check) is on the page after a write, and asks
    /// for a person, as the router does after its own page writes.
    public func pauseAtGate(session: SessionID) async throws(ABError) {
        let reply = Router.Reply(response: RPCResponse(id: 0, result: .object([:])))
        try await router.pauseAtGate(after: .pageClick, request: Self.request(session), reply: reply)
    }

    private static func request(_ session: SessionID) -> RPCRequest {
        RPCRequest(id: 0, method: RPCMethod.pageClick.rawValue, params: .object(["session": .string(session.rawValue)]))
    }
}

/// The control lease of a session as a backend route sees it.
public struct LeaseEpoch: Sendable, Equatable {
    /// True while a person holds the lease.
    public var human: Bool
    /// How many times human control began or ended for this session name.
    public var epoch: UInt64

    /// The name under which the person took the session.
    public var owner: String?
    /// Control is offered to a person and nobody has taken it.
    public var asksForPerson = false

    public init(human: Bool, epoch: UInt64, owner: String? = nil) {
        (self.human, self.epoch, self.owner) = (human, epoch, owner)
    }
}

/// What the engine does when the browser of a session ends or is replaced.
struct BrowserChangeAction: Sendable {
    let run: @Sendable (SessionID) -> Void
}
