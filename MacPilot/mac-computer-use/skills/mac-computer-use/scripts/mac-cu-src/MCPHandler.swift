#if canImport(HubApproval)
import HubApproval
#endif
#if canImport(HubCore)
import HubCore
#endif
// mac-cu: MCP stdio server (client -> `mac-cu --daemon` over daemon.sock).
import AppKit

var bundleVersion: String { macConfiguration.version }
var bundledAllowList: URL { macConfiguration.bundledAllow }
var savedAllowList: URL { macConfiguration.savedAllow }

// MARK: - App approval

func askUser(app name: String, bundleID: String?, client: String? = nil, cancellation: ApprovalCancellation) -> AppApprovalDecision? {
    guard !cancellation.isCancelled else { return nil }
    #if canImport(HubApproval)
    let id = UUID()
    let done = DispatchSemaphore(value: 0)
    var decision: AppApprovalDecision?
    cancellation.setHandler {
        DispatchQueue.main.async { ApprovalPanels.shared.cancel(id) }
    }
    DispatchQueue.main.async {
        guard !cancellation.isCancelled else { done.signal(); return }
        let question = approvalQuestion(name: name, bundleID: bundleID, client: client)
        ApprovalPanels.shared.enqueue(id: id, question: question, isCancelled: { cancellation.isCancelled }) { answer in
            switch answer {
            case .button(0): decision = .accept
            case .button(2): decision = .always
            case .button: decision = .decline
            case .notShown: decision = .notShown
            case .cancelled: decision = nil
            }
            done.signal()
        }
    }
    guard done.wait(timeout: .now() + Double(MacLimits.approvalSeconds)) == .success else { cancellation.cancel(); return nil }
    return cancellation.isCancelled ? nil : decision
    #else
    let dialog = selfProcess(["--approve", name] + (bundleID.map { [$0] } ?? []))
    let done = DispatchSemaphore(value: 0)
    dialog.terminationHandler = { _ in done.signal() }
    guard (try? dialog.run()) != nil else { return nil }
    cancellation.setHandler {
        if dialog.isRunning { dialog.terminate() }
    }
    if done.wait(timeout: .now() + Double(MacLimits.approvalSeconds)) == .timedOut { cancellation.cancel(); return nil }
    guard !cancellation.isCancelled, dialog.terminationReason == .exit else { return nil }
    return [0: .accept, 1: .decline, 2: .always][dialog.terminationStatus]
    #endif
}

extension MacConfiguration {
    /// What an approval allows. A client gives its name itself and nobody checks it, so the text says that. The
    /// standalone dialog is a process of its own and gets no name.
    func approvalText(client: String?) -> String {
        guard hosted else {
            return "The agent (Claude Code or Codex) can read and operate this app until the session ends. Always Allow also allows it in later sessions (remove it from \(savedAllow.path) to ask again)."
        }
        // Without its own quotation marks, or it could end the name and go on as this text. A character can have any
        // number of marks on it, so the limit counts the scalars.
        let marks = CharacterSet.controlCharacters.union(.newlines).union(CharacterSet(charactersIn: "“”\""))
        let words = client?.components(separatedBy: marks).joined(separator: " ")
        let agent = words.map { "The client that calls itself “\(String($0.unicodeScalars.prefix(80)))”" } ?? "The agent"
        return "\(agent) can read and operate this app until its session ends. Always Allow also allows this app to every client, now and in later sessions (remove it from \(savedAllow.path) to ask again)."
    }
}

private func approvalTitle(_ name: String) -> String { "Allow \(macConfiguration.displayName) to use “\(name)”?" }
private let approvalButtons = ["Allow", "Don’t Allow", "Always Allow"]
private func approvalIcon(_ bundleID: String?) -> NSImage? {
    bundleID.flatMap(NSWorkspace.shared.urlForApplication(withBundleIdentifier:)).map { NSWorkspace.shared.icon(forFile: $0.path) }
}

