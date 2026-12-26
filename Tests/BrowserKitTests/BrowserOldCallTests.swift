import Foundation
import Testing
@testable import BrowserKit

/// The pre-routing driver. Keep the JSON inputs independent of the catalog.
private let probes = [
    #"{"action":"tabs","engine":"apple_events","browser":"org.invalid.BrowserFixture"}"#,
    #"{"action":"tabs","engine":"extension","profile":"work"}"#,
    #"{"action":"tabs","engine":"automated_chrome","session":"case"}"#,
    #"{"action":"tabs"}"#,
    #"{"action":"quit","engine":"devtools"}"#,
    #"{"action":"response_body","engine":"extension","profile":"work","request_id":"r2"}"#,
    #"{"action":"open","url":"http://127.0.0.1/form"}"#,
    #"{"action":"navigate","url":"http://127.0.0.1/form","read":true}"#,
    #"{"action":"select_tab","tab":"t1","read":true}"#,
    #"{"action":"select","tab":"t1","read":true}"#,
    #"{"action":"close_tab","tab":"t1"}"#,
    #"{"action":"back"}"#, #"{"action":"forward"}"#, #"{"action":"reload"}"#,
    #"{"action":"page","tree":"full","text_limit":123}"#,
    #"{"action":"click","element":2,"read":true,"ref":"chromium/work/g1/doc"}"#,
    #"{"action":"fill","element":2,"text":"abc","read":true,"ref":"chromium/work/g1/doc"}"#,
    #"{"action":"fill","element":2,"text":"","ref":"chromium/work/g1/doc"}"#,
    #"{"action":"key","key":"shift+Tab","read":true}"#,
    #"{"action":"wait","selector":"input","seconds":7}"#,
    #"{"action":"js","code":"document.title"}"#,
    #"{"action":"screenshot"}"#,
    #"{"action":"network","filter":"form","limit":1}"#,
    #"{"action":"response_body","request_id":"r2"}"#,
    #"{"action":"cookies"}"#, #"{"action":"cookies","engine":"devtools"}"#,
    #"{"action":"quit"}"#
]

private func jsonText(_ value: Any) throws -> String {
    String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes]), as: UTF8.self)
}

private final class Trace: CDPTransport, AppleEventsChannel, BrowserCoordination, HostedEngine {
    var log: [String] = []
    var world: IsolatedWorld? = .init(context: 1, token: "fixture")
    let appName = "fixture"
    let pid: pid_t? = nil

    func cdp(_ method: String, _ params: [String: Any]) throws -> [String: Any] {
        if let script = params["expression"] as? String {
            var fields = params
            fields["expression"] = nil
            let code = String(script.drop(while: { $0 != "\n" }).dropFirst())
            let result: Any
            if code == pageScript(textLimit: 123) || code == pageScript(textLimit: 4000) {
                fields["page"] = code == pageScript(textLimit: 123) ? 123 : 4000
                result = ["documentID": "doc", "title": "Form", "elements": ["2 input"], "text": "Name"] as [String: Any]
            } else if code.contains("marked.get(2)") {
                let kind = code.contains("'field'")
                fields["element"] = 2
                fields["script"] = kind ? "kind" : code.contains("reveal(el, frames);") ? "hit" : "recheck"
                if kind { result = "field" } else { result = ["x": 10, "y": 11, "documentID": "doc"] as [String: Any] }
            } else {
                fields["expression"] = code
                if code.contains("readyState") { result = true }
                else if code.contains("__bhPage.id") { result = "doc" }
                else if code == "document.visibilityState === 'hidden'" { result = false }
                else if code == "window.devicePixelRatio" { result = 1 }
                else if code == "document.title" { result = "Form" }
                else { throw BrowserError(.browser, "Unexpected script") }
            }
            log.append(method + " " + (try jsonText(fields)))
            return ["result": ["value": result]]
        }
        log.append(method + " " + (try jsonText(params)))
        switch method {
        case "Network.getCookies": return ["cookies": [["name": "lang", "value": "en", "domain": "localhost"]]]
        case "Network.getResponseBody": return ["body": "ok"]
        case "Page.captureScreenshot": return ["data": "/9j/2Q=="]
        default: return [:]
        }
    }

