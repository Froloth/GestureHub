import Foundation
import CoreServices
#if canImport(HubCore)
import HubCore
#endif

struct FocusWait {
    let deadline: DispatchTime?
    let interrupted: () -> Bool

    func limit(_ seconds: Double, now: DispatchTime = .now()) -> Double {
        guard let deadline else { return seconds }
        let remaining = Double(deadline.uptimeNanoseconds) - Double(now.uptimeNanoseconds)
        return min(seconds, max(0, remaining / 1e9))
    }
}

/// The arguments that the tools read, and what the answer must tell the caller.
typealias CheckedArguments = (values: [String: Any], notes: [String])

/// Every call of a tool goes through this first: nothing has happened yet when it throws. The standalone mac-cu has no
/// catalog, so only `checkCall` looks at its calls.
func checkedArguments(_ tool: String, _ input: [String: Any], on list: CallerList) throws -> CheckedArguments {
    #if canImport(HubCatalog)
    let checked = try MacCatalog.checked(tool, input, on: list)
    #else
    let checked: CheckedArguments = (input, [])
    #endif
    try checkCall(tool, checked.values)
    return checked
}

/// What the tools refuse by the call alone, with their own checks.
func checkCall(_ tool: String, _ args: [String: Any]) throws {
    switch tool {
    case "get_app_state", "act": if let app = args.str("app") { _ = try wantedApp(app) }
    case "browser":
        // The other engines do not read it.
        if args.str("engine") ?? "apple_events" == "apple_events", let browser = args.str("browser") { _ = try wantedApp(browser) }
        if let action = args.str("action") { try validateBrowserRequest(args, action: action) }
    case "tutor": try checkTutorCall(args)
    default: break
    }
}

/// A question to the person cannot start while another session holds the focus or is first in the queue for it. The old list gives no reason for it.
func approvalFocusError(on list: CallerList) -> ToolError {
    guard list == .new else { return approvalFocusError() }
    return ToolError("Another session uses the desktop focus or waits for it, so the question to the person cannot open. Try again when that session has finished.",
                     reason: .resourceBusy, focusBlocksApproval: true)
}

extension CallerList {
    func name(_ resource: CoordinationResource) -> String { self == .old ? resource.label : resource.agentLabel }
}

/// One worker turn. Resources survive the turn only for a focus chain or a walkthrough.
/// Resolve the bundle before taking the app section, including a first launch by name.
final class MacTurn {
    let client: AgentSession
    private let holder: CoordinationHolder
    private let list: CallerList
    let seconds: Double
    private let coordinator: CoordinationCoordinator
    private let sections: CoordinationSections
    private var resources: [CoordinationResource] = []
    private var entered: [CoordinationSection] = []
    var queued: ((Int) -> Void)?
    var environment = ReadEnvironment()
    private(set) var skipScreenRequest = false
    private var background = false
    var focusWait: FocusWait?
    private var cancelled: Bool { client.requestCancelled || focusWait?.interrupted() == true }

    init(_ client: AgentSession, tool: String, args: [String: Any], on list: CallerList = .old,
         coordinator: CoordinationCoordinator = coordination, sections: CoordinationSections = macSections) {
        self.client = client
        self.list = list
        self.coordinator = coordinator
        self.sections = sections
        if tool == "tutor", let held = desktopHold, held.owner === client {
            focusWait = FocusWait(deadline: held.deadline) { held.shouldStopWaiting }
        }
        let purpose = args.str(tool == "browser" ? "action" : "app")
        holder = client.coordinationHolder(tool: tool, purpose: purpose == "" ? nil : purpose)
        seconds = MacLimits.within(MacLimits.queueSeconds, args.dbl("wait") ?? (tool == "tutor" ? MacLimits.tutorQueueDefault : MacLimits.queueDefault))
    }

