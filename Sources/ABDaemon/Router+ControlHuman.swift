internal import ABChromium
internal import ABCore
internal import ABProtocol
internal import Synchronization

/// `control.humanInput`: the actions of the person who holds the control lease.
extension Router {
    /// Runs one action of the person who holds the lease. Only its redacted summary is logged and
    /// broadcast; the typed text stays inside `Redacted` until the page receives it.
    func humanInput(_ params: HumanInputParams) async throws(ABError) -> HumanInputResult {
        try params.validated()
        let timeout = try Self.timeout(params.timeoutMs, default: CommandWait.milliseconds(for: params.action))
        let key = try params.key.map { name throws(ABError) in try KeyPress(parsing: name) }
        try await requireLease(params)
        let coordinator = sessions.control
        let outcome = try await withTabs(of: params.session, timeout: timeout) { tabs, policy async throws(ABError) in
            // The lease may have been handed back while this action waited in the queue.
            guard await coordinator.lease(of: params.session).isHeld(by: params.owner) else {
                throw Self.leaseNotHeld(params.session)
            }
            if let url = params.url { try policy.checkNavigation(to: url.rawValue) }
            let mark = try await Self.humanInteraction(params, policy: policy, tabs: tabs)
            var result = try await perform(params, key: key, policy: policy, timeout: timeout, on: tabs)
            if let mark {
                try await checkAfterInteraction(mark, session: params.session, in: tabs, human: true)
            } else if params.action == .mouseUp && policy.restrictsDomains {
                result.dialog = nil
            }
            return result
        }
        let summary = params.redactedSummary
        if shouldPublishInput(params.action, session: params.session) {
            await sessions.eventHub(for: params.session).post(CommandEvents.humanInput(params))
            Daemon.log("session \(params.session): \(summary)")
        }
        if params.action != .mouseMove && params.action != .mouseDragMove {
            if let opened = outcome.openedTab {
                await sessions.eventHub(for: params.session).post(
                    SessionEvent(.tabOpened, session: params.session, tab: opened))
            }
            // A press that stays on its page changes no tab. Its release records the tabs, so the first
            // move of the drag does not wait in the command queue behind a listing of every tab.
            if params.action != .mouseDown || outcome.navigated || outcome.openedTab != nil {
                await sessions.recordTabs(of: params.session)
            }
        }
        return HumanInputResult(
            tab: outcome.tab, url: outcome.url, generation: outcome.generation, navigated: outcome.navigated,
            summary: summary, openedTab: outcome.openedTab, dialog: outcome.dialog)
    }

    /// Only the event and log are throttled. Every move reaches the page.
    func shouldPublishInput(
        _ action: HumanAction, session: SessionID, now: ContinuousClock.Instant = .now
    ) -> Bool {
        sessions.lastHoverEvent.withLock { last in
            guard action == .mouseMove else {
                last[session] = nil
                return action != .mouseDragMove
            }
            if let previous = last[session], now - previous < .milliseconds(500) { return false }
            last[session] = now
            return true
        }
    }

    private func requireLease(_ params: HumanInputParams) async throws(ABError) {
        try await sessions.requireSession(params.session)
        guard await sessions.control.lease(of: params.session).isHeld(by: params.owner) else {
            throw Self.leaseNotHeld(params.session)
        }
    }

    private static func leaseNotHeld(_ session: SessionID) -> ABError {
        ABError(
            .policyBlocked, "this owner does not hold the control lease of session \(session)",
            hint: "run `browserctl takeover` with the same owner first",
            details: ["session": .string(session.rawValue)])
    }

    /// What a human action left behind, in the shape every action reports.
    private struct HumanOutcome: Sendable {
        var tab: String
        var url: String
        var generation: Int
        var navigated: Bool
        var openedTab: TabID?
        var dialog: PendingDialog?

        init(_ outcome: ActionOutcome) {
            tab = outcome.tab
            url = outcome.url
            generation = outcome.generation
            navigated = outcome.navigated
            openedTab = outcome.openedTab
            dialog = outcome.dialog
        }

