import ABCDP
@testable import ABChromium
import ABCore
@testable import ABDaemon
import ABProtocol
import ABSystem
import Foundation
import Synchronization
import Testing

private extension SessionManager {
    func installFixture(_ browser: ChromiumBrowser, policy: PolicyEngine, queue: SessionCommandQueue) {
        let info = BrowserInfo(product: "fake", protocolVersion: "1", pid: 0, headless: true)
        sessions[.default] = Entry(
            info: SessionInfo(id: .default, state: .running, browser: info, policy: policy.config),
            browser: browser, queue: queue, lastUsed: .now, policy: policy)
        announce(.sessionOpened, session: .default, browser: browser)
    }
}

/// The summary stays on the old URL. Only the browser's next Target.getTargets sees the new document.
final class NavigationFixture: Sendable {
    enum Destination: Sendable { case allowed, denied, popup, blank, unrelated, existing, errorPage, beforeSwitch }
    let destination = Mutex(Destination.allowed)

    let renderer = Mutex("https://allowed.test/")
    let extra = Mutex<[JSONValue]>([])
    let redirectOn = Mutex("")
    let opensOnClick = Mutex(false)

    func reply(_ command: CDPCommand) -> [JSONValue] {
        if command.method == redirectOn.withLock({ $0 }) {
            destination.withLock { $0 = .denied }
        }
        if command.method == "Input.dispatchMouseEvent", opensOnClick.withLock({ $0 }) {
            destination.withLock { $0 = .popup }
        }
        switch command.method {
        case "Page.reload":
            return [
                ["id": .number(Double(command.id)), "result": [:]],
                ["method": "Page.loadEventFired", "sessionId": "main", "params": [:]]
            ]
        case "Target.attachToTarget" where command.params?["targetId"] == "popup":
            destination.withLock { if $0 == .beforeSwitch && redirectOn.withLock({ $0 }) == "popup" { $0 = .popup } }
        default: break
        }
        return response(command)
    }

    private func response(_ command: CDPCommand) -> [JSONValue] {
        let result: JSONValue
        switch command.method {
        case "Page.getNavigationHistory":
            result = ["currentIndex": 0, "entries": [["id": 1, "url": "https://denied.test/"]]]
        case "Target.createTarget":
            extra.withLock { $0.append(["type": "page", "targetId": "popup", "url": "https://allowed.test/"]) }
            result = ["targetId": "popup"]
        case "Page.captureScreenshot", "Page.printToPDF":
            result = ["data": "QUJD"]
        case "DOM.describeNode":
            result = ["node": ["backendNodeId": 12]]
        case "Runtime.callFunctionOn":
            result = ["result": ["value": "single"]]
        default:
            result = browserReply(command)
        }
        return [["id": .number(Double(command.id)), "result": result]]
    }

    private func browserReply(_ command: CDPCommand) -> JSONValue {
        let result: JSONValue
        switch command.method {
        case "Target.getTargets":
            result = targets()
        case "Target.attachToTarget":
            result = ["sessionId": command.params?["targetId"] ?? "main"]
        case "Target.activateTarget":
            activate()
            result = [:]
        case "Page.navigate":
            if command.params?["url"] == "https://allowed.test/" { destination.withLock { $0 = .allowed } }
            result = [:]
        case "Page.getFrameTree":
            let url = renderer.withLock { $0 }
            result = ["frameTree": ["frame": ["id": "frame", "loaderId": "one", "url": .string(url)]]]
        case "Page.createIsolatedWorld":
            result = ["executionContextId": 7]
        case "Runtime.evaluate":
            result = evaluate(command.params?["expression"]?.stringValue ?? "")
        case "Page.handleJavaScriptDialog":
            destination.withLock { $0 = .denied }
            result = [:]
        default:
            result = [:]
        }
        return result
    }

    private func activate() {
        destination.withLock { if $0 == .beforeSwitch { $0 = .popup } }
    }

    private func evaluate(_ expression: String) -> JSONValue {
        if expression.contains("document.querySelector") {
            return ["result": ["objectId": "input", "type": "object"]]
        }
        if expression.contains("document.title") {
            return ["result": ["type": "object", "value": ["url": "https://allowed.test/"]]]
        }
        if expression.contains("trigger()") {
            destination.withLock { if $0 == .allowed { $0 = .denied } }
            return ["result": ["type": "boolean", "value": true]]
        }
        let errorPage = destination.withLock { $0 == .errorPage }
        let url = errorPage ? "chrome-error://chromewebdata/" : "https://allowed.test/"
        return ["result": ["type": "string", "value": .string(url)]]
    }

