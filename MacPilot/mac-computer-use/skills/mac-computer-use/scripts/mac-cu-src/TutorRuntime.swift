// mac-tutor runtime: read-only AX tracking, the `tutor` MCP tool, wait/cancellation and overlay lifetime.
//
// Security boundary (docs/design/mac-tutor.md §3): this file never posts CGEvents, never sets AX attributes and never
// performs AX actions other than kAXRaiseAction on the target window. kAXValueAttribute is read in exactly one place,
// tutorGuardedValue, after the secure-role and credential-sheet checks; every other AX read goes through tutorAX,
// which refuses kAXValueAttribute.
import AppKit
import ApplicationServices

// MARK: - Read-only AX

private func tutorAX(_ el: AXUIElement, _ name: String) -> CFTypeRef? {
    guard name != kAXValueAttribute else { return nil }
    return MacDesktop.current.copy(el, name as CFString)
}
private func tutorString(_ el: AXUIElement, _ name: String) -> String? {
    guard let s = tutorAX(el, name) as? String else { return nil }
    return tutorAttributeText(s)
}
func tutorAttributeText(_ s: String) -> String? {
    let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
    return t.isEmpty ? nil : t
}
private func tutorBool(_ el: AXUIElement, _ name: String) -> Bool? { (tutorAX(el, name) as? NSNumber)?.boolValue }
private func tutorElement(_ raw: CFTypeRef?) -> AXUIElement? {
    raw.flatMap { CFGetTypeID($0) == AXUIElementGetTypeID() ? ($0 as! AXUIElement) : nil }
}
private func tutorChildren(_ el: AXUIElement) -> [AXUIElement] { tutorAX(el, kAXChildrenAttribute) as? [AXUIElement] ?? [] }
/// Top-left global coordinates, like get_app_state.
private func tutorFrame(_ el: AXUIElement) -> CGRect? {
    var o = CGPoint.zero, sz = CGSize.zero
    guard let p = tutorAX(el, kAXPositionAttribute), let s = tutorAX(el, kAXSizeAttribute),
          CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID(),
          AXValueGetValue(p as! AXValue, .cgPoint, &o), AXValueGetValue(s as! AXValue, .cgSize, &sz) else { return nil }
    return usableAXFrame(o, sz)
}
private let tutorCredentialProbe = CredentialProbe<AXUIElement>(
    role: { tutorString($0, kAXRoleAttribute) }, subrole: { tutorString($0, kAXSubroleAttribute) },
    identifier: { tutorString($0, kAXIdentifierAttribute) }, children: tutorChildren,
    parent: { tutorElement(tutorAX($0, kAXParentAttribute)) })

/// The only kAXValueAttribute read in tutor. Secure text roles and credential-sheet members are refused before the AX call.
func tutorGuardedValue(_ el: AXUIElement, role: String?, subrole: String?, inCredentialSheet: Bool) -> TutorSanitizedValue {
    guard !isSecureTextRole(role: role, subrole: subrole), !inCredentialSheet else {
        return sanitizeTutorObservation(role: role, subrole: subrole, inCredentialSheet: inCredentialSheet, rawValue: nil)
    }
    guard let raw = MacDesktop.current.copy(el, kAXValueAttribute as CFString) else {
        return sanitizeTutorObservation(role: role, subrole: subrole, inCredentialSheet: false, rawValue: nil)
    }
    let scalar = CFGetTypeID(raw) == CFNumberGetTypeID() || CFGetTypeID(raw) == CFBooleanGetTypeID()
    let text = raw as? String ?? (scalar ? "\(raw)" : nil)
    return sanitizeTutorObservation(role: role, subrole: subrole, inCredentialSheet: false, rawValue: text)
}

func tutorBringFront(_ activate: @escaping () -> Void) {
    onMain(activate)
}

/// Brings the target forward: kAXRaiseAction on the window (the single AX action tutor performs) and app activation.
private func tutorBringFront(_ app: NSRunningApplication, window: AXUIElement?) {
    if let show = MacDesktop.current.showToPerson { return show(app, window) }
    if let window { _ = besideOwner(of: window) { AXUIElementPerformAction(window, kAXRaiseAction as CFString) } }
    tutorBringFront { _ = app.activate() }
    if !Thread.isMainThread, frontmostPID() != app.processIdentifier { _ = restoreFrontApp(app) }
}

struct TutorWindowInfo { let element: AXUIElement; let frame: CGRect; let title: String?; let minimized: Bool }
struct TutorTargetMatch { let element: AXUIElement?; let frame: CGRect }

func tutorBelongs(_ element: AXUIElement, to window: AXUIElement,
                  parent: (AXUIElement) -> AXUIElement? = { tutorElement(tutorAX($0, kAXParentAttribute)) },
                  windowOf: (AXUIElement) -> AXUIElement? = { tutorElement(tutorAX($0, kAXWindowAttribute)) }) -> Bool {
    guard let owner = windowOf(element) else { return true }
    return owner == window || belongsToWindow(element, window, parent: parent, windowOf: windowOf)
}

/// A different front window can hide an observed element without destroying it.
struct TutorPresence {
    private var stepID: String?
    private var target: TutorTargetSpec?
    private var pin: AXUIElement?
    private var element: AXUIElement?

    mutating func stillPresent(step: String, spec: TutorTargetSpec, found: AXUIElement?, pin: AXUIElement? = nil,
                               frame: (AXUIElement) -> CGRect? = tutorFrame) -> Bool {
        if stepID != step || target != spec || self.pin != pin {
            element = nil; stepID = step; target = spec; self.pin = pin
        }
        if let prior = element, let rect = frame(prior), rect.width > 0, rect.height > 0 { return true }
        element = found
        return found != nil
    }
}

