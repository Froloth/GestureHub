#if canImport(HubInput)
import HubInput
#endif
#if canImport(HubCore)
import HubCore
#endif
import AppKit
import ApplicationServices
import CryptoKit

/// Each element has a limit of its own, and that of the root does not count for the others.
func limited(_ node: AXUIElement?, _ seconds: Float = axAnswerSeconds) -> AXUIElement? {
    if let node { AXUIElementSetMessagingTimeout(node, seconds) }
    return node
}
private func focusedWindow(_ root: AXUIElement) -> AXUIElement? { limited(element(attribute(root, kAXFocusedWindowAttribute))) }
private func descendsFrom(_ node: AXUIElement?, _ anc: AXUIElement) -> Bool {
    ancestor(node, limit: 32, parent: { limited(element(attribute($0, kAXParentAttribute))) }) { $0 == anc } != nil
}
func belongsToWindow(_ c: AXUIElement, _ w: AXUIElement,
                     parent: (AXUIElement) -> AXUIElement? = { element(attribute($0, kAXParentAttribute)) },
                     windowOf: (AXUIElement) -> AXUIElement? = { element(attribute($0, kAXWindowAttribute)) }) -> Bool {
    ancestor(c, limit: maxDepth, parent: parent) { $0 == w || windowOf($0) == w } != nil
}
/// Runs `body` on the main thread, inline when already there (shutdown and menu quit run on main).
func onMain<T>(_ body: () -> T) -> T { Thread.isMainThread ? body() : DispatchQueue.main.sync(execute: body) }
func hitElement(_ root: AXUIElement, at pt: CGPoint) -> AXUIElement? {
    MacDesktop.current.hit(root, pt)
}

// MARK: - Foreground focus ownership

/// Pointer motion rule for the user-takeover tap of new foreground chains.
let desktopPointerTolerance: PointerTolerance = .standard

/// Timer callbacks must queue behind an active call, including when the same owner re-enters.
final class FocusChecks {
    private let worker: DispatchQueue
    private let lock = NSLock()
    private var expires: DispatchTime?
    private var timer: DispatchSourceTimer?
    /// A timer runs outside the call that made it.
    private let desktop = MacDesktop.current
    var deadline: DispatchTime? { lock.withLock { expires } }

    init(_ owner: AgentSession) { worker = owner.dispatchQueue }

    func invalidate(_ close: @escaping () -> Void) {
        coordination.wakeWaiters()
        macSections.wakeWaiters()
        worker.async { [desktop] in MacDesktop.$current.withValue(desktop, operation: close) }
    }

    func checkPopoverPresence(after delay: DispatchTimeInterval = .milliseconds(300), _ check: @escaping () -> Void) {
        worker.asyncAfter(deadline: .now() + delay) { [desktop] in MacDesktop.$current.withValue(desktop, operation: check) }
    }

    func renew(for duration: DispatchTimeInterval = .seconds(MacLimits.chainSeconds), _ close: @escaping () -> Void) {
        let expiry = DispatchTime.now() + duration
        // `asyncAfter` can come a tenth of its time later, and so long the app would stay in front of the person.
        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: worker)
        timer.schedule(deadline: expiry, leeway: .milliseconds(100))
        timer.setEventHandler { [weak self] in
            guard let self, self.deadline == expiry else { return }
            MacDesktop.$current.withValue(self.desktop, operation: close)
        }
        timer.resume()
        let last = lock.withLock {
            expires = expiry
            defer { self.timer = timer }
            return self.timer
        }
        last?.cancel()
    }
}

final class DesktopFocus: MacFocus {
    var pid: pid_t { session.pid }
    let owner: AgentSession, session: Session, id: String?, previous: NSRunningApplication?, previousWindow: AXUIElement?
    let originalPointer = MacDesktop.current.pointer(), target: AXUIElement?, statusItem: AXUIElement?
    private let hostFocus: HostFocus?
    private var heldPopover: AXUIElement?
    private let checks: FocusChecks
    var popover: AXUIElement? { lock.withLock { heldPopover } }
    var deadline: DispatchTime? { checks.deadline }
    private let lock = NSLock()
    private let list: CallerList
    /// Companion `foreground` scope, entered before the target is raised and ended after held inputs are released.
    private var companion = CompanionScopeToken.inert, companionOutcome = CompanionOutcome.none
    /// `isWindow`: the app stays in front and only another window of it has the focus, with no sign of the person.
    private struct Interruption {
        let reason: String
        var isWindow = false
        /// The person had time to show up, so the app moved the focus itself.
        var isSettled = false
        var error: ToolError {
            isWindow ? ToolError("The focus left the window that the input was for, so nothing more was sent. Read the app with get_app_state before you go on.", reason: .targetChanged)
                : ToolError("Foreground input stopped: " + reason, reason: .cancelled)
        }
    }
    private var interruption: Interruption?, workspaceObserver: NSObjectProtocol?, axObserver: AXObserver?, observedWindow: AXUIElement?
    /// The app answers what `windowChanged` asks about a reported window, and it can be busy. So the main thread, which
    /// gets the report, hands it on.
    private let reports = DispatchQueue(label: "mac-cu.window-reports")
    /// Counts the reports that nobody has looked at. A press and the end of the focus wait for them.
    private let settled = NSCondition()
    private var openReports = 0
    private let desktop = MacDesktop.current
    private weak var activeCall: MacCall?
    private var inputsReleased = false, inputTap: InputEventTap?
    /// Whether the listen-only tap is watching for the user taking over (false without Input Monitoring).
    private(set) var inputTapActive = false
    /// macOS switched the tap off for a moment, and nobody saw what the person did then.
    private var hasGap = false

