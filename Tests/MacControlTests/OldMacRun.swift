import AppKit
import HubCore
import HubInput
@testable import MacControl
import Testing

/// Runs one recorded call on fakes. No event leaves the test, and no app, window or browser is touched.
///
/// `isRouted`: with the arguments that the catalog has checked and that `MacArguments` has given the names of the code.
///
/// A call goes through four places that a test can replace: the queue for its app, browser or walkthrough, the section
/// for foreground input, the poster of events or the DevTools connection, and the model of the walkthrough.
final class OldMacRun {
    /// No process has it: `MacCall.bind` refuses that of the test. `DesktopRevision` counts the writes of each one.
    private static let target: pid_t = -7001

    private let old: OldMacCall
    private let isRouted: Bool
    private let client = AgentSession()
    private let queue = CoordinationCoordinator()
    private let sections = CoordinationSections()
    private var effects: [String] = []
    private var walkthrough: TutorEngine?
    private var pinned: [String: AXUIElement] = [:]

    init(_ old: OldMacCall, isRouted: Bool = false) {
        self.old = old
        self.isRouted = isRouted
    }

    func recorded() throws -> OldMacCall {
        client.approvedApps = ["example", "com.google.chrome", "safari", "mac-cu.devtools"]
        var done = old
        for earlier in old.before ?? [] { _ = try run(arguments(earlier)) }
        effects = []
        let input = try arguments(old.arguments)
        do {
            let turn = try wait(input)
            defer { turn.finish() }
            done.result = try run(input)
        } catch let error as ToolError where error.reason == .resourceBusy {
            // The message has the PID of the test.
            done.result = "refused: \(error.reason.rawValue)"
        }
        done.effects = effects
        return done
    }

    private func arguments(_ text: String) throws -> [String: Any] {
        let input = try OldMacCall.object(text)
        return isRouted ? try MacCatalogTests.routed(old.tool, input, on: .macCU).arguments : input
    }

    // MARK: The queue

    /// What the call reserves. `isBusy`: another session holds it, and lets go when this call stands in the queue.
    private func wait(_ input: [String: Any]) throws -> MacTurn {
        let rival = AgentSession().coordinationHolder(tool: old.tool)
        let resource = old.tool == "tutor" ? CoordinationResource.tutor : .desktopFocus
        if old.isBusy == true { _ = queue.acquire(resource: resource, holder: rival, waitSeconds: 0) }
        let turn = MacTurn(client, tool: old.tool, args: input, coordinator: queue, sections: sections)
        turn.environment = quietRead()
        turn.environment.screen = { true }
        var hasWaited = false
        turn.queued = { [queue] position in
            guard position > 0, !hasWaited else { return }
            hasWaited = true
            queue.release(resource: resource, sessionID: rival.sessionID)
        }
        try turn.acquire(input, resolve: { $0.lowercased() }, inputMode: { "auto" })
        if hasWaited { effects.append("waited for \(resource.reportKey)") }
        let rows = queue.statusJSON(sessions: [])["holders"] as? [[String: Any]] ?? []
        effects += rows.compactMap { $0["resource"] as? String }.map { "reserves \($0)" }
        if queue.hasBackgroundGrant(client.activityID.uuidString) { effects.append("shares the desktop") }
        effects += held()
        return turn
    }

    private func held() -> [String] {
        let apps = ["example", "system settings", "com.google.chrome", "safari"].map { CoordinationSection.app($0) }
        let browsers = ["extension", "devtools"].map { CoordinationSection.browser($0) }
        let other = AgentSession().coordinationHolder(tool: "act")
        return (apps + browsers + [.tutor, .front]).compactMap { key in
            if case .acquired = sections.enter(key, holder: other, waitSeconds: 0, isCancelled: { false }) {
                sections.leave(key, sessionID: other.sessionID)
                return nil
            }
            return "alone in \(key)"
        }
    }