/// Running app by name or bundle ID (AppMatching rules); launches an installed app that is not running.
/// `launching` can stop it before anything is opened, and `sent` is told that macOS was asked to open the app.
func tutorResolveApp(_ name: String, launching: () throws -> Void, sent: () -> Void) throws -> NSRunningApplication {
    let wanted = try wantedApp(name)
    let apps = MacDesktop.current.running().filter { [.regular, .accessory].contains($0.activationPolicy) }
    switch matchApp(apps.map(identity), wanted: wanted) {
    case .one(let i): return apps[i]
    case .ambiguous(let ids):
        throw ToolError("Multiple running apps match \(name). Use the bundle ID: \(ids.compactMap { apps[$0].bundleIdentifier }.sorted().joined(separator: ", ")).")
    case .none:
        guard let url = applicationURL(wanted) else { throw ToolError("No app named \"\(name)\" is running or installed.", target: .missing) }
        try launching()
        return try MacDesktop.current.open(url, activates: true, sent: sent)
    }
}

/// The window to guide in: title substring `hint` first, otherwise focused, main, then first window.
func tutorForegroundWindow(pid: pid_t, hint: String?) -> TutorWindowInfo? {
    let root = AXUIElementCreateApplication(pid); AXUIElementSetMessagingTimeout(root, 1)
    let windows = (tutorAX(root, kAXWindowsAttribute) as? [AXUIElement] ?? []).filter { tutorFrame($0) != nil }
    let pick: AXUIElement?
    if let hint, !hint.isEmpty {
        pick = windows.first { tutorString($0, kAXTitleAttribute)?.range(of: hint, options: .caseInsensitive) != nil }
    } else {
        pick = [kAXFocusedWindowAttribute, kAXMainWindowAttribute].lazy.compactMap { tutorElement(tutorAX(root, $0)) }.first ?? windows.first
    }
    guard let w = pick, let f = tutorFrame(w) else { return nil }
    return TutorWindowInfo(element: w, frame: f, title: tutorString(w, kAXTitleAttribute), minimized: tutorBool(w, kAXMinimizedAttribute) ?? false)
}

/// Finds the control a spec names inside `window` (breadth-first, read-only). Exact identifier beats a case-insensitive
/// identifier, exact title/description/help beats a substring; `role` filters. `rect` is the window-relative fallback.
/// `gaveUp`: nothing was found in the first elements, and there are more.
func tutorFindTarget(in window: TutorWindowInfo, spec: TutorTargetSpec, pinned: AXUIElement?,
                     gaveUp: () -> Void = {}) -> TutorTargetMatch? {
    if spec.highlightsWindow { return TutorTargetMatch(element: window.element, frame: window.frame) }
    if let pinned, let f = tutorFrame(pinned), f.width > 0, f.height > 0 { return TutorTargetMatch(element: pinned, frame: f) }
    if spec.identifier != nil || spec.title != nil || (spec.element == nil && spec.role != nil) {
        var queue = tutorChildren(window.element), seen = 0
        var best: (score: Int, element: AXUIElement)?
        let normRole = { (r: String) -> String in let l = r.lowercased(); return l.hasPrefix("ax") ? l : "ax" + l }
        let wantRole = spec.role.map(normRole), wantTitle = spec.title?.lowercased()
        while seen < queue.count, seen < MacLimits.searchedElements {
            let node = queue[seen]; seen += 1
            var score = 0
            if wantRole == nil || tutorString(node, kAXRoleAttribute).map(normRole) == wantRole {
                if let want = spec.identifier, let id = tutorString(node, kAXIdentifierAttribute) {
                    score = id == want ? 40 : id.lowercased() == want.lowercased() ? 30 : 0
                }
                if let wantTitle {
                    let labels = [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute].compactMap { tutorString(node, $0)?.lowercased() }
                    if labels.contains(wantTitle) { score = max(score, 20) } else if labels.contains(where: { $0.contains(wantTitle) }) { score = max(score, 10) }
                }
                if spec.identifier == nil, wantTitle == nil { score = 1 }
            }
            if score > (best?.score ?? 0) { best = (score, node); if score >= 40 { break } }
            queue += tutorChildren(node)
        }
        if let best, let f = tutorFrame(best.element), f.width > 0, f.height > 0 { return TutorTargetMatch(element: best.element, frame: f) }
        if best == nil, seen < queue.count { gaveUp() }
    }
    if let rect = spec.rect { return TutorTargetMatch(element: nil, frame: rect.absolute(inTopLeftWindow: window.frame)) }
    return nil
}

/// Reads what an expectation needs without ever reading a secure or credential-sheet value.
func tutorProbeExpectation(window: TutorWindowInfo?, match: TutorTargetMatch?) -> TutorObservation {
    var o = TutorObservation()
    o.windowFound = window != nil && window?.minimized != true
    o.windowTitle = window?.title
    guard let match else {
        let children = window.map { tutorChildren($0.element).count } ?? -1
        o.fingerprint = "window|\(o.windowTitle ?? "")|\(children)"
        return o
    }
    o.targetFound = match.element != nil
    guard let el = match.element, window.map({ !CFEqual(el, $0.element) }) ?? true else {
        o.fingerprint = "window|\(o.windowTitle ?? "")|\(window.map { tutorChildren($0.element).count } ?? -1)"
        return o
    }
    o.role = tutorString(el, kAXRoleAttribute); o.subrole = tutorString(el, kAXSubroleAttribute)
    let inSheet = credentialSheet(containing: el, tutorCredentialProbe) != nil
    let sanitized = tutorGuardedValue(el, role: o.role, subrole: o.subrole, inCredentialSheet: inSheet)
    o.value = sanitized.value; o.redacted = sanitized.redacted
    if let v = o.value, ["0", "1"].contains(v) { o.checked = v == "1" }
    let rel = window.map { CGRect(x: match.frame.minX - $0.frame.minX, y: match.frame.minY - $0.frame.minY, width: match.frame.width, height: match.frame.height) } ?? match.frame
    let flags = [kAXSelectedAttribute, kAXEnabledAttribute, kAXExpandedAttribute, kAXFocusedAttribute].map { tutorBool(el, $0).map { $0 ? "1" : "0" } ?? "-" }.joined()
    o.fingerprint = [o.role ?? "", tutorString(el, kAXTitleAttribute) ?? "", o.redacted ? "[redacted]" : (o.value ?? ""), flags,
                     "\(Int(rel.minX.rounded())),\(Int(rel.minY.rounded())),\(Int(rel.width.rounded())),\(Int(rel.height.rounded()))"].joined(separator: "|")
    return o
}

