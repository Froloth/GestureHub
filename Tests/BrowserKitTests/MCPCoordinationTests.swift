import Foundation
import Testing
@testable import BrowserKit

/// The `browser` tool of mac-pilot main (mac-cu 3.0.0) main.swift: mac-cu 2.3.0 without `verify`.
private let macCUActions = ["tabs", "open", "navigate", "select_tab", "close_tab", "back", "forward", "reload", "page", "click", "fill",
                            "key", "wait", "js", "screenshot", "network", "response_body", "console", "cookies", "quit"]
private let macCUProperties: Set = ["action", "engine", "url", "text", "browser", "tab", "element", "key", "code", "selector", "seconds",
                                    "text_limit", "filter", "limit", "request_id", "read", "tree", "wait"]
/// What BrowserHub adds to it (owner decision, BH-7.4): one engine and the session of that engine; the agent browser
/// plan (AB-04) adds the independent `backend` and the `ref` of a page read. `console` is offered no more: the entries of
/// `help` say who has it.
private let addedProperties: Set = ["session", "backend", "ref"]
private let engines = ["apple_events", "extension", "devtools", "automated_chrome"]

private func identity(_ name: String, pid: Int32 = getpid()) -> SessionIdentity {
    SessionIdentity(agent: "Agent \(name)", session: name, project: "", pid: pid, processStart: processStartTime(pid))
}

@Suite struct ToolSchema {
    @Test func toolsListHasTheMacCUBrowserToolWithoutVerifyPlusAutomatedChrome() throws {
        let reply = try #require(mcpReply(["jsonrpc": "2.0", "id": 1, "method": "tools/list"], version: "t", help: { _ in [:] }) { _ in [:] })
        let tools = try #require((reply["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        #expect(tools.map { $0["name"] as? String } == ["browser", "help"])
        let schema = try #require(tools[0]["inputSchema"] as? [String: Any])
        let props = try #require(schema["properties"] as? [String: [String: Any]])
        #expect(Set(props.keys) == macCUProperties.union(addedProperties))
        #expect(props["action"]?["enum"] as? [String] == macCUActions.filter { $0 != "console" })
        #expect(props["engine"]?["enum"] as? [String] == engines)
        #expect(props["backend"]?["enum"] as? [String] == ["chromium", "webkit"])
        let description = try #require(tools[0]["description"] as? String)
        #expect(description.contains("automated_chrome: headless per session"))
        #expect(!description.contains("HeadlessChrome"))
        #expect(schema["required"] as? [String] == ["action"])
    }

    @Test func initializeHasShortInstructionsAndUnknownToolsAreErrors() throws {
        let initialize = try #require(mcpReply(["jsonrpc": "2.0", "id": 1, "method": "initialize", "params": ["protocolVersion": "2025-06-18"]], version: "t", help: { _ in [:] }) { _ in [:] })
        let instructions = try #require((initialize["result"] as? [String: Any])?["instructions"] as? String)
        #expect(!instructions.isEmpty && instructions.count <= 440)
        let call = try #require(mcpReply(["jsonrpc": "2.0", "id": 2, "method": "tools/call", "params": ["name": "act"]], version: "t", help: { _ in [:] }) { _ in [:] })
        #expect((call["result"] as? [String: Any])?["isError"] as? Bool == true)
        #expect(mcpReply(["jsonrpc": "2.0", "method": "notifications/initialized"], version: "t", help: { _ in [:] }) { _ in [:] } == nil)
    }

    @Test func initializeInstructionsFollowTheLauncherDefault() throws {
        func instructions(_ choice: String?) throws -> String {
            let environment = choice.map { ["BROWSERHUB_DEFAULT_BACKEND": $0] } ?? [:]
            let reply = try #require(mcpReply(["jsonrpc": "2.0", "id": 1, "method": "initialize"], version: "t", environment: environment, help: { _ in [:] }) { _ in [:] })
            return try #require((reply["result"] as? [String: Any])?["instructions"] as? String)
        }
        #expect(try instructions(nil) == serverInstructions, "without a launcher the legacy text stays")
        #expect(try instructions("bogus") == serverInstructions)
        #expect(serverInstructions.contains("apple_events (user's Chrome/Safari; default)"))
        #expect(try instructions("chromium").contains("Default backend chromium"))
        #expect(try instructions("webkit").contains("Default backend webkit"))
        #expect(try instructions("required").contains("calls without one are refused"))
        for choice in ["chromium", "webkit", "required"] {
            let text = try instructions(choice)
            #expect(!text.contains("visibly automated"))
            #expect(text.hasPrefix("Call help") && text.count <= 440 && !text.contains("; default)"), "\(choice)")
            #expect(text.hasSuffix("Hand CAPTCHAs and human checks to the user."))
        }
    }
}