    init(owner: AgentSession, session: Session, begin: Bool, action: [String: Any]?, on list: CallerList = .old) throws {
        checks = FocusChecks(owner)
        self.list = list
        self.owner = owner; self.session = session; id = begin ? UUID().uuidString : nil
        previous = frontmostPID().flatMap(MacDesktop.current.app)
        hostFocus = HostFocus.capture(previous?.processIdentifier)
        previousWindow = hostFocus != nil ? nil : previous.flatMap { focusedWindow(AXUIElementCreateApplication($0.processIdentifier)) }
        let item = (action?["element"] as? Int).flatMap { session.elementByID[$0] }
        statusItem = item.flatMap { statusItems(of: session).contains($0) ? $0 : nil }; target = frontWindow(of: session)
        try axCheck(target != nil || statusItem != nil, "Cannot identify the foreground target window.")
    }
    private var releaseRequested = false
    var shouldStopWaiting: Bool { lock.withLock { interruption != nil || releaseRequested } }
    func requestRelease() {
        lock.withLock { releaseRequested = true }
        checks.invalidate { [weak self] in if let self, desktopHold === self { closeDesktopFocus(self) } }
    }
    var hasInterrupted: Bool { lock.withLock { interruption != nil } }
    private var hasMoved: Bool { lock.withLock { interruption?.isWindow == true } }
    /// What ended the focus for good: the person, another app, or a window that nobody can explain.
    var stop: ToolError? { lock.withLock { interruption.flatMap { $0.isWindow ? nil : $0.error } } }
    /// The first reason counts, but anything else counts more than a window of the app: it can arrive a little later.
    private func invalidate(_ reason: String, outcome: CompanionOutcome = .none, isWindow: Bool = false) {
        if lock.withLock({
            guard interruption == nil || interruption?.isWindow == true && !isWindow else { return false }
            interruption = Interruption(reason: reason, isWindow: isWindow); companionOutcome = outcome
            return true
        }) {
            settled.withLock { settled.broadcast() }
            checks.invalidate { [weak self] in if let self, desktopHold === self { closeDesktopFocus(self, restore: false) } }
        }
    }
    func expectedWindow(_ w: AXUIElement?) -> Bool {
        if let target, let w, descendsFrom(w, target) || (axRole(w) == kAXSheetRole && children(target).contains(w)) { return true }
        if let statusItem, let w { return descendsFrom(w, statusItem) || children(statusItem).contains(w) }
        return w == nil && statusItem != nil
    }
    /// Whether the app itself put this window of its own in front, as far as is known now, or closed its last one. Without
    /// the event tap nobody sees the person, and a window that does not say what it is proves nothing. The old list knows
    /// no such window.
    private func isMove(to window: AXUIElement?) -> Bool {
        guard list == .new, inputTapActive, !lock.withLock({ hasGap }) else { return false }
        guard let role = window.flatMap(axRole) else { return hasNoWindow }
        return [kAXWindowRole, kAXSheetRole].contains(role)
    }
    /// The app says so: its list of windows is there, and empty.
    private var hasNoWindow: Bool {
        focusedWindow(session.root) == nil && (attribute(session.root, kAXWindowsAttribute) as? [AXUIElement])?.isEmpty == true
    }
    /// What is in front of the app after a move of its own. Nil: that is no such move, or another app is in front.
    private func movedText() -> String? {
        guard !session.app.isTerminated, frontmostPID() == session.pid else { return nil }
        let window = focusedWindow(session.root)
        guard window != nil && expectedWindow(window) || isMove(to: window) else { return nil }
        guard let window else { return "\(session.name) has no window now." }
        return "The front window of \(session.name) is now " + (string(window, kAXTitleAttribute).map { "\"\($0)\"." } ?? "one without a title.")
    }
    /// `moved`: the app itself moved the focus away from the target. The text says what is in front now.
    enum End { case kept, moved(String), stopped(ToolError) }
    /// The one decision about the end of a call. The person is told apart as at the end of a background act: their input
    /// can be known later than the window that it opened. They can also act while the app answers, so nobody asks the app
    /// after the decision.
    func conclude() -> End {
        func stopped(_ error: any Error) -> End {
            .stopped(error as? ToolError ?? ToolError("The foreground target changed.", reason: .targetChanged))
        }
        if list == .new { settle() }
        // A report can make a move a stop right after the error of the move.
        do { try validate() } catch { guard hasMoved else { return stopped(stop ?? error) } }
        guard list == .new else { return .kept }
        guard hasMoved else { return stop.map(End.stopped) ?? .kept }
        MacDesktop.rest(400_000)
        settle()
        let front = movedText()
        do { try checkAllowed() } catch { return stopped(error) }
        onMain {} // What the tap has seen by now is told there.
        if front == nil { invalidate("The target app or focused window changed.") }
        return lock.withLock {
            if let front, interruption?.isWindow == true, !hasGap {
                interruption?.isSettled = true
                return .moved(front)
            }
            // A gap of the tap is known a moment before it becomes the reason.
            let reason = interruption?.isWindow == false ? interruption?.reason : nil
            return .stopped(Interruption(reason: reason ?? Self.gap).error)
        }
    }
    private static let gap = "The input of the person was not seen for a moment."
    /// From now on no window of this focus counts as a move of the app itself.
    func tapWasOff() {
        lock.withLock { hasGap = true }
        if hasMoved { invalidate(Self.gap) }
    }
    func windowReported(_ window: AXUIElement) {
        settled.withLock { openReports += 1 }
        reports.async { [weak self] in
            guard let self else { return }
            // Nothing can change the end of a stopped focus any more. After a window of the app a later one still counts.
            if self.stop == nil { MacDesktop.$current.withValue(self.desktop) { self.windowChanged(window) } }
            self.settled.withLock {
                self.openReports -= 1
                self.settled.broadcast()
            }
        }
    }
    /// Waits until the reports that are there are looked at, or the focus is stopped. The main thread never waits
    /// for the app. An app that does not answer about its own window in this time is no safe target.
    private func settle(isCancelled: () -> Bool = { false }) {
        guard !Thread.isMainThread else { return }
        let end = Date(timeIntervalSinceNow: 10)
        let isLate = settled.withLock {
            while openReports > 0, stop == nil, !isCancelled() {
                // A cancel wakes nobody here.
                guard settled.wait(until: min(end, Date(timeIntervalSinceNow: 0.1))) || Date() < end else { return true }
            }
            return false
        }
        if isLate { invalidate("The app reported a window and does not say which one it is.") }
    }
    private func windowChanged(_ reported: AXUIElement) {
        _ = limited(reported)
        let role = axRole(reported), appEvent = role == kAXApplicationRole, current = appEvent ? focusedWindow(session.root) : reported
        if !expectedWindow(current) { invalidate("The focus notification identified a different window (role \(role ?? "unavailable")).", isWindow: isMove(to: current)) }
        else if appEvent, current == observedWindow, statusItem == nil { invalidate("The app reported an ambiguous return to its previous window.") }
        observedWindow = current
    }
    func personActed(_ decision: InputDecision) {
        switch decision {
        case .killswitch(let reason): invalidate(reason, outcome: .killswitch)
        case .userTakeover(let reason): invalidate(reason, outcome: .takeover)
        case .ignore: break
        }
    }
    func watch() throws {
        if let watch = MacDesktop.current.watch { inputTapActive = watch(self); return }
        observedWindow = focusedWindow(session.root)
        var observer: AXObserver?
        let isCreated = AXObserverCreate(session.pid, { _, node, _, ctx in
            if let ctx { Unmanaged<DesktopFocus>.fromOpaque(ctx).takeUnretainedValue().windowReported(node) }
        }, &observer) == .success
        if !isCreated || observer.map({
            AXObserverAddNotification($0, session.root, kAXFocusedWindowChangedNotification as CFString, Unmanaged.passUnretained(self).toOpaque())
        }) != .success { observer = nil }
        onMain {
            // The user's own key, click, scroll, drag, pointer move or Esc twice ends the chain without restoring focus.
            let tap = InputEventTap(tolerance: desktopPointerTolerance, onGap: { [weak self] in self?.tapWasOff() }) { [weak self] in self?.personActed($0) }
            if tap.start() { inputTap = tap; inputTapActive = true } else { fputs("mac-cu: \(tap.failure ?? "The input tap is unavailable.")\n", stderr) }
            workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
                if let self, let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication, app.processIdentifier != self.session.pid {
                    self.invalidate("Another app became active.")
                }
            }
            if let observer { axObserver = observer; CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes) }
        }
        try axCheck(observer != nil || (id == nil && statusItem != nil), "The app cannot report foreground window changes.")
    }
    private func checkInterruption() throws { if let error = lock.withLock({ interruption?.error }) { throw error } }
    /// The end that the person asked for waits for the call, so the call must stop by itself. The old list goes on.
    private func checkRelease() throws {
        guard list == .new, lock.withLock({ releaseRequested }) else { return }
        throw ToolError("Foreground input stopped: the person released the focus.", reason: .cancelled)
    }
    private func checkAllowed() throws {
        try axCheck(!owner.requestCancelled && modes()["input"] != "background", "Foreground input cancelled or disabled.", reason: .cancelled)
    }
    func checkHeld() throws {
        try checkInterruption()
        try checkRelease()
    }
    func validate(point: CGPoint? = nil) throws { _ = try look(point: point) }
    /// Looks at the target. The window that it gives back is the one that it judged: a second question to the app can
    /// name another one.
    private func look(point: CGPoint?) throws -> AXUIElement? {
        try checkHeld()
        let isFront = !session.app.isTerminated && frontmostPID() == session.pid, window = isFront ? focusedWindow(session.root) : nil
        if !isFront || !expectedWindow(window) {
            invalidate("The target app or focused window changed.", isWindow: isFront && isMove(to: window)); try checkInterruption()
        }
        try axCheck(deadline.map { $0 > .now() } ?? true, "The foreground chain expired.")
        try checkAllowed()
        if let point {
            let hit = hitElement(AXUIElementCreateSystemWide(), at: point)
            let win = hit.flatMap { element(attribute($0, kAXWindowAttribute)) ?? element(attribute($0, kAXTopLevelUIElementAttribute)) }
            try axCheck(hit != nil && win != nil && (expectedWindow(win) || statusItem.map { descendsFrom(hit, $0) } == true), "The pointer position does not belong to the owned window.")
        }
        // The person can act while the app answers.
        if list == .new { try checkInterruption() }
        try checkRelease()
        return window
    }
    func withPermission(for event: CGEvent, call: MacCall, _ send: () throws -> Void) throws {
        // A lift never waits: the app has its press. When the press put another window in front, the text of this event
        // could land there. So the key or button is lifted as at the end of the call, without a text.
        let isLift = [.keyUp, .leftMouseUp, .rightMouseUp, .otherMouseUp].contains(event.type)
        if [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type) { settle(isCancelled: call.isCancelled) }
        do { try checkTarget(of: event) } catch { guard isLift, hasMoved else { throw error } }
        try lock.withLock {
            if let interruption {
                guard isLift, interruption.isWindow else { throw interruption.error }
                return call.liftInput()
            }
            try axCheck(!inputsReleased, "Foreground input already ended.")
            activeCall = call
            try send()
        }
    }
    private func checkTarget(of event: CGEvent) throws {
        let key = event.type == .keyDown || event.type == .keyUp; let window = try look(point: key ? nil : event.location)
        if key, window == nil {
            let ok = statusItem.flatMap { statusPopover(in: [$0]) }.flatMap { p in element(attribute(session.root, kAXFocusedUIElementAttribute)).map { descendsFrom($0, p) } } == true
            try axCheck(ok, "Cannot verify the focused keyboard destination.")
        }
    }
    private func releaseHeldInputs() {
        let call = lock.withLock { inputsReleased = true; return activeCall }
        call?.closeInput()
    }
    /// Daemon exit: release what is still pressed without waiting for owner.dispatchQueue. The tap stops when on main.
    fileprivate func releaseForShutdown() {
        if Thread.isMainThread { inputTap?.stop(); inputTap = nil }
        releaseHeldInputs()
    }
    /// Publishes `foreground` with the target window frame. Called once, before the target is raised.
    func beginCompanion() {
        guard lock.withLock({ companion == .inert }) else { return }
        let token = owner.services.companion.begin(.foreground, avoid: target.flatMap(frame).map { [$0] } ?? [])
        lock.withLock { companion = token }
    }
    private func endCompanion() {
        let (token, outcome) = lock.withLock { () -> (CompanionScopeToken, CompanionOutcome) in
            defer { companion = .inert }; return (companion, companionOutcome)
        }
        owner.services.companion.end(token, outcome: outcome)
    }
    deinit { owner.services.companion.end(companion) }
    /// Whether the app still has the front as the call left it, so that the app before it can come back.
    private func isTargetInFront() -> Bool {
        settle()
        let hasSettled = lock.withLock { interruption.map(\.isSettled) }
        guard hasSettled != false else { return false }
        if hasSettled == nil { return isStillInFront() && expectedWindow(focusedWindow(session.root)) }
        if movedText() == nil { invalidate("The target app or focused window changed."); return false }
        return true
    }
    /// Another app can come to the front between any two looks, and nothing may be put over it. The old list has no
    /// reason for it.
    private func isStillInFront() -> Bool {
        let isFront = frontmostPID() == session.pid
        if !isFront, list == .new { invalidate("Another app became active.") }
        return isFront
    }
    func finish(restore: Bool) -> Bool {
        releaseHeldInputs()
        // The last look comes before the tap stops, because the person can act while the app answers.
        let isInPlace = restore && isTargetInFront()
        onMain {
            if let o = workspaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(o) }
            if let o = axObserver { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(o), .commonModes) }
            inputTap?.stop()
            (workspaceObserver, axObserver, inputTap) = (nil, nil, nil)
        }
        endCompanion()
        // A window that was reported before counts.
        if restore { settle() }
        guard isInPlace, lock.withLock({ interruption?.isSettled ?? true }), isStillInFront() else { return false }
        if let originalPointer { MacDesktop.current.warp(originalPointer) }
        guard let previous, previous.processIdentifier != session.pid else { return true }
        if let hostFocus { return hostFocus.restore(from: session.pid) }
        let prevAX = AXUIElementCreateApplication(previous.processIdentifier)
        guard !previous.isTerminated, let previousWindow, focusedWindow(prevAX) == previousWindow,
              isStillInFront() else { return false }
        axSet(prevAX, kAXFrontmostAttribute, kCFBooleanTrue)
        for _ in 0..<10 {
            let now = frontmostPID()
            if now == previous.processIdentifier { return focusedWindow(prevAX) == previousWindow }
            if now != session.pid { break }; MacDesktop.rest(20_000)
        }
        return false
    }
    func retainPopover(_ el: AXUIElement) { guard popover == nil else { return }; lock.withLock { heldPopover = el }; checkPopoverPresence() }
    private func checkPopoverPresence() {
        checks.checkPopoverPresence { [weak self] in
            guard let self, desktopHold === self, let item = self.statusItem else { return }
            guard self.popover == statusPopover(in: [item]) else { return _ = closeDesktopFocus(self, restore: false) }
            if (try? self.validate()) != nil { self.checkPopoverPresence() } else { closeDesktopFocus(self) }
        }
    }
    func renew() {
        checks.renew { [weak self] in if let self, desktopHold === self { closeDesktopFocus(self) } }
    }
}

