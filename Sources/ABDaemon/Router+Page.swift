internal import ABChromium
internal import ABCore
internal import ABProtocol

/// Page commands: navigation, element actions, and page queries.
extension Router {
    func routePageNavigation(_ method: RPCMethod, _ request: RPCRequest) async throws(ABError) -> Reply {
        let session: SessionID
        let tab: TabID?
        let url: PageURL?
        let timeout: Duration
        if method == .pageOpen {
            let params = try decode(PageOpenParams.self, from: request)
            (session, tab, url) = (params.session, params.tab, params.url)
            timeout = try Self.timeout(params.timeoutMs, for: .pageOpen)
        } else {
            let params = try decode(PageHistoryParams.self, from: request)
            (session, tab, url) = (params.session, params.tab, nil)
            timeout = try Self.timeout(params.timeoutMs, for: method)
        }
        let outcome = try await withTabs(
            of: session, autoOpen: method == .pageOpen, timeout: timeout
        ) { tabs, policy async throws(ABError) in
            if let url { try policy.checkNavigation(to: url.rawValue) }
            let page = try await tabs.page(for: tab)
            return try await Self.navigate(
                (method, url), timeout: timeout, on: (page, tabs), policy: policy,
                agent: (sessions.control, session))
        }
        return try reply(request, Self.navigationResult(outcome))
    }

    func routePageAction(_ method: RPCMethod, _ request: RPCRequest) async throws(ABError) -> Reply {
        let outcome: ActionOutcome
        switch method {
        case .pageClick:
            outcome = try await pageClick(try decode(PageClickParams.self, from: request))
        case .pageFill:
            outcome = try await pageFill(try decode(PageFillParams.self, from: request))
        case .pageType:
            outcome = try await pageType(try decode(PageTypeParams.self, from: request))
        case .pagePress:
            outcome = try await pagePress(try decode(PagePressParams.self, from: request))
        default:
            outcome = try await pointerAction(method, request)
        }
        return try reply(request, Self.actionResult(outcome))
    }

    func routePageQuery(_ method: RPCMethod, _ request: RPCRequest) async throws(ABError) -> Reply {
        switch method {
        case .pageSnapshot:
            return try reply(request, try await pageSnapshot(try decode(PageSnapshotParams.self, from: request)))
        case .pageWait:
            return try reply(request, try await pageWait(try decode(PageWaitParams.self, from: request)))
        case .pageEval:
            return try reply(request, try await pageEval(try decode(PageEvalParams.self, from: request)))
        case .pageScreenshot:
            return try reply(request, try await pageScreenshot(try decode(PageScreenshotParams.self, from: request)))
        default:
            return try reply(request, try await pageGet(try decode(PageGetParams.self, from: request)))
        }
    }

    private func pageSnapshot(_ params: PageSnapshotParams) async throws(ABError) -> Snapshot {
        try params.validated()
        let snapshotRequest = SnapshotRequest(
            mode: params.mode ?? .interactive,
            scope: params.scope,
            maxDepth: params.depth,
            viewportOnly: params.viewport ?? false,
            diff: params.diff ?? false,
            maxTokens: params.maxTokens
        )
        return try await withPage(
            of: params.session, tab: params.tab, timeout: .seconds(15)
        ) { page async throws(ABError) in
            try await page.snapshot(request: snapshotRequest)
        }
    }

    /// Runs an action. When it navigates the tab to a host the session policy blocks, the tab is left on
    /// `about:blank` and the action fails with `policy_blocked`.
    func performAction(
        session: SessionID,
        tab: TabID?,
        timeout: Duration,
        _ body: @escaping @Sendable (BrowserPage) async throws(ABError) -> ActionOutcome
    ) async throws(ABError) -> ActionOutcome {
        try await withTabs(of: session, timeout: timeout) { tabs, policy async throws(ABError) in
            let mark: PageInteraction
            if policy.restrictsDomains {
                mark = try await Self.checkPage(try await tabs.page(for: tab), in: tabs, policy: policy)
            } else {
                mark = PageInteraction(policy: policy)
            }
            return try await interaction(mark, session: session, in: tabs) { () async throws(ABError) in
                try await tabs.performAction(on: tab, timeout: timeout) { page async throws(ABError) in
                    let outcome = try await body(page)
                    if outcome.navigated {
                        try await enforceAgent(policy, url: outcome.url, page: page, session: session)
                    }
                    return outcome
                }
            }
        }
    }

    private func pageClick(_ params: PageClickParams) async throws(ABError) -> ActionOutcome {
        try Self.validateGeneration(params.expectedGeneration)
        let timeout = try Self.timeout(params.timeoutMs, for: .pageClick)
        return try await performAction(
            session: params.session, tab: params.tab, timeout: timeout
        ) { page async throws(ABError) in
            try await page.click(
                target: params.target,
                button: params.button ?? .left,
                doubleClick: params.doubleClick ?? false,
                expectedGeneration: params.expectedGeneration,
                includeSnapshot: params.includeSnapshot ?? false,
                timeout: timeout
            )
        }
    }