@Suite struct Queue {
    @Test func waitersGetTheEngineInArrivalOrderAndAreNamedToTheHolder() throws {
        let queue = QueueCoordination(), order = NSLock()
        var acquired: [String] = []
        _ = try queue.acquire("browser:devtools", by: identity("x"), purpose: "click", seconds: 1)
        let group = DispatchGroup()
        for (i, name) in ["b", "c"].enumerated() {
            group.enter()
            Thread.detachNewThread {
                usleep(useconds_t(50_000 * (i + 1)))
                _ = try? queue.acquire("browser:devtools", by: identity(name), purpose: "click", seconds: 5)
                order.withLock { acquired.append(name) }
                usleep(50_000)
                queue.release("browser:devtools", by: name)
                group.leave()
            }
        }
        usleep(300_000)
        #expect(queue.waiting(behind: "x").map { "\($0.waiter.session)#\($0.position)" } == ["b#1", "c#2"])
        queue.release("browser:devtools", by: "x")
        group.wait()
        #expect(acquired == ["b", "c"])
    }

    @Test func aWaitThatRunsOutIsBusyAndLeavesTheQueue() throws {
        let queue = QueueCoordination()
        _ = try queue.acquire("browser:devtools", by: identity("x"), purpose: "click", seconds: 0)
        do { _ = try queue.acquire("browser:devtools", by: identity("y"), purpose: "fill", seconds: 0.2); Issue.record("expected busy") }
        catch let error as BrowserError {
            #expect(error.kind == .busy)
            #expect(error.message.contains("Agent x"))
        }
        #expect(queue.waiting(behind: "x").isEmpty)
    }

    @Test func aHolderWhoseProcessDiedIsReplacedWithoutWaitingForItsTimeout() throws {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sleep"); child.arguments = ["30"]
        try child.run()
        let queue = QueueCoordination()
        _ = try queue.acquire("browser:devtools", by: identity("gone", pid: child.processIdentifier), purpose: "click", seconds: 0)
        child.terminate(); child.waitUntilExit()
        let waited = try queue.acquire("browser:devtools", by: identity("next"), purpose: "click", seconds: 5)
        #expect(waited < 1)
    }

    @Test func releaseAllFreesAClosedConnection() throws {
        let queue = QueueCoordination()
        _ = try queue.acquire("browser:devtools", by: identity("x"), purpose: "click", seconds: 0)
        queue.releaseAll("x")
        #expect(queue.snapshot().holders.isEmpty)
    }
}

/// Coordination whose state the test sets, recording what the session asks of it.
private final class FakeCoordination: BrowserCoordination {
    var calls: [String] = [], waiters: [CoordinationWait] = []
    func acquire(_ resource: String, by caller: BrowserCaller, purpose: String, seconds: Double) throws -> Double {
        calls.append("acquire \(resource) \(purpose) \(seconds)"); return 1.234
    }
    func release(_ resource: String, by session: String) { calls.append("release \(resource)") }
    func waiting(behind session: String) -> [CoordinationWait] { calls.append("waiting"); return waiters }
}

@Suite struct SessionResults {
    private func session(_ coordination: FakeCoordination) -> BrowserSession {
        let home = BrowserHome(folder: URL(fileURLWithPath: "/nonexistent"))
        let tool = BrowserTool(devTools: DevToolsEngines(home: home), extensions: ExtensionEngines(home: home))
        return BrowserSession(identity: identity("me"), tool: tool, coordination: coordination)
    }

    @Test func readActionsDoNotWait() {
        let c = FakeCoordination()
        _ = session(c).call(["action": "page", "engine": "extension"])
        #expect(!c.calls.contains { $0.hasPrefix("acquire") })
    }