// Never hold the slot lock over AX, main-thread work or coordination callbacks.
final class FocusSlot<Focus: AnyObject> {
    private let focusLock = NSLock()
    private var activeFocus: Focus?
    private var closingFocus = false
    private var keeper: String?
    var current: Focus? { focusLock.withLock { activeFocus } }

    func install(_ held: Focus) throws {
        try focusLock.withLock {
            try axCheck(activeFocus == nil, "Desktop focus is held.")
            activeFocus = held
        }
    }

    /// The focus outlives its call, as an open chain does. Only another call of its owner ends it.
    func keep(_ held: Focus, owner: String) {
        focusLock.withLock { if activeFocus === held, !closingFocus { keeper = owner } }
    }

    func isKept(by owner: String) -> Bool { focusLock.withLock { keeper == owner } }

    func close(_ held: Focus, owner: String, coordinator: CoordinationCoordinator, finish: () -> Bool) -> Bool {
        guard focusLock.withLock({
            guard activeFocus === held, !closingFocus else { return false }
            closingFocus = true
            keeper = nil
            return true
        }) else { return false }
        let restored = finish()
        focusLock.withLock { activeFocus = nil; closingFocus = false }
        coordinator.release(resource: .desktopFocus, sessionID: owner)
        return restored
    }
}

