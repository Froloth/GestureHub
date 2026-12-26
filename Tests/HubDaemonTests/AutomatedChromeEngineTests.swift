import ABChromium
import ABCore
import ABDaemon
import ABProtocol
import BrowserKit
import Foundation
import HubCatalog
import Synchronization
import Testing

@testable import HubDaemon

// The synchronous browser bridge waits on a detached task. Running every fake client at once can
// occupy the entire cooperative pool before those tasks get to run.
@Suite(.serialized) struct AutomatedChromeEngineTests {
    private func tool(_ backend: FakeBackend) -> (BrowserTool, AutomatedChromeEngine) {
        let engine = AutomatedChromeEngine(backend: backend)
        let home = BrowserHome(folder: URL(fileURLWithPath: "/nonexistent"))
        return (BrowserTool(home: home, hosted: ["automated_chrome": engine]), engine)
    }

    @Test("browser-R16 result: numbers") func aNewBrowserForgetsOnlyTheWorldOfItsSession() throws {
        let backend = FakeBackend(), work = try SessionID("work")
        let (tool, engine) = tool(backend)
        for session in ["default", "work"] {
            _ = try tool.call(["engine": "automated_chrome", "action": "js", "code": "1", "session": session])
        }
        #expect(engine.world(of: .default) != nil && engine.world(of: work) != nil)
        backend.browserChange.withLock { $0 }?.run(work)
        #expect(engine.world(of: .default) != nil && engine.world(of: work) == nil)
    }

