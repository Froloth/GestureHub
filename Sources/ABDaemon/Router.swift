internal import ABChromium
internal import ABCore
internal import ABProtocol

/// Turns one request frame into one response. Holds no connection state of its own.
struct Router: Sendable {
    struct Reply {
        var response: RPCResponse
        var shutdownAfterwards = false
        /// Set by `events.subscribe`: the connection streams these events after the response.
        var stream: EventStreamPlan?
    }

    let configuration: DaemonConfiguration
    let sessions: SessionManager
    let shutdown: ShutdownRequest
    /// True on the copy of the router that runs a command the control lease holds back while a person
    /// has the session: the lease is read again when the command reaches the front of the queue.
    var rechecksLease = false
    var reportOpenDialog = false
    /// Set for a read of a window that only looks at the session; see `Router.watchingKey`.
    var isWatching = false
    /// Set by a backend route's write: the lease epoch when the call arrived. The command is refused, before it acts,
    /// when the lease changed hands since then (a takeover and a handback while it waited count too).
    var expectedEpoch: UInt64?
    /// The write queue between agent sessions, or nil where there is none, as in in-process tests.
    var turns: (any WriteTurns)?

    func respond(to frame: [UInt8], greeted: inout Bool) async -> Reply {
        var connection = ConnectionState(greeted: greeted)
        defer { greeted = connection.greeted }
        return await respond(to: frame, connection: &connection)
    }

    func respond(to frame: [UInt8], connection: inout ConnectionState) async -> Reply {
        let request: RPCRequest
        do {
            request = try RPCCodec.decodeRequest(frame)
        } catch {
            return Reply(response: RPCResponse(id: nil, error: error))
        }
        return await respond(to: request, connection: &connection)
    }

    /// Answers a request that was decoded already, such as one the daemon makes in process.
    func respond(to request: RPCRequest, connection: inout ConnectionState) async -> Reply {
        await CallerConnection.$ended.withValue(connection.cancelled) {
            do throws(ABError) {
                return try await dispatch(request, connection: &connection)
            } catch {
                return Reply(response: RPCResponse(id: request.id, error: error))
            }
        }
    }

    private func dispatch(_ request: RPCRequest, connection: inout ConnectionState) async throws(ABError) -> Reply {
        guard let method = RPCMethod(rawValue: request.method) else {
            throw ABError(.invalidArguments, "unknown method \(request.method)")
        }
        guard connection.greeted || method == .hello else {
            throw ABError(.protocolMismatch, "the first request on a connection must be hello")
        }
        if let plain = Self.watchedRequest(request, of: method) {
            var looking = self
            looking.isWatching = true
            return try await looking.dispatch(plain, connection: &connection)
        }
        try CommandCatalog.validate(request.params, for: method)
        try connection.checkConnected()
        let admitted = try await admit(method, request)
        try connection.checkConnected()
        let turn = try await takeTurn(method, request, connection: connection)
        do {
            try connection.checkConnected()
            let reply = try await admitted.run(method, request, connection: &connection)
            await giveTurn(turn)
            return reply
        } catch {
            await giveTurn(turn)
            throw error
        }
    }

    private func run(
        _ method: RPCMethod, _ request: RPCRequest, connection: inout ConnectionState
    ) async throws(ABError) -> Reply {
        // Read before the command runs: a click that navigates leaves nothing of its target behind.
        let capture = await captureForRecording(before: method, request: request)
        let reply = try await route(method, request, connection: &connection)
        await publishEvents(after: method, request: request, reply: reply)
        await recordStep(after: method, request: request, reply: reply, capture: capture)
        await recordJournal(after: method, request: request)
        try await pauseAtGate(after: method, request: request, reply: reply)
        return reply
    }