    private func targets() -> JSONValue {
        let state = destination.withLock { $0 }
        let url = state == .denied ? "https://denied.test/" : "https://allowed.test/"
        var pages: [JSONValue] = [["type": "page", "targetId": "main", "url": .string(url)]]
        if state == .blank {
            pages.append(["type": "page", "targetId": "popup", "url": "", "openerId": "main"])
        } else if state == .unrelated {
            pages.append(["type": "page", "targetId": "popup", "url": "https://denied.test/"])
        } else if state == .beforeSwitch {
            pages.append(["type": "page", "targetId": "popup", "url": "https://allowed.test/"])
        } else if state == .popup || state == .existing {
            pages.append(["type": "page", "targetId": "popup", "url": "https://denied.test/", "openerId": "main"])
        }
        return ["targetInfos": .array(pages + extra.withLock { $0 })]
    }
}

@Suite struct NavigationPolicyTests {
    static func withBrowser(
        launched: Bool = false, limited: Bool = true,
        intercept: @escaping @Sendable (CDPCommand) -> [JSONValue]? = { _ in nil },
        _ body: (NavigationFixture, HostedDaemon, ChromiumBrowser, ScriptedTransport) async throws -> Void
    ) async throws {
        let fixture = NavigationFixture()
        let transport = ScriptedTransport { intercept($0) ?? fixture.reply($0) }
        defer { transport.finish() }
        let connection = CDPConnection(transport: transport)
        await connection.start()
        let version = BrowserVersion(product: "fake", protocolVersion: "1", userAgent: "fake")
        // A bounded, inert child exercises the process-owned branch. The transport stays scripted.
        let request = SpawnRequest(executable: "/bin/sleep", arguments: ["90"], environment: [:])
        let child = launched ? try ChildProcess(pid: ProcessSpawner.spawn(request)) : nil
        defer { child?.signal(Signals.kill) }
        let browser = ChromiumBrowser(
            connection: connection, process: child, version: version, headless: true, userDataDirectory: "")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = try AppPaths.resolve(environment: ["BROWSERHUB_HOME": root.path], userHome: root.path)
        // No test here starts a browser, also not when a rule fails.
        let configuration = try DaemonConfiguration(
            paths: paths, buildID: "test", environment: [BrowserLocator.environmentKey: "/nonexistent"])
        let daemon = try await HostedDaemon.start(configuration: configuration, shutdown: ShutdownRequest(), turns: nil)
        let policy = try PolicyEngine(PolicyConfig(allowDomains: limited ? ["allowed.test"] : []))
        await daemon.sessions.installFixture(browser, policy: policy, queue: SessionCommandQueue())
        do {
            try await body(fixture, daemon, browser, transport)
        } catch {
            child?.signal(Signals.kill)
            await daemon.stop()
            throw error
        }
        child?.signal(Signals.kill)
        await daemon.stop()
    }