    @Test("browser-R2 same result") func tabsOpensChromiumWithTheRequestedProfileAndPresentation() throws {
        let backend = FakeBackend()
        let route = ChromiumBackendRoute(
            chrome: AutomatedChromeEngine(backend: backend),
            environment: [BrowserLocator.environmentKey: "/usr/bin/true"], home: "/nonexistent")
        _ = try route.engine(action: "tabs", args: ["session": "work"]).tabs()
        let visible = try route.engine(
            action: "tabs", args: ["session": "shop", "profile": "named", "presentation": "visible"]
        )
        _ = try visible.tabs()
        let opened = backend.opened.withLock { $0 }
        #expect(opened == [
            ["session": "work", "profile": .string(ProfileChoice.sessionDefault("work").name)],
            ["session": "shop", "profile": "named", "headless": .bool(false)]
        ])
    }

    /// A client reads once for each browser that what it does there is lost at the end.
    @Test("browser-hidden-idle-close result, browser-false-persistent-profile result")
    func theFirstCallSaysThatAProfileIsTemporary() throws {
        let backend = FakeBackend(), (tool, _) = tool(backend)
        func text(_ session: String) throws -> String {
            try tool.call(["action": "tabs", "engine": "automated_chrome", "session": session]).text
        }
        func open(_ id: String, pid: Int, profile: JSONValue? = nil) -> JSONValue {
            .object(["id": .string(id), "browser": .object(["pid": .number(Double(pid))])]
                .merging(profile.map { ["profile": $0] } ?? [:]) { $1 })
        }
        backend.sessions.withLock { rows in
            rows = [open("free", pid: 41), open("named", pid: 42, profile: "shop"), open("connected", pid: 0)]
        }
        let first = try text("free")
        #expect(first.contains("temporary profile") && first.contains("also after its idle time"), "\(first)")
        #expect(try !text("free").contains("temporary profile"), "once for each browser")
        #expect(try !text("named").contains("temporary profile"))
        #expect(try !text("connected").contains("temporary profile"), "a connected browser is not ours")
        backend.sessions.withLock { $0 = [open("free", pid: 43)] }
        #expect(try text("free").contains("temporary profile"), "the next browser of that session")
    }

    /// No answer about the sessions is not the answer that none is open.
    @Test func aBackendThatDoesNotSayItsSessionsIsNotEmpty() throws {
        let backend = FakeBackend()
        let route = ChromiumBackendRoute(
            chrome: AutomatedChromeEngine(backend: backend), environment: [:], home: "/nonexistent")
        #expect(route.knownSessions()?.isEmpty == true)
        backend.sessions.withLock { $0 = [.object(["id": "shop"])] }
        backend.lease.withLock { $0 = LeaseEpoch(human: true, epoch: 1) }
        let row = try #require(route.knownSessions()?.first)
        #expect(row.session == "shop" && row.person == "terminal")
        backend.navigation.withLock { $0 = .failure(ABError(.engineError, "no answer")) }
        #expect(route.knownSessions() == nil)
        #expect(route.sessionRows().isEmpty)
    }

    @Test func eachSessionIsItsOwnQueueResource() {
        let engine = AutomatedChromeEngine()
        #expect(engine.resource([:]) == "browser:automated_chrome/default")
        #expect(engine.resource(["session": "work"]) == "browser:automated_chrome/work")
    }

    /// The list names the person as the lease does, and has no session whose browser crashed.
    @Test func theRowsNameTheOwnerAndLeaveOutACrashedSession() throws {
        let backend = FakeBackend()
        let route = ChromiumBackendRoute(
            chrome: AutomatedChromeEngine(backend: backend), environment: [:], home: "/nonexistent")
        backend.sessions.withLock { $0 = [["id": "work", "state": "running"], ["id": "dead", "state": "crashed"]] }
        #expect(route.sessionRows().map(\.session) == ["work"] && route.sessionRows().first?.person == nil)
        let known = try #require(route.knownSessions())
        #expect(known.map(\.session) == ["work", "dead"] && known.map(\.isCrashed) == [false, true])
        backend.lease.withLock { $0 = LeaseEpoch(human: true, epoch: 1, owner: "GestureHub") }
        #expect(route.sessionRows().map(\.person) == ["GestureHub"])
        #expect(route.sessionRows().map(\.asksForPerson) == [false])
        backend.lease.withLock { $0 = LeaseEpoch(human: false, epoch: 2); $0.asksForPerson = true }
        #expect(route.sessionRows().map(\.asksForPerson) == [true])
    }

    /// Without limits a script answers as before.
    @Test("browser-R4 same") func jsOpensTheSessionAndRunsOnlyInBrowserHubsIsolatedWorld() throws {
        let backend = FakeBackend()
        let (tool, _) = tool(backend)
        let result = try tool.call(["action": "js", "engine": "automated_chrome", "session": "work", "code": "6 * 7"])
        #expect(result.text.hasPrefix("automated_chrome session \"work\"\n"))
        #expect(result.text.hasSuffix("\n42"))
        let calls = backend.calls.withLock { $0 }
        #expect(calls.first == "open work")
        #expect(!calls.contains { $0.hasPrefix("admit") || $0.hasPrefix("gate") }, "a script read is not a page write")
        let contexts = backend.evaluated.withLock { $0 }.map { $0["contextId"]?.intValue }
        #expect(!contexts.isEmpty && contexts.allSatisfy { $0 == 7 })
    }

    /// A person takes the session while the script is prepared. It does not run, and the answer does not claim it.
    @Test("browser-R20 result: js") func aScriptNeverRunsAfterATakeover() {
        let backend = FakeBackend()
        backend.takeoverAfter.withLock { $0 = "Page.createIsolatedWorld" }
        let (tool, _) = tool(backend)
        let failure = #expect(throws: BrowserError.self) {
            try tool.call(["action": "js", "engine": "automated_chrome", "code": "document.body.remove()"])
        }
        #expect(failure?.code == "human_required")
        #expect(failure?.sent.isEmpty == true)
        #expect(backend.evaluated.withLock { $0 }.isEmpty)
    }

    @Test func theIsolatedWorldIsKeptBetweenCallsAndDroppedAfterNavigation() throws {
        let backend = FakeBackend()
        let (tool, engine) = tool(backend)
        _ = try tool.call(["action": "js", "engine": "automated_chrome", "code": "1"])
        _ = try tool.call(["action": "js", "engine": "automated_chrome", "code": "2"])
        let made = backend.calls.withLock { $0 }.filter { $0 == "cdp Page.createIsolatedWorld" }
        #expect(made.count == 1)
        let transport = AutomatedChromeTransport(owner: engine, backend: backend, session: .default, writes: false)
        #expect(transport.world != nil)
        try transport.nav("navigate", "https://example.com/")
        #expect(transport.world == nil)
    }

    @Test(arguments: ["open", "navigate", "reload", "back", "forward"])
    func interruptionInsideNavigation(_ action: String) throws {
        let backend = FakeBackend()
        let route = AutomatedChromeEngine(backend: backend)
        let home = BrowserHome(folder: URL(fileURLWithPath: "/nonexistent"))
        for current in [true, false] {
            let engine = current ? "chromium" : "automated_chrome"
            let key = current ? backendEngineName(engine) : engine
            let tool = BrowserTool(home: home, hosted: [key: route], list: current ? .new : .browserHub)
            var args = ["action": action, "engine": engine]
            if action == "open" || action == "navigate" { args["url"] = "https://example.test/" }
            backend.navigation.withLock { $0 = .failure(ABError(.timeout, "waiting in queue")) }
            let before = #expect(throws: BrowserError.self) { try tool.call(args) }
            #expect(before?.sent.isEmpty == true && before?.message.contains("Navigation sent") == false)
            for dialog in [false, true] {
                backend.navigation.withLock { result in
                    if dialog {
                        result = .success(["dialog": ["kind": "alert"]])
                    } else {
                        result = .failure(ABError(.timeout, "page load timed out", details: [
                            "sent": "navigation", "tabClosed": .bool(action == "open")
                        ]))
                    }
                }
                let message: String
                if current {
                    message = try tool.call(args).text
                } else {
                    let failure = #expect(throws: BrowserError.self) { try tool.call(args) }
                    #expect(failure?.sent == [action])
                    message = failure?.message ?? ""
                }
                #expect(message.contains("Navigation sent"))
                #expect(message.contains(dialog ? "alert" : "timed out"))
                #expect(message.contains("closed the new tab") == (!dialog && action == "open"))
            }
        }
    }

    @Test func navigationAndTabsRunAsRouterCommandsOfTheSession() throws {
        let tabs: JSONValue = .object(["tabs": .array([
            .object(["id": .string("t1"), "url": .string("https://a.test/"), "title": .string("A"), "active": .bool(false)]),
            .object(["id": .string("t2"), "url": .string("https://b.test/"), "title": .string("B"), "active": .bool(true)])
        ])])
        let backend = FakeBackend(tabs: tabs)
        let transport = AutomatedChromeTransport(
            owner: AutomatedChromeEngine(), backend: backend, session: try SessionID("work"), writes: false)
        for (action, argument) in [
            ("open", "https://n.test/"), ("navigate", "https://m.test/"), ("select_tab", "t2"), ("close_tab", "t1"),
            ("back", ""), ("forward", ""), ("reload", "")
        ] {
            try transport.nav(action, argument)
        }
        try transport.quit()
        #expect(backend.calls.withLock { $0 } == [
            "tab.new session=work url=https://n.test/", "page.open session=work url=https://m.test/",
            "tab.switch session=work tab=t2", "tab.close session=work tab=t1", "page.back session=work",
            "page.forward session=work", "page.reload session=work", "session.close session=work"
        ])
        #expect(try transport.tabs() == "Tabs (id, * = the tab BrowserHub works on):\nt1 A — https://a.test/\nt2 * B — https://b.test/")
    }

    @Test func pageWritesAreAdmittedCheckedAgainInTheQueueAndCheckedForAGate() throws {
        let backend = FakeBackend()
        let engine = AutomatedChromeEngine(backend: backend)
        let page = try engine.engine(action: "key", args: ["session": "work"])
        _ = try page.press("Enter")
        try engine.finished(action: "key", args: ["session": "work"])
        let calls = backend.calls.withLock { $0 }
        #expect(Array(calls.prefix(2)) == ["admit work", "open work"])
        #expect(calls.contains("cdp Input.dispatchKeyEvent leased"))
        #expect(calls.last == "gate work")
    }

    @Test func aPersonInControlRefusesAWriteBeforeAnyInput() {
        let backend = FakeBackend()
        backend.refusal.withLock { refusal in
            refusal = ABError(.humanRequired, "a person controls session work", hint: "wait for handback")
        }
        let engine = AutomatedChromeEngine(backend: backend)
        #expect {
            _ = try engine.engine(action: "click", args: ["session": "work"])
        } throws: { error in
            guard let refused = error as? BrowserError else { return false }
            return refused.kind == .refused && refused.message.contains("[human_required]")
                && refused.message.contains("hint: wait for handback")
        }
        #expect(!backend.calls.withLock { $0 }.contains { $0.hasPrefix("cdp Input") })
    }

    @Test func quitDoesNotOpenASessionFirst() throws {
        let backend = FakeBackend()
        let (tool, _) = tool(backend)
        let result = try tool.call(["action": "quit", "engine": "automated_chrome", "session": "work"])
        #expect(result.text.hasSuffix("Closed automated_chrome session \"work\"."))
        #expect(backend.calls.withLock { $0 } == ["session.close session=work"])
    }

    @Test func anInvalidSessionNameIsAnInvalidRequest() {
        #expect {
            _ = try AutomatedChromeEngine(backend: FakeBackend()).engine(action: "page", args: ["session": "../x"])
        } throws: { ($0 as? BrowserError)?.kind == .invalidRequest }
    }

    @Test func networkRowsCarryTheRequestIDForResponseBody() throws {
        let transport = AutomatedChromeTransport(
            owner: AutomatedChromeEngine(), backend: FakeBackend(), session: .default, writes: false)
        let rows = try transport.requests()
        #expect(rows.count == 1)
        #expect(
            rows[0]["id"] as? String == "r1" && rows[0]["status"] as? Int == 200
                && rows[0]["type"] as? String == "Document")
    }

    @Test func onlyCDPEnginesCommandsInAnIsolatedWorldAreSent() {
        let allowed: [(String, JSONValue)] = [
            ("Runtime.evaluate", .object(["expression": .string("1"), "contextId": .number(3)])),
            ("Input.dispatchMouseEvent", .object([:])), ("Page.captureScreenshot", .object([:]))
        ]
        for (method, params) in allowed {
            #expect(throws: Never.self) { try BrowserPage.validateHostedEngineCommand(method, params: params) }
        }
        let refused: [(String, JSONValue)] = [
            ("Runtime.evaluate", .object(["expression": .string("document.title")])), ("Runtime.enable", .object([:])),
            ("Page.addScriptToEvaluateOnNewDocument", .object([:])), ("Target.createTarget", .object([:]))
        ]
        for (method, params) in refused {
            #expect(throws: ABError.self) { try BrowserPage.validateHostedEngineCommand(method, params: params) }
        }
    }

    @Test func engineErrorsKeepTheirCodeAndHint() {
        let busy = browserError(ABError(.busy, "session work is busy", hint: "retry", retryable: true))
        #expect(busy.kind == .busy && busy.message == "session work is busy [busy]\nhint: retry")
        #expect(browserError(ABError(.sessionNotFound, "no session")).kind == .missingTab)
        #expect(browserError(ABError(.policyBlocked, "blocked")).kind == .refused)
        #expect(browserError(ABError(.browserCrashed, "gone")).kind == .browser)
    }
}

