internal import ABCDP
public import ABCore

/// JavaScript dialog tracking and the liveness rule built on it.
///
/// While a dialog is open, Chrome does not answer most commands of the renderer that opened it. So a
/// dialog that opens cancels every renderer command in flight, every later renderer command fails at once
/// until the dialog is answered, and a command that opened the dialog returns with the dialog in its outcome
/// instead of waiting for its deadline.
extension BrowserPage {
    struct OpenDialog {
        var dialog: PendingDialog
        var sessionID: String
    }

    // MARK: - Public commands

    /// The dialog that blocks this tab, or nil.
    public func dialogStatus() async throws(ABError) -> PendingDialog? {
        try await ensureAttached()
        return openDialog?.dialog
    }

    /// Accepts or dismisses the open dialog, then waits briefly for a navigation it starts.
    public func handleDialog(
        _ response: DialogResponse,
        timeout: Duration = .seconds(10)
    ) async throws(ABError) -> DialogHandleOutcome {
        try await ensureAttached()
        guard let open = openDialog else {
            throw ABError(
                .targetNotFound, "no JavaScript dialog is open in \(tabID)",
                hint: "run `browserctl dialog status`", details: ["tab": .string(tabID.rawValue)])
        }
        try response.validate(for: open.dialog)
        let deadline = clock.now + timeout
        let sequence = dialogSequence
        let preLoaderID = mainLoaderID
        var params: [String: JSONValue] = ["accept": .bool(response.accepts)]
        // Accepting a prompt without text submits its prefilled answer, as pressing OK does.
        if case .accept(let promptText) = response, let answer = promptText ?? open.dialog.defaultPrompt {
            params["promptText"] = .string(answer)
        }
        let request = JSONValue.object(params)
        _ = try await sendWithDeadline(deadline, what: "dialog") { [self] in
            try await self.send("Page.handleJavaScriptDialog", params: request, sessionID: open.sessionID)
        }
        if dialogSequence == sequence {
            openDialog = nil
        }
        try? await waitForActionSettle(preMainLoaderID: preLoaderID, deadline: deadline)
        let summary = await readPageSummary()
        return DialogHandleOutcome(
            tab: tabID, handled: open.dialog, accepted: response.accepts, url: summary.url,
            generation: refs.generation, dialog: openDialog?.dialog)
    }

    /// Only the restricted history preflight can ask the browser for history through an open dialog.
    package func policyHistory(
        delta: Int, until deadline: ContinuousClock.Instant
    ) async throws(ABError) -> (index: Int, url: String?) {
        try await ensureAttached()
        let history = try await sendWithDeadline(deadline, what: "navigation history") { [connection, mainSessionID] in
            try await connection.send("Page.getNavigationHistory", sessionID: mainSessionID)
        }
        guard let index = history["currentIndex"]?.intValue, let entries = history["entries"]?.arrayValue else {
            throw ABError(.engineError, "Page.getNavigationHistory returned an unexpected shape")
        }
        return (index, entries.indices.contains(index + delta) ? entries[index + delta]["url"]?.stringValue : nil)
    }

    /// Accept the prompt raised by the step in flight. Never issue the same navigation twice.
    package func resumeNavigation(until deadline: ContinuousClock.Instant) async throws(ABError) -> NavigationOutcome {
        let oldLoader = mainLoaderID
        let oldURL = currentURL
        let loads = loadCounter
        let within = withinDocumentCounter
        _ = try await handleDialog(.accept(promptText: nil), timeout: clock.now.duration(to: deadline))
        try await waitUntil(deadline: deadline, what: "navigation after beforeunload") {
            !frameLoading.contains(mainFrameID) && (loadCounter > loads || withinDocumentCounter > within)
        }
        await waitForPendingOOPIFs(until: deadline)
        var outcome = await navigationOutcome(navigated: false)
        outcome.navigated = mainLoaderID != oldLoader || outcome.url != oldURL
        outcome.dialog = openDialog?.dialog
        return outcome
    }

    // MARK: - Dialog-aware commands

