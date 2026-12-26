import AppKit
@testable import MacControl

/// The browsers of a test: one page behind the three real engines, which only lose their connections.
final class FakeBrowser {
    private let log: (String) -> Void
    private let apps: FakeMac
    private let debugger: Debugger
    private var last = ""
    private var time = 1000.0
    /// Element 4 is a field that can be edited. Element 5 is a menu with two values.
    private var field = "old"
    /// Two profiles of Chrome have the extension.
    var hasTwoProfiles = false
    /// The host of this profile answers with an error.
    var brokenProfile: String?
    /// The person pressed Cancel on the debugging bar of the tab.
    var isStopped = false
    var isReady = true
    /// Chrome answers each script except the one for the wait with this error.
    var scriptError: String? {
        didSet { debugger.scriptError = scriptError }
    }
    /// The connection to the separate Chrome ends while it does this.
    var lostMethod: String? {
        didSet { debugger.lostMethod = lostMethod }
    }
    /// How each script for AppleScript ends.
    var scriptFailure: BrowserHost.Failure?
    /// The windows of Chrome and Safari from front to back, by ID, and the tab that each one shows.
    var windows = [(id: "77", tab: 1)]
    /// What the person does after the next script that says which tab it is about.
    var afterQuestion: (() -> Void)?
    /// The tab of each script for a page, as `window ID.tab`.
    private(set) var pages: [String] = []
    /// How long each kind of message may take.
    private(set) var limits: [String: Int] = [:]
    /// Nothing was recorded since mac-cu connected to the tab.
    var hasRecords = true {
        didSet { debugger.hasRecords = hasRecords }
    }

    init(_ apps: FakeMac, log: @escaping (String) -> Void) {
        self.apps = apps
        self.log = log
        debugger = Debugger(log: log)
        debugger.script = { [weak self] in self?.script($0) }
    }

    /// A PID that no process has, for the window of the separate Chrome.
    private final class Debugger: FakeDebugger {
        private let log: (String) -> Void
        var script: (String) -> Any? = { _ in nil }
        private(set) var pid: pid_t? = 2_999_999
        var hasRecords = true
        var scriptError: String?
        var lostMethod: String?

        init(log: @escaping (String) -> Void) { self.log = log }

        func answer(_ method: String, _ params: [String: Any],
                    event: ([String: Any]) -> Void) throws -> [String: Any] {
            if method == lostMethod {
                event(["method": "Target.detachedFromTarget", "params": ["sessionId": "S"]])
                throw ToolError("\(method): no answer from the devtools Chrome.", target: .reached)
            }
            if method == "Runtime.evaluate", let scriptError { return ["error": ["message": scriptError]] }
            return ["result": result(method, params, event: event)]
        }

        private func result(_ method: String, _ params: [String: Any],
                            event: ([String: Any]) -> Void) -> [String: Any] {
            if method != "Runtime.evaluate" { log("devtools \(method) \(OldMacCall.json(params))") }
            switch method {
            case "Target.getTargets":
                let other = Self.tab("7A", "https://b.example/")
                return ["targetInfos": [Self.tab("6F1B2C", "https://example.com/"), other]]
            case "Target.createTarget": return ["targetId": "7A"]
            case "Target.attachToTarget": return ["sessionId": "S"]
            case "Network.enable": if hasRecords { Self.requests.forEach(event) }
            case "Runtime.enable" where hasRecords:
                event(Self.event("Runtime.consoleAPICalled", ["type": "log", "args": [["value": "a"]]]))
                event(Self.event("Runtime.consoleAPICalled", ["type": "warn", "args": [["value": "b"]]]))
            case "Browser.close": pid = nil
            case "Runtime.evaluate":
                let value = script(params["expression"] as? String ?? "")
                return ["result": ["value": value ?? NSNull()]]
            default: return DevToolsTab.answers[method] ?? [:]
            }
            return [:]
        }

        private static func tab(_ id: String, _ url: String) -> [String: Any] {
            ["targetId": id, "type": "page", "title": "T", "url": url]
        }

        private static func event(_ method: String, _ params: [String: Any]) -> [String: Any] {
            ["method": method, "sessionId": "S", "params": params]
        }

        private static let requests = [
            event("Network.requestWillBeSent", [
                "requestId": "9.1", "type": "Fetch", "request": ["method": "GET", "url": "https://example.com/api/user"]
            ]),
            event("Network.responseReceived", [
                "requestId": "9.1", "response": ["status": 200, "mimeType": "application/json"]
            ]),
            event("Network.requestWillBeSent", [
                "requestId": "9.2", "type": "Image", "request": ["method": "GET", "url": "https://example.com/a.png"]
            ])
        ]
    }

    // MARK: In the place of the connections

    var host: BrowserHost {
        var fake = BrowserHost()
        fake.script = { [self] bundle, source in
            guard scriptFailure == nil else { return ("", scriptFailure) }
            return apple(bundle, source)
        }
        fake.sockets = { [self] in
            (hasTwoProfiles ? ["work", "home"] : ["home"]).map { URL(fileURLWithPath: "/fake/\($0).sock") }
        }
        fake.exchange = { [self] socket, method, params, seconds in
            limits[method] = seconds
            if let brokenProfile, socket.lastPathComponent == brokenProfile + ".sock" {
                return ["error": "The host is refused."]
            }
            if let scriptError, params["method"] as? String == "Runtime.evaluate" { return ["error": scriptError] }
            guard isStopped, ["cdp", "log"].contains(method) else { return ["result": chrome(socket, method, params)] }
            return ["error": "The user stopped mac-cu in this tab (Cancel on the debugging bar)."]
        }
        fake.debugger = debugger
        fake.app = { [self] pid in apps.apps.first { $0.processIdentifier == pid } }
        fake.running = { [self] in apps.app($0) }
        fake.now = { [self] in time }
        fake.rest = { [self] in time += Double($0) / 1_000_000 }
        return fake
    }