var desktopHold: DesktopFocus? { MacDesktop.current.focus.current }

func releaseActiveDesktopFocusOnShutdown() { desktopHold?.releaseForShutdown() }

@discardableResult func closeDesktopFocus(_ held: DesktopFocus, restore: Bool = true) -> Bool {
    MacDesktop.current.focus.close(held, owner: held.owner.activityID.uuidString, coordinator: coordination) {
        if let id = held.id { held.owner.lastEndedDesktopChain = (id, held.session.app) }
        return held.finish(restore: restore)
    }
}
func releaseDesktopFocus(owner: AgentSession) { if let h = desktopHold, h.owner === owner { closeDesktopFocus(h) } }
private func discardExpiredFocus(_ owner: AgentSession) { if let h = desktopHold, h.owner === owner, h.hasInterrupted || h.session.app.isTerminated || h.deadline.map({ $0 <= .now() }) == true { closeDesktopFocus(h) } }
func desktopFocusBusy(owner: AgentSession) -> Bool { discardExpiredFocus(owner); return desktopHold != nil }

func guardDesktopAct(_ chain: String?, session: Session, owner: AgentSession) throws {
    discardExpiredFocus(owner)
    guard let held = desktopHold else {
        try axCheck(chain == nil || chain == "begin", "Unknown or expired foreground chain. Inspect state before starting again."); return
    }
    if held.owner !== owner {
        let pidText = held.owner.identity.map { " (PID \($0.pid))" } ?? ""
        throw ToolError("Desktop focus is held by \(held.owner.approvalLabel)\(pidText) on \(held.session.name). Retry after they finish.")
    }
    try axCheck(held.session === session, "Desktop focus is busy with \(held.session.name).")
    try axCheck(chain == held.id && (chain != nil || held.popover != nil), "Supply the active foreground chain ID.")
    do { try held.validate() } catch { closeDesktopFocus(held); throw error }
}