    private func run(_ input: [String: Any]) throws -> String? {
        switch old.tool {
        case "act": try act(input)
        case "browser": try browser(input)
        case "tutor": try tutor(input)
        default: nil
        }
    }

    // MARK: act

    private func act(_ input: [String: Any]) throws -> String {
        let session = client.desktop.session(.current, pid: Self.target)
        // The receipt has no replaceable place: it belongs to a window that an earlier call read.
        let isFront = input["foreground"] as? Bool == true
        let call = MacCall(client, prepare: { _, _ in }, recorder: { [self] in effects.append(Self.text($0, $1)) })
        defer { call.closeInput() }
        if isFront {
            try checkForegroundEvidence(readBack: true, expected: input["expected"] as? String,
                                        observed: input["observed"] as? String)
        }
        return try withDesktopInput(call, args: input, mode: "auto", sections: CoordinationSections()) { _, _ in
            try call.bind(isFront ? .foreground(TestFocus(client, pid: session.pid)) : .background(session.pid))
            return try actions(input).map { try step($0, session, call) }.joined(separator: "\n")
        }
    }

    private func actions(_ input: [String: Any]) -> [[String: Any]] { input["actions"] as? [[String: Any]] ?? [] }

    /// The window that gives coordinates their origin has no replaceable place. Here it is at 0, 0 with scale 1.
    private func step(_ action: [String: Any], _ session: Session, _ call: MacCall) throws -> String {
        func point(_ key: String, _ other: String) -> CGPoint {
            CGPoint(x: action[key] as? Double ?? -1, y: action[other] as? Double ?? -1)
        }
        switch action["type"] as? String {
        case "click_at":
            try postClick(at: point("x", "y"), count: action["count"] as? Int ?? 1,
                          right: action["button"] as? String == "right", pid: session.pid, call: call)
        case "drag":
            try postDrag(from: point("x", "y"), to: point("to_x", "to_y"), pid: session.pid, call: call)
        default:
            return try MacControl.run(action, session: session, call: call) { _, _ in nil }
        }
        return "events"
    }

    private static let types: [CGEventType: String] = [
        .keyDown: "key down", .keyUp: "key up", .leftMouseDown: "left down", .leftMouseUp: "left up",
        .leftMouseDragged: "left dragged", .rightMouseDown: "right down", .rightMouseUp: "right up"
    ]
    private static let modifiers: [(CGEventFlags, String)] = [
        (.maskCommand, "cmd"), (.maskShift, "shift"), (.maskAlternate, "alt"), (.maskControl, "ctrl"),
        (.maskSecondaryFn, "fn")
    ]