    func requests() -> [[String: Any]] {
        log.append("requests")
        return ["form", "FORM", "other"].enumerated().map { ["id": "r\($0.offset + 1)", "url": "http://127.0.0.1/" + $0.element] }
    }
    func tabs() -> String { log.append("tabs"); return "Tabs\nt1 Form" }
    func nav(_ action: String, _ argument: String) { log.append(action + " " + argument) }
    func quit() { log.append("quit") }
    func script(_ body: String, seconds: Int) -> String {
        log.append("AppleScript \(seconds) \(body)")
        if body == "id of front window" { return "7" }
        return "1.1\ttrue\tForm\thttp://127.0.0.1/form"
    }
    func javascript(_ source: String, seconds: Int) throws -> String {
        let viewport = #"{"x":10,"y":11,"width":800,"height":600,"url":"http://127.0.0.1/form","document":"doc"}"#
        let examples = [
            ("page", applePageScript(textLimit: 123), #"{"documentID":"doc","items":[[0,"name","input"]],"title":"Form","text":"Name"}"#),
            ("type", appleFieldKindBody, #"{"value":"field"}"#),
            ("focus", appleFocusBody, #"{"value":true}"#),
            ("selection", appleSelectionBody, #"{"value":[0,1,1]}"#),
            ("readback", appleValueBody, #"{"value":"abc"}"#),
            ("hit", appleHitTestBody(0, scroll: true), "{\"value\":" + viewport + "}"),
            ("recheck", appleHitTestBody(0, scroll: false), "{\"value\":" + viewport + "}"),
            ("viewport", "x: innerWidth / 2", viewport),
            ("ready", "document.readyState ===", #"{"value":true}"#),
            ("title", "document.title", #"{"value":"Form"}"#),
            ("requests", "performance.getEntries()", #"{"value":[["document",200,5,10,"http://127.0.0.1/form"]]}"#),
            ("names", "document.cookie.split", #"{"value":["lang"]}"#),
            ("cookies", "document.cookie", #"{"value":"lang=en"}"#)
        ]
        guard let match = examples.first(where: { source.contains($0.1) }) else {
            Issue.record("Unexpected script: \(source.suffix(160))")
            throw BrowserError(.browser, "Unexpected script")
        }
        log.append("javascript \(seconds) " + match.0)
        return match.2
    }
    func acquire(_ resource: String, by caller: BrowserCaller, purpose: String, seconds: Double) -> Double {
        log.append("queue \(resource) \(purpose) \(seconds)")
        return 0
    }
    func release(_ resource: String, by session: String) { log.append("release \(resource)") }
    func waiting(behind session: String) -> [CoordinationWait] { [] }
    func resource(_ args: [String: Any]) -> String { "browser:fixture" }
    func engine(action: String, args: [String: Any]) throws -> BrowserEngine {
        log.append(try jsonText(args.filter { ["backend", "engine", "session", "presentation", "profile", "browser"].contains($0.key) }))
        if let browser = args.str("browser") {
            let apple = AppleEventsEngine(browser: try AppleBrowser.resolve(browser), channel: self, desktop: self)
            if ["click", "fill", "key"].contains(action) { _ = try apple.pageData(textLimit: 123) }
            return apple
        }
        return CDPEngine(self)
    }
    var currentGeneration: String?
    func generation(_ args: [String: Any]) -> String? { currentGeneration }
    func pageRef(_ args: [String: Any], generation: String?, document: String) -> String? {
        generation.map { "chromium/default/g" + $0 + "/" + document }
    }
    func checkRef(_ ref: String, generation: String?, document: String?, args: [String: Any]) {
        log.append("check \(ref) \(document ?? "scope")")
    }
    func finished(action: String, args: [String: Any]) { log.append("finished " + action) }
    func label(_ args: [String: Any]) -> String? { nil }
    func quitText(_ args: [String: Any]) -> String { "Closed." }
}

extension Trace: AppleDesktop {
    func pid(of bundleID: String) -> pid_t? { 42 }
    func locate(pid: pid_t, page: PageViewport) -> ScreenTarget {
        log.append("locate " + page.url)
        let area = CGRect(x: 0, y: 0, width: 800, height: 600)
        return ScreenTarget(pid: pid, window: area, windowNumber: 7, webArea: area)
    }
    func isMainWindow(_ target: ScreenTarget) -> Bool { true }
    func focusedWindowIsTarget(_ target: ScreenTarget) -> Bool? { true }
    func bringForward(_ target: ScreenTarget, at point: CGPoint) -> Bool { log.append("front"); return false }
    func move(to point: CGPoint) { log.append("move \(point.x) \(point.y)") }
    func click(at point: CGPoint, in target: ScreenTarget) { log.append("click \(point.x) \(point.y)") }
    func checkTyping(_ text: String) {}
    func focusedTextSelection(pid: pid_t) -> TextSelection? { nil }
    func selectFocusedText(pid: pid_t) -> Bool { false }
    func key(_ combination: String, pid: pid_t) { log.append("key " + combination) }
    func type(_ text: String, pid: pid_t, before: () throws -> Void) rethrows {
        try before()
        log.append("type " + text)
    }
    func capture(_ target: ScreenTarget) -> String? { log.append("capture"); return "/9j/2Q==" }
}

@Test func browserOldCalls() throws {
    let calls = try probes.flatMap { probe -> [[String: Any]] in
        var args = try #require(JSONSerialization.jsonObject(with: Data(probe.utf8)) as? [String: Any])
        let action = try #require(args.str("action"))
        if BackendWrites.contains(action) || action == "select" { args["wait"] = 9 }
        if args.bool("read") == true { args["tree"] = "full"; args["text_limit"] = 123 }
        if args["engine"] == nil {
            args["backend"] = "chromium"
            args["session"] = "work"
            args["profile"] = "private"
            args["presentation"] = "offscreen"
        }
        guard args["backend"] != nil, !["quit", "tabs", "response_body"].contains(action), args["text"] as? String != "" else {
            return [args]
        }
        var apple = args.filter { !["backend", "session", "profile", "presentation", "ref"].contains($0.key) }
        apple["engine"] = "apple_events"
        apple["browser"] = "org.invalid.BrowserFixture"
        if apple["tab"] != nil { apple["tab"] = "1.1" }
        if apple["element"] != nil { apple["element"] = 0 }
        return [args, apple]
    }
    // F3. Replay a read of each kind with the old wait option and require the same effects and result.
    let reads = ["tabs", "response_body", "page", "wait", "screenshot", "network", "cookies"]
    let budgeted = try reads.map { name in
        var read = try #require(calls.first { $0.str("action") == name })
        read["wait"] = 9
        return read
    }
    func record(_ args: [String: Any]) throws -> String {
        let trace = Trace()
        let name = try resolvedEngineName(args)
        let tool = BrowserTool(home: BrowserHome(folder: URL(fileURLWithPath: "/nonexistent")), hosted: [name: trace])
        let id = SessionIdentity(agent: "fixture", session: "case", project: "", pid: 1, processStart: nil)
        let session = BrowserSession(identity: id, tool: tool, coordination: trace)
        let result = mcpBrowserCall(args, session.call)
        try #require(result["isError"] == nil, "\(args) \(result)")
        return try jsonText(["call": args, "effects": trace.log, "result": result])
    }
    let text = try (calls.map(record) + defaultCalls() + budgeted.map(record)).joined(separator: "\n") + "\n"
    if let dir = ProcessInfo.processInfo.environment["RECORD_5B"] {
        try text.write(toFile: dir + "/5b-old-calls.jsonl", atomically: true, encoding: .utf8)
    } else {
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../scripts/checks/5b-old-calls.jsonl")
        #expect(try String(contentsOf: path, encoding: .utf8) == text)
    }
}

/// Keep the session and its last read alive, so an omitted ref is checked against that document.
private func defaultCalls() throws -> [String] {
    let trace = Trace()
    trace.currentGeneration = "1"
    let name = try resolvedEngineName(["backend": "chromium"])
    let tool = BrowserTool(home: BrowserHome(folder: URL(fileURLWithPath: "/nonexistent")), hosted: [name: trace])
    let id = SessionIdentity(agent: "fixture", session: "case", project: "", pid: 1, processStart: nil)
    let session = BrowserSession(identity: id, tool: tool, coordination: trace)
    return try ["page", "page", "click", "wait", "network"].map { action in
        trace.log.removeAll()
        var args: [String: Any] = ["action": action, "backend": "chromium"]
        if action == "click" { args["element"] = 2 }
        let result = mcpBrowserCall(args, session.call)
        try #require(result["isError"] == nil, "\(args) \(result)")
        return try jsonText(["call": args, "effects": trace.log, "result": result])
    }
}

@Test("browser-R13 error") func negativePageLimitNeverEntersQueue() {
    let trace = Trace()
    let tool = BrowserTool(home: BrowserHome(folder: URL(fileURLWithPath: "/nonexistent")), hosted: ["devtools": trace])
    let id = SessionIdentity(agent: "fixture", session: "case", project: "", pid: 1, processStart: nil)
    let session = BrowserSession(identity: id, tool: tool, coordination: trace)
    let reply = session.call(["engine": "devtools", "action": "key", "key": "a", "read": true, "text_limit": -1])
    #expect(reply.bool("isError") == true)
    #expect(reply.dicts("content")?.first?.str("text")?.contains("0 or greater") == true)
    #expect(trace.log.isEmpty)
}

@Test("browser-hidden-cookies-scope result") func cookieNamesOnEachNewEngine() throws {
    let home = BrowserHome(folder: URL(fileURLWithPath: "/nonexistent"))
    for engine in ["chromium", "webkit", "devtools", "extension", "apple_events"] {
        let trace = Trace()
        let name = ["chromium", "webkit"].contains(engine) ? backendEngineName(engine) : engine
        let tool = BrowserTool(home: home, hosted: [name: trace], list: .new)
        var args = ["engine": engine, "action": "cookies"]
        if engine == "apple_events" { args["browser"] = "test.invalid.Fixture" }
        let reply = try tool.call(args).text
        #expect(reply.contains("lang") && reply.contains("values hidden"))
        #expect(!reply.contains("lang=en"))
        // Only the page itself answers here, and a page never sees such a cookie.
        #expect(reply.contains("no HttpOnly") == (engine == "apple_events"), "\(engine): \(reply)")
    }
}