/// The old list has no effect word here.
private func endDesktopChain(_ id: String, call: MacCall, app: String) throws -> [String: Any] {
    let owner = call.client
    func answer(_ text: String, _ effect: ActionEffect) -> [String: Any] {
        call.list == .new ? withEffect(textResult(text), effect, on: .new) : textResult(text)
    }
    let target = app.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard let held = desktopHold, held.id == id, held.owner === owner else {
        try axCheck(owner.lastEndedDesktopChain.map { $0.id == id && matches($0.app, target) } == true, "Unknown foreground chain for this app.")
        return answer("Foreground chain already ended.", .none)
    }
    try axCheck(matches(held.session.app, target), "The foreground chain belongs to a different app.")
    return closeDesktopFocus(held) ? answer("Foreground chain ended.", .confirmed)
        : answer("Foreground chain ended. Previous focus was not restored.", .unverifiable)
}

func acquireDesktopFocus(session: Session, call: MacCall, chain: String?, action: [String: Any]?, admission: DesktopAttempt?) throws -> DesktopFocus {
    let owner = call.client
    try guardDesktopAct(chain, session: session, owner: owner)
    if let held = desktopHold {
        try axCheck(held.owner === owner && held.session === session, "Desktop focus is busy with \(held.session.name).")
        return held
    }
    let held = try DesktopFocus(owner: owner, session: session, begin: chain == "begin", action: action, on: call.list)
    try axCheck(admission == nil || admission?.window == held.target, "The background attempt window changed. Inspect the current target before sending input.", reason: .targetChanged)
    guard case .acquired = coordination.acquire(resource: .desktopFocus, holder: owner.coordinationHolder(tool: "act", purpose: session.name), waitSeconds: 0) else {
        throw ToolError("Desktop focus is held.", reason: .resourceBusy)
    }
    try MacDesktop.current.focus.install(held)
    held.beginCompanion()
    do {
        if frontmostPID() != session.pid { try call.willRaise(session.pid); bringToFront(session, window: held.target) }
        try held.validate(); try held.watch(); try held.validate(); if held.id != nil { held.renew() }
    } catch { closeDesktopFocus(held); throw error }
    return held
}

