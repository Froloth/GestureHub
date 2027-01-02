internal import ABChromium
internal import ABCore
internal import ABProtocol

/// The control lease: who may change the session, the lease commands, and the pause at a gate.
extension Router {
    /// Commands after which the page is checked for a gate.
    private static let gateCheckedMethods: Set<RPCMethod> = [
        .pageOpen, .pageBack, .pageForward, .pageReload, .pageSnapshot, .pageRead, .pageFeed, .downloadStart,
        .pageClick, .pageFill, .pageType, .pagePress, .tabNew, .pageHover, .pageSelect, .pageDrag, .pageScroll
    ]

    static func sessionID(of request: RPCRequest) -> SessionID? {
        request.params?["session"]?.stringValue.flatMap { try? SessionID($0) }
    }

    /// How long a held-back command waits for the agent's turn: its own `timeoutMs`, or its default.
    static func leaseWait(for method: RPCMethod, _ request: RPCRequest) -> Duration {
        if let requested = request.params?["timeoutMs"]?.intValue, CommandWait.range.contains(requested) {
            return .milliseconds(requested)
        }
        // A download wait has 30 seconds for the file, but only 10 for the person who controls the session.
        return .milliseconds(CommandWait.milliseconds(for: method == .downloadWait ? .pageWait : method))
    }

    /// Applies the control lease to a command before it runs.
    ///
    /// A mutating command of a client that does not hold the lease waits while a person controls the
    /// session, up to the command's timeout, and then fails with `human_required`. A command that acts
    /// inside the page is refused at once while a gate waits for a person. The router returned for a
    /// held-back command reads the lease again when the command reaches the front of the session queue.
    func admit(_ method: RPCMethod, _ request: RPCRequest) async throws(ABError) -> Router {
        let descriptor = CommandCatalog.descriptor(for: method)
        guard descriptor.isMutating, !CommandCatalog.leaseExemptMethods.contains(method),
            let session = Self.sessionID(of: request)
        else { return self }
        let settled = await sessions.control.settle(
            session, timeout: Self.leaseWait(for: method, request)
        ) { lease in lease.isHumanControlled }
        let actsOnPage = CommandCatalog.pageActingMethods.contains(method)
        guard settled.lease.admission(isMutating: true, actsOnPage: actsOnPage) == .proceed else {
            let profile = await sessions.sessions[session]?.info.profile
            let paired = GateHandoff.pairedDeviceCount(home: configuration.paths.home)
            throw GateHandoff.paused(
                settled.lease.state, session: session, profile: profile, pairedDevices: paired)
        }
        var guarded = self
        guarded.rechecksLease = true
        return guarded
    }

    /// Looks for a gate on the page a command left behind. A gate pauses the agent: the lease asks for
    /// a person and the command fails with `human_required`, whatever it returned. Nothing is done to
    /// the gate. While a person controls the session nothing is checked.
    func pauseAtGate(after method: RPCMethod, request: RPCRequest, reply: Reply) async throws(ABError) {
        guard Self.gateCheckedMethods.contains(method), let session = Self.sessionID(of: request),
            let result = try? reply.response.get()
        else { return }
        let lease = await sessions.control.lease(of: session)
        guard !lease.isHumanControlled else { return }
        let tab = (result["tab"]?["id"] ?? result["tab"])?.stringValue.flatMap { try? TabID(parsing: $0) }
        var unguarded = self
        unguarded.rechecksLease = false
        let checked = try? await unguarded.withPage(
            of: session, tab: tab, timeout: .seconds(5)
        ) { page in
            GateCheck(tab: page.tabID, evidence: await page.gateEvidence())
        }
        // A page that could not be read says nothing: the lease stays as it is.
        guard let checked, let evidence = checked.evidence else { return }
        if let found = GateDetector.classify(evidence, tab: checked.tab) {
            if let pause = await sessions.gateFound(found, in: session, url: evidence.url) { throw pause }
        } else if let pending = lease.pendingGate, method != .pageSnapshot, method != .pageRead,
            pending.tab == nil || pending.tab == checked.tab {
            // The agent left the gate behind on its own tab: the request for a person is withdrawn.
            await sessions.gateCleared(in: session)
        }
    }