/// Throttle repeated misses only for timer polls on the same step.
struct TutorSearchBackoff {
    private var stepID: String?
    private var skips: [String: Int] = [:]

    mutating func begin(step: String, immediate: Bool) {
        if immediate || stepID != step { skips.removeAll() }
        stepID = step
    }

    mutating func skip(_ key: String) -> Bool {
        guard let remaining = skips[key], remaining > 0 else { return false }
        skips[key] = remaining - 1
        return true
    }

    mutating func missed(_ key: String) { skips[key] = 2 }
}

// MARK: - Runtime

final class TutorRuntime {
    private let companion: CompanionBridge
    /// Its timer and its queue run outside the call that started the walkthrough.
    private let desktop = MacDesktop.current
    typealias WindowProbe = (NSRunningApplication?, String?) -> (TutorWindowInfo?, Bool)?
    private let probe: WindowProbe
    init(companion: CompanionBridge, probe: @escaping WindowProbe = { app, hint in
        guard let app else { return nil }
        let window = app.isTerminated ? nil : tutorForegroundWindow(pid: app.processIdentifier, hint: hint)
        return (window, frontmostPID() == app.processIdentifier)
    }) {
        self.companion = companion
        self.probe = probe
    }

    // Guarded by `cond`.
    private let cond = NSCondition()
    private var engine: TutorEngine?
    // A waiter retains this one slot across replacement. No history is kept by the runtime.
    private final class Lifetime { var finalView: View? }
    private var lifetime = Lifetime()
    private weak var owner: AgentSession?
    private var ownerSessionID: String?
    private var persist = false
    private var app: NSRunningApplication?
    private var windowHint: String?
    private var pinned: [String: AXUIElement] = [:]
    private var windowFrame: CGRect?, targetFrame: CGRect?, windowTitle: String?, appFrontmost = true, searchGaveUp = false
    private var closeScheduled = false

    private let queue = DispatchQueue(label: "mac-cu.tutor")
    // Confined to `queue`: matched elements per step/spec, and polls to skip before searching a missing target again.
    private var matchCache: [String: AXUIElement] = [:], searchBackoff = TutorSearchBackoff(), cacheSession = ""
    private var presence = TutorPresence()
    private var unfinished: Set<String> = [] // keys of searches that gave up
    private var timer: DispatchSourceTimer?
    // Main thread only.
    private var pane: TutorPaneWindow?, spotlight: TutorSpotlightWindow?, observer: NSObjectProtocol?, userOrigin: CGPoint?

    /// Menu bar line while a walkthrough is active: `튜터 · <app> · <step>/<total>`.
    var menuStatus: String? {
        cond.withLock { engine.flatMap { $0.isActive ? "튜터 · \($0.state.app) · \($0.state.current + 1)/\($0.state.steps.count)" : nil } }
    }

    // MARK: Tool

    /// `changed` is told of each thing that the call did to the screen or to the walkthrough, and `note` of what the
    /// answer must say besides.
    func tool(_ args: [String: Any], session: AgentSession?, on list: CallerList = .old, changed: () -> Void = {},
              note: (String) -> Void = { _ in }, isCancelled: @escaping () -> Bool) throws -> [String: Any] {
        let action = args.str("action") ?? ""
        // Called under cond by each agent transition. Pane and menu actions have no agent.
        func authorize() throws {
            if let other = otherOwner(session) {
                let pidText = other.identity.map { " (PID \($0.pid))" } ?? ""
                throw ToolError("Another agent session (\(other.approvalLabel)\(pidText)) is running a tutor walkthrough. Stop it first (tutor stop from that session or the menu bar)" + (action == "start" ? ", or pass \(list.queueKey)." : "."))
            }
        }
        do {
            try checkTutorCall(args)
            switch action {
            case "start":
                return try start(args, session: session, on: list, changed: changed, isCancelled: isCancelled, authorize: authorize)
            case "status": return try result(session, on: list)
            case "wait": return try wait(args, session: session, on: list, isCancelled: isCancelled)
            case "next": try mutate(authorize: authorize) { try $0.advance(by: .agent) }
            case "prev": try mutate(authorize: authorize) { try $0.back(by: .agent) }
            case "goto":
                guard let step = args.int("step") else { throw ToolError("goto needs step (1-based).") }
                try mutate(authorize: authorize) { try $0.goto(step: step, by: .agent) }
            case "update":
                let patch = args.dict("step_patch") ?? [:]
                var before: Int?, after: TutorSessionState?
                try mutate(authorize: authorize) { e in
                    var edited = e
                    try edited.update(step: args.int("step"), patch: patch, title: args.str("title"), keepsAdvance: list == .new)
                    let index = (args.int("step") ?? e.state.current + 1) - 1, step = edited.state.steps[index]
                    if let reason = step.unreachable, step.expect != e.state.steps[index].expect || step.target != e.state.steps[index].target {
                        guard list == .old else { throw ToolError("Step \(index + 1), expect: \(reason).", reason: .invalidCall) }
                        note("Step \(index + 1), expect: \(reason).")
                    }
                    if let app {
                        let old = pinned
                        pinned = try Self.pins(for: edited, previous: e, keeping: old, numbered: session?.desktop.existing(app),
                                               patch: patch, step: args.int("step"))
                        Self.rearmIfRepinned(&edited, old: old, new: pinned)
                    }
                    (before, after) = (e.state.autoAdvanceRevision, edited.state)
                    e = edited
                }
                if let after, let revision = after.autoAdvanceRevision, revision != before { advanceLater(after.id, at: revision) }
            case "focus": try focus(changed: changed, authorize: authorize)
            case "stop": try stop(event: "agent_stop", authorize: authorize)
            default: throw ToolError("tutor action must be start, update, status, wait, next, prev, goto, focus or stop.")
            }
            if action != "focus", cond.withLock({ engine != nil }) { changed() }
            if action == "stop" { return try result(session, on: list) }
            return try look(session, on: list)
        } catch let e as TutorInputError { throw ToolError(e.message) }
    }

