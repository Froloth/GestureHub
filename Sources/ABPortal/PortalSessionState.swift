internal import ABCore
internal import ABProtocol

/// What leaving the session still owes the daemon.
struct PortalShutdownPlan: Equatable, Sendable {
    /// The left button is still down for the page: release it here.
    var release: PortalHeldDrag?
    /// This portal started the pixel stream: stop it.
    var stopStream: Bool
    var streamTab: TabID?
    /// This portal took the lease, or the person asked to return control: hand the session back.
    var handBack: Bool
    /// The takeover is still on its way. What it brings goes back before the end counts as settled.
    var awaitsTakeover = false

    var isEmpty: Bool { release == nil && !stopStream && !handBack && !awaitsTakeover }
}

/// What the portal knows of its session between the window, the input loop and the frame loop.
///
/// A value type behind one lock: every transition is a function of it, tested without a daemon.
struct PortalSessionState: Sendable {
    var queue = PortalInputQueue()
    var progress = GateProgress()
    /// True when the takeover of this portal changed the lease. A lease its owner already held (the TUI
    /// that started the portal) stays with that owner.
    var acquiredLease = false
    /// The request for the lease is sent and not settled.
    var isTakingOver = false
    var startedStream = false
    var streamTab: TabID?
    var returnControlRequested = false
    private(set) var isStatusRequested = false
    private(set) var isRestartRequested = false
    private(set) var hasNavigated = false
    private(set) var pendingDialogAnswers = 0
    private(set) var activeTab: TabID?
    private(set) var host = ""
    private(set) var lastInputAt: ContinuousClock.Instant?
    private(set) var isEnding = false

    // MARK: - Input

    mutating func enqueue(_ input: PortalInput, at now: ContinuousClock.Instant) {
        guard !queue.isClosed else { return }
        queue.enqueue(input)
        lastInputAt = now
        if PortalRequests.answersDialog(input) { pendingDialogAnswers += 1 }
    }

    /// The daemon answered `input`, or failed to (`result` nil). Returns a popup the input opened.
    mutating func finish(_ input: PortalInput, result: HumanInputResult?) -> TabID? {
        queue.finish(succeeded: result != nil)
        if PortalRequests.answersDialog(input) { pendingDialogAnswers = max(0, pendingDialogAnswers - 1) }
        guard let result else {
            // A refused input can mean the lease is gone: the status read says.
            isStatusRequested = true
            return nil
        }
        if PortalRequests.changesPage(input) || result.dialog != nil { isStatusRequested = true }
        if result.navigated { hasNavigated = true }
        guard let opened = result.openedTab else { return nil }
        hasNavigated = true
        isStatusRequested = true
        isRestartRequested = true
        return opened
    }

    func isInteracting(at now: ContinuousClock.Instant) -> Bool {
        if queue.isButtonHeld || !queue.isIdle { return true }
        guard let lastInputAt else { return false }
        return now - lastInputAt < PortalStatusSchedule.interactionWindow
    }

    // MARK: - Frames

    mutating func requestStatus() {
        isStatusRequested = true
    }

    /// True once after a popup was followed: the stream starts again on the tab that is active now.
    mutating func takeRestartRequest() -> Bool {
        defer { isRestartRequested = false }
        return isRestartRequested
    }

    /// The stream runs on `tab` now. Returns the tab it ran on before, when that is another one.
    mutating func noteStreamStarted(on tab: TabID) -> TabID? {
        let previous = streamTab
        startedStream = true
        streamTab = tab
        return previous == tab ? nil : previous
    }

    // MARK: - Status

    func isStatusDue(sinceLast: Duration) -> Bool {
        PortalStatusSchedule.isDue(
            sinceLast: sinceLast, isRequested: isStatusRequested, isButtonHeld: queue.isButtonHeld)
    }

    /// A status read starts. Returns whether the page navigated since the read before; a navigation noted
    /// while this read is under way belongs to the next one.
    mutating func beginStatusRead() -> Bool {
        defer {
            isStatusRequested = false
            hasNavigated = false
        }
        return hasNavigated
    }

    /// Whether `control` says that `owner` of the request still controls the session.
    static func holdsLease(_ control: ControlStatusResult) -> Bool {
        control.held == true && control.state == .humanControl
    }

    /// Takes in one read of the session and says what the window shows. `tabs` and `dialog` are nil when
    /// their read failed: the window then keeps what it knew.
    mutating func status(
        control: ControlStatusResult, tabs: [TabInfo]?, dialog: DialogStatusResult?, navigated: Bool
    ) -> PortalStatus {
        progress.apply(control: control)
        var didNavigate = navigated
        if let active = tabs?.first(where: \.active) {
            let newHost = PortalText.host(ofURL: active.url)
            if let activeTab, activeTab != active.id || host != newHost { didNavigate = true }
            activeTab = active.id
            host = newHost
        }
        return PortalStatus(
            control: PortalControl(control), label: PortalGateLabel(progress: progress),
            region: progress.liveGateRegion, navigated: didNavigate, host: host,
            dialog: dialog?.dialog, isDialogKnown: dialog != nil && pendingDialogAnswers == 0)
    }

    // MARK: - Leaving

    /// The first call ends the session and returns what is owed to the daemon; every later call returns nil.
    mutating func begin(ending: PortalEnding) -> PortalShutdownPlan? {
        guard !isEnding else { return nil }
        isEnding = true
        if ending == .returned { returnControlRequested = true }
        let release = queue.close()
        // Without the lease a release would be refused, and a handback could withdraw a request the agent
        // has made for a person since.
        let holdsLease = ending != .controlLost
        return PortalShutdownPlan(
            release: holdsLease ? release : nil, stopStream: startedStream, streamTab: streamTab,
            handBack: holdsLease && (acquiredLease || returnControlRequested), awaitsTakeover: isTakingOver)
    }

    /// An error after which the session cannot go on: the daemon, the session or the browser is gone.
    static func isFatal(_ error: ABError) -> Bool {
        switch error.code {
        case .daemonUnreachable, .protocolMismatch, .sessionNotFound, .browserCrashed, .browserNotFound, .interrupted:
            true
        default:
            false
        }
    }
}