    @Test func writeActionsHoldTheEngineAndTellTheHolderWhoWaits() throws {
        let c = FakeCoordination()
        c.waiters = [CoordinationWait(resource: "browser:extension", waiter: identity("other"), position: 1)]
        let result = session(c).call(["action": "click", "engine": "extension", "element": 1, "wait": 120])
        #expect(c.calls == ["acquire browser:extension click 120.0", "waiting", "release browser:extension"])
        let info = try #require(result["structuredContent"] as? [String: Any])
        let coordination = try #require(info["coordination"] as? [String: Any])
        #expect((coordination["waiting"] as? [[String: Any]])?.first?["session"] as? String == "other")
        #expect(coordination["waited_seconds"] as? Double == 1.23)
        let text = try #require((result["content"] as? [[String: Any]])?.first?["text"] as? String)
        #expect(text.hasSuffix("Coordination: Agent other waiting for Browser engine extension."))
        #expect(info["kind"] as? String == "unsupported", "the extension engine is refused with a clear message")
    }

    @Test func verifyIsRefused() {
        let result = session(FakeCoordination()).call(["action": "click", "engine": "devtools", "element": 1, "verify": [:]])
        #expect(result["isError"] as? Bool == true)
        #expect((result["structuredContent"] as? [String: Any])?["kind"] as? String == "unsupported")
    }
}

/// An engine a daemon extension adds, answering every call with a fixed result.
private final class FakeHostedEngine: HostedEngine {
    var calls: [String] = [], gate: BrowserError?
    func resource(_ args: [String: Any]) -> String { "browser:hosted/" + (args["session"] as? String ?? "default") }
    func engine(action: String, args: [String: Any]) throws -> BrowserEngine { calls.append("engine \(action)"); return FakePageEngine() }
    func finished(action: String, args: [String: Any]) throws {
        calls.append("finished \(action)")
        if let gate { throw gate }
    }
    func label(_ args: [String: Any]) -> String? { "hosted label" }
    func quitText(_ args: [String: Any]) -> String { "Closed the hosted session." }
}

private final class FakePageEngine: BrowserEngine {
    var appName: String { "Fake" }
    var pid: pid_t? { nil }
    func evaluate(_ expression: String) throws -> Any? { nil }
    func tabs() throws -> String { "Tabs: t1" }
    func nav(_ action: String, _ argument: String) throws {}
    func click(_ element: Int) throws -> String { "Clicked \(element)." }
    func fill(_ element: Int, _ text: String) throws -> String { "Filled \(element)." }
    func press(_ combination: String) throws -> String { "Pressed." }
    func screenshot() throws -> String? { nil }
    func network(filter: String?, limit: Int) throws -> String { "" }
    func responseBody(_ requestID: String) throws -> String { "" }
    func console(limit: Int) throws -> String { "" }
    func cookies() throws -> String { "" }
    func quit() throws {}
    func pageData(textLimit: Int) throws -> [String: Any] { [:] }
}

@Suite struct HostedEngines {
    private func session(_ coordination: FakeCoordination, _ engine: FakeHostedEngine) -> BrowserSession {
        BrowserSession(identity: identity("me"), tool: BrowserTool(home: BrowserHome(folder: URL(fileURLWithPath: "/nonexistent")),
                                                                   hosted: ["automated_chrome": engine]),
                       coordination: coordination)
    }

    private func text(_ result: [String: Any]) -> String? { (result["content"] as? [[String: Any]])?.first?["text"] as? String }

    private func expectBeforeQueue(_ arguments: [String: Any], message: String) {
        let queue = FakeCoordination(), engine = FakeHostedEngine()
        let routes = engines + ["backend:chromium", "backend:webkit"]
        let hosted = Dictionary(uniqueKeysWithValues: routes.map { ($0, engine as HostedEngine) })
        let tool = BrowserTool(home: BrowserHome(folder: URL(fileURLWithPath: "/nonexistent")), hosted: hosted)
        let caller = BrowserSession(identity: identity("me"), tool: tool, coordination: queue)
        for name in routes {
            var args = arguments
            if name.hasPrefix("backend:") { args["backend"] = String(name.dropFirst(8)) }
            else { args["engine"] = name }
            let result = caller.call(args)
            #expect(result["isError"] as? Bool == true)
            #expect(text(result)?.contains(message) == true)
            #expect((result["structuredContent"] as? [String: Any])?["code"] as? String == "invalid_arguments")
        }
        #expect(queue.calls.isEmpty)
        #expect(engine.calls.isEmpty)
    }