    @Test("browser-R4 error: after a call", arguments: ["eval", "wait", "accept", "popup"])
    func deniedTargetIsBlanked(_ action: String) async throws {
        try await Self.withBrowser { fixture, daemon, browser, transport in
            let page = try await browser.activePage()
            if action == "accept" {
                _ = try await page.dialogStatus()
                let event = CDPEvent(method: "Page.javascriptDialogOpening", params: ["type": "confirm"])
                await page.handleDialogEvent(event)
            }
            let failure = await #expect(throws: ABError.self) {
                try await Self.act(action, on: daemon.router, fixture: fixture)
            }
            #expect(failure?.code == .policyBlocked)
            #expect(failure?.message.contains("denied.test") == true)
            let blank = transport.sentCommands.filter { $0.method == "Page.navigate" }
            #expect(blank.map(\.sessionId) == [action == "popup" ? "popup" : "main"])
            #expect(blank.first?.params?["url"] == "about:blank")
        }
    }

    @Test(arguments: ["switch", "attachedSwitch", "switchAfter", "lateRead", "snapshot", "human"])
    func refusalNeverNavigates(_ action: String) async throws {
        try await Self.withBrowser { fixture, daemon, browser, transport in
            _ = try await browser.activePage()
            if action == "attachedSwitch" {
                fixture.destination.withLock { $0 = .popup }
                _ = try await browser.tabs.page(for: TabID(number: 2)).dialogStatus()
            }
            if action == "human" { try await Self.takeOver(daemon) }
            let failure = await #expect(throws: ABError.self) {
                try await Self.act(action, on: daemon.router, fixture: fixture)
            }
            #expect(failure?.code == .policyBlocked)
            #expect(failure?.details?["url"] == "https://denied.test/")
            // The other tab is selected already when its page is refused. The answer says so.
            #expect(failure?.details?["sent"] == (action == "switchAfter" ? "navigation" : nil))
            #expect(!transport.sentCommands.contains { $0.method == "Page.navigate" })
            if action == "switch" || action == "attachedSwitch" {
                #expect(!transport.sentCommands.contains { $0.method == "Target.activateTarget" })
            }
        }
    }

    static func takeOver(_ daemon: HostedDaemon) async throws {
        try await daemon.sessions.control.update(.default) { lease throws(ABError) in
            _ = try lease.takeOver(owner: .cli, preTakeoverURL: "https://allowed.test/")
        }
    }

    @Test(arguments: ["eval", "wait", "click", "emptyPopup", "withoutOpener", "chromeError"])
    func leavesUnrelatedAndPendingTabsAlone(_ action: String) async throws {
        try await Self.withBrowser { fixture, daemon, _, transport in
            fixture.destination.withLock { $0 = action == "chromeError" ? .errorPage : .existing }
            if action == "emptyPopup" || action == "withoutOpener" { fixture.destination.withLock { $0 = .allowed } }
            try await Self.act(action == "chromeError" ? "eval" : action, on: daemon.router, fixture: fixture)
            #expect(!transport.sentCommands.contains { $0.method == "Page.navigate" })
        }
    }

    @Test func canLeaveDeniedPageAndListTabs() async throws {
        try await Self.withBrowser { fixture, daemon, _, transport in
            fixture.destination.withLock { $0 = .denied }
            for action in ["open", "navigate", "back", "forward", "reload", "tabs", "select_tab", "close_tab"] {
                _ = try await daemon.openIfNeeded(session: .default, action: action)
            }
            let tabs = try await daemon.command(.tabList, ["session": "default"])
            #expect(tabs["tabs"]?.arrayValue?.count == 1)
            _ = try await daemon.command(.pageOpen, ["session": "default", "url": "https://allowed.test/"])
            let sent = transport.sentCommands.filter { $0.method == "Page.navigate" }
            #expect(sent.map { $0.params?["url"] } == ["https://allowed.test/"])
        }
    }

    @Test(arguments: [false, true])
    func hostedCheckUsesOriginalPageAndLease(human: Bool) async throws {
        try await Self.withBrowser { fixture, daemon, _, transport in
            let mark = try await daemon.openIfNeeded(session: .default, action: "click")
            #expect(mark.policy.config.allowDomains == ["allowed.test"])
            if human { try await Self.takeOver(daemon) }
            fixture.destination.withLock { $0 = .denied }
            let failure = await #expect(throws: ABError.self) {
                try await daemon.checkAfterInteraction(session: .default, mark: mark)
            }
            #expect(failure?.code == (human ? .humanRequired : .policyBlocked))
            let sent = transport.sentCommands.filter { $0.method == "Page.navigate" }
            #expect(sent.count == (human ? 0 : 1))
            if !human { #expect(sent.first?.params?["url"] == "about:blank") }
        }
    }

    static func act(_ action: String, on router: Router, fixture: NavigationFixture) async throws {
        let request: RPCRequest
        switch action {
        case "eval":
            request = RPCRequest(id: 1, method: "page.eval", params: ["session": "default", "expression": "trigger()"])
        case "wait":
            request = RPCRequest(id: 1, method: "page.wait", params: ["session": "default", "fn": "trigger()"])
        case "accept":
            request = RPCRequest(id: 1, method: "dialog.accept", params: ["session": "default"])
        case "switch", "attachedSwitch", "switchAfter":
            fixture.destination.withLock { $0 = action == "switchAfter" ? .beforeSwitch : .popup }
            request = RPCRequest(id: 1, method: "tab.switch", params: ["session": "default", "tab": "t2"])
        case "snapshot", "human":
            fixture.destination.withLock { $0 = .denied }
            request = RPCRequest(id: 1, method: "page.snapshot", params: ["session": "default"])
        case "lateRead":
            fixture.destination.withLock { $0 = .denied }
            request = RPCRequest(id: 1, method: "dialog.status", params: ["session": "default"])
        default:
            _ = try await router.performAction(session: .default, tab: nil, timeout: .seconds(1)) { _ in
                fixture.destination.withLock { state in
                    if action == "popup" { state = .popup }
                    if action == "emptyPopup" { state = .blank }
                    if action == "withoutOpener" { state = .unrelated }
                }
                return ActionOutcome(
                    tab: "t1", url: "https://allowed.test/", generation: 1, navigated: false, domChanged: false)
            }
            return
        }
        var state = ConnectionState(greeted: true)
        _ = try await router.respond(to: request, connection: &state).response.get()
    }
}