#if canImport(HubApproval)
func approvalQuestion(name: String, bundleID: String?, client: String?) -> ApprovalQuestion {
    ApprovalQuestion(title: approvalTitle(name), text: macConfiguration.approvalText(client: client),
                     icon: approvalIcon(bundleID), buttons: approvalButtons, refusal: 1)
}
#else
func runApprovalDialog(name: String, bundleID: String?) -> Never {
    do { try checkProtectedTarget(name: name, bundleID: bundleID) }
    catch let error as ToolError { fputs(error.message + "\n", stderr); exit(1) }
    catch { exit(1) }
    NSApplication.shared.setActivationPolicy(.accessory)
    let alert = NSAlert()
    alert.messageText = approvalTitle(name)
    alert.informativeText = macConfiguration.approvalText(client: nil)
    for title in approvalButtons { alert.addButton(withTitle: title).keyEquivalent = title == approvalButtons[1] ? "\r" : "" }
    if let icon = approvalIcon(bundleID) { alert.icon = icon }
    NSApp.activate(ignoringOtherApps: true)
    alert.window.level = .floating
    let r = alert.runModal()
    exit(r == .alertFirstButtonReturn ? 0 : r == .alertThirdButtonReturn ? 2 : 1)
}

#endif

func alwaysAllowed() -> Set<String> {
    let text = [bundledAllowList, savedAllowList].compactMap { try? String(contentsOf: $0, encoding: .utf8) }.joined(separator: "\n")
    return Set(text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty && !$0.hasPrefix("#") })
}

func saveAlwaysAllowed(_ name: String, bundleID: String?) {
    let line = (bundleID ?? name) + "\n"
    try? FileManager.default.createDirectory(at: savedAllowList.deletingLastPathComponent(), withIntermediateDirectories: true)
    if let f = try? FileHandle(forWritingTo: savedAllowList) { f.seekToEndOfFile(); f.write(Data(line.utf8)); try? f.close() }
    else { try? line.write(to: savedAllowList, atomically: true, encoding: .utf8) }
}

private let allowLock = NSLock()
private let brokerSigningAvailable = RemoteSudoBrokerClient.isSelfAppleSigned()

enum ReadPrompt { case none, app, screen, system }

struct ReadEnvironment {
    var accessibility = { PermissionGate.shared.count(.accessibility) == 0 && !PermissionGate.shared.accessibilityGranted }
    var screen = { PermissionGate.shared.count(.screenRecording) == 0 && !PermissionGate.shared.screenRecordingGranted }
    var automation = PermissionGate.shared.automationStatus
    var localized: (String) -> String? = { key in
        let running = onMain { NSWorkspace.shared.runningApplications }
        let visible = running.filter { [.regular, .accessory].contains($0.activationPolicy) }
        guard case .one(let index) = matchApp(visible.map(identity), wanted: key) else { return nil }
        return visible[index].localizedName
    }
    var allowed = { allowLock.withLock { alwaysAllowed() } }
}