    @Test("browser-silent-limit error") func rejectInvalidNetworkLimitsBeforeDispatch() {
        for limit in [0, -1, 501] {
            expectBeforeQueue(["action": "network", "limit": limit], message: "1 to 500")
        }
        for limit in [1, 500] {
            let engine = FakeHostedEngine()
            _ = session(FakeCoordination(), engine).call(["action": "network", "limit": limit, "engine": "automated_chrome"])
            #expect(engine.calls == ["engine network", "finished network"])
        }
    }

    @Test("browser-silent-fill-clears error") func fillNeedsExplicitStringBeforeDispatch() {
        expectBeforeQueue(["action": "fill", "element": 1, "txt": "word"], message: "text")
        for value in [12, NSNull(), false, ["text"]] as [Any] {
            expectBeforeQueue(["action": "fill", "element": 1, "text": value], message: "text")
        }
        for value in ["", "123"] {
            let engine = FakeHostedEngine()
            _ = session(FakeCoordination(), engine).call(["action": "fill", "element": 1, "text": value, "engine": "automated_chrome"])
            #expect(engine.calls == ["engine fill", "finished fill"])
        }
    }

    @Test func aWriteTakesTheResourceTheEngineNamesAndTheResultCarriesItsLabel() throws {
        let (c, engine) = (FakeCoordination(), FakeHostedEngine())
        let result = session(c, engine).call(["action": "click", "engine": "automated_chrome", "session": "work", "element": 3])
        #expect(c.calls == ["acquire browser:hosted/work click 15.0", "waiting", "release browser:hosted/work"])
        #expect(engine.calls == ["engine click", "finished click"])
        #expect(text(result) == "hosted label\nClicked 3.")
    }

    @Test func aGateAfterTheActionIsAPartialResultThatKeepsWhatHappened() throws {
        let (c, engine) = (FakeCoordination(), FakeHostedEngine())
        engine.gate = BrowserError(.refused, "A person must solve the check on this page.")
        let result = session(c, engine).call(["action": "click", "engine": "automated_chrome", "element": 3])
        #expect(result["isError"] as? Bool == true)
        let info = try #require(result["structuredContent"] as? [String: Any])
        #expect(info["effect"] as? String == "partial")
        #expect(info["sent"] as? [String] == ["click"])
        #expect(text(result) == "Clicked 3.\n\nA person must solve the check on this page.")
    }

    @Test func quitUsesTheEnginesText() {
        let result = session(FakeCoordination(), FakeHostedEngine()).call(["action": "quit", "engine": "automated_chrome"])
        #expect(text(result) == "hosted label\nClosed the hosted session.")
    }

    @Test func automatedChromeOutsideTheDaemonIsRefusedClearly() {
        let tool = BrowserTool(home: BrowserHome(folder: URL(fileURLWithPath: "/nonexistent")))
        #expect(throws: BrowserError.self) { try tool.call(["action": "tabs", "engine": "automated_chrome"]) }
    }
}

private final class ApprovalProbe: BrowserHost {
    var approvals: [String] = []
    var deny = true
    func approve(engine: String, bundleID: String?) throws {
        approvals.append(engine + "/" + (bundleID ?? "-"))
        if deny { throw BrowserError(.refused, "test refusal") }
    }
}

@Test func approvalPrecedesPersonalBrowserReadsAndSkipsManagedEngines() throws {
    var owner: ApprovalProbe? = ApprovalProbe()
    let fake = FakeHostedEngine()
    let home = BrowserHome(folder: URL(fileURLWithPath: "/nonexistent"))
    let tool = BrowserTool(home: home, hosted: ["backend:chromium": fake, "backend:webkit": fake,
        "automated_chrome": fake, "apple_events": fake, "devtools": fake, "extension": fake], host: owner)
    let session = BrowserSession(identity: identity("approved"), tool: tool, coordination: FakeCoordination())
    let probes = [
        ["engine": "apple_events", "browser": "test.invalid.Browser"], ["engine": "devtools"], ["engine": "extension"]
    ]
    for probe in probes {
        let result = session.call(probe.merging(["action": "tabs"]) { $1 })
        #expect(result["isError"] as? Bool == true)
    }
    let asked = ["apple_events/test.invalid.Browser", "devtools/mac-cu.devtools", "extension/com.google.Chrome"]
    #expect(owner?.approvals == asked)
    #expect(fake.calls.isEmpty)
    // A managed engine has only its own browser. The person is never asked, also not without a name.
    for probe in [["backend": "chromium"], ["backend": "webkit"], ["engine": "automated_chrome"]] {
        _ = session.call(probe.merging(["action": "tabs"]) { $1 })
    }
    #expect(owner?.approvals == asked)
    #expect(!fake.calls.isEmpty)
    let before = fake.calls
    owner = nil
    #expect(throws: BrowserError.self) { try tool.call(["action": "tabs", "engine": "automated_chrome"]) }
    #expect(fake.calls == before)
}