    private func route(
        _ method: RPCMethod, _ request: RPCRequest, connection: inout ConnectionState
    ) async throws(ABError) -> Reply {
        switch method {
        case .hello:
            return try await hello(request, connection: &connection)
        case .daemonStatus, .daemonStop, .sessionOpen, .sessionList, .sessionClose:
            return try await routeDaemon(method, request)
        case .sessionResume, .sessionRelaunch, .sessionConnect:
            return try await routeSessionLifecycle(method, request)
        case .pageOpen, .pageBack, .pageForward, .pageReload:
            return try await routePageNavigation(method, request)
        case .pageClick, .pageFill, .pageType, .pagePress, .pageHover, .pageSelect, .pageDrag, .pageScroll:
            return try await routePageAction(method, request)
        case .pageSnapshot, .pageWait, .pageEval, .pageScreenshot, .pageGet:
            return try await routePageQuery(method, request)
        case .tabList, .tabNew, .tabSwitch, .tabClose:
            return try await routeTab(method, request)
        case .dialogStatus, .dialogAccept, .dialogDismiss, .cookieList, .cookieSet, .cookieDelete, .cookieClear,
            .storageList, .storageGet, .storageSet, .storageDelete, .storageClear, .downloadList, .downloadWait,
            .pageUpload, .pagePDF:
            return try await routeBrowserState(method, request)
        case .networkList, .networkClear, .consoleList, .consoleClear, .consoleCapture,
            .routeAdd, .routeList, .routeRemove, .routeClear,
            .emulateViewport, .emulateUserAgent, .emulateReset, .eventsList, .eventsSubscribe,
            .networkHar, .traceStart, .traceStop, .recordStart, .recordStop, .recordStatus:
            return try await routeTelemetry(method, request)
        default:
            return try await routeControlOrV4(method, request)
        }
    }

    private func routeControlOrV4(_ method: RPCMethod, _ request: RPCRequest) async throws(ABError) -> Reply {
        switch method {
        case .controlStatus, .controlRequestHuman, .controlTakeover, .controlHandback, .controlWaitHumanDone,
            .controlHumanInput, .pageScreencast:
            return try await routeControl(method, request)
        default:
            return try await routeV4(method, request)
        }
    }

    private func routeTab(_ method: RPCMethod, _ request: RPCRequest) async throws(ABError) -> Reply {
        switch method {
        case .tabList:
            let params = try decode(TabListParams.self, from: request)
            let tabs = try await withTabs(of: params.session, timeout: .seconds(10)) { tabs, _ async throws(ABError) in
                try await tabs.list()
            }
            return try reply(request, TabListResult(tabs: tabs))
        case .tabNew:
            let params = try decode(TabNewParams.self, from: request)
            let timeout = try Self.timeout(params.timeoutMs, for: .tabNew)
            let outcome = try await withTabs(
                of: params.session, timeout: timeout
            ) { tabs, policy async throws(ABError) in
                if let url = params.url { try policy.checkNavigation(to: url.rawValue) }
                let outcome = try await tabs.newTab(url: params.url, timeout: timeout)
                do throws(ABError) {
                    let page = try await tabs.page(for: outcome.tab.id)
                    try await Self.enforceNavigation(
                        policy, url: outcome.tab.url, page: page, tabs: tabs, agent: (sessions.control, params.session))
                    if reportOpenDialog, let dialog = outcome.dialog {
                        throw ABError(.actionFailed, "A \(dialog.kind.rawValue) dialog is open in the new tab.")
                    }
                    return outcome
                } catch { throw error.afterNavigation() }
            }
            return try reply(
                request, TabNewResult(tab: outcome.tab, navigated: outcome.navigated, generation: outcome.generation))
        case .tabSwitch:
            let params = try decode(TabSwitchParams.self, from: request)
            let tab = try await withTabs(
                of: params.session, timeout: .seconds(10)
            ) { tabs, policy async throws(ABError) in
                try await Self.selectTab(params.tab, in: tabs, policy: policy)
            }
            return try reply(request, TabSwitchResult(tab: tab))
        default:
            let params = try decode(TabCloseParams.self, from: request)
            let outcome = try await withTabs(
                of: params.session, timeout: .seconds(10)
            ) { tabs, _ async throws(ABError) in
                try await tabs.closeTab(params.tab)
            }
            return try reply(request, TabCloseResult(closedTab: outcome.closedTab, activeTab: outcome.activeTab))
        }
    }
}