    private func otherOwner(_ session: AgentSession?) -> AgentSession? {
        guard engine?.isActive == true, let owner, owner !== session, !owner.isDisconnected else { return nil }
        return owner
    }

    private struct View {
        let engine: TutorEngine
        let frame: CGRect?
        let front: Bool
        let ownerID: UUID?
        let gaveUp: Bool

        func result(_ session: AgentSession?, on list: CallerList, timedOut: Bool? = nil) -> [String: Any] {
            var x: [String: Any] = ["appFrontmost": front, "ownedBySession": ownerID != nil && ownerID == session?.activityID]
            if let timedOut { x["timedOut"] = timedOut }
            if gaveUp, list == .new { x["searchLimitReached"] = true }
            if let t = frame { x["targetFrame"] = ["x": Int(t.minX), "y": Int(t.minY), "width": Int(t.width), "height": Int(t.height)] }
            var r = textResult(engine.summary); r["structuredContent"] = engine.snapshot(extra: x); return r
        }
    }

    private func view(_ e: TutorEngine) -> View {
        View(engine: e, frame: targetFrame, front: appFrontmost, ownerID: owner?.activityID, gaveUp: searchGaveUp)
    }

    private func result(_ session: AgentSession?, on list: CallerList, original: Lifetime? = nil, timedOut: Bool? = nil) throws -> [String: Any] {
        let snapshot = cond.withLock { original?.finalView ?? engine.map(view) }
        guard let snapshot else { throw ToolError("No tutor session. Start one with action start.") }
        return snapshot.result(session, on: list, timedOut: timedOut)
    }

    private func start(_ args: [String: Any], session: AgentSession?, on list: CallerList, changed: () -> Void,
                       isCancelled: () -> Bool, authorize: () throws -> Void) throws -> [String: Any] {
        // `checkTutorCall` has seen both.
        let name = args.str("app") ?? "", steps = args.dicts("steps") ?? []
        try cond.withLock { try authorize() }
        // Without this a walkthrough of a caller that has left would come to the front.
        func checkCancelled() throws {
            if isCancelled() { throw ToolError("The walkthrough was cancelled before it began.", reason: .cancelled) }
        }
        let target = try tutorResolveApp(name, launching: checkCancelled, sent: changed)
        let appName = target.localizedName ?? name
        // The pane has no place for the title: only the answers carry it.
        let engine = try TutorEngine.start(title: args.str("title"), untitled: list == .new ? "\(appName) walkthrough" : nil, app: appName, bundleID: target.bundleIdentifier, steps: steps)
        let pins = try Self.pins(for: engine, numbered: session?.desktop.existing(target))
        try checkCancelled()
        install(engine, session: session, target: target, args: args, pins: pins)
        changed()
        DispatchQueue.main.async { self.userOrigin = nil }
        let window = tutorForegroundWindow(pid: target.processIdentifier, hint: args.str("window"))
        tutorBringFront(target, window: window?.element)
        let answer = try look(session, on: list)
        startPolling()
        return answer
    }

    /// An update preserves step IDs and order. Resolve only changed targets in the editing connection's map.
    func install(_ engine: TutorEngine, session: AgentSession?, target: NSRunningApplication?,
                 args: [String: Any], pins: [String: AXUIElement]) {
        let oldTimer = cond.withLock { () -> DispatchSourceTimer? in
            if var previous = self.engine {
                _ = previous.cancel(event: "replaced")
                lifetime.finalView = view(previous)
            }
            lifetime = Lifetime()
            self.engine = engine; self.owner = session; self.ownerSessionID = session?.activityID.uuidString; self.persist = args.bool("persist") ?? false
            self.app = target; self.windowHint = args.str("window"); self.pinned = pins
            (windowFrame, targetFrame, windowTitle, appFrontmost, closeScheduled) = (nil, nil, nil, true, false)
            searchGaveUp = false
            cond.broadcast()
            defer { timer = nil }
            return timer
        }
        oldTimer?.cancel()
        if let session {
            _ = coordination.acquire(resource: .tutor, holder: session.coordinationHolder(tool: "tutor", purpose: engine.state.app), waitSeconds: 0)
        }
    }

    // An equal spec can name a different control after a new window was numbered.
    static func rearmIfRepinned(_ engine: inout TutorEngine, old: [String: AXUIElement], new: [String: AXUIElement]) {
        let id = engine.currentStep.id
        if old["target:" + id] != new["target:" + id] || old["expect:" + id] != new["expect:" + id] {
            engine.rearm()
        }
    }