    /// The code of a letter depends on the keyboard of the Mac, so only that of a named key is written down. A key that
    /// carries no string of its own has the name of its place on a US keyboard.
    static func text(_ event: CGEvent, _ delivery: InputDelivery) -> String {
        let way = delivery == .hid ? "foreground" : "background"
        let type = types[event.type] ?? "type \(event.type.rawValue)"
        guard event.type == .keyDown || event.type == .keyUp else {
            let click = event.getIntegerValueField(.mouseEventClickState), place = event.location
            return "\(way) \(type) \(place.x),\(place.y) click \(click)"
        }
        let code = CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode))
        let names = namedKeys.filter { $0.value == code }.keys.sorted()
        let plain = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true).map(string)
        let place = characterKeys.first { $0.value == code }.map { String($0.key) }
        let own = string(event) == plain ? place ?? string(event) : string(event)
        let key = names.isEmpty ? own : names.joined(separator: "/")
        let held = modifiers.filter { event.flags.contains($0.0) }.map(\.1)
        return "\(way) \(type) " + (held + [key]).joined(separator: "+")
    }

    private static func string(_ event: CGEvent) -> String {
        var length = 0, units = [UniChar](repeating: 0, count: 8)
        event.keyboardGetUnicodeString(maxStringLength: 8, actualStringLength: &length, unicodeString: &units)
        return String(decoding: units.prefix(length), as: UTF16.self)
    }

    // MARK: browser

    /// `browserCommand` is private and starts the engine itself. These are the calls that it makes on the engine.
    private func browser(_ input: [String: Any]) throws -> String? {
        let call = MacCall(client), engine = input["engine"] as? String ?? "apple_events"
        defer { call.closeInput() }
        let log: (String) -> Void = { [self] in effects.append($0) }
        let isScript = engine == "apple_events"
        let tab = isScript ? ScriptTab(call: call, log: log) : DevToolsTab(call: call, log: log)
        guard let result = try write(input, tab) ?? read(input, tab, call) else { return nil }
        guard input["read"] as? Bool == true else { return result }
        return result + "\n\n" + (try client.pages.response(tab, args: input))
    }

    private func write(_ input: [String: Any], _ tab: BrowserEngine) throws -> String? {
        let element = input["element"] as? Int ?? -1
        return switch input["action"] as? String {
        case "click": try tab.click(element)
        case "fill": try tab.fill(element, input["text"] as? String ?? "")
        case "key": try tab.press(input["key"] as? String ?? "")
        case "js": json(try tab.evaluate(input["code"] as? String ?? ""))
        default: nil
        }
    }

    private func read(_ input: [String: Any], _ tab: BrowserEngine, _ call: MacCall) throws -> String? {
        let limit = input["limit"] as? Int ?? 50, id = input["request_id"]
        // The class under both engines ends the process for these three, and the fake of apple_events has none.
        if ["network", "console", "cookies"].contains(input["action"] as? String ?? ""), !(tab is CDPEngine) {
            return nil
        }
        switch input["action"] as? String {
        case "page": return try client.pages.response(tab, args: input)
        case "network": return try tab.network(filter: input["filter"] as? String, limit: limit)
        // As `req` in Browser.swift reads it.
        case "response_body": return try tab.responseBody(id as? String ?? (id as? NSNumber)?.stringValue ?? "")
        case "console": return try tab.console(limit: limit)
        case "cookies": return try tab.cookies()
        case "screenshot": return tab is CDPEngine ? try tab.screenshot(call: call) : nil
        default: return nil
        }
    }

    // MARK: tutor

    /// The runtime brings the app to the front and draws on the screen, so only its model runs here.
    private func tutor(_ input: [String: Any]) throws -> String {
        let app = input["app"] as? String ?? ""
        if input["action"] as? String == "start" {
            let steps = input["steps"] as? [[String: Any]] ?? []
            let engine = try TutorEngine.start(id: "S", title: input["title"] as? String, app: app, bundleID: nil,
                                               steps: steps)
            try pin(engine, after: nil)
            walkthrough = engine
        }
        var engine = try #require(walkthrough)
        let step = input["step"] as? Int
        switch input["action"] as? String {
        case "next": try engine.advance(by: .agent)
        case "prev": try engine.back(by: .agent)
        case "goto": try engine.goto(step: step ?? 0, by: .agent)
        case "update":
            let previous = engine
            try engine.update(step: step, patch: input["step_patch"] as? [String: Any] ?? [:],
                              title: input["title"] as? String)
            try pin(engine, after: previous)
        case "stop": _ = engine.cancel(event: "agent_stop")
        default: break
        }
        walkthrough = engine
        effects += engine.state.steps.map(Self.text)
        return OldMacCall.json(engine.snapshot())
    }

    /// As the runtime does for `start` and `update`. The element with the number 0 is there.
    private func pin(_ engine: TutorEngine, after previous: TutorEngine?) throws {
        let session = client.desktop.session(.current, pid: Self.target)
        session.elementByID[0] = AXUIElementCreateApplication(-100)
        pinned = try TutorRuntime.pins(for: engine, previous: previous, keeping: pinned, numbered: session)
        effects += pinned.keys.sorted().map { "\($0) is pinned to a numbered element" }
    }

    private static func text(_ step: TutorStep) -> String {
        var fields: [String: Any] = [
            "id": step.id, "title": step.title, "target": step.target.json, "action_hint": step.actionHint.rawValue,
            "auto_advance": step.autoAdvance
        ]
        fields["detail"] = step.detail
        fields["target_label"] = step.targetLabel
        fields["expect"] = step.expect?.json
        return "step " + OldMacCall.json(fields)
    }
}