@Test func browserSectionsFollowTheResolvedTarget() throws {
    let apple = AppleEventsEngines()
    let chrome = apple.section(for: try AppleBrowser.resolve("chrome").bundleID)
    #expect(chrome === apple.section(for: "com.google.chrome"))
    let safari = try AppleBrowser.resolve("safari")
    #expect(chrome !== apple.section(for: safari.bundleID))
    let home = BrowserHome(folder: URL(fileURLWithPath: "/nonexistent"))
    let dev = DevToolsEngines(home: home), extensionEngine = ExtensionEngines(home: home)
    #expect(dev.section !== extensionEngine.section)
    for engine in ["apple_events", "extension"] {
        let tool = BrowserTool(devTools: dev, extensions: extensionEngine, appleEvents: apple, hosted: ["apple_events": FakeHostedEngine(), "extension": FakeHostedEngine()])
        let waiting = DispatchSemaphore(value: 0), done = DispatchSemaphore(value: 0)
        tool.waitingForBrowser = { waiting.signal() }
        let session = BrowserSession(identity: identity("locked"), tool: tool, coordination: FakeCoordination())
        chrome.lock()
        Thread.detachNewThread {
            defer { done.signal() }
            _ = session.call(["engine": engine, "action": "tabs"])
        }
        let blocked = waiting.wait(timeout: .now() + 5) == .success
        let other = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            defer { other.signal() }
            let independent = BrowserTool(devTools: dev, extensions: extensionEngine, appleEvents: apple, hosted: ["apple_events": FakeHostedEngine(), "extension": FakeHostedEngine()])
            let caller = BrowserSession(identity: identity("separate"), tool: independent, coordination: FakeCoordination())
            _ = caller.call(["engine": "apple_events", "browser": "safari", "action": "tabs"])
        }
        let separate = other.wait(timeout: .now() + 5) == .success
        chrome.unlock()
        #expect(blocked && separate)
        #expect(done.wait(timeout: .now() + 5) == .success)
        if !separate { #expect(other.wait(timeout: .now() + 5) == .success) }
    }
}

@Test func aHostLostWhileWaitingCannotReachAnEngine() throws {
    let home = BrowserHome(folder: URL(fileURLWithPath: "/nonexistent"))
    var owner: ApprovalProbe? = ApprovalProbe()
    owner?.deny = false
    let fake = FakeHostedEngine(), apple = AppleEventsEngines()
    let tool = BrowserTool(devTools: DevToolsEngines(home: home), extensions: ExtensionEngines(home: home),
                           appleEvents: apple, hosted: ["apple_events": fake], host: owner)
    let session = BrowserSession(identity: identity("lost"), tool: tool, coordination: FakeCoordination())
    let section = apple.section(for: "test.invalid.Browser")
    let done = DispatchSemaphore(value: 0), waiting = DispatchSemaphore(value: 0)
    tool.waitingForBrowser = { waiting.signal() }
    section.lock()
    Thread.detachNewThread {
        defer { done.signal() }
        let reply = session.call(["engine": "apple_events", "browser": "test.invalid.Browser", "action": "tabs"])
        #expect(reply["isError"] as? Bool == true)
    }
    #expect(waiting.wait(timeout: .now() + 5) == .success)
    #expect(owner?.approvals.count == 1)
    owner = nil
    section.unlock()
    try #require(done.wait(timeout: .now() + 5) == .success)
    #expect(fake.calls.isEmpty)
}

@Test func capturesHaveDistinctPathsAndBrowsersHaveCanonicalIDs() throws {
    #expect(MacDesktop.captureFile() != MacDesktop.captureFile())
    #expect(try AppleBrowser.resolve("com.apple.safari").safari)
    #expect(try AppleBrowser.resolve("com.google.chrome").bundleID == "com.google.Chrome")
}