    static func pins(for e: TutorEngine, previous: TutorEngine? = nil, keeping pinned: [String: AXUIElement] = [:],
                     numbered: Session?, patch: [String: Any] = [:], step oneBased: Int? = nil) throws -> [String: AXUIElement] {
        let named = TutorStep.namedTargets(in: patch)
        let edited = oneBased ?? e.state.current + 1
        var map = pinned
        for (index, step) in e.state.steps.enumerated() {
            let old = previous?.state.steps[index]
            let targets: [(String, TutorTargetSpec?, TutorTargetSpec?, Bool)] = [
                ("target:" + step.id, step.target, old?.target, named.target),
                ("expect:" + step.id, step.expect?.target, old?.expect?.target, named.expectation)
            ]
            for (key, spec, prior, explicit) in targets {
                if spec == prior {
                    if explicit, index + 1 == edited, let n = spec?.element, let el = numbered?.elementByID[n] { map[key] = el }
                    continue
                }
                map[key] = nil
                guard let n = spec?.element else { continue }
                if let el = numbered?.elementByID[n] { map[key] = el; continue }
                if spec?.identifier == nil, spec?.title == nil, spec?.rect == nil {
                    throw ToolError("Element \(n) is not from a current get_app_state read of \(e.state.app). Use identifier, title or rect.")
                }
            }
        }
        return map
    }

    private func mutate(authorize: () throws -> Void = {}, _ change: (inout TutorEngine) throws -> Void) throws {
        try cond.withLock {
            guard var e = engine else { throw ToolError("No tutor session. Start one with action start.") }
            try authorize()
            let before = e.state.revision
            try change(&e); engine = e
            if e.state.revision != before { cond.broadcast() }
        }
        afterTransition()
    }

    func wakeWaiters() { cond.withLock { cond.broadcast() } }

    private func wait(_ args: [String: Any], session: AgentSession?, on list: CallerList, isCancelled: () -> Bool) throws -> [String: Any] {
        let timeout = MacLimits.within(MacLimits.tutorWait, args.dbl("timeout") ?? MacLimits.tutorWaitDefault)
        let deadline = MacDesktop.current.date().addingTimeInterval(timeout)
        let (original, timedOut) = try cond.withLock { () throws -> (Lifetime, Bool) in
            guard let first = engine else { throw ToolError("No tutor session. Start one with action start.") }
            let explicit = args.int("since_revision"), since = explicit ?? first.state.revision
            let original = lifetime
            if explicit != nil, otherOwner(session) != nil { return (original, false) }
            while let e = engine, lifetime === original, e.isActive, e.state.revision <= since {
                if isCancelled() { throw ToolError("Tutor wait cancelled.", reason: .cancelled) }
                if MacDesktop.current.date() >= deadline { return (original, true) }
                MacDesktop.current.waitForPerson(cond, deadline)
            }
            return (original, false)
        }
        if !timedOut { return try look(session, on: list, original: original) }
        return try result(session, on: list, original: original, timedOut: true)
    }

    private func focus(changed: () -> Void = {}, authorize: () throws -> Void = {}) throws {
        let (app, hint) = try cond.withLock { () throws -> (NSRunningApplication, String?) in
            try authorize()
            guard let app = self.app, engine?.isActive == true else { throw ToolError("No active tutor session.") }
            return (app, windowHint)
        }
        changed()
        tutorBringFront(app, window: tutorForegroundWindow(pid: app.processIdentifier, hint: hint)?.element)
        DispatchQueue.main.async { self.spotlight?.pulse() }
    }

    var focusApp: String? { cond.withLock { app?.bundleIdentifier ?? app?.localizedName } }

    func bringFront() {
        let menu = AgentSession(services: MacServices(companion: companion, tutor: self))
        menu.dispatchQueue.async {
            let args = ["action": "focus"]
            let turn = MacTurn(menu, tool: "tutor", args: args)
            defer { turn.finish() }
            do { try turn.acquire(args); try self.focus() } catch { return }
        }
    }

    // MARK: Lifetime

    /// Cancels the session (waking `wait`) and closes the pane and spotlight. Idempotent.
    func stop(event: String, closeUI: Bool = true, disconnecting session: AgentSession? = nil) {
        stop(event: event, closeUI: closeUI, disconnecting: session, authorize: {})
    }

    private func stop(event: String, closeUI: Bool = true, disconnecting session: AgentSession? = nil,
                      authorize: () throws -> Void) rethrows {
        let stopped = try cond.withLock { () throws -> (String?, DispatchSourceTimer?)? in
            try authorize()
            if let session, owner !== session || persist || engine?.isActive != true { return nil }
            if var e = engine, e.cancel(event: event) { engine = e; cond.broadcast() }
            defer { ownerSessionID = nil; timer = nil }
            return (ownerSessionID, timer)
        }
        guard let (holderID, oldTimer) = stopped else { return }
        oldTimer?.cancel()
        if closeUI {
            onMain {
                if !self.cond.withLock({ self.engine?.isActive == true }) { self.closeWindows() }
            }
        }
        if let holderID { coordination.release(resource: .tutor, sessionID: holderID) }
    }
    /// Check ownership and stop under one lock. A newer walkthrough belongs to its own connection.
    func stopIfOwned(by session: AgentSession) {
        stop(event: "agent_stop", disconnecting: session)
    }
    /// What a session finds before it asks for the walkthrough. `free`: it may change it.
    enum Standing { case absent, ended, free, foreign }
    func standing(for session: AgentSession) -> Standing {
        cond.withLock {
            guard let engine else { return .absent }
            guard engine.isActive else { return .ended }
            return otherOwner(session) == nil ? .free : .foreign
        }
    }
    func isOwned(by session: AgentSession) -> Bool {
        cond.withLock { engine?.isActive == true && owner === session }
    }
    /// Daemon quit: always close.
    func stopAll() { stop(event: "agent_stop") }