func readCanPrompt(_ client: AgentSession, _ tool: String, _ args: [String: Any], _ key: String,
                   environment: ReadEnvironment) -> ReadPrompt {
    let browser = tool == "browser"
    let apple = browser && (args.str("engine") ?? "apple_events") == "apple_events"
    let name = (browser ? args.str("browser") : args.str("app")) ?? key
    if isProtectedTarget(name: name, bundleID: key) { return .none }
    let localized = environment.localized(key)
    if !browser, gestureHubRoute(for: name, runningApp: localized != nil) != nil { return .none }
    if environment.accessibility() { return .system }
    if apple {
        let status = environment.automation(key.lowercased())
        if status == errAEEventWouldRequireUserConsent { return .system }
        if status == procNotFound { return .app }
    }
    let screenshot = browser ? apple && args.str("action") == "screenshot" : args.bool("screenshot") == true
    if screenshot && environment.screen() { return browser ? .system : .screen }
    let keys = Set([key, name, localized].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
    if client.approvedApps.isDisjoint(with: keys), client.remoteLeases[key] == nil,
       environment.allowed().isDisjoint(with: keys) { return .app }
    return .none
}

func approvalTurn(_ call: MacCall, name: String, sections: CoordinationSections = macSections, queued: ((Int) -> Void)? = nil) throws -> () -> Void {
    let holder = call.client.coordinationHolder(tool: "approval")
    let result = sections.enter(.approval, holder: holder, waitSeconds: Double(MacLimits.approvalSeconds), isCancelled: call.isCancelled, onQueuePosition: queued)
    guard case .acquired = result else {
        try call.checkActive()
        throw ToolError("Approval to use “\(name)” did not complete within 3 minutes.", reason: .approvalTimeout)
    }
    return { sections.leave(.approval, sessionID: holder.sessionID) }
}

func approve(_ name: String, bundleID: String?, call: MacCall, coordinator: CoordinationCoordinator = coordination,
             local: ((ApprovalCancellation) -> AppApprovalDecision?)? = nil) throws {
    try checkProtectedTarget(name: name, bundleID: bundleID)
    // A read needs no foreground resource, but its first approval could activate a panel.
    // Reserve only at the decision to prompt, never wait while inside an app section.
    let sessionID = call.client.activityID.uuidString
    var reserved = false
    defer { if reserved { coordinator.endBackground(sessionID) } }
    try approveApp(name, bundleID: bundleID, session: call, sessionLabel: call.label, broker: {
        guard local == nil else { return (nil, nil) }
        guard brokerSigningAvailable else {
            return (nil, "Remote approval is disabled because this mac-cu build is ad-hoc signed or lacks a valid Apple signature.")
        }
        return (RemoteSudoBrokerClient(), nil)
    }, allowed: { local == nil ? allowLock.withLock { alwaysAllowed() } : [] },
       save: { if local == nil { allowLock.withLock { saveAlwaysAllowed(name, bundleID: bundleID) } } },
       focusBusy: {
           if desktopFocusBusy(owner: call.client) {
               // The own chain is to be ended, and not to be waited for.
               if call.list == .new { try call.checkActive() }
               guard desktopHold?.owner !== call.client else { return true }
               throw approvalFocusError(on: call.list)
           }
           if coordinator.holder(for: .desktopFocus)?.sessionID == sessionID { return false }
           if coordinator.hasBackgroundGrant(sessionID) { return false }
           let holder = call.client.coordinationHolder(tool: "approval", purpose: name)
           guard case .acquired = coordinator.beginBackground(holder, waitSeconds: 0, isCancelled: call.isCancelled) else {
               if call.list == .new { try call.checkActive() }
               throw approvalFocusError(on: call.list)
           }
           reserved = true
           return false
       },
       enter: { if local != nil { return {} }; return try approvalTurn(call, name: name) },
       askLocal: local ?? { cancellation in
           // Companion `approval` (no geometry) only while the local dialog / RemoteSudo race is actually waiting.
           let companion = call.client.services.companion.begin(.approval)
           defer { call.client.services.companion.end(companion) }
           return PermissionGate.shared.perform(.approval) {
               askUser(app: name, bundleID: bundleID, client: call.label, cancellation: cancellation)
           }
       })
}

extension ToolError {
    /// The new list ends each error with the call of `help` that explains the tool. An error of the call itself has it.
    func explained(by tool: String, _ arguments: [String: Any], on list: CallerList) -> Self {
        guard list == .new, reason != .invalidCall, !tool.isEmpty else { return self }
        let action = arguments.str("action").map { ",\"action\":\"\($0)\"" } ?? ""
        return Self("\(message)\nhelp {\"tool\":\"\(tool)\"\(action)}", reason: reason, target: target)
    }
}

// MARK: - Tool schemas

private func p(_ t: String, _ d: String? = nil, e: [String]? = nil) -> [String: Any] {
    var o: [String: Any] = ["type": t]; if let d { o["description"] = d }; if let e { o["enum"] = e }; return o
}
private func s(_ d: String? = nil, e: [String]? = nil) -> [String: Any] { p("string", d, e: e) }
private func n(_ d: String? = nil) -> [String: Any] { p("number", d) }
private func i(_ d: String? = nil) -> [String: Any] { p("integer", d) }
private func b(_ d: String? = nil) -> [String: Any] { p("boolean", d) }
private func obj(_ props: [String: Any], req: [String]? = nil) -> [String: Any] {
    var o: [String: Any] = ["type": "object", "properties": props]; if let req { o["required"] = req }; return o
}
private func toolDef(_ name: String, _ desc: String, _ props: [String: Any], req: [String]? = nil) -> [String: Any] {
    ["name": name, "description": desc, "inputSchema": obj(props, req: req)]
}

private let guidesP = b("Element bounds and screenshot grid.")
private let engines = ["apple_events", "extension", "devtools"]
private let treeP: [String: Any] = ["type": "string", "enum": ["delta", "full"], "default": "delta", "description": "full forces complete tree/page."]

let actionSchema = obj([
    "type": s(e: ["click", "set_value", "type_text", "press_key", "select_text", "scroll", "perform", "menu", "click_at", "drag", "wait"]),
    "element": i(), "text": s(), "key": s(), "count": i(),
    "seconds": n("wait: max 10."), "button": s(e: ["left", "right"]),
    "direction": s(e: ["up", "down", "left", "right"]), "pages": n(),
    "action": s(), "path": ["type": "array", "items": s(), "description": "menu titles, outermost first"],
    "x": n(), "y": n(), "to_x": n(), "to_y": n(), "capture_id": s(),
], req: ["type"])

private let tutorTargetSchema = obj([
    "element": i("get_app_state number (non-protected apps)"), "identifier": s(), "title": s("Title/description/help, exact then substring"),
    "role": s("AXButton, AXCheckBox…"), "rect": p("object", "Window-relative fallback {x,y,width,height}"), "window_only": b(),
])
private let tutorStepProps: [String: Any] = [
    "title": s("One imperative line"), "detail": s(), "target_label": s("Control name shown to the user"), "target": tutorTargetSchema,
    "action_hint": s(e: ["click", "toggle", "type", "select", "menu", "review"]),
    "expect": obj(["kind": s(e: ["checked", "value_equals", "element_appears", "element_disappears", "window_title_contains", "any_change"]),
                   "value": p("string", "checked: boolean; value_equals/window_title_contains: string"), "target": tutorTargetSchema], req: ["kind"]),
    "auto_advance": b("Advance 0.9s after expect is met"),
]

let tools: [[String: Any]] = [
    toolDef("get_app_state", "Mac accessibility: read approved window, popover and status items before act; honor denial. Use latest AX numbers or top-left screenshot pixels.", [
        "app": s("Name/bundle ID."), "chain": s("Focus ID; reads do not renew."),
        "screenshot": b(), "guides": guidesP, "query": s(),
    ], req: ["app"]),
    toolDef("act", "Mac AX/mouse/keyboard: ordered actions stop on failure. Auto foreground retry requires one safe, confirmed ineffective background action, get_app_state without query, distinct expected and observed results and matching single-use receipt; background-only refuses.", [
        "app": s(), "actions": ["type": "array", "items": actionSchema], "tree": treeP,
        "foreground": b(), "receipt": s(),
        "expected": s(), "observed": s("Reconcile uncertain effects first."),
        "chain": s("begin, then returned ID; idle expiry 30s."), "end": b("Release chain without actions."),
        "screenshot": b(), "guides": guidesP, "goal": s(),
        "wait": n("Seconds to wait if another session holds the app or desktop focus, default 15."),
    ], req: ["app"]),
    toolDef("browser", "Browser DOM/JS: tabs → page → click/fill by number. Default apple_events needs JavaScript from Apple Events enabled; extension uses signed-in Chrome, devtools a separate profile; both add await, key and network.", [
        "action": s(e: ["tabs", "open", "navigate", "select_tab", "close_tab", "back", "forward", "reload", "page", "click", "fill", "key", "wait", "js", "screenshot", "network", "response_body", "console", "cookies", "quit"]),
        "engine": s(e: engines), "url": s(), "text": s(), "browser": s(),
        "tab": s(), "element": i(), "key": s(), "code": s(), "selector": s(),
        "seconds": n("wait: 10s, max 30."), "text_limit": i("page: 4000 chars default"),
        "filter": s("network URL substring"), "limit": i(),
        "request_id": s("network ID"),
        "read": b("click/fill/key/navigate/select_tab: include page delta."), "tree": treeP,
        "wait": n("Seconds to wait if another session holds this browser engine or focus, default 15."),
    ], req: ["action"]),
    toolDef("tutor", "Coach the user through steps they perform: pane + click-through spotlight on the target control; never clicks, types or reads secure values. Protected apps allowed (user acts). wait returns when the user advances or the expectation is met.", [
        "action": s(e: ["start", "update", "status", "wait", "next", "prev", "goto", "focus", "stop"]),
        "app": s("Name/bundle ID (start)."), "window": s("Window title substring."), "title": s(),
        "steps": ["type": "array", "items": obj(tutorStepProps.merging(["id": s()]) { a, _ in a }, req: ["title"]), "description": "start: 1-20"],
        "step": i("1-based: goto, update (default current)."), "step_patch": p("object", "update: partial step, same fields as steps items."),
        "timeout": n("wait: 1-120s, default 30."), "since_revision": i("wait: return once revision exceeds this."),
        "wait": n("start: seconds to wait if another tutor walkthrough is active, default 0."),
        "persist": b("Keep open after the client disconnects."),
    ], req: ["action"]),
]

let serverInstructions = "Read with get_app_state before act and use only its latest numbers, coordinates and capture_id; honor refusals, check structuredContent.effect, follow structuredContent.recovery and never replay uncertain effects. Never automate credentials. For authentication, even without an error, ask the user to complete the step directly, offer Tutor if they can see the Mac or pause. Never ask for secrets in chat. After confirmation check a non-sensitive result before continuing. Simulator and iPhone/iPad/Watch targets start GestureHub and refuse with its next_call. If coordination.waiting reports another session waiting, finish or release chains (act end:true) promptly."

// MARK: - Permissions and JSON-RPC dispatch

func requestAccessibility() -> Bool {
    let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
    return PermissionGate.shared.accessibility(promptKey: promptKey) { showPermissionGuide(.accessibility) }
}
/// The program that needs the permissions, and how the person starts it again. A host does not start with the next call.
extension MacConfiguration {
    private var again: String { hosted ? ", opens it again" : " (the next call starts it again)" }
    var accessibilityHelp: String {
        "The accessibility API is not allowed. System Settings opened at Privacy & Security > Accessibility, with a panel below it that shows \(displayName). Tell the user to drag that icon into the list (or turn \(displayName) on if it is in the list already), then try again. If it is still not allowed, the user quits \(displayName) in the menu bar\(again) and tries again."
    }
    var accessibilityAsked: String {
        "The accessibility API is still not allowed. System Settings opened for it at an earlier call and does not open again. Tell the user to turn \(displayName) on at Privacy & Security > Accessibility, then try again. If it is still not allowed, the user quits \(displayName) in the menu bar\(again) and tries again."
    }
    var screenRecordingHelp: String {
        "No screenshot: Screen Recording is not allowed. System Settings opened at Privacy & Security > Screen & System Audio Recording, with a panel below it that shows \(displayName). Tell the user to drag that icon into the list (or turn \(displayName) on if it is in the list already). macOS can ask to quit and reopen \(displayName): then the user quits it in the menu bar\(again) and asks again."
    }
    var screenRecordingAsked: String {
        "No screenshot: Screen Recording is still not allowed. System Settings opened for it at an earlier call and does not open again. Tell the user to turn \(displayName) on at Privacy & Security > Screen & System Audio Recording. Then the user quits \(displayName) in the menu bar\(again) and asks again."
    }
    var inputMonitoringHelp: String {
        "\(displayName) cannot see when the user takes over with the keyboard or the pointer: the permission Input Monitoring is missing. The user gives it to \(displayName) in System Settings, Privacy & Security."
    }
    func guideDetail(_ permission: Permission) -> String {
        let place = hosted ? "" : " for this app"
        let need = permission == .accessibility ? "the Accessibility permission\(place)" : "Screen Recording\(place), for screenshots"
        return "\(displayName) needs \(need). If it is in the list already, turn it on."
    }
}
var accessibilityHelp: String { macConfiguration.accessibilityHelp }
var screenRecordingHelp: String { macConfiguration.screenRecordingHelp }
let screenRecordingBusy = "No screenshot: Screen Recording is not allowed. System Settings did not open, because another session has the desktop focus. Ask for the screenshot again when that session has finished; then System Settings opens for the user."

/// What became of the question for the permission.
enum ScreenAnswer { case allowed, opened, asked, busy }
func askForScreenRecording(_ call: MacCall) -> ScreenAnswer {
    let gate = PermissionGate.shared
    if gate.screenRecordingGranted { return .allowed }
    let before = gate.count(.screenRecording)
    guard before == 0 else { return .asked }
    if requestScreenRecording(call: call) { return .allowed }
    return gate.count(.screenRecording) > before ? .opened : .busy
}
func noScreenshot(_ other: String, call: MacCall) -> String {
    switch MacDesktop.current.askForScreen(call) {
    case .allowed: other
    case .opened: screenRecordingHelp
    case .asked: macConfiguration.screenRecordingAsked
    case .busy: screenRecordingBusy
    }
}

/// Preserve progress, screenshots and diagnostics. Recovery never grants permission to execute input. `keepsReason`: also
/// after a part was done, because the reason says what became of the rest.
func withRecovery(_ result: [String: Any], reason: RecoveryReason, keepsReason: Bool = false) -> [String: Any] {
    var out = result, info = result.dict("structuredContent") ?? [:]
    let partial = info.str("effect") == ActionEffect.partial.rawValue && !keepsReason
    let cause = partial ? reason.forPartialExecution() : reason
    let step = cause.instruction
    var recovery: [String: Any] = ["reason": cause.rawValue, "action": step.action, "resume_when": step.resume]
    if cause.protected { recovery["guidance"] = ["manual", "tutor", "defer"] }
    if cause == .accessibility { recovery["guidance"] = ["manual", "defer"] }
    info["recovery"] = recovery
    info["hint"] = step.hint
    out["structuredContent"] = info
    var content = result.dicts("content") ?? []
    if let first = content.first, first.str("type") == "text" {
        content[0]["text"] = step.hint + "\n" + (first.str("text") ?? "")
    } else {
        content.insert(["type": "text", "text": step.hint], at: 0)
    }
    out["content"] = content
    return out
}

/// The answer for an error. Without a call nothing was done.
func refusalResult(_ error: ToolError, on list: CallerList = .old, effect: ActionEffect = .refused,
                   next: SafeNextCall? = nil, keepsReason: Bool = false) -> [String: Any] {
    let result = withEffect(textResult(error.message, isError: true), effect, on: list, next: error.stale ? next : nil)
    return withRecovery(result, reason: error.reason, keepsReason: keepsReason)
}
func errorResult(_ error: ToolError, call: MacCall, next: SafeNextCall? = nil) -> [String: Any] {
    refusalResult(error, on: call.list, effect: call.effect(of: error), next: next, keepsReason: call.wasOnlyRaised(before: error))
}

/// The first refusal of a call: a target that is never operated, or that another area works on. `handOff` answers for
/// the other area.
func refusedTarget(_ name: String, _ args: [String: Any], configuration: MacConfiguration,
                   handOff: (String) -> [String: Any]? = gestureHubHandOff) throws -> [String: Any]? {
    try configuration.checkToolTarget(name, args: args)
    guard ["get_app_state", "act"].contains(name), let target = args.str("app") else { return nil }
    try checkProtectedTarget(name: target, bundleID: nil)
    return configuration.isOwnTarget(target) ? nil : handOff(target)
}

func callTool(_ name: String, _ args: [String: Any], call: MacCall,
              configuration: MacConfiguration = macConfiguration,
              asked: Bool = PermissionGate.shared.count(.accessibility) > 0, accessibility: () -> Bool = requestAccessibility) -> [String: Any] {
    defer { call.closeInput() }
    let finish: ([String: Any]) -> [String: Any] = { result in
        let sid = call.client.activityID.uuidString
        return withCoordinationNotices(withNotes(result, call.notes), sessionID: sid, on: call.list)
    }
    do {
        if let handOff = try refusedTarget(name, args, configuration: configuration) { return finish(handOff) }
        guard accessibility() else { throw ToolError(asked ? configuration.accessibilityAsked : configuration.accessibilityHelp, reason: .accessibility) }
        switch name {
        case "get_app_state", "act":
            return finish(try desktopTool(name, args, call: call, screenshot: args.bool("screenshot") ?? false, guides: args.bool("guides") ?? false))
        case "browser":
            if desktopFocusBusy(owner: call.client), !browserReads.contains(args.str("action") ?? "") {
                throw ToolError("Desktop focus is held. End the foreground interaction before changing the browser.")
            }
            return finish(try browserTool(args, call: call))
        // Highlight-only: protected surfaces are labelled (protectedSurface), never blocked, and never operated.
        case "tutor": return finish(try tutorTool(args, call: call))
        default: throw ToolError("Unknown tool \(name).")
        }
    } catch let e as ToolError {
        if ["get_app_state", "act"].contains(name), e.reason.protected { call.client.services.companion.pulseProtected() }
        // A read-only follow-up only for a stale target of an ordinary background act; never for protected
        // targets, user denials, chains or receipt-gated foreground retries.
        let app = args.str("app") ?? "", actions = args.dicts("actions") ?? []
        let safe = e.stale && name == "act" && !app.isEmpty && args.bool("foreground") != true && args["receipt"] == nil && args["chain"] == nil
        let coords = actions.contains { ["click_at", "drag"].contains($0.str("type") ?? "") }
        return finish(errorResult(e.explained(by: name, args, on: call.list), call: call, next: safe ? .getAppState(app: app, screenshot: coords) : nil))
    } catch { return finish(errorResult(ToolError("\(error)").explained(by: name, args, on: call.list), call: call)) }
}

// The app also serves `help`, and says what the texts of the standalone program say wrong.
#if canImport(HubCatalog)
private var servedTools: [[String: Any]] { MacCatalog.servedTools }
private var servedInstructions: String { MacCatalog.servedInstructions }
#else
private var servedTools: [[String: Any]] { tools }
private var servedInstructions: String { serverInstructions }
#endif

func handle(_ req: [String: Any], call: MacCall = MacCall(AgentSession())) -> [String: Any]? {
    guard let method = req.str("method"), let id = req["id"] else { return nil }
    let params = req.dict("params") ?? [:]
    var reply: [String: Any] = ["jsonrpc": "2.0", "id": id]
    switch method {
    case "initialize":
        reply["result"] = ["protocolVersion": params.str("protocolVersion") ?? "2025-06-18",
                           "capabilities": ["tools": [:]], "serverInfo": ["name": "mac-cu", "version": bundleVersion],
                           "instructions": servedInstructions]
    case "tools/list": reply["result"] = ["tools": servedTools]
    case "tools/call": reply["result"] = callTool(params.str("name") ?? "", params.dict("arguments") ?? [:], call: call)
    case "ping": reply["result"] = [String: Any]()
    default: reply["error"] = ["code": -32601, "message": "Method not found: \(method)"]
    }
    return reply
}