// MARK: - Snapshot & background-attempt admission

struct DesktopSnapshot {
    let owner: UUID, session: Session, window: AXUIElement?, revision: UUID, bounds: CGRect?, scale: CGFloat
    let writes: DesktopRevision

    init(owner: UUID, session: Session) {
        self.owner = owner; self.session = session
        window = session.stateWindow; revision = session.stateRevision
        bounds = session.stateBounds; scale = session.screenshotScale
        writes = DesktopRevision(session.pid)
    }

    func validate(for client: UUID, windowMatches: @autoclosure () -> Bool) throws {
        guard owner == client, writes.isCurrent(for: client), windowMatches() else {
            throw ToolError("The target snapshot changed. Call get_app_state and use its current targets.", reason: .staleTarget)
        }
    }
}
struct DesktopAttempt {
    let token = UUID().uuidString, issued = ProcessInfo.processInfo.systemUptime
    let owner: UUID, session: Session, window: AXUIElement?, controls: [AXUIElement], operation: SHA256.Digest
    let writes: DesktopRevision
    var observed = false
    /// For a menu on the new list: what had the keyboard focus, because a command such as Paste goes there. Nil: the app
    /// did not say it.
    var recipient: AXUIElement?
}

/// Accessed by the owning connection's serial worker. Tutor wait never touches the maps.
final class DesktopState {
    private(set) var sessions: [pid_t: Session] = [:]
    fileprivate var snapshots: [pid_t: DesktopSnapshot] = [:]
    var attempts: [pid_t: DesktopAttempt] = [:]

    func existing(_ app: NSRunningApplication, pid: pid_t? = nil) -> Session? {
        guard let cached = sessions[pid ?? resolvedPid(app)], !cached.app.isTerminated,
              cached.app.bundleIdentifier == app.bundleIdentifier, cached.app.launchDate == app.launchDate else { return nil }
        return cached
    }

    func session(_ app: NSRunningApplication, launched: Bool = false, pid: pid_t? = nil) -> Session {
        let target = pid ?? resolvedPid(app)
        if !launched, let cached = existing(app, pid: target) { return cached }
        let created = Session(app: app, pid: target)
        if launched { created.opened = Date() }
        sessions[created.pid] = created
        snapshots[created.pid] = nil
        attempts[created.pid] = nil
        return created
    }

    func clear() {
        sessions.removeAll(); snapshots.removeAll(); attempts.removeAll()
    }
}

private func usesCoordinates(_ action: [String: Any]) -> Bool { ["click_at", "drag"].contains(action.str("type") ?? "") }

private func desktopCheckSnapshot(_ client: AgentSession, _ session: Session, _ actions: [[String: Any]]) throws {
    guard actions.contains(where: { $0["element"] != nil || usesCoordinates($0) }) else { return }
    guard let snap = client.desktop.snapshots[session.pid], snap.session === session else {
        throw ToolError("The target snapshot changed. Call get_app_state and use its current targets.", reason: .staleTarget)
    }
    try snap.validate(for: client.activityID, windowMatches:
        !session.app.isTerminated && snap.window == frontWindow(of: session) && snap.revision == session.stateRevision)
    for action in actions where action["element"] != nil {
        try axCheck((action["element"] as? Int).map { session.elementByID[$0] != nil } == true, "An element number is outside the current snapshot. Call get_app_state before sending input.", target: .missing)
    }
    let badGeo = actions.contains(where: usesCoordinates) && (snap.bounds == nil || snap.scale != session.screenshotScale || snap.bounds != snap.window.flatMap(frame))
    if badGeo { throw ToolError("The target window geometry changed. Read its screenshot again before using coordinates.", reason: .staleTarget) }
}

private func desktopRecordSnapshot(_ client: AgentSession, _ session: Session, observed: Bool) {
    let window = session.stateWindow
    guard window == frontWindow(of: session) else { client.desktop.snapshots[session.pid] = nil; return }
    client.desktop.snapshots[session.pid] = DesktopSnapshot(owner: client.activityID, session: session)
    if observed, let a = client.desktop.attempts[session.pid], a.owner == client.activityID, a.session === session, a.window == window {
        client.desktop.attempts[session.pid]?.observed = true
    }
}