    private func onMain(_ work: @escaping () -> Void) { Thread.isMainThread ? work() : DispatchQueue.main.async(execute: work) }

    private func afterTransition() {
        let (status, holderID) = cond.withLock { () -> (TutorSessionStatus?, String?) in
            let st = engine?.state.status
            if st == .cancelled || st == .completed {
                let id = ownerSessionID; ownerSessionID = nil; return (st, id)
            }
            return (st, nil)
        }
        defer { if let holderID { coordination.release(resource: .tutor, sessionID: holderID) } }
        switch status {
        case .cancelled?:
            stopPolling()
            onMain {
                if !self.cond.withLock({ self.engine?.isActive == true }) { self.closeWindows() }
            }
        case .completed?:
            stopPolling(); render()
            let shouldClose = cond.withLock { () -> Bool in defer { closeScheduled = true }; return !closeScheduled }
            if shouldClose {
                let id = cond.withLock { engine?.state.id }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    if self.cond.withLock({ self.engine?.state.id == id && self.engine?.isActive == false }) { self.closeWindows() }
                }
            }
        default: render()
        }
    }

    private func startPolling() {
        stopPolling()
        guard desktop.showsWalkthrough else { return }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + MacLimits.pollSeconds, repeating: MacLimits.pollSeconds, leeway: .milliseconds(50))
        t.setEventHandler { [weak self] in _ = self?.tick() }
        cond.withLock { timer = t }
        t.resume()
        DispatchQueue.main.async {
            guard self.observer == nil else { return }
            self.observer = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { _ in
                self.refresh()
            }
        }
    }
    private func stopPolling() {
        let t = cond.withLock { () -> DispatchSourceTimer? in defer { timer = nil }; return timer }
        t?.cancel()
    }
    /// Immediate re-probe (다시 확인, app activation, agent transitions).
    func refresh() { queue.async { _ = self.tick() } }
    /// 다시 확인: forget cached matches and search again now.
    private func recheck() { queue.async { self.matchCache = [:]; _ = self.tick(immediate: true) } }

    // MARK: Tracking

    private static func searchKey(_ key: String, _ spec: TutorTargetSpec) -> String { key + "|" + String(describing: spec) }

    /// A full tree search runs only when the cached element is gone, and at most every third poll for a missing target.
    private func locate(_ window: TutorWindowInfo, _ spec: TutorTargetSpec, key: String, pinned: AXUIElement?) -> TutorTargetMatch? {
        if spec.highlightsWindow || pinned != nil { return tutorFindTarget(in: window, spec: spec, pinned: pinned) }
        let key = Self.searchKey(key, spec)
        if let el = matchCache[key], let f = tutorFrame(el), f.width > 0, f.height > 0,
           tutorBelongs(el, to: window.element) {
            return TutorTargetMatch(element: el, frame: f)
        }
        matchCache[key] = nil
        if searchBackoff.skip(key) {
            return spec.rect.map { TutorTargetMatch(element: nil, frame: $0.absolute(inTopLeftWindow: window.frame)) }
        }
        unfinished.remove(key)
        let found = tutorFindTarget(in: window, spec: spec, pinned: nil) { unfinished.insert(key) }
        if let el = found?.element { matchCache[key] = el } else { searchBackoff.missed(key) }
        return found
    }

    // Capture the reply on the observation queue before a queued pane refresh can overtake it.
    private func look(_ session: AgentSession?, on list: CallerList, original: Lifetime? = nil) throws -> [String: Any] {
        try queue.sync {
            for _ in 0..<3 {
                if tick(immediate: true) { break }
            }
            return try result(session, on: list, original: original, timedOut: original == nil ? nil : false)
        }
    }

    /// One read-only observation of the target window, control and expectation; feeds the engine and re-renders.
    @discardableResult private func tick(immediate: Bool = false) -> Bool {
        MacDesktop.$current.withValue(desktop) { observe(immediate: immediate) }
    }

    private func observe(immediate: Bool) -> Bool {
        guard let (e, app, hint, pins) = cond.withLock({ () -> (TutorEngine, NSRunningApplication?, String?, [String: AXUIElement])? in
            guard let e = engine, e.isActive else { return nil }
            return (e, app, windowHint, pinned)
        }) else { return true }
        if cacheSession != e.state.id { matchCache = [:]; searchBackoff = TutorSearchBackoff(); presence = TutorPresence(); unfinished = []; cacheSession = e.state.id }
        let step = e.currentStep
        searchBackoff.begin(step: step.id, immediate: immediate)
        guard let (window, front) = probe(app, hint) else { return true }
        let resolution: TutorResolutionState, match: TutorTargetMatch?
        if let window, !window.minimized {
            let key = "target:" + step.id
            match = locate(window, step.target, key: key, pinned: pins[key])
            if step.target.highlightsWindow { resolution = .windowOnly(frame: window.frame) }
            else if let match, match.element.map({ $0 != pins[key] || tutorBelongs($0, to: window.element) }) ?? true {
                let h = CGDisplayBounds(CGMainDisplayID()).height
                let c = TutorLayout.spotlightCutout(targetFrame: TutorLayout.appKitRect(fromTopLeft: match.frame, primaryScreenHeight: h),
                                                    windowFrame: TutorLayout.appKitRect(fromTopLeft: window.frame, primaryScreenHeight: h))
                resolution = c.offscreenEdge.map { .offscreen(edge: $0, windowFrame: window.frame) } ?? .focused(frame: match.frame, clipped: !c.clippedEdges.isEmpty)
            } else { resolution = .targetNotFound(windowFrame: window.frame) }
        } else { match = nil; resolution = .windowHidden }
        var observation: TutorObservation?
        if let expect = step.expect {
            let observed: TutorTargetMatch?
            if let spec = expect.target {
                let key = "expect:" + step.id
                observed = window.flatMap { $0.minimized ? nil : locate($0, spec, key: key, pinned: pins[key]) }
            } else {
                observed = step.target.highlightsWindow ? nil : match
            }
            observation = tutorProbeExpectation(window: window?.minimized == true ? nil : window, match: observed)
            if expect.kind == .elementDisappears {
                let key = (expect.target == nil ? "target:" : "expect:") + step.id
                observation?.targetFound = presence.stillPresent(step: step.id, spec: expect.target ?? step.target,
                                                                 found: observed?.element, pin: pins[key])
            } else { presence = TutorPresence() }
        } else { presence = TutorPresence() }
        let gaveUp = unfinished.contains(Self.searchKey("target:" + step.id, step.target))
        var autoRevision: Int?
        let kept = cond.withLock { () -> Bool in
            guard var now = engine, now.isActive, now.state.id == e.state.id, now.state.current == e.state.current,
                  now.currentStep.target == step.target, now.currentStep.expect == step.expect, pinned == pins else { return false }
            let before = now.state.revision
            now.setResolution(resolution)
            if let observation, now.evaluate(observation), now.state.autoAdvanceRevision != nil { autoRevision = now.state.revision }
            engine = now
            windowFrame = window?.frame; windowTitle = window?.title; appFrontmost = front
            if case .targetNotFound = resolution { targetFrame = nil; searchGaveUp = gaveUp }
            else { searchGaveUp = false; targetFrame = step.target.highlightsWindow ? window?.frame : match?.frame }
            if now.state.revision != before { cond.broadcast() }
            return true
        }
        guard kept else { return false }
        if let autoRevision { advanceLater(e.state.id, at: autoRevision) }
        render()
        return true
    }

    private func advanceLater(_ id: String, at revision: Int) {
        queue.asyncAfter(deadline: .now() + MacLimits.advanceSeconds) {
            let advanced = self.cond.withLock { () -> Bool in
                guard var current = self.engine, current.state.id == id, current.fireAutoAdvance(expectedRevision: revision) else { return false }
                self.engine = current; self.cond.broadcast(); return true
            }
            if advanced { self.afterTransition(); self.tick() }
        }
    }

    // MARK: Overlay (main thread)

    private func render() {
        guard desktop.showsWalkthrough else { return }
        DispatchQueue.main.async { self.renderNow() }
    }

    private func renderNow() {
        guard let (e, app, win, target, title, front) = cond.withLock({ () -> (TutorEngine, NSRunningApplication, CGRect?, CGRect?, String?, Bool)? in
            guard let e = engine, let app else { return nil }
            return (e, app, windowFrame, targetFrame, windowTitle, appFrontmost)
        }) else { closeWindows(); return }
        if !e.isActive && e.state.status == .cancelled { closeWindows(); return }
        let pane = self.pane ?? makePane()
        let content = TutorPaneContent(engine: e, windowName: title, appFrontmost: front)
        pane.render(content, appIcon: app.icon)
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let winAK = win.map { TutorLayout.appKitRect(fromTopLeft: $0, primaryScreenHeight: primaryHeight) }
        let targetAK = target.map { TutorLayout.appKitRect(fromTopLeft: $0, primaryScreenHeight: primaryHeight) }
        let screen = winAK.flatMap { w in NSScreen.screens.first { $0.frame.contains(CGPoint(x: w.midX, y: w.midY)) } } ?? NSScreen.main ?? NSScreen.screens.first
        if let screen {
            let vis = screen.visibleFrame
            let anchor = winAK ?? CGRect(x: vis.maxX - 1, y: vis.maxY - 1, width: 1, height: 1)
            let placed = TutorLayout.placePane(windowFrame: anchor, targetFrame: targetAK, screenVisibleFrame: vis,
                                               paneSize: pane.frame.size, userOrigin: userOrigin)
            if placed.frame.integral != pane.frame.integral { pane.place(placed.frame) }
        }
        if !pane.isVisible { pane.orderFrontRegardless() }

        let spotlight = self.spotlight ?? makeSpotlight()
        let resolution = e.state.resolution
        let showable: Bool = { if case .targetNotFound = resolution { return false }; if case .windowHidden = resolution { return false }; return resolution != nil }()
        if e.isActive, front, showable, let winAK, let screen {
            var offscreen: TutorEdge?
            if case .offscreen(let edge, _) = resolution { offscreen = edge }
            let model = TutorSpotlightModel(windowFrame: winAK, screenFrame: screen.frame,
                                            target: e.currentStep.target.highlightsWindow ? nil : targetAK, offscreenEdge: offscreen,
                                            tone: content.tone, callout: content.callout,
                                            reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
            if spotlight.model != model { spotlight.render(model) }
            if !spotlight.isVisible { spotlight.orderFrontRegardless() }
        } else if spotlight.isVisible { spotlight.hideSpotlight() }
        publishCompanion(e, tone: content.tone, window: win, target: target, paneAppKit: pane.frame, primaryHeight: primaryHeight)
    }

    /// Companion `tutor`: tone, progress and resolution only, never copy, app or window names. Avoid rectangles cover the
    /// target window, the spotlight target and the placed pane (AppKit frame flipped back to top-left points). A protected
    /// surface is published as `protected` with no geometry or counts.
    private func publishCompanion(_ e: TutorEngine, tone: TutorTone, window: CGRect?, target: CGRect?, paneAppKit: CGRect, primaryHeight: CGFloat) {
        guard let resolution = e.state.resolution, !e.state.steps.isEmpty else { return }
        let summary = CompanionTutorSummary(
            tone: companionTone(tone), stepVerified: e.currentStep.status == .verified, completed: e.state.status == .completed,
            resolution: companionResolution(resolution), current: min(e.state.current + 1, e.state.steps.count), total: e.state.steps.count)
        let pane = CGRect(x: paneAppKit.minX, y: primaryHeight - paneAppKit.maxY, width: paneAppKit.width, height: paneAppKit.height)
        let frames = [window, target, primaryHeight > 0 ? pane : nil].compactMap { $0 }
        companion.setTutor(summary, protectedSurface: e.state.protectedSurface, avoid: frames)
    }
    private func companionTone(_ tone: TutorTone) -> CompanionTutorTone {
        switch tone {
        case .active: .active
        case .verified: .verified
        case .protected: .protected
        case .warning: .warning
        }
    }
    private func companionResolution(_ r: TutorResolutionState) -> CompanionTutorResolution {
        switch r {
        case .focused: .focused
        case .windowOnly: .windowOnly
        case .offscreen: .offscreen
        case .windowHidden: .windowHidden
        case .targetNotFound: .targetNotFound
        }
    }

    private func makePane() -> TutorPaneWindow {
        let p = TutorPaneWindow()
        p.onAction = { [weak self] action in self?.paneAction(action) }
        pane = p; return p
    }
    private func makeSpotlight() -> TutorSpotlightWindow { let s = TutorSpotlightWindow(); spotlight = s; return s }

    func paneAction(_ action: TutorPaneAction) {
        switch action {
        case .next: try? mutate { try $0.advance(by: .user) }; refresh()
        case .prev: try? mutate { try $0.back(by: .user) }; refresh()
        case .skip: try? mutate { try $0.skip(by: .user) }; refresh()
        case .recheck: spotlight?.pulse(); recheck()
        case .close: stop(event: "user_close")
        case .focusTarget, .bringFront: bringFront(); refresh()
        case .collapse, .checklist: render()
        case .moved(let origin): userOrigin = origin
        }
    }

    private func closeWindows() {
        companion.clearTutor()
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observer = nil
        spotlight?.hideSpotlight(); spotlight?.close(); spotlight = nil
        pane?.onAction = nil; pane?.orderOut(nil); pane?.close(); pane = nil
        userOrigin = nil
    }
}