@Suite(.serialized) struct HostedPolicyTests {
    @Test("browser-R4 error: no-eval") func refusesScriptsBeforeEvaluating() throws {
        let backend = FakeBackend(policy: try PolicyEngine(PolicyConfig(allowEval: false)))
        let engine = AutomatedChromeEngine(backend: backend)
        let refusal = #expect(throws: BrowserError.self) {
            _ = try engine.engine(action: "js", args: [:]).runJS("1")
        }
        #expect(refusal?.code == "policy_blocked")
        let scripts = backend.evaluated.withLock { $0 }
        #expect(scripts.isEmpty)
    }

    @Test(arguments: [false, true])
    func sentClickSurvivesRefusal(ofRead: Bool) throws {
        let policy = try PolicyEngine(PolicyConfig(denyDomains: [ofRead ? "later.test" : "denied.test"]))
        let backend = FakeBackend(policy: policy)
        backend.denyFollowUp.withLock { $0 = ofRead }
        let engine = AutomatedChromeEngine(backend: backend)
        let home = BrowserHome(folder: URL(fileURLWithPath: "/nonexistent"))
        let tool = BrowserTool(home: home, hosted: ["automated_chrome": engine])
        let refusal = #expect(throws: BrowserError.self) {
            _ = try tool.call(["engine": "automated_chrome", "action": "click", "element": 1, "read": true])
        }
        #expect(refusal?.code == "policy_blocked")
        #expect(refusal?.sent == ["click"])
        #expect(refusal?.message.contains("clicked at (4, 7)") == true)
    }

    private func input(_ action: String, read: Bool = false) -> [String: Any] {
        var args: [String: Any] = ["engine": "automated_chrome", "action": action]
        switch action {
        case "js": args["code"] = read ? "1" : "secretScript()"
        case "key": args["key"] = "Enter"
        default:
            args["element"] = 1
            if action == "fill" { args["text"] = "x" }
        }
        if action != "js" && read { args["read"] = true }
        return args
    }

    @Test(arguments: ["key", "js", "click", "fill", "hit"], [true, false])
    func interruptedInputReportsDispatch(_ kind: String, blockedAfter: Bool) throws {
        let policy = try PolicyEngine(PolicyConfig(denyDomains: [blockedAfter ? "denied.test" : "later.test"]))
        let backend = FakeBackend(policy: policy)
        backend.interrupt.withLock { $0 = kind }
        let engine = AutomatedChromeEngine(backend: backend)
        let home = BrowserHome(folder: URL(fileURLWithPath: "/nonexistent"))
        let tool = BrowserTool(home: home, hosted: ["automated_chrome": engine])
        let action = kind == "hit" ? "click" : kind
        let failure = #expect(throws: BrowserError.self) {
            _ = try tool.call(input(action))
        }
        #expect(failure?.code == (kind == "js" && !blockedAfter ? "engine_error" : "policy_blocked"))
        #expect(failure?.sent == (kind == "hit" ? [] : [action]))
        if kind != "hit" { #expect(failure?.message.contains(kind == "js" ? "JavaScript" : kind) == true) }
        #expect(failure?.message.contains("secretScript") == false)
    }

    @Test("browser-R4 error: hosted", arguments: ["js", "click", "fill", "key"])
    func checksBeforeReturningOrReading(_ action: String) throws {
        let backend = FakeBackend(policy: try PolicyEngine(PolicyConfig(denyDomains: ["denied.test"])))
        let engine = AutomatedChromeEngine(backend: backend)
        let home = BrowserHome(folder: URL(fileURLWithPath: "/nonexistent"))
        let tool = BrowserTool(home: home, hosted: ["automated_chrome": engine])
        let refusal = #expect(throws: BrowserError.self) {
            _ = try tool.call(input(action, read: true))
        }
        #expect(refusal?.code == "policy_blocked")
        let calls = backend.calls.withLock { $0 }
        #expect(calls.last == "check default")
        #expect(calls.contains { $0.hasPrefix(action == "js" ? "cdp Runtime.evaluate" : "cdp Input.") })
    }
}
