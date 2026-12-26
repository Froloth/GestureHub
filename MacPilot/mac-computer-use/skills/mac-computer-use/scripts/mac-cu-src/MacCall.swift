#if canImport(HubInput)
import HubInput
#endif
import AppKit

/// A focus authorizes a post but never chooses an output or sends the event.
protocol MacFocus: AnyObject {
    var owner: AgentSession { get }
    var pid: pid_t { get }
    /// Asks the app nothing, so it can come before each question to a slow one.
    func checkHeld() throws
    func validate(point: CGPoint?) throws
    func withPermission(for event: CGEvent, call: MacCall, _ send: () throws -> Void) throws
}

enum MacRoute {
    case foreground(MacFocus)
    case background(pid_t)

    var pid: pid_t {
        switch self {
        case .foreground(let focus): return focus.pid
        case .background(let pid): return pid
        }
    }
}

/// One request. AgentSession survives between calls and owns all per-connection state.
/// The standalone daemon serializes a connection's tools, except for tutor wait.
final class MacCall: AppApprovalSession {
    let client: AgentSession
    weak var turn: MacTurn?
    func checkAutomation(_ bundleID: String) throws { try turn?.checkAutomation(bundleID) }
    /// The list of the caller. Without another word it is the old one.
    let list: CallerList
    let label: String
    let requestKey: String
    let approvalCancellation = ApprovalCancellation()
    let isCancelled: () -> Bool

    typealias Recorder = (CGEvent, InputDelivery) -> Void
    private let recorder: Recorder?
    var postsEvents: Bool { recorder == nil }
    /// The name of the own app when one of its windows gets a click at a point. The numbers are `clickThrough`.
    typealias OwnHit = (CGPoint, pid_t, Set<Int>) -> String?
    private let ownHit: OwnHit?
    /// The own windows that a click goes through. The main thread knows them, and it can be busy.
    private let clickThrough: () -> Set<Int>
    /// Those of the last event that no pressed button waited for. Only the thread of the call uses them.
    private var lastClickThrough: Set<Int> = []
    private let prepare: (CGEvent, pid_t) -> Void
    private let lock = NSLock()
    private var ended = false
    private var held = HeldInputTracker()
    private var route: MacRoute?
    private var effects = 0, raises = 0, readBack = 0
    private var writtenPID: pid_t?

    init(_ client: AgentSession, on list: CallerList = .old, isCancelled: (() -> Bool)? = nil, request: Any? = nil,
         ownHit: OwnHit? = nil, clickThrough: @escaping () -> Set<Int> = clickThroughWindows,
         prepare: @escaping (CGEvent, pid_t) -> Void = prepareWindowLocation, recorder: Recorder? = nil) {
        self.list = list
        requestKey = request.map { String(reflecting: $0) } ?? client.activityRequestID
        self.prepare = prepare
        let output = recorder ?? Self.requiredRecorder(for: MacConfigurationSlot.process.value)
        self.recorder = output
        self.ownHit = ownHit ?? (output == nil ? protectedWindowName : nil)
        self.clickThrough = clickThrough
        self.client = client
        label = client.approvalLabel
        self.isCancelled = isCancelled ?? { client.requestCancelled }
        client.register(self)
    }

    var requestCancelled: Bool { isCancelled() }
    var approvedApps: Set<String> {
        get { client.approvedApps }
        set { client.approvedApps = newValue }
    }
    var remoteLeases: [String: RemoteAppLease] {
        get { client.remoteLeases }
        set { client.remoteLeases = newValue }
    }

    // An alternate state directory must never emit a real event, including during cancellation.
    static func requiredRecorder(for configuration: MacConfiguration?) -> Recorder? {
        #if canImport(HubApproval)
        guard let configuration else { return { _, _ in } }
        #else
        let configuration = configuration ?? MacConfiguration.standalone
        #endif
        if configuration.liveEvents { return nil }
        return { _, _ in }
    }

    func checkPointer(_ point: CGPoint, over target: pid_t, isDrag: Bool = false) throws {
        guard let ownHit else { return }
        if !isDrag { lastClickThrough = clickThrough() }
        if let name = ownHit(point, target, lastClickThrough) {
            throw ToolError("The pointer position belongs to one of \(name)'s own windows.", reason: .protectedSurface)
        }
    }

    func bind(_ route: MacRoute) throws {
        try axCheck(route.pid != getpid(), "Mac control cannot target its own process.", reason: .protectedSurface)
        try lock.withLock {
            try axCheck(!ended && self.route == nil, "Desktop input already ended or bound.", reason: .cancelled)
            self.route = route
        }
    }

    var focus: MacFocus? {
        lock.withLock {
            if case .foreground(let focus) = route { return focus }
            return nil
        }
    }

    /// The one count of what the call did: accessibility actions, events, an app that was started or raised, and what
    /// was sent to a browser. It decides the word of an answer. act compares it around a failed step.
    var desktopEffects: Int { lock.withLock { effects } }
    func willChange() { lock.withLock { effects += 1 } }
    /// The app refused the last accessibility action, so that one changed nothing.
    func wasRefused() { lock.withLock { effects -= 1 } }

    /// What the answer must tell the caller besides. Only the thread of the call uses it.
    var notes: [String] = []

