import ABCDP
@testable import ABChromium
import ABCore
@testable import ABDaemon
import ABProtocol
import Foundation
import Synchronization
import Testing

extension NavigationPolicyTests {
    @Test func checksBeforeAttachment() async throws {
        let hang: @Sendable (CDPCommand) -> [JSONValue]? = { $0.method == "Page.enable" ? [] : nil }
        try await Self.withBrowser(intercept: hang) { fixture, daemon, _, transport in
            fixture.destination.withLock { $0 = .denied }
            let error = await #expect(throws: ABError.self) {
                try await daemon.command(.pageSnapshot, ["session": "default"])
            }
            #expect(error?.code == .policyBlocked)
            fixture.extra.withLock { $0 = [["type": "page", "targetId": "other", "url": "https://allowed.test/"]] }
            _ = try await daemon.command(.tabSwitch, ["session": "default", "tab": "t2"])
            try await Self.takeOver(daemon)
            let status = try await daemon.sessions.controlStatus(of: .default, owner: .cli)
            #expect(status.liveGateChecked == false)
            #expect(transport.sentCommands.contains { $0.method == "Target.activateTarget" })
            #expect(!transport.sentCommands.contains { $0.method == "Target.attachToTarget" })
        }
    }

    @Test(arguments: ["mouseMove", "mouseDragMove"])
    func pointerSamplesOnlyCheckBefore(_ action: String) async throws {
        try await Self.withBrowser { _, daemon, browser, transport in
            try await Self.takeOver(daemon)
            _ = try await browser.activePage().dialogStatus()
            let start = transport.sentCommands.count
            _ = try await daemon.command(.controlHumanInput, [
                "session": "default", "owner": "cli", "action": .string(action), "x": 1, "y": 2
            ])
            let methods = transport.sentCommands.dropFirst(start).map(\.method)
            #expect(methods.filter { $0 == "Target.getTargets" }.count == 1)
            #expect(methods.contains("Input.dispatchMouseEvent"))
            let check = try #require(methods.firstIndex(of: "Target.getTargets"))
            let input = try #require(methods.firstIndex(of: "Input.dispatchMouseEvent"))
            #expect(check < input)
        }
    }

    @Test func openerSurvivesClose() async throws {
        try await Self.withBrowser(limited: false) { fixture, _, browser, _ in
            fixture.destination.withLock { $0 = .popup }
            let original = try await browser.tabs.list()
            #expect(original.last?.opener == .first)
            _ = try await browser.tabs.closeTab(.first)
            let remaining = try await browser.tabs.list()
            #expect(remaining.count == 1)
            #expect(remaining.first?.opener == .first)
        }
    }

    private static func replay(_ command: CDPCommand) -> [JSONValue]? {
        let event: JSONValue
        switch command.method {
        case "Runtime.enable":
            event = ["sessionId": "main", "method": "Runtime.consoleAPICalled", "params": [
                "type": "log", "args": [["type": "string", "value": "secret-runtime"]]
            ]]
        case "Log.enable":
            event = ["sessionId": "main", "method": "Log.entryAdded", "params": [
                "entry": ["level": "info", "source": "network", "text": "secret-log"]
            ]]
        default: return nil
        }
        return [event, ["id": .number(Double(command.id)), "result": [:]]]
    }

    @Test(arguments: [false, true])
    func replayUsesAttachedDocument(limited: Bool) async throws {
        try await Self.withBrowser(limited: limited, intercept: Self.replay) { fixture, daemon, browser, transport in
            fixture.renderer.withLock { $0 = "https://denied.test/" }
            _ = try await daemon.command(.consoleCapture, ["session": "default", "enabled": true])
            let page = try await browser.activePage()
            try await page.ensureAttached()
            let methods = transport.sentCommands.map(\.method)
            let frame = try #require(methods.firstIndex(of: "Page.getFrameTree"))
            let runtime = try #require(methods.firstIndex(of: "Runtime.enable"))
            let log = try #require(methods.firstIndex(of: "Log.enable"))
            #expect(frame < runtime && frame < log)
            let hub = await daemon.sessions.eventHub(for: .default)
            let filter = SessionEventFilter(kinds: [.consoleAdded])
            let deadline = ContinuousClock.now + .seconds(5)
            while await hub.events(filter, limit: nil).events.count < 2 && ContinuousClock.now < deadline {
                await Task.yield()
            }
            let events = await hub.events(filter, limit: nil).events
            #expect(events.compactMap(\.console?.text) == (limited ? ["", ""] : ["secret-runtime", "secret-log"]))
            try await Self.checkLogs(page, daemon: daemon, limited: limited)
        }
    }

    private static func checkLogs(_ page: BrowserPage, daemon: HostedDaemon, limited: Bool) async throws {
        await record("secret", on: page)
        await changeDocument(page)
        await record("public", on: page)
        let args: [String: JSONValue] = ["session": "default"]
        let console = try await daemon.command(.consoleList, args)
        let network = try await daemon.command(.networkList, args)
        let events = try await daemon.command(.eventsList, args)
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: path) }
        let har = try await daemon.command(.networkHar, ["session": "default", "path": .string(path.path)])
        #expect(har["entries"]?.intValue == (limited ? 1 : 2))
        let contents = try String(contentsOf: path, encoding: .utf8)
        let logs = try [console, network, events].map { value in
            let bytes = try JSONCoding.encode(value)
            return try #require(String(bytes: bytes, encoding: .utf8))
        }
        for text in logs + [contents] {
            #expect(text.contains("secret") == !limited)
            #expect(text.contains("public"))
        }
    }

    private static func record(_ label: String, on page: BrowserPage) async {
        await page.handleTelemetryEvent(CDPEvent(method: "Runtime.consoleAPICalled", params: [
            "args": [["type": "string", "value": .string(label)]]
        ]))
        await page.handleTelemetryEvent(CDPEvent(method: "Network.requestWillBeSent", params: [
            "requestId": .string(label), "request": ["url": .string("https://cdn.test/" + label)]
        ]))
        await page.handleTelemetryEvent(CDPEvent(method: "Network.loadingFinished", params: [
            "requestId": .string(label)
        ]))
    }

    private static func changeDocument(_ page: BrowserPage) async {
        await page.handleEvent(CDPEvent(method: "Page.frameNavigated", params: [
            "frame": ["id": "frame", "loaderId": "two", "url": "https://allowed.test/"]
        ], sessionId: "main"))
    }

    @Test func navigationDropsOldPicture() async throws {
        try await Self.withBrowser { _, _, browser, _ in
            let page = try await browser.activePage()
            _ = try await page.startScreencast()
            await page.handleEvent(CDPEvent(method: "Page.screencastFrame", params: [
                "sessionId": 1, "data": "iVBORw0KGgoAAAANSUhEUgAAAAEAAAAB"
            ], sessionId: "main"))
            #expect(await page.screencastStatus().frame != nil)
            await Self.changeDocument(page)
            #expect(await page.screencastStatus().frame == nil)
            #expect(await page.screencastStatus().active)
        }
    }
}