private func hitControl(_ s: Session, _ b: CGRect, _ a: [String: Any], x: String, y: String) -> AXUIElement? {
    guard let px = a.dbl(x), let py = a.dbl(y), s.screenshotScale > 0 else { return nil }
    let pt = CGPoint(x: b.minX + px / s.screenshotScale, y: b.minY + py / s.screenshotScale)
    return b.contains(pt) ? hitElement(s.root, at: pt) : nil
}

func desktopActionData(_ action: [String: Any]) -> Data? {
    guard JSONSerialization.isValidJSONObject(action) else { return nil }
    return try? JSONSerialization.data(withJSONObject: action, options: [.sortedKeys])
}

/// `call`: of the new list. Its way through the menus ends with the call.
private func desktopPrepareAttempt(_ client: AgentSession, _ session: Session, _ actions: [[String: Any]], call: MacCall?) -> DesktopAttempt? {
    guard actions.count == 1, var action = actions.first, let kind = action.str("type"),
          !session.app.isTerminated, (try? desktopCheckSnapshot(client, session, actions)) != nil else { return nil }
    action["capture_id"] = nil // a retry may cite a newer picture of the same geometry
    let window = frontWindow(of: session), controls: [AXUIElement], recipient: AXUIElement?
    recipient = kind == "menu" && call != nil ? element(attribute(session.root, kAXFocusedUIElementAttribute)) : nil
    switch kind {
    case "click", "set_value", "select_text", "scroll", "perform":
        guard let i = action.removeValue(forKey: "element") as? Int, let c = session.elementByID[i] else { return nil }
        guard flag(c, kAXEnabledAttribute) != false, statusItems(of: session).contains(c) || window.map({ belongsToWindow(c, $0) }) == true else { return nil }
        controls = [c]
    case "press_key", "type_text":
        guard let window, let f = element(attribute(session.root, kAXFocusedUIElementAttribute)), belongsToWindow(f, window) else { return nil }
        controls = [f]
    case "click_at", "drag":
        guard let window, let bounds = frame(window) else { return nil }
        let pairs = kind == "drag" ? [("x", "y"), ("to_x", "to_y")] : [("x", "y")]
        controls = pairs.compactMap { hitControl(session, bounds, action, x: $0.0, y: $0.1) }
        guard controls.count == pairs.count, controls.allSatisfy({ belongsToWindow($0, window) }) else { return nil }
    case "menu":
        guard window != nil, let path = action["path"] as? [String], !path.isEmpty, let item = try? resolveMenu(path, session: session, call: call) else { return nil }
        controls = [item]
    default: return nil
    }
    guard let data = desktopActionData(action) else { return nil }
    return DesktopAttempt(owner: client.activityID, session: session, window: window, controls: controls, operation: SHA256.hash(data: data), writes: DesktopRevision(session.pid),
                          recipient: recipient)
}

func checkForegroundEvidence(readBack: Bool, expected: String?, observed: String?) throws {
    try axCheck(readBack, "No unfiltered observation of the same window after the background action.", reason: .foregroundReadback)
    let exp = expected?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let obs = observed?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    try axCheck(!exp.isEmpty && !obs.isEmpty && exp != obs, "Expected and observed results are missing or identical.", reason: .foregroundExplanation)
}

func desktopConsumeAttempt(_ client: AgentSession, _ session: Session, _ actions: [[String: Any]],
                                   receipt: String?, expected: String?, observed: String?, call: MacCall? = nil) throws -> DesktopAttempt {
    guard let attempt = client.desktop.attempts[session.pid], attempt.owner == client.activityID, attempt.session === session,
          attempt.writes.isCurrent(for: client.activityID), attempt.token == receipt, ProcessInfo.processInfo.systemUptime - attempt.issued < Double(MacLimits.receiptSeconds) else {
        throw ToolError("Auto mode needs a current background receipt for this operation.", reason: .receiptInvalid)
    }
    try checkForegroundEvidence(readBack: attempt.observed, expected: expected, observed: observed)
    let retry = desktopPrepareAttempt(client, session, actions, call: call)
    try call?.checkActive()
    try axCheck(retry?.window == attempt.window && retry?.controls == attempt.controls && retry?.operation == attempt.operation
                && retry?.recipient == attempt.recipient,
                "The target or action differs from the background attempt. Read the window and reconcile its current state.", reason: .targetChanged)
    client.desktop.attempts[session.pid] = nil; return attempt
}

/// A `capture_id` on click_at/drag must be this client's picture of the current front window, from the latest read,
/// at the current bounds and scale, with every endpoint inside it. Omitting it keeps the previous behavior.
func desktopCheckCaptures(_ client: AgentSession, _ session: Session, _ actions: [[String: Any]]) throws {
    for action in actions where usesCoordinates(action) {
        guard let id = action.str("capture_id") else { continue }
        guard let rec = session.captures[client.activityID]?.first(where: { $0.id == id }) else {
            throw ToolError("Unknown capture_id for this client and app. Read the window with a screenshot again.", reason: .staleTarget)
        }
        let front = frontWindow(of: session)
        try rec.validate(for: client.activityID, geometryMatches:
            rec.revision == session.stateRevision && rec.window == front && rec.scale == session.screenshotScale && front.flatMap(frame) == rec.bounds)
        let pairs = action.str("type") == "drag" ? [("x", "y"), ("to_x", "to_y")] : [("x", "y")]
        try axCheck(pairs.allSatisfy { k in
            guard let x = action.dbl(k.0), let y = action.dbl(k.1) else { return false }
            return x >= 0 && y >= 0 && x < rec.bounds.width * rec.scale && y < rec.bounds.height * rec.scale
        }, "A coordinate is outside the picture of capture_id \(id).")
    }
}