    /// `longer`: the parameter that makes this wait longer, if there is one.
    static func check(_ result: CoordinationAcquireOutcome, _ res: CoordinationResource, on list: CallerList, longer: String? = nil) throws {
        switch result {
        case .acquired: return
        case .timedOut(let holder, let pos):
            throw ToolError("\(list.name(res)) is held by \(holder.label) (PID \(holder.pid), queue #\(pos)). Retry after they finish\(longer.map { " or increase \($0)" } ?? "").", reason: .resourceBusy)
        case .cancelled:
            throw ToolError("Cancelled while waiting for \(list.name(res)).", reason: .cancelled)
        }
    }

    private func take(_ resource: CoordinationResource, shared: Bool = false) throws {
        let since = Date()
        let report: (Int) -> Void = { [client, queued] pos in
            queued?(pos)
            client.statusLock.withLock { client.queuedState = pos > 0 ? (resource.label, pos, since) : nil }
            client.changed()
        }
        let cancelled = { self.cancelled }
        let limit = focusWait?.limit(seconds) ?? seconds, longer = seconds < MacLimits.queueSeconds.upperBound ? list.queueKey : nil
        if shared {
            try Self.check(coordinator.beginBackground(holder, waitSeconds: limit, isCancelled: cancelled,
                                                  onQueuePosition: report), resource, on: list, longer: longer)
            background = true
        } else {
            try Self.check(coordinator.acquire(resource: resource, holder: holder, waitSeconds: limit,
                                          isCancelled: cancelled, onQueuePosition: report), resource, on: list, longer: longer)
            resources.append(resource)
        }
    }

    private func reservePrompt(_ args: [String: Any], key: String) throws {
        guard desktopHold?.owner !== client else { return }
        let prompt = readCanPrompt(client, holder.tool, args, key, environment: environment)
        guard prompt != .none else { return }
        do { try take(.desktopFocus, shared: true) }
        catch let error as ToolError where error.reason == .resourceBusy {
            // App approval will recheck without waiting. A system alert bypasses approve(), so fail closed.
            if prompt == .system {
                if list == .new, cancelled { throw ToolError("Desktop input cancelled.", reason: .cancelled) }
                throw approvalFocusError(on: list)
            }
            skipScreenRequest = prompt == .screen
        }
    }

    /// A browser not running at preflight can require consent once session(for:) has launched it.
    func checkAutomation(_ bundleID: String) throws {
        guard !background, desktopHold?.owner !== client,
              environment.automation(bundleID.lowercased()) == errAEEventWouldRequireUserConsent else { return }
        let outcome = coordinator.beginBackground(holder, waitSeconds: 0, isCancelled: { cancelled })
        guard case .acquired = outcome else {
            if cancelled { throw ToolError("Desktop input cancelled.", reason: .cancelled) }
            throw approvalFocusError(on: list)
        }
        background = true
    }

    /// A foreground act can release focus before its final readback. Do not wait for a new
    /// grant while holding an app section. A failed reservation leaves the guide closed.
    func reserveScreenPrompt() -> Bool {
        if background || desktopHold?.owner === client { return true }
        let outcome = coordinator.beginBackground(holder, waitSeconds: 0, isCancelled: { cancelled })
        guard case .acquired = outcome else { return false }
        background = true
        return true
    }

    private func enter(_ key: CoordinationSection, reporting resource: CoordinationResource) throws {
        try Self.check(sections.enter(key, holder: holder, waitSeconds: focusWait?.limit(Double(MacLimits.sectionSeconds)) ?? Double(MacLimits.sectionSeconds), isCancelled: { cancelled }, onQueuePosition: queued), resource, on: list)
        entered.append(key)
    }

