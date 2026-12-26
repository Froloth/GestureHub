internal import ABChromium
internal import ABCore
internal import ABProtocol

/// JavaScript dialog commands and the session policy checks shared by navigation commands.
extension Router {
    func routeDialog(_ method: RPCMethod, _ request: RPCRequest) async throws(ABError) -> Reply {
        switch method {
        case .dialogStatus:
            let params = try decode(DialogParams.self, from: request)
            let result = try await withPage(
                of: params.session, tab: params.tab, timeout: .seconds(10)
            ) { page async throws(ABError) in
                DialogStatusResult(tab: page.tabID, dialog: try await page.dialogStatus())
            }
            return try reply(request, result)
        case .dialogAccept:
            let params = try decode(DialogAcceptParams.self, from: request)
            let timeout = try Self.timeout(params.timeoutMs, for: .dialogAccept)
            return try reply(
                request,
                try await handleDialog(
                    .accept(promptText: params.text), session: params.session, tab: params.tab, timeout: timeout))
        default:
            let params = try decode(DialogParams.self, from: request)
            return try reply(
                request,
                try await handleDialog(.dismiss, session: params.session, tab: params.tab, timeout: .seconds(10)))
        }
    }

    private func handleDialog(
        _ response: DialogResponse,
        session: SessionID,
        tab: TabID?,
        timeout: Duration
    ) async throws(ABError) -> DialogHandleResult {
        let outcome: DialogHandleOutcome
        if response.accepts {
            outcome = try await withInteraction(
                session: session, tab: tab, timeout: timeout
            ) { page async throws(ABError) in
                let result = try await page.handleDialog(response, timeout: timeout)
                return (result, result.url)
            }
        } else {
            outcome = try await withTabs(of: session, timeout: timeout) { tabs, policy async throws(ABError) in
                let page = try await tabs.page(for: tab)
                return try await dismiss(page, in: tabs, policy: policy, timeout: timeout, session: session)
            }
        }
        return DialogHandleResult(
            tab: outcome.tab, handled: outcome.handled, accepted: outcome.accepted, url: outcome.url,
            generation: outcome.generation, dialog: outcome.dialog)
    }

    func dismiss(
        _ page: BrowserPage, in tabs: BrowserTabs, policy: PolicyEngine, timeout: Duration,
        session: SessionID, human: Bool = false
    ) async throws(ABError) -> DialogHandleOutcome {
        guard policy.restrictsDomains else { return try await page.handleDialog(.dismiss, timeout: timeout) }
        let blocked = try await Self.blockedURL(page, in: tabs, policy: policy) != nil
        let mark = blocked ? nil : PageInteraction(
            policy: policy, tabs: tabs, page: page, lastNumber: await tabs.nextTabNumber)
        var result = try await page.handleDialog(.dismiss, timeout: timeout)
        let target = try await tabs.topLevelPages().first { $0.page === page }
        if let mark {
            if let target {
                let agent: Agent? = human ? nil : (sessions.control, session)
                try await Self.enforce(policy, after: result.url, on: page, agent: agent)
                try await Self.enforce(policy, after: target.url, on: page, agent: agent)
            }
            try await checkAfterInteraction(mark, session: session, in: tabs, human: human)
        }
        if blocked || target == nil || Self.denied(result.handled.url, by: policy) {
            result.handled.message = ""
            result.handled.defaultPrompt = nil
            result.dialog = nil
        }
        return result
    }

    @discardableResult
    static func clearBlockingDialog(
        _ page: BrowserPage, until deadline: ContinuousClock.Instant = .now + .seconds(2)
    ) async throws(ABError) -> Bool {
        for attempt in 0..<3 {
            guard let dialog = try await page.dialogStatus() else { return attempt > 0 }
            let response: DialogResponse = dialog.kind == .beforeunload ? .accept(promptText: nil) : .dismiss
            _ = try await page.handleDialog(response, timeout: ContinuousClock.now.duration(to: deadline))
        }
        return true
    }

    typealias Agent = (SessionControlCoordinator, SessionID)