        init(_ outcome: NavigationOutcome) {
            tab = outcome.tab
            url = outcome.url
            generation = outcome.generation
            navigated = outcome.navigated
            dialog = outcome.dialog
        }

        init(_ outcome: DialogHandleOutcome) {
            tab = outcome.tab.rawValue
            url = outcome.url
            generation = outcome.generation
            navigated = false
            dialog = outcome.dialog
        }

        init(_ info: TabInfo) {
            tab = info.id.rawValue
            url = info.url
            generation = 0
            navigated = false
        }

        init(tab id: TabID) {
            tab = id.rawValue
            url = ""
            generation = 0
            navigated = false
        }
    }

    private static func humanInteraction(
        _ params: HumanInputParams, policy: PolicyEngine, tabs: BrowserTabs
    ) async throws(ABError) -> PageInteraction? {
        guard policy.restrictsDomains else { return nil }
        guard humanAccess(params.action) == .input || params.action == .mouseUp else { return nil }
        let page = try await tabs.page(for: params.tab)
        if params.action == .mouseUp {
            // Always send the release. Only an allowed starting page can be cleared afterwards.
            return try? await checkPage(page, in: tabs, policy: policy)
        }
        if params.action == .mouseMove || params.action == .mouseDragMove {
            if let url = try await blockedURL(page, in: tabs, policy: policy) {
                try policy.checkNavigation(to: url)
            }
            return nil
        }
        return try await checkPage(page, in: tabs, policy: policy)
    }

    private func perform(
        _ params: HumanInputParams, key: KeyPress?, policy: PolicyEngine, timeout: Duration, on tabs: BrowserTabs
    ) async throws(ABError) -> HumanOutcome {
        switch params.action {
        case .click, .fill, .type, .press, .mouseClick, .mouseScroll, .select, .insertText, .mouseDrag,
            .mouseDown, .mouseUp:
            let outcome = try await tabs.performAction(
                on: params.tab, timeout: timeout
            ) { page async throws(ABError) in
                try await Self.actWithinPolicy(params, key: key, policy: policy, timeout: timeout, on: (page, tabs))
            }
            return HumanOutcome(outcome)
        case .mouseMove, .mouseDragMove:
            // Pointer samples skip the tab bookkeeping of a completed action.
            let page = try await tabs.page(for: params.tab)
            return HumanOutcome(
                try await Self.actWithinPolicy(params, key: key, policy: policy, timeout: timeout, on: (page, tabs)))
        case .dialogAccept, .dialogDismiss:
            let page = try await tabs.page(for: params.tab)
            if params.action == .dialogDismiss {
                return HumanOutcome(try await dismiss(
                    page, in: tabs, policy: policy, timeout: timeout, session: params.session, human: true))
            }
            let result = try await page.handleDialog(.accept(promptText: params.text?.expose()), timeout: timeout)
            try await Self.enforce(policy, after: result.url, on: page)
            return HumanOutcome(result)
        case .navigate, .back, .forward, .reload:
            let page = try await tabs.page(for: params.tab)
            let method: RPCMethod = switch params.action {
            case .navigate: .pageOpen
            case .back: .pageBack
            case .forward: .pageForward
            default: .pageReload
            }
            return HumanOutcome(try await Self.navigate(
                (method, params.url), timeout: timeout, on: (page, tabs), policy: policy, agent: nil))
        case .tabSwitch, .tabNew, .tabClose:
            return try await Self.tabAction(params, policy: policy, timeout: timeout, on: tabs)
        }
    }