@Test("browser-hidden-wait-cap error, browser-silent-unknown-param error, browser-silent-tab error, browser-silent-wrong-type error, browser-silent-foreign-param error, browser-silent-clamp error")
func invalidCallsDoNotReachApprovalOrQueue() {
    let host = ApprovalProbe(), queue = FakeCoordination(), engine = FakeHostedEngine()
    let home = BrowserHome(folder: URL(fileURLWithPath: "/nonexistent"))
    for current in [false, true] {
        let tool = BrowserTool(home: home, hosted: ["devtools": engine], host: host, list: current ? .new : .browserHub)
        let caller = BrowserSession(identity: identity("fixture"), tool: tool, coordination: queue)
        let wait = current ? "queue_seconds" : "wait"
        var cases: [[String: Any]] = [
            // browser-silent-unknown-param, browser-silent-tab
            ["action": "tabs", "sesion": "x"], ["action": "page", "tab": "other"],
            // browser-silent-wrong-type
            ["action": "page", "text_limit": true], ["action": "network", "limit": "10"], ["action": "navigate", "url": 42],
            ["action": "key", "key": "a", "read": 1],
            // browser-silent-clamp, browser-hidden-wait-cap
            ["action": "key", "key": "a", wait: 121], ["action": "key", "key": "a", wait: -1],
            ["action": "wait", "seconds": 0.1], ["action": "wait", "seconds": 31],
            ["action": "page", "text_limit": -1], ["action": "fill", "element": 0],
            ["action": "fill", "element": 0, "option": "one", "text": "two"]
        ]
        if !current { cases.append(["action": "fill", "element": 0, "option": "one"]) }
        for args in cases {
            let result = caller.call(args.merging(["engine": "devtools"]) { $1 })
            #expect(result.dict("structuredContent")?.str("code") == "invalid_arguments", "\(args) \(result)")
        }
        // browser-silent-foreign-param
        let foreign = caller.call(["action": "page", "engine": "apple_events", "session": "x"])
        #expect(foreign.dicts("content")?.first?.str("text")?.contains("chromium") == true)
        if current {
            #expect(caller.call(["action": "page"]).bool("isError") == true)
            let hidden = caller.call(["engine": "webkit", "action": "key", "key": "Enter", "presentation": "offscreen"])
            #expect(hidden.dict("structuredContent")?.str("code") == "invalid_arguments")
        }
    }
    #expect(host.approvals.isEmpty)
    #expect(queue.calls.isEmpty)
    #expect(engine.calls.isEmpty)
}

@Test("browser-R12 error") func terminalControlChecksTypesAndEngine() throws {
    let base: [String: Any] = ["action": "control", "backend": "chromium", "_interface": "terminal"]
    for fields in [["op": "status", "force": true], ["op": "take", "force": true], ["op": "take", "headed": "true"],
                   ["op": "take", "headed": true, "backend": "webkit"], ["op": "take", "wait": "0"]] as [[String: Any]] {
        #expect(throws: BrowserError.self) { try BrowserCatalog.checked(base.merging(fields) { $1 }, on: .browserHub) }
    }
    for op in ["take", "release"] {
        let result = try BrowserCatalog.checked(base.merging(["op": op, "wait": 0]) { $1 }, on: .browserHub)
        #expect(result.dbl("wait") == 0)
    }
}

@Test func oldReadDefaultsAndUnusedOptions() throws {
    for args: [String: Any] in [["action": "page"], ["action": "tabs"], ["action": "control", "backend": "webkit", "op": "status"],
                               ["action": "capabilities", "backend": "chromium", "profile": "private"]] {
        let checked = try BrowserCatalog.checked(args.merging(["wait": 9]) { $1 }, on: .browserHub)
        #expect(checked["wait"] == nil && checked["profile"] == nil)
    }
    for field: [String: Any] in [["text_limit": 20], ["tree": "full"]] {
        let input: [String: Any] = ["action": "click", "element": 1]
        #expect(throws: BrowserError.self) { try BrowserCatalog.checked(input.merging(field) { $1 }, on: .browserHub) }
    }
    let failure = #expect(throws: BrowserError.self) { try BrowserCatalog.checked(["action": "quit"], on: .browserHub) }
    #expect(failure?.kind == .unsupported)
    #expect(failure?.message.contains("quit needs one of: backend chromium") == true)
}