    /// The answer of a browser. A script for a page finds its window by the ID first, and then names it `n`.
    private func apple(_ bundle: String, _ source: String) -> (String, BrowserHost.Failure?) {
        var body = source.split(separator: "\n").dropFirst(2).dropLast(2).map(String.init)
        if let text = FakePage.part(of: source, " as text) is \"", "\" then") {
            // As AppleScript: a quote or a backslash that is not escaped ends the text too early.
            guard !text.replacing(#/\\["\\]/#, with: "").contains(#/["\\]/#) else { return ("", ("syntax", -2741)) }
            let id = text.replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\\\", with: "\\")
            guard windows.contains(where: { $0.id == id }) else { return ("", ("closed", 9001)) }
            body = Array(body.dropFirst(5))
            if let tab = body.lazy.compactMap({ $0.firstMatch(of: #/tab (\d+) of window n/#) }).first {
                pages.append("\(id).\(tab.1)")
            }
            body = body.map { $0.replacingOccurrences(of: "window n", with: "window \(id)") }
        }
        if let quoted = FakePage.part(of: source, "eval(", "); return JSON.stringify({v:") {
            // Once for AppleScript, once for `eval`.
            let text = quoted.replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\\\", with: "\\")
            let data = try? JSONSerialization.jsonObject(with: Data("[\(text)]".utf8)) as? [String]
            return (OldMacCall.json(["v": script(data?.first ?? "?") ?? NSNull()]), nil)
        }
        guard !source.contains("repeat with w from") else {
            log("\(bundle) lists the tabs")
            return ("1.1\ttrue\tT\thttps://example.com/\n1.2\tfalse\tU\thttps://b.example/\n", nil)
        }
        log("\(bundle) " + body.joined(separator: "; "))
        let place = body.first?.firstMatch(of: #/^set k to id of window (\d+) as text$/#).flatMap { Int($0.1) }
        guard place != nil || body.last?.hasPrefix("(id of front window") == true else { return ("", nil) }
        defer {
            afterQuestion?()
            afterQuestion = nil
        }
        if let place { return (windows.indices.contains(place - 1) ? windows[place - 1].id : "", nil) }
        return (windows.first.map { "\($0.id) \($0.tab)" } ?? "", nil)
    }

    private func chrome(_ socket: URL, _ method: String, _ params: [String: Any]) -> Any {
        let profile = socket.deletingPathExtension().lastPathComponent
        if method == "cdp" {
            let name = params["method"] as? String ?? "", inner = params["params"] as? [String: Any] ?? [:]
            if name == "Runtime.evaluate" {
                return ["result": ["value": script(inner["expression"] as? String ?? "") ?? NSNull()]]
            }
            log("extension \(profile) \(name) \(OldMacCall.json(inner))")
            return DevToolsTab.answers[name] ?? [:]
        }
        log("extension \(profile) \(method) \(OldMacCall.json(params))")
        switch method {
        case "profile": return profile
        case "tabs":
            let other: [String: Any] = ["id": 5, "title": "U", "url": "https://b.example/"]
            return [["id": 123_456_789, "title": "T", "url": "https://example.com/", "current": true], other]
        case "log" where !hasRecords: return ["requests": [Any](), "console": [Any]()]
        case "log":
            let requests: [[String: Any]] = [
                ["id": "9.1", "method": "GET", "url": "https://example.com/api/user", "status": 200, "type": "Fetch"],
                ["id": "9.2", "method": "GET", "url": "https://example.com/a.png", "type": "Image"]
            ]
            return ["requests": requests, "console": ["log: a", "warn: b"]]
        default: return [:] as [String: Any]
        }
    }

    // MARK: The page

    private func script(_ text: String) -> Any? {
        let (name, value) = answer(text)
        // The wait for a page asks the same again and again.
        if name != last { log("script " + name) }
        last = name
        return value
    }

    private func answer(_ script: String) -> (name: String, value: Any?) {
        if script.contains("document.readyState === 'complete'") {
            guard let selector = FakePage.part(of: script, "querySelector(", ") &&") else {
                return ("asks whether the page is ready", isReady)
            }
            let value: Any = selector.contains("[") ? "SyntaxError" : !selector.contains("never")
            return ("asks for \(selector) on a ready page", value)
        }
        switch script {
        case "document.cookie": return ("reads the cookies", "a=b; c=d")
        case "window.__mcuLog || []": return ("reads the messages", ["log: a", "warn: b"])
        case _ where script.hasPrefix("performance.getEntries()"):
            return ("reads the requests", [["document", 200, 12, 300, "https://example.com/"],
                                           ["fetch", "", 3, 10, "https://example.com/api/user"]] as [[Any]])
        default: break
        }
        var (name, value) = FakePage.answer(script)
        if name.hasPrefix("sets the value of element 4 to ") {
            field = String(name.dropFirst("sets the value of element 4 to ".count))
        }
        if var page = value as? [String: Any], var elements = page["elements"] as? [String] {
            elements[4] = "4 input[text] \"Name\" value=\(field)"
            elements[5] = "5 select \"Size\" value=\"S\""
            page["elements"] = elements
            value = page
        }
        return (name, value)
    }
}