    static func enforce(
        _ policy: PolicyEngine, after finalURL: String, on page: BrowserPage,
        agent: Agent? = nil, epoch: UInt64? = nil, mayClear: Bool = true
    ) async throws(ABError) {
        guard denied(finalURL, by: policy) else { return }
        func checkControl() async throws(ABError) {
            if !mayClear { try policy.checkNavigation(to: finalURL) }
            guard let (control, session) = agent else { return }
            try await control.requireAgent(session)
            if let epoch, await control.settled(session).epoch != epoch {
                try policy.checkNavigation(to: finalURL)
            }
        }
        try await checkControl()
        _ = try? await clearBlockingDialog(page)
        try await checkControl()
        if let blank = try? PageURL(parsing: "about:blank") {
            let outcome = try? await page.open(blank, timeout: .seconds(5))
            if outcome?.dialog?.kind == .beforeunload {
                try await checkControl()
                _ = try? await clearBlockingDialog(page)
            }
        }
        try policy.checkNavigation(to: finalURL)
    }

    /// A history miss, or a beforeunload prompt, may leave the old document in place.
    static func navigate(
        _ request: (RPCMethod, PageURL?), timeout: Duration, on source: (BrowserPage, BrowserTabs),
        policy: PolicyEngine, agent: Agent?
    ) async throws(ABError) -> NavigationOutcome {
        let (method, url) = request
        let (page, tabs) = source
        let deadline = ContinuousClock.now + timeout
        let blocked = try await blockedURL(page, in: tabs, policy: policy)
        if let blocked, method == .pageReload { try policy.checkNavigation(to: blocked) }
        let moved = try await prepareNavigation(method, on: page, policy: policy, blocked: blocked, until: deadline)
        let remaining = policy.restrictsDomains ? ContinuousClock.now.duration(to: deadline) : timeout
        var outcome: NavigationOutcome
        if moved {
            outcome = await page.navigationOutcome(navigated: true)
        } else if let url {
            outcome = try await page.open(url, timeout: remaining)
        } else if method == .pageBack {
            outcome = try await page.back(timeout: remaining)
        } else if method == .pageForward {
            outcome = try await page.forward(timeout: remaining)
        } else {
            outcome = try await page.reload(timeout: remaining)
        }
        do throws(ABError) {
            if !outcome.navigated && outcome.dialog?.kind == .beforeunload {
                guard blocked != nil else { return outcome }
                outcome = try await page.resumeNavigation(until: deadline)
            }
            try await enforceNavigation(
                policy, url: outcome.url, page: page, tabs: tabs, agent: agent,
                mayClear: outcome.navigated || blocked == nil)
        } catch {
            if outcome.navigated || outcome.dialog != nil || url != nil { throw error.afterNavigation() }
            throw error
        }
        return outcome
    }

    static func enforceNavigation(
        _ policy: PolicyEngine, url: String, page: BrowserPage, tabs: BrowserTabs,
        agent: Agent?, mayClear: Bool = true
    ) async throws(ABError) {
        guard policy.restrictsDomains else { return }
        guard let target = try await tabs.topLevelPages().first(where: { $0.page === page }) else { return }
        try await enforce(policy, after: url, on: page, agent: agent, mayClear: mayClear)
        try await enforce(policy, after: target.url, on: page, agent: agent, mayClear: mayClear)
    }

    /// Returns true if answering the dialog already advanced the history.
    private static func prepareNavigation(
        _ method: RPCMethod, on page: BrowserPage, policy: PolicyEngine, blocked: String?,
        until deadline: ContinuousClock.Instant
    ) async throws(ABError) -> Bool {
        guard policy.restrictsDomains else { return false }
        guard method == .pageBack || method == .pageForward else {
            if blocked != nil { try await clearBlockingDialog(page, until: deadline) }
            return false
        }
        let delta = method == .pageBack ? -1 : 1
        let step = try await page.policyHistory(delta: delta, until: deadline)
        if let url = step.url {
            if denied(url, by: policy) { try policy.checkNavigation(to: url) }
        } else if let blocked {
            try policy.checkNavigation(to: blocked)
        }
        guard blocked != nil, try await clearBlockingDialog(page, until: deadline) else { return false }
        return try await page.policyHistory(delta: delta, until: deadline).index != step.index
    }
}