    // Order: desktopFocus, browser, app, tutor resources, then app, browser or tutor, front sections.
    // Never wait for another resource or section while holding front.
    func acquire(_ args: [String: Any], resolve: (String) -> String = { canonicalCoordinationAppKey($0) },
                 inputMode: () -> String = { modes()["input"] ?? "auto" }) throws {
        switch holder.tool {
        case "get_app_state", "act":
            let write = holder.tool == "act"
            if write && args.bool("end") == true {
                if desktopHold?.owner === client { try enter(.front, reporting: .desktopFocus) }
                return
            }
            if write {
                let chain = args.str("chain")
                let usesFront = chain != nil || args.bool("foreground") == true || inputMode() == "foreground"
                    || (desktopHold?.owner === client && desktopHold?.popover != nil)
                // Invalid continuation IDs still get the existing validation error without joining the queue.
                if chain == nil || chain == "begin" {
                    try take(.desktopFocus, shared: !usesFront)
                }
            }
            guard let name = args.str("app"), !name.isEmpty else { return }
            let key = resolve(name)
            if write { try take(.app(key)) } else { try reservePrompt(args, key: key) }
            try enter(.app(key), reporting: .app(key))
        case "browser":
            let write = !browserReads.contains(args.str("action") ?? "")
            let engine = args.str("engine") ?? "apple_events"
            if write { try take(.desktopFocus, shared: true) }
            if engine == "apple_events" {
                let key = resolve(args.str("browser") ?? "com.google.Chrome")
                if write {
                    try take(.browser("apple_events/" + key))
                    try take(.app(key))
                } else { try reservePrompt(args, key: key) }
                try enter(.app(key), reporting: .app(key))
            } else {
                if write { try take(.browser(engine)) }
                else if engine == "extension" || engine == "devtools" {
                    try reservePrompt(args, key: engine == "extension" ? "com.google.chrome" : "mac-cu.devtools")
                }
                if engine == "extension" {
                    try enter(.app(resolve("com.google.Chrome")), reporting: .browser(engine))
                }
                try enter(.browser(engine), reporting: .browser(engine))
            }
        case "tutor":
            let action = args.str("action")
            let activates = action == "start" || action == "focus"
            if action == "start" { try take(.tutor) }
            if activates, let app = action == "start" ? args.str("app") : client.services.tutor.focusApp {
                let key = resolve(app)
                try enter(.app(key), reporting: .app(key))
            }
            if action != "wait" { try enter(.tutor, reporting: .tutor) }
            if activates { try enter(.front, reporting: .desktopFocus) }
        default: break
        }
    }

    func finish() {
        let id = holder.sessionID
        if client.isDisconnected { releaseDesktopFocus(owner: client) }
        for section in entered.reversed() { sections.leave(section, sessionID: id) }
        for resource in resources.reversed() {
            if resource == .desktopFocus, let held = desktopHold, held.owner === client {
                // Only now it is decided. A browser call of the same connection may wait for the end of this call.
                MacDesktop.current.focus.keep(held, owner: id)
                coordinator.wakeWaiters()
                continue
            }
            if resource == .tutor, client.services.tutor.isOwned(by: client) { continue }
            coordinator.release(resource: resource, sessionID: id)
        }
        if background { coordinator.endBackground(id) }
    }
}

extension AgentSession {
    /// Called on this connection's serial Mac worker, never the reader or a cooperative executor.
    func performRequest(_ msg: [String: Any], on list: CallerList = .old, recorder: MacCall.Recorder? = nil,
                        run: ([String: Any], MacCall) -> [String: Any]? = handle) -> [String: Any]? {
        performRequest(msg, on: list, recorder: recorder, acquire: { try $0.acquire($1) }, run: run)
    }