    private func pageFill(_ params: PageFillParams) async throws(ABError) -> ActionOutcome {
        try Self.validateGeneration(params.expectedGeneration)
        let timeout = try Self.timeout(params.timeoutMs, for: .pageFill)
        return try await performAction(
            session: params.session, tab: params.tab, timeout: timeout
        ) { page async throws(ABError) in
            try await page.fill(
                target: params.target,
                value: params.value.expose(),
                expectedGeneration: params.expectedGeneration,
                includeSnapshot: params.includeSnapshot ?? false,
                timeout: timeout
            )
        }
    }

    private func pageType(_ params: PageTypeParams) async throws(ABError) -> ActionOutcome {
        try Self.validateGeneration(params.expectedGeneration)
        let timeout = try Self.timeout(params.timeoutMs, for: .pageType)
        return try await performAction(
            session: params.session, tab: params.tab, timeout: timeout
        ) { page async throws(ABError) in
            try await page.type(
                target: params.target,
                text: params.text,
                expectedGeneration: params.expectedGeneration,
                includeSnapshot: params.includeSnapshot ?? false,
                timeout: timeout
            )
        }
    }

    private func pagePress(_ params: PagePressParams) async throws(ABError) -> ActionOutcome {
        let keyPress = try KeyPress(parsing: params.key)
        try Self.validateGeneration(params.expectedGeneration)
        let timeout = try Self.timeout(params.timeoutMs, for: .pagePress)
        return try await performAction(
            session: params.session, tab: params.tab, timeout: timeout
        ) { page async throws(ABError) in
            try await page.press(
                key: keyPress,
                target: params.target,
                expectedGeneration: params.expectedGeneration,
                includeSnapshot: params.includeSnapshot ?? false,
                timeout: timeout
            )
        }
    }

    private func pageWait(_ params: PageWaitParams) async throws(ABError) -> PageWaitResult {
        let spec = try params.waitSpec()
        let timeout = try Self.timeout(params.timeoutMs, for: .pageWait)
        let outcome: WaitOutcome = try await withInteraction(
            session: params.session, tab: params.tab, timeout: timeout, eval: spec.predicateJS != nil,
            readOnly: spec.predicateJS == nil
        ) { page async throws(ABError) in
            let result = try await page.wait(spec: spec, timeout: timeout)
            return (result, result.url)
        }
        return PageWaitResult(
            tab: outcome.tab, url: outcome.url, generation: outcome.generation, matched: outcome.matched)
    }

    private func pageEval(_ params: PageEvalParams) async throws(ABError) -> PageEvalResult {
        let timeout = try Self.timeout(params.timeoutMs, for: .pageEval)
        let outcome: EvalOutcome = try await withInteraction(
            session: params.session, tab: params.tab, timeout: timeout, eval: true
        ) { page async throws(ABError) in
            let result = try await page.eval(
                expression: params.expression, world: params.world ?? .isolated, timeout: timeout)
            return (result, result.url)
        }
        return PageEvalResult(
            tab: outcome.tab, url: outcome.url, generation: outcome.generation, value: outcome.value,
            dialog: outcome.dialog, world: outcome.world)
    }

    private func pageScreenshot(_ params: PageScreenshotParams) async throws(ABError) -> PageScreenshotResult {
        if let outputPath = params.outputPath {
            guard outputPath.hasPrefix("/") else {
                throw ABError(.invalidArguments, "outputPath must be an absolute path")
            }
        }
        let timeout = Duration.seconds(15)
        let artifactsDir = configuration.paths.sessionArtifactsDirectory(params.session)
        let outcome = try await withTabs(
            of: params.session, timeout: timeout
        ) { tabs, policy async throws(ABError) in
            let page = try await tabs.page(for: params.tab)
            try await Self.checkPage(page, in: tabs, policy: policy)
            return try await page.screenshot(
                outputPath: params.outputPath,
                fullPage: params.fullPage ?? false,
                inline: params.inline ?? false,
                defaultDirectory: artifactsDir,
                timeout: timeout
            ) { () async throws(ABError) in
                try await Self.checkPage(page, in: tabs, policy: policy)
            }
        }
        return PageScreenshotResult(
            tab: outcome.tab, url: outcome.url, generation: outcome.generation,
            path: outcome.path, bytes: outcome.bytes, base64: outcome.base64, images: outcome.images)
    }

    private func pageGet(_ params: PageGetParams) async throws(ABError) -> PageGetResult {
        try params.property.validate(target: params.target, attribute: params.attribute)
        try Self.validateGeneration(params.expectedGeneration)
        let outcome = try await withPage(
            of: params.session, tab: params.tab, timeout: .seconds(10)
        ) { page async throws(ABError) in
            try await page.get(
                property: params.property,
                target: params.target,
                attribute: params.attribute,
                expectedGeneration: params.expectedGeneration
            )
        }
        return PageGetResult(
            tab: outcome.tab, url: outcome.url, generation: outcome.generation,
            property: outcome.property, value: outcome.value)
    }
}