    /// The call was refused only because its target is behind another app. Only the thread of the call uses it.
    var needsFront = false

    /// Whether an answer can carry a receipt for the foreground. Only the thread of the call uses it.
    enum Receipt { case ready, batch, none }
    var receipt = Receipt.none

    /// The try in the background that this call repeats in front. Only the thread of the call uses it.
    var repeated: DesktopAttempt?

    /// Actions whose effect the call has read back.
    var verifiedActions: Int { lock.withLock { readBack } }
    func didVerify() { lock.withLock { readBack += 1 } }

    /// The word for an error: what was done before it decides, and not its reason. A browser that did not answer is
    /// the exception: nobody knows what it did.
    func effect(of error: ToolError) -> ActionEffect {
        if error.reason == .partialExecution { return .unverifiable }
        if desktopEffects > 0 { return .partial }
        return error.target == .missing ? .none : .refused
    }

    /// The target came to the front and was another one then, before anything was sent. So nothing of the action was done.
    func wasOnlyRaised(before error: ToolError) -> Bool {
        list == .new && error.reason == .targetChanged && lock.withLock { effects > 0 && effects == raises }
    }

    /// Before each of many questions to the app: whether somebody ended the call or its focus.
    func checkGoesOn() throws {
        try checkActive()
        try focus?.checkHeld()
    }

    func checkActive() throws {
        try axCheck(!isCancelled() && !lock.withLock { ended }, "Desktop input cancelled.", reason: .cancelled)
    }

    // Called under the input lock, once even for a multi-step act.
    private func recordWrite(_ pid: pid_t) {
        guard writtenPID == nil else { return }
        DesktopRevision.record(pid, owner: client.activityID)
        writtenPID = pid
    }

    /// Raising the target precedes binding the validated foreground route.
    func willRaise(_ pid: pid_t) throws {
        try lock.withLock {
            try axCheck(!ended && !isCancelled(), "Desktop input cancelled.", reason: .cancelled)
            recordWrite(pid)
            effects += 1
            raises += 1
        }
    }

    func performAX(_ action: () -> AXError) -> AXError {
        guard !isCancelled(), lock.withLock({
            guard !ended, let route else { return false }
            recordWrite(route.pid)
            effects += 1
            return true
        }) else { return .failure }
        defer {
            // A fence can run while AX is already in flight.
            if let pid = lock.withLock({ writtenPID }) { DesktopRevision.record(pid, owner: client.activityID) }
        }
        return action()
    }

    /// An action of accessibility on the target. What comes before it can take time, such as the way to a menu item. So
    /// the foreground looks once more whether the target still has the focus.
    func performOnTarget(_ action: () -> AXError) throws -> AXError {
        if list == .new { try focus?.validate(point: nil) }
        return performAX(action)
    }

    func deliver(_ event: CGEvent, to pid: pid_t) throws {
        try checkActive()
        guard let route = lock.withLock({ route }), route.pid == pid else {
            throw ToolError("The input route belongs to a different app.", reason: .targetChanged)
        }
        switch event.type {
        // The window that got the press gets the lift, and it does not wait for the main thread.
        case .keyDown, .keyUp, .leftMouseUp, .rightMouseUp, .otherMouseUp: break
        case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            try checkPointer(event.location, over: pid, isDrag: true)
        default: try checkPointer(event.location, over: pid)
        }
        func send(_ delivery: InputDelivery) throws {
            try lock.withLock {
                try axCheck(!ended && !isCancelled(), "Desktop input cancelled.", reason: .cancelled)
                try client.withActiveRequest {
                    recordWrite(pid)
                    held.record(event, delivery: delivery)
                    deliver(event, via: delivery)
                    effects += 1
                }
            }
        }
        switch route {
        case .foreground(let focus):
            try axCheck(focus.owner === client, "Desktop focus belongs to another client.", reason: .targetChanged)
            try focus.withPermission(for: event, call: self) { try send(.hid) }
        case .background:
            prepare(event, pid)
            try send(.pid(pid))
        }
    }

    /// Only this function posts. Called under lock, including for the final lifts.
    private func deliver(_ event: CGEvent, via delivery: InputDelivery) {
        postMacEvent(event, via: delivery, recorder: recorder)
    }

    /// Closes this call on cancellation or return. Disconnect and quit fence every registered route.
    /// A retained chain never inherits presses.
    func closeInput() {
        approvalCancellation.cancel()
        lock.withLock {
            guard !ended else { return }
            ended = true
            // A read taken after the first event must also expire at the end of this act.
            defer { if let writtenPID { DesktopRevision.record(writtenPID, owner: client.activityID) } }
            liftHeld()
        }
    }

    /// Lifts what this call holds, as its end does, and the call goes on.
    func liftInput() { lock.withLock { if !ended { liftHeld() } } }

    /// Called under lock.
    private func liftHeld() {
        let plan = held.drain()
        guard !plan.isEmpty else { return }
        let pointer = recorder == nil && plan.contains(where: { $0.delivery == .hid }) ? CGEvent(source: nil)?.location : nil
        for (event, delivery) in HeldInputTracker.releaseEvents(for: plan, pointer: pointer) {
            if case .pid(let pid) = delivery { prepare(event, pid) }
            deliver(event, via: delivery)
            usleep(2_000)
        }
    }
}
