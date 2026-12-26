package import ABChromium
public import ABCore

/// Snapshot from before the first input. A relaunched session must not inherit an old tab mark.
public struct PageInteraction: Sendable {
    public let policy: PolicyEngine
    let tabs: BrowserTabs?
    let page: BrowserPage?
    let lastNumber: Int
    var epoch: UInt64?

    package init(policy: PolicyEngine, tabs: BrowserTabs? = nil, page: BrowserPage? = nil, lastNumber: Int = 0) {
        self.policy = policy
        self.tabs = tabs
        self.page = page
        self.lastNumber = lastNumber
    }
}

extension Router {
    static func selectTab(_ id: TabID, in tabs: BrowserTabs, policy: PolicyEngine) async throws(ABError) -> TabInfo {
        guard policy.restrictsDomains else { return try await tabs.switchTab(id) }
        let page = try await tabs.page(for: id)
        try await checkPage(page, in: tabs, policy: policy, attach: false)
        let selected = try await tabs.switchTab(id)
        do throws(ABError) {
            if !selected.url.hasPrefix("chrome-error:") { try policy.checkNavigation(to: selected.url) }
            try await checkPage(page, in: tabs, policy: policy, attach: false)
        } catch {
            // The tab is selected already, whatever its page may show.
            throw error.afterNavigation()
        }
        return selected
    }

    static func targetURL(_ page: BrowserPage, in tabs: BrowserTabs) async throws(ABError) -> String {
        guard let target = try await tabs.topLevelPages().first(where: { $0.page === page }) else {
            throw ABError(.targetNotFound, "the tab closed. List the tabs and select an open one.")
        }
        return target.url
    }

    static func denied(_ url: String, by policy: PolicyEngine) -> Bool {
        !url.isEmpty && !url.hasPrefix("about:") && !url.hasPrefix("chrome-error:")
            && policy.violation(forURL: url) != nil
    }

    /// Refuse a known denied target without contacting its renderer. A newly attached page
    /// can finish a redirect while attaching, so sample the target again in that case.
    static func blockedURL(
        _ page: BrowserPage, in tabs: BrowserTabs, policy: PolicyEngine, attach: Bool = true
    ) async throws(ABError) -> String? {
        guard policy.restrictsDomains else { return nil }
        let target = try await targetURL(page, in: tabs)
        if denied(target, by: policy) { return target }
        if attach, !(await page.attached) {
            try await page.ensureAttached()
            let updated = try await targetURL(page, in: tabs)
            if denied(updated, by: policy) { return updated }
        }
        let renderer = await page.lastKnownURL()
        return denied(renderer, by: policy) ? renderer : nil
    }

    @discardableResult
    static func checkPage(
        _ page: BrowserPage, in tabs: BrowserTabs, policy: PolicyEngine, attach: Bool = true
    ) async throws(ABError) -> PageInteraction {
        guard policy.restrictsDomains else { return PageInteraction(policy: policy) }
        if let url = try await blockedURL(page, in: tabs, policy: policy, attach: attach) {
            try policy.checkNavigation(to: url)
        }
        return PageInteraction(policy: policy, tabs: tabs, page: page, lastNumber: await tabs.nextTabNumber)
    }

    func withInteraction<Value: Sendable>(
        session: SessionID, tab: TabID?, timeout: Duration, eval: Bool = false, readOnly: Bool = false,
        _ body: @escaping @Sendable (BrowserPage) async throws(ABError) -> (Value, String)
    ) async throws(ABError) -> Value {
        try await withTabs(of: session, timeout: timeout) { tabs, policy async throws(ABError) in
            if eval { try policy.checkEval() }
            let page = try await tabs.page(for: tab)
            let mark = try await Self.checkPage(page, in: tabs, policy: policy)
            if readOnly {
                let (value, url) = try await body(page)
                if Self.denied(url, by: policy) { try policy.checkNavigation(to: url) }
                try await Self.checkPage(page, in: tabs, policy: policy)
                return value
            }
            return try await interaction(mark, session: session, in: tabs) { () async throws(ABError) in
                let (value, url) = try await body(page)
                try await enforceAgent(policy, url: url, page: page, session: session)
                return value
            }
        }
    }

    func enforceAgent(
        _ policy: PolicyEngine, url: String, page: BrowserPage, session: SessionID
    ) async throws(ABError) {
        guard policy.restrictsDomains else { return }
        try await Self.enforce(policy, after: url, on: page, agent: (sessions.control, session))
    }

    /// A connected browser can acquire unrelated tabs. Follow only new links back to the acting tab,
    /// including grandchildren discovered before their parent.
    private static func affected(
        _ targets: [BrowserTabs.Target], mark: PageInteraction, external: Bool
    ) -> Set<TabID> {
        guard let page = mark.page else { return [] }
        var owned: Set<TabID> = [page.tabID]
        let candidates = targets.filter { $0.page.tabID.number > mark.lastNumber }
        var count: Int
        repeat {
            count = owned.count
            for target in candidates where !external || target.opener.map(owned.contains) == true {
                owned.insert(target.page.tabID)
            }
        } while count != owned.count
        return owned
    }

    /// One snapshot after 100 ms covers early redirects, not later commits.
    func checkAfterInteraction(
        _ mark: PageInteraction, session: SessionID, in tabs: BrowserTabs, human: Bool = false
    ) async throws(ABError) {
        guard tabs === mark.tabs else { return }
        try? await Task.sleep(for: .milliseconds(100))
        let targets = try await tabs.topLevelPages()
        let affected = Self.affected(targets, mark: mark, external: await tabs.isExternal)
        var first: ABError?
        for target in targets where affected.contains(target.page.tabID) {
            do {
                try await Self.enforce(
                    mark.policy, after: target.url, on: target.page,
                    agent: human ? nil : (sessions.control, session), epoch: mark.epoch)
            } catch {
                if first == nil { first = error }
            }
        }
        if let first { throw first }
    }

    func interaction<Value: Sendable>(
        _ mark: PageInteraction, session: SessionID, in tabs: BrowserTabs,
        _ body: @Sendable () async throws(ABError) -> Value
    ) async throws(ABError) -> Value {
        guard mark.policy.restrictsDomains else { return try await body() }
        let value: Value
        do {
            value = try await body()
        } catch {
            if error.code != .policyBlocked && error.code != .humanRequired {
                try await checkAfterInteraction(mark, session: session, in: tabs)
            }
            throw error
        }
        try await checkAfterInteraction(mark, session: session, in: tabs)
        return value
    }
}