    func performRequest(_ msg: [String: Any], on list: CallerList = .old, recorder: MacCall.Recorder? = nil,
                        check: (String, [String: Any], CallerList) throws -> CheckedArguments = checkedArguments,
                        acquire: (MacTurn, [String: Any]) throws -> Void,
                        run: ([String: Any], MacCall) -> [String: Any]?) -> [String: Any]? {
        guard let id = msg["id"], !isDisconnected else { return nil }
        beginRequest(id)
        defer { endRequest() }
        var msg = msg, params = msg.dict("params") ?? [:], notes: [String] = []
        let tool = msg.str("method") == "tools/call" ? params.str("name") ?? "" : ""
        var args = params.dict("arguments") ?? [:]
        func refused(_ failure: ToolError) -> [String: Any] {
            ["jsonrpc": "2.0", "id": id, "result": refusalResult(failure.explained(by: tool, args, on: list), on: list)]
        }
        if msg.str("method") == "tools/call" {
            // A wrong call waits for nobody, asks nobody and starts nothing.
            do { (args, notes) = try check(tool, args, list) }
            catch { return refused(error as? ToolError ?? ToolError("\(error)")) }
            params["arguments"] = args
            msg["params"] = params
            if let pending = pendingTurn {
                do { try waitForScript(pending) } catch { return refused(error as? ToolError ?? scriptBusy()) }
            }
        }
        let turn = MacTurn(self, tool: tool, args: args, on: list)
        defer {
            if tool.isEmpty || scripts.wait(timeout: .now()) == .success {
                turn.finish()
            } else {
                pendingTurn = turn
                scripts.notify(queue: dispatchQueue) { self.finishPending(turn) }
            }
        }
        do {
            try acquire(turn, args)
        } catch {
            return refused(error as? ToolError ?? ToolError("\(error)"))
        }
        guard !isDisconnected else { return nil }
        if !tool.isEmpty {
            let target = ["app", "page", "engine"].lazy.compactMap { args.str($0) }.first ?? ""
            statusLock.withLock { current = (tool, target, Date()); queuedState = nil }
            changed()
        }
        defer {
            statusLock.withLock { current = nil }
            changed()
        }
        let call = MacCall(self, on: list, recorder: recorder)
        call.turn = turn
        call.notes = notes
        defer { call.closeInput() }
        return run(msg, call)
    }

    private func finishPending(_ turn: MacTurn) {
        guard pendingTurn === turn else { return }
        pendingTurn = nil
        turn.finish()
    }

    // The owner queue cannot run its own notify while inside a subsequent tool request.
    // Use an independent wakeup on completion or cancellation, bounded by any retained focus.
    private func waitForScript(_ pending: MacTurn) throws {
        let cancel = MacCall(self)
        defer { cancel.closeInput() }
        let wake = DispatchSemaphore(value: 0)
        cancel.approvalCancellation.setHandler { wake.signal() }
        scripts.notify(queue: .global()) { wake.signal() }
        let focus = desktopHold.flatMap { $0.owner === self ? $0 : nil }
        let end = DispatchTime.now() + .seconds(35)
        pendingWaitStarted?()
        _ = wake.wait(timeout: min(focus?.deadline ?? end, end))
        try cancel.checkActive()
        guard scripts.wait(timeout: .now()) == .success else { throw scriptBusy() }
        finishPending(pending)
    }

    func finishConnection(closeFocus: @escaping (AgentSession) -> Void = releaseDesktopFocus,
                          completion: @escaping () -> Void) {
        disconnect()
        dispatchQueue.async {
            self.remoteLeases.removeAll()
            self.approvedApps.removeAll()
            closeFocus(self)
            self.services.tutor.stopIfOwned(by: self)
            self.desktop.clear()
            self.scripts.notify(queue: self.dispatchQueue) {
                coordination.releaseAll(sessionID: self.activityID.uuidString)
                self.waits.notify(queue: self.dispatchQueue, execute: completion)
            }
        }
    }
}

extension MacCall {
    func withFrontSection<Value>(tool: String = "browser", sections: CoordinationSections = macSections,
                                 waitSeconds: Double = Double(MacLimits.sectionSeconds), queued: ((Int) -> Void)? = nil,
                                 _ body: () throws -> Value) throws -> Value {
        let holder = client.coordinationHolder(tool: tool)
        let outcome = sections.enter(.front, holder: holder, waitSeconds: waitSeconds,
                                     isCancelled: isCancelled, onQueuePosition: queued)
        try MacTurn.check(outcome, .desktopFocus, on: list)
        defer { sections.leave(.front, sessionID: holder.sessionID) }
        try checkActive()
        return try body()
    }
}