/// The page that both kinds of engine show: long enough that a change is shorter than the whole.
enum FakePage {
    static let elements = (0..<12).map { "\($0) button \"Item \($0)\"" }
    static let point: [String: Any] = ["x": 10.5, "y": 20.0, "documentID": "D"]

    static func part(of script: String, _ start: String, _ end: String) -> String? {
        guard let first = script.range(of: start),
              let last = script.range(of: end, range: first.upperBound..<script.endIndex) else { return nil }
        return String(script[first.upperBound..<last.lowerBound])
    }

    /// What the scripts of the engine give back, and a short name for each. The text of a script is not a contract.
    static func answer(_ script: String) -> (name: String, value: Any?) {
        func part(_ start: String, _ end: String) -> String { Self.part(of: script, start, end) ?? "?" }
        if script.contains("crypto.getRandomValues") {
            return ("reads the page, \(part("prefix(text, ", ")")) characters", [
                "documentID": "D", "title": "T", "url": "https://example.com/", "ready": "complete",
                "elements": elements, "text": "Hello", "textLength": 5, "textHash": "1"
            ] as [String: Any])
        }
        let number = part("marked.get(", ")"), element = "element \(number)"
        if let index = Int(number), index >= elements.count {
            return ("looks for \(element)", "No element \(number). Read the page again with the page action.")
        }
        if script.contains("const point = center()") { return ("finds \(element)", point) }
        if script.contains("return 'clicked'") { return ("clicks \(element) by script", "clicked") }
        if script.contains("return 'filled'") {
            return ("sets the value of \(element) to \(part("const v = ", "; if"))", "filled")
        }
        if script.contains("'focused'") {
            return ("focuses \(element)", script.contains("|| true") ? "script" : "focused")
        }
        return script == "window.devicePixelRatio" ? ("reads the scale", 1.0) : ("evaluates \(script)", 3)
    }
}

private final class ScriptTab: BrowserEngine {
    private let log: (String) -> Void

    init(call: MacCall, log: @escaping (String) -> Void) {
        self.log = log
        super.init(appName: "Fake", call: call)
    }

    override func evaluate(_ expression: String) throws -> Any? {
        try checkActive()
        let (name, value) = FakePage.answer(expression)
        log("script " + name)
        return value
    }
}

final class DevToolsTab: CDPEngine {
    private let log: (String) -> Void

    init(call: MacCall, log: @escaping (String) -> Void) {
        self.log = log
        super.init(appName: "Fake", call: call)
    }

    override func sendCDP(_ method: String, _ params: [String: Any], press: CDPPress?) -> [String: Any] {
        press?.sent = true
        guard method == "Runtime.evaluate" else {
            log("\(method) \(OldMacCall.json(params))")
            return Self.answers[method] ?? [:]
        }
        let (name, value) = FakePage.answer(params["expression"] as? String ?? "")
        log("script " + name + (params["awaitPromise"] as? Bool == true ? ", awaits a promise" : ""))
        return ["result": ["value": value]]
    }

    static let answers: [String: [String: Any]] = [
        "Page.captureScreenshot": ["data": "AAAA"],
        "Network.getResponseBody": ["body": "{\"a\":1}"],
        "Network.getCookies": ["cookies": [["name": "a", "value": "b", "domain": "example.com", "secure": true]]]
    ]

    override func records() -> (requests: [[String: Any]], console: [String]) {
        ([["id": "9.1", "method": "GET", "url": "https://example.com/api/user", "status": 200, "type": "Fetch"],
          ["id": "9.2", "method": "GET", "url": "https://example.com/a.png", "type": "Image"]], ["log: a", "warn: b"])
    }
}