extension Router {
    /// Runs `body` against the tabs of a session inside the session's command queue.
    func withTabs<T: Sendable>(
        of session: SessionID,
        autoOpen: Bool = false,
        timeout: Duration,
        _ body: @escaping @Sendable (BrowserTabs, PolicyEngine) async throws(ABError) -> T
    ) async throws(ABError) -> T {
        let coordinator = rechecksLease ? sessions.control : nil
        let epochs = expectedEpoch.map { ($0, sessions.control) }
        return try await sessions.withPage(
            of: session, autoOpen: autoOpen, timeout: timeout, countsAsUse: !isWatching
        ) { browser, _, policy async throws(ABError) in
            // A person may have taken over while the command waited in the queue.
            try await coordinator?.requireAgent(session)
            if let (expected, control) = epochs, await control.settled(session).epoch != expected {
                throw HostedDaemon.staleIntention(session)
            }
            return try await body(browser.tabs, policy)
        }
    }

    /// Runs `body` against one tab of a session, the active tab when `tab` is nil.
    func withPage<T: Sendable>(
        of session: SessionID,
        tab: TabID?,
        autoOpen: Bool = false,
        timeout: Duration = .seconds(10),
        access: PageAccess = .content,
        _ body: @escaping @Sendable (BrowserPage) async throws(ABError) -> T
    ) async throws(ABError) -> T {
        try await withTabs(of: session, autoOpen: autoOpen, timeout: timeout) { tabs, policy async throws(ABError) in
            let page = try await tabs.page(for: tab)
            if access == .noContent { return try await body(page) }
            try await Self.checkPage(page, in: tabs, policy: policy)
            let result = try await body(page)
            if access == .content { try await Self.checkPage(page, in: tabs, policy: policy) }
            return result
        }
    }

    /// The time of a command: its own `timeoutMs`, or the default of its method.
    static func timeout(_ timeoutMs: Int?, for method: RPCMethod) throws(ABError) -> Duration {
        try timeout(timeoutMs, default: CommandWait.milliseconds(for: method))
    }

    static func timeout(_ timeoutMs: Int?, default milliseconds: Int) throws(ABError) -> Duration {
        let chosen = timeoutMs ?? milliseconds
        guard CommandWait.range.contains(chosen) else {
            throw ABError(.invalidArguments, "timeoutMs must be between 1 and \(CommandWait.range.upperBound)")
        }
        return .milliseconds(chosen)
    }

    static func validateGeneration(_ expectedGeneration: Int?) throws(ABError) {
        guard let expectedGeneration else { return }
        guard expectedGeneration >= 1 else {
            throw ABError(.invalidArguments, "expectedGeneration must be at least 1")
        }
    }

    static func navigationResult(_ outcome: NavigationOutcome) -> PageNavigationResult {
        PageNavigationResult(
            tab: outcome.tab, url: outcome.url, title: outcome.title,
            generation: outcome.generation, navigated: outcome.navigated, dialog: outcome.dialog)
    }

    static func actionResult(_ outcome: ActionOutcome) -> ActionResult {
        ActionResult(
            tab: outcome.tab, url: outcome.url, generation: outcome.generation,
            navigated: outcome.navigated, domChanged: outcome.domChanged, snapshot: outcome.snapshot,
            openedTab: outcome.openedTab, dialog: outcome.dialog)
    }

    func decode<T: Decodable>(_ type: T.Type, from request: RPCRequest) throws(ABError) -> T {
        guard let params = request.params else {
            throw ABError(.invalidArguments, "\(request.method) requires params")
        }
        do {
            return try params.decode(type)
        } catch let error as ABError {
            throw error
        } catch {
            throw ABError(.invalidArguments, "invalid params for \(request.method)")
        }
    }

    func reply(_ request: RPCRequest, _ result: some Encodable) throws(ABError) -> Reply {
        do {
            return Reply(response: RPCResponse(id: request.id, result: try JSONValue(encoding: result)))
        } catch {
            throw ABError(.internalError, "cannot encode the result of \(request.method)")
        }
    }
}