    /// Runs `body`. When a dialog opened while it ran and `body` failed because of it, returns
    /// `interrupted(dialog)` instead of the error. A successful outcome reports a dialog that is still open.
    func runDialogAware<Outcome: DialogReporting>(
        _ body: () async throws(ABError) -> Outcome,
        interrupted: (PendingDialog) async -> Outcome
    ) async throws(ABError) -> Outcome {
        let sequence = dialogSequence
        do {
            var outcome = try await body()
            outcome.dialog = openDialog?.dialog
            return outcome
        } catch {
            guard dialogSequence != sequence, let dialog = openDialog?.dialog else { throw error }
            return await interrupted(dialog)
        }
    }

    func dialogAwareNavigation(
        _ body: (ActionDispatch) async throws(ABError) -> NavigationOutcome
    ) async throws(ABError) -> NavigationOutcome {
        let preURL = currentURL
        let preGeneration = refs.generation
        let dispatch = ActionDispatch()
        let sequence = dialogSequence
        do {
            var outcome = try await body(dispatch)
            outcome.dialog = openDialog?.dialog
            return outcome
        } catch {
            guard dispatch.expire() else { throw error }
            guard dialogSequence != sequence, let dialog = openDialog?.dialog else { throw error.afterNavigation() }
            return NavigationOutcome(
                tab: tabID.rawValue, url: currentURL, title: "", generation: refs.generation,
                navigated: currentURL != preURL || refs.generation != preGeneration, dialog: dialog)
        }
    }

    // MARK: - Renderer commands

    /// Commands the browser process answers while a dialog blocks the renderer.
    static func isDialogSafe(_ method: String) -> Bool {
        method == "Page.handleJavaScriptDialog" || method.hasPrefix("Target.") || method.hasPrefix("Browser.")
            || method.hasPrefix("Network.") || method.hasPrefix("Storage.")
    }

    /// Fails at once when a dialog blocks the renderer that would answer `method`.
    func checkDialog(before method: String) throws(ABError) {
        guard let openDialog, !Self.isDialogSafe(method) else { return }
        throw dialogBlockedError(openDialog.dialog)
    }

    /// The error for a command that a dialog stopped, or nil when no dialog is open.
    func dialogInterruption() -> ABError? {
        openDialog.map { dialogBlockedError($0.dialog) }
    }

    /// Sends a command that a dialog opening in the meantime cancels. `dispatch` begins when the command goes out.
    func interruptibleSend(
        _ method: String, params: JSONValue?, sessionID: String?, dispatch: ActionDispatch? = nil
    ) async throws -> JSONValue {
        let willSend: @Sendable () throws -> Void = { try dispatch?.begin() }
        guard !Self.isDialogSafe(method) else {
            return try await connection.send(method, params: params, sessionID: sessionID, willSend: willSend)
        }
        nextInFlightID += 1
        let id = nextInFlightID
        let task = Task { [connection] in
            try await connection.send(method, params: params, sessionID: sessionID, willSend: willSend)
        }
        inFlightSends[id] = task
        defer { inFlightSends[id] = nil }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    // MARK: - Events

    func handleDialogEvent(_ event: CDPEvent) {
        let sessionID = event.sessionId ?? mainSessionID
        if event.method == "Page.javascriptDialogClosed" {
            if openDialog?.sessionID == sessionID {
                openDialog = nil
            }
            return
        }
        let kind = DialogKind(rawValue: event.params["type"]?.stringValue ?? "") ?? .alert
        let dialog = PendingDialog(
            kind: kind,
            message: event.params["message"]?.stringValue ?? "",
            defaultPrompt: kind == .prompt ? event.params["defaultPrompt"]?.stringValue ?? "" : nil,
            url: event.params["url"]?.stringValue ?? currentURL)
        openDialog = OpenDialog(dialog: dialog, sessionID: sessionID)
        dialogSequence += 1
        for task in inFlightSends.values {
            task.cancel()
        }
    }

    /// Forgets a dialog whose frame target went away without a close event.
    func dropDialog(ofSession sessionID: String) {
        if openDialog?.sessionID == sessionID {
            openDialog = nil
        }
    }

    private func dialogBlockedError(_ dialog: PendingDialog) -> ABError {
        ABError(
            .actionFailed, "a JavaScript \(dialog.kind.rawValue) dialog is open in \(tabID) and blocks the page",
            hint: "run `browserctl dialog accept` or `browserctl dialog dismiss`",
            details: ["tab": .string(tabID.rawValue), "dialog": .string(dialog.kind.rawValue)])
    }
}