// MARK: - Tool entry

func desktopTool(_ name: String, _ args: [String: Any], call: MacCall, screenshot: Bool, guides: Bool) throws -> [String: Any] {
    let client = call.client
    let app = args.str("app") ?? "", chain = args.str("chain")
    if name == "act", args.bool("end") == true {
        try axCheck(chain != nil && chain != "begin" && !app.isEmpty && args["actions"] == nil, "End a chain with app, its chain ID and end:true. Omit actions.")
        return try endDesktopChain(chain!, call: call, app: app)
    }
    let target = try session(for: app, call: call, tool: name)
    if name == "get_app_state" {
        if let chain { try axCheck(chain != "begin", "Observation needs an existing chain ID."); try guardDesktopAct(chain, session: target, owner: client) }
        // A filtered read never moves this client's delta baseline and never counts as a foreground-retry readback.
        let query = args.str("query")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let observing = client.services.companion.begin(.observing); defer { client.services.companion.end(observing) }
        let content = try state(of: target, call: call, screenshot: screenshot, guides: guides, delta: false, commit: query.isEmpty, query: query)
        let captureID = target.issuedCaptureID
        desktopRecordSnapshot(client, target, observed: query.isEmpty)
        return captureID.map { ["content": content, "structuredContent": ["capture_id": $0]] } ?? ["content": content]
    }
    return try withDesktopInput(call, args: args) { mode, popoverHeld in
        try desktopAct(target, args, call: call, mode: mode, popoverHeld: popoverHeld,
                       screenshot: screenshot, guides: guides)
    }
}

/// Evaluate mode after app lookup and approval. No panel may wait under the activation section.
func withDesktopInput<Value>(_ call: MacCall, args: [String: Any], mode: String = modes()["input"] ?? "auto",
                             sections: CoordinationSections = macSections, queued: ((Int) -> Void)? = nil,
                             _ body: (String, Bool) throws -> Value) throws -> Value {
    let focus = desktopHold
    let popoverHeld = focus?.owner === call.client && focus?.popover != nil
    let foreground = mode == "foreground" || args.bool("foreground") == true || args.str("chain") != nil || popoverHeld
    guard foreground else { return try body(mode, popoverHeld) }
    return try call.withFrontSection(tool: "act", sections: sections, queued: queued) { try body(mode, popoverHeld) }
}

private func desktopAct(_ target: Session, _ args: [String: Any], call: MacCall, mode: String, popoverHeld: Bool,
                        screenshot: Bool, guides: Bool) throws -> [String: Any] {
    let client = call.client, chain = args.str("chain")
    let actions = try axNeed(args.dicts("actions").flatMap { $0.isEmpty ? nil : $0 }, "act requires a nonempty actions array. To release a chain, use end:true.")
    try guardDesktopAct(chain, session: target, owner: client)
    try desktopCheckCaptures(client, target, actions)
    let requested = args.bool("foreground") == true
    let beginning = chain == "begin", continuing = chain != nil && !beginning
    try axCheck(!(mode == "background" && (requested || chain != nil)), "The user selected background-only input. Foreground actions are disabled.")
    try axCheck(!(beginning && !requested && mode != "foreground"), "Start a foreground chain with foreground:true. Use ordinary background calls otherwise.")
    if chain != nil || popoverHeld || (requested && mode == "auto") { try desktopCheckSnapshot(client, target, actions) }
    let walker = call.list == .new ? call : nil
    let admission = mode == "auto" && requested && !continuing && !popoverHeld
        ? try desktopConsumeAttempt(client, target, actions, receipt: args.str("receipt"), expected: args.str("expected"), observed: args.str("observed"), call: walker) : nil
    let attempt = mode == "auto" && !requested && chain == nil && !popoverHeld ? desktopPrepareAttempt(client, target, actions, call: walker) : nil
    call.receipt = attempt != nil ? .ready : actions.count > 1 ? .batch : .none
    client.desktop.attempts[target.pid] = nil; client.desktop.snapshots[target.pid] = nil
    var result = try act(actions, call: call, session: target, foreground: requested, screenshot: screenshot, guides: guides,
                         goal: args.str("goal"), chain: chain, inputMode: mode, admission: admission,
                         fullTree: args.str("tree") == "full")
    if result.bool("isError") != true || call.needsFront {
        if let attempt, !attempt.session.app.isTerminated, ProcessInfo.processInfo.systemUptime - attempt.issued < Double(MacLimits.receiptSeconds) {
            client.desktop.attempts[attempt.session.pid] = attempt
            result["structuredContent"] = (result.dict("structuredContent") ?? [:]).merging(["receipt": attempt.token]) { $1 }
            result["content"] = (result.dicts("content") ?? []) + [["type": "text", "text": "Background attempt receipt: " + attempt.token]]
        }
        desktopRecordSnapshot(client, target, observed: false)
    }
    return result
}