    func routeControl(_ method: RPCMethod, _ request: RPCRequest) async throws(ABError) -> Reply {
        switch method {
        case .controlStatus:
            let params = try decode(ControlStatusParams.self, from: request)
            return try reply(request, try await sessions.controlStatus(of: params.session, owner: params.owner))
        case .controlRequestHuman:
            let params = try decode(ControlRequestHumanParams.self, from: request)
            return try reply(
                request, try await sessions.requestHuman(params.session, reason: params.normalizedReason()))
        case .controlTakeover:
            let params = try decode(ControlTakeoverParams.self, from: request)
            let result = try await sessions.takeOver(
                params.session, owner: params.owner ?? .cli, headed: params.headed ?? false)
            return try reply(request, result)
        case .controlHandback:
            let params = try decode(ControlHandbackParams.self, from: request)
            let force = params.force ?? false
            let owner = params.owner ?? (force ? nil : .cli)
            return try reply(request, try await sessions.handBack(params.session, owner: owner, force: force))
        case .controlWaitHumanDone:
            return try reply(request, try await waitHumanDone(try decode(ControlWaitParams.self, from: request)))
        case .pageScreencast:
            return try await routeScreencast(request)
        default:
            return try reply(request, try await humanInput(try decode(HumanInputParams.self, from: request)))
        }
    }

    /// Starts or stops the pixel stream of a tab, or reads its newest frame. The frame goes to the
    /// caller only: nothing of it is logged or posted as an event.
    private func routeScreencast(_ request: RPCRequest) async throws(ABError) -> Reply {
        let params = try decode(ScreencastParams.self, from: request).validated()
        let options = ScreencastOptions(
            maxWidth: params.maxWidth, maxHeight: params.maxHeight, quality: params.quality)
        let status = try await withPage(
            of: params.session, tab: params.tab, access: Self.access(.pageScreencast, params: request.params)
        ) { [isWatching] page async throws(ABError) in
            switch params.action {
            case .start: try await page.startScreencast(options, isWatching: isWatching)
            case .stop: await page.stopScreencast(isWatching: isWatching)
            case .frame: await page.screencastStatus()
            }
        }
        return try reply(request, Self.screencastResult(status))
    }

    static let watchingKey = "watching"

    /// The request without the mark of a window that only looks, or nil when it has none. Only the window of the app
    /// sets it, and it changes nothing that a command returns, so no catalog lists it as a parameter.
    static func watchedRequest(_ request: RPCRequest, of method: RPCMethod) -> RPCRequest? {
        guard method == .pageScreencast || method == .tabList, case .object(var params) = request.params,
            params.removeValue(forKey: watchingKey) == .bool(true)
        else { return nil }
        var plain = request
        plain.params = .object(params)
        return plain
    }

    static func screencastResult(_ status: ScreencastStatus) -> ScreencastResult {
        var result = ScreencastResult(tab: status.tab, active: status.active, sequence: status.sequence)
        if let frame = status.frame {
            result.imageBase64 = frame.base64
            result.pixelWidth = frame.pixelSize.width
            result.pixelHeight = frame.pixelSize.height
            result.viewportWidth = frame.viewportWidth
            result.viewportHeight = frame.viewportHeight
        }
        return result
    }

    /// Waits until the agent controls the session again. Fails with `human_required` when it does not
    /// within the timeout.
    private func waitHumanDone(_ params: ControlWaitParams) async throws(ABError) -> ControlWaitResult {
        let timeout = try Self.timeout(params.timeoutMs, for: .controlWaitHumanDone)
        try await sessions.requireSession(params.session)
        let before = await sessions.control.settled(params.session)
        guard before.lease.state != .agentControl else {
            return ControlWaitResult(session: params.session, state: .agentControl, waited: false)
        }
        let after = await sessions.control.settle(params.session, timeout: timeout) { $0.state != .agentControl }
        guard after.lease.state == .agentControl else {
            let profile = await sessions.sessions[params.session]?.info.profile
            let paired = GateHandoff.pairedDeviceCount(home: configuration.paths.home)
            var error = GateHandoff.paused(
                after.lease.state, session: params.session, profile: profile, pairedDevices: paired)
            error.message = "no handback within \(timeout); " + error.message
            error.retryable = true
            throw error
        }
        return ControlWaitResult(
            session: params.session, state: .agentControl, waited: true, urlChanged: after.lastURLChanged)
    }
}

/// What a page showed when it was read for a gate. Nil `evidence` means it could not be read.
private struct GateCheck: Sendable {
    var tab: TabID
    var evidence: GateEvidence?
}