/// Why a check for a control can never be met. `kind` is its name on the wire. `isOwn`: the target is that of `expect`.
/// With `window_only` such a target is the window itself, and a window can appear and go.
func tutorUnreachable(_ kind: String, namesControl: Bool, windowOnly: Bool, isOwn: Bool) -> String? {
    let isPresence = ["element_appears", "element_disappears"].contains(kind)
    guard isPresence || ["checked", "value_equals"].contains(kind) else { return nil }
    if isPresence, isOwn, windowOnly { return nil }
    guard namesControl else { return "\(kind) can never be met: no element, identifier, title or role names a control" }
    return windowOnly ? "\(kind) can never be met: window_only takes the whole window, and the other fields of that target do not count. Remove window_only" : nil
}

extension TutorStep {
    /// The target of `expect` counts, and only without it that of the step.
    var unreachable: String? {
        guard let expect else { return nil }
        let spec = expect.target ?? target
        let namesControl = spec.element != nil || spec.identifier != nil || spec.title != nil || spec.role != nil
        return tutorUnreachable(expect.kind.name, namesControl: namesControl, windowOnly: spec.windowOnly,
                                isOwn: expect.target != nil)
    }
}

/// What the model refuses by the call alone, whatever walkthrough there is.
func checkTutorCall(_ args: [String: Any]) throws {
    func wrong(_ text: String) -> ToolError { ToolError(text, reason: .invalidCall) }
    do {
        switch args.str("action") {
        case "start":
            guard let app = args.str("app") else { throw wrong("start needs app (name or bundle ID).") }
            _ = try wantedApp(app)
            guard let steps = args.dicts("steps") else { throw wrong("start needs steps: [{title, target?, expect?, ...}].") }
            _ = try TutorEngine.start(title: args.str("title"), app: app, bundleID: nil, steps: steps)
        case "update":
            let patch = args.dict("step_patch") ?? [:]
            guard !patch.isEmpty || args.str("title")?.contains(where: { !$0.isWhitespace }) == true else {
                throw wrong("update needs step_patch or title.")
            }
            var step = TutorStep(id: "", title: "")
            try step.apply(patch, requireTitle: false, allowID: false)
        default: break
        }
    } catch let error as TutorInputError { throw wrong(error.message) }
}

/// The answer to `wait`, which `MacArea` serves beside the worker of the connection.
func tutorWaitResult(_ args: [String: Any], call: MacCall,
                     run: ([String: Any], MacCall) throws -> [String: Any] = { try tutorTool($0, call: $1) }) -> [String: Any] {
    defer { call.closeInput() }
    var result: [String: Any]
    do {
        let (checked, notes) = try checkedArguments("tutor", args, on: call.list)
        call.notes = notes
        result = try run(checked, call)
    } catch {
        let failure = error as? ToolError ?? ToolError("\(error)")
        result = errorResult(failure.explained(by: "tutor", args, on: call.list), call: call)
    }
    return withCoordinationNotices(withNotes(result, call.notes), sessionID: call.client.activityID.uuidString, on: call.list)
}

/// MCP entry for `tutor`. Highlight-only: protected apps are labelled, never blocked or operated.
func tutorTool(_ args: [String: Any], call: MacCall) throws -> [String: Any] {
    try call.client.services.tutor.tool(args, session: call.client, on: call.list, changed: call.willChange,
                                        note: { call.notes.append($0) }, isCancelled: call.isCancelled)
}