    /// Switches, opens or closes a tab. A new tab is held to the policy where it lands, as a navigation is.
    private static func tabAction(
        _ params: HumanInputParams, policy: PolicyEngine, timeout: Duration, on tabs: BrowserTabs
    ) async throws(ABError) -> HumanOutcome {
        switch params.action {
        case .tabNew:
            let opened = try await tabs.newTab(url: params.url, timeout: timeout)
            let page = try await tabs.page(for: opened.tab.id)
            try await enforceNavigation(policy, url: opened.tab.url, page: page, tabs: tabs, agent: nil)
            var outcome = HumanOutcome(opened.tab)
            outcome.generation = opened.generation
            outcome.navigated = opened.navigated
            return outcome
        case .tabClose:
            let closed = try await tabs.closeTab(params.tab)
            let active = try await tabs.list().first { $0.id == closed.activeTab }
            return active.map(HumanOutcome.init) ?? HumanOutcome(tab: closed.activeTab)
        default:
            guard let tab = params.tab else { throw ABError(.invalidArguments, "tabSwitch requires tab") }
            return HumanOutcome(try await selectTab(tab, in: tabs, policy: policy))
        }
    }

    /// Runs the action and holds the page it leaves behind to the policy.
    private static func actWithinPolicy(
        _ params: HumanInputParams, key: KeyPress?, policy: PolicyEngine, timeout: Duration,
        on target: (BrowserPage, BrowserTabs)
    ) async throws(ABError) -> ActionOutcome {
        let (page, tabs) = target
        let outcome = try await act(params, key: key, timeout: timeout, on: page)
        if outcome.navigated && params.action != .mouseUp {
            try await enforceNavigation(policy, url: outcome.url, page: page, tabs: tabs, agent: nil)
        }
        return outcome
    }

    private static func act(
        _ params: HumanInputParams, key: KeyPress?, timeout: Duration, on page: BrowserPage
    ) async throws(ABError) -> ActionOutcome {
        switch (params.action, params.target, key) {
        case (.click, let target?, _):
            return try await page.click(target: target, timeout: timeout)
        case (.fill, let target?, _):
            return try await page.fill(target: target, value: params.text?.expose() ?? "", timeout: timeout)
        case (.type, let target?, _):
            return try await page.type(target: target, text: params.text?.expose() ?? "", timeout: timeout)
        case let (.press, target, key?):
            return try await page.press(key: key, target: target, timeout: timeout)
        case (.select, let target?, _):
            return try await page.select(target: target, values: params.values ?? [], timeout: timeout)
        case (.insertText, _, _):
            return try await page.viewportInsertText(params.text?.expose() ?? "", timeout: timeout)
        case (.mouseClick, _, _), (.mouseScroll, _, _), (.mouseMove, _, _), (.mouseDrag, _, _), (.mouseDown, _, _),
            (.mouseDragMove, _, _), (.mouseUp, _, _):
            return try await point(params, timeout: timeout, on: page)
        default:
            throw incomplete(params)
        }
    }

    /// A click, a wheel turn, a move, a drag, or one phase of a held button at a viewport point of the
    /// pixel view.
    private static func point(
        _ params: HumanInputParams, timeout: Duration, on page: BrowserPage
    ) async throws(ABError) -> ActionOutcome {
        guard let x = params.x, let y = params.y else { throw incomplete(params) }
        switch params.action {
        case .mouseScroll:
            guard let deltaY = params.deltaY else { throw incomplete(params) }
            return try await page.viewportScroll(x: x, y: y, deltaY: deltaY, timeout: timeout)
        case .mouseMove:
            return try await page.viewportMove(x: x, y: y, timeout: timeout)
        case .mouseDrag:
            guard let toX = params.toX, let toY = params.toY else { throw incomplete(params) }
            return try await page.viewportDrag(fromX: x, fromY: y, toX: toX, toY: toY, timeout: timeout)
        case .mouseDown:
            return try await page.viewportPointerDown(x: x, y: y, timeout: timeout)
        case .mouseDragMove:
            return try await page.viewportPointerMove(x: x, y: y, pressed: true, timeout: timeout)
        case .mouseUp:
            return try await page.viewportPointerUp(x: x, y: y, timeout: timeout)
        default:
            return try await page.viewportClick(
                x: x, y: y, button: params.button ?? .left, clickCount: params.clickCount ?? 1, timeout: timeout)
        }
    }

    private static func incomplete(_ params: HumanInputParams) -> ABError {
        ABError(.invalidArguments, "the human action \(params.action.rawValue) is incomplete")
    }
}
