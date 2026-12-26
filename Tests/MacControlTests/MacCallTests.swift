import AppKit
import HubInput
@testable import MacControl
import Testing

private final class PageFixture: BrowserEngine {
    override func evaluate(_: String) -> Any? {
        ["documentID": "tab", "text": String(repeating: "a", count: 200), "textHash": "fixed"]
    }
}

struct MacCallTests {
    @Test func pageOwnership() throws {
        let first = AgentSession()
        let second = AgentSession()
        let browser = PageFixture(appName: "fixture", call: MacCall(first))
        let original = try first.pages.response(browser, args: [:])
        let other = try second.pages.response(browser, args: [:])
        let changes = try first.pages.response(browser, args: [:])
        #expect(other == original)
        #expect(changes.contains("Text unchanged"))
    }

    @MainActor
    @Test func prelaunchKey() {
        let name = canonicalCoordinationAppKey("Calculator", running: [])
        let identifier = canonicalCoordinationAppKey("com.apple.calculator", running: [])
        #expect(name == identifier)
        #expect(name == "com.apple.calculator")
    }

    @Test func deliveryGuards() throws {
        let client = AgentSession()
        let other = AgentSession()
        let log = EventLog()
        let key = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 1, keyDown: true))
        let routes: [MacRoute] = [
            .background(202), .foreground(TestFocus(client, pid: 202)), .foreground(TestFocus(other, pid: 101))
        ]
        for route in routes {
            let call = MacCall(client, recorder: log.record)
            try call.bind(route)
            #expect(throws: ToolError.self) { try call.deliver(key, to: 101) }
            #expect(throws: ToolError.self) { try call.bind(.background(101)) }
            call.closeInput()
        }
        #expect(log.types.isEmpty)
    }

    @Test func cancellationAndClose() throws {
        let client = AgentSession()
        let routes: [MacRoute] = [.background(101), .foreground(TestFocus(client, pid: 101))]
        for route in routes {
            let log = EventLog()
            var cancelled = false
            let call = MacCall(client, isCancelled: { cancelled }, prepare: { _, _ in }, recorder: log.record)
            try call.bind(route)
            let key = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 1, keyDown: true))
            let button = try #require(CGEvent(
                mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: .zero, mouseButton: .left
            ))
            try call.deliver(key, to: 101)
            try call.deliver(button, to: 101)
            cancelled = true
            #expect(throws: ToolError.self) { try call.deliver(key, to: 101) }
            call.closeInput()
            cancelled = false
            #expect(throws: ToolError.self) { try call.deliver(button, to: 101) }
            call.closeInput()
            #expect(log.types == [.keyDown, .leftMouseDown, .leftMouseUp, .keyUp])
            let delivery = call.focus == nil ? InputDelivery.pid(101) : .hid
            #expect(log.deliveries == Array(repeating: delivery, count: 4))
            #expect(call.desktopEffects == 2)
        }
    }

    @Test func routedLift() throws {
        var cancelled = false
        var windows: [Int64] = []
        let field = try #require(CGEventField(rawValue: 91))
        let call = MacCall(AgentSession(), isCancelled: { cancelled }, prepare: { event, pid in
            event.setIntegerValueField(field, value: Int64(pid) + 10)
        }, recorder: { event, _ in
            windows.append(event.getIntegerValueField(field))
        })
        try call.bind(.background(301))
        let button = try #require(CGEvent(
            mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: .zero, mouseButton: .left
        ))
        try call.deliver(button, to: 301)
        cancelled = true
        call.closeInput()
        #expect(windows == [311, 311])
    }

    @Test func capturePaths() {
        let first = captureWindowURL()
        #expect(first.pathExtension == "png")
        #expect(first != captureWindowURL())
    }

    @Test func approvalOwner() throws {
        let first = AgentSession(label: "first")
        let second = AgentSession(label: "second")
        let entered = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        let finished = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            defer { finished.signal() }
            try? approve("Alpha", bundleID: "example.alpha", call: MacCall(first)) { _ in
                entered.signal()
                return release.wait(timeout: .now() + 10) == .success ? .accept : .decline
            }
        }
        try #require(entered.wait(timeout: .now() + 10) == .success)
        try approve("Beta", bundleID: "example.beta", call: MacCall(second)) { _ in
            release.signal()
            return finished.wait(timeout: .now() + 10) == .success ? .accept : .decline
        }
        #expect(first.approvedApps == ["alpha", "example.alpha"])
        #expect(second.approvedApps == ["beta", "example.beta"])
    }

    @Test func elementOwnership() throws {
        let first = AgentSession()
        let second = AgentSession()
        let pid: pid_t = -8302
        let alpha = AXUIElementCreateApplication(-101)
        let beta = AXUIElementCreateApplication(-202)
        let snapshot = ElementSnapshot(
            role: "AXButton", title: nil, description: nil, identifier: nil, frame: nil, enabled: true
        )
        for (client, node) in [(first, alpha), (second, beta)] {
            let row = TreeRow(node: node, snapshot: snapshot, indent: 0, parent: nil, body: "Button")
            let ids = number([row], window: nil, session: client.desktop.session(.current, pid: pid))
            #expect(ids == [0])
        }
        for (client, expected) in [(first, alpha), (second, beta)] {
            let session = try #require(client.desktop.sessions[pid])
            var inspected: AXUIElement?
            // Refuse at the freshness check after resolving the action's number, before any AX write.
            do {
                _ = try run(["type": "perform", "element": 0], session: session, call: MacCall(client)) { node, key in
                    if key == kAXRoleAttribute { inspected = node }
                    return nil
                }
                Issue.record("The artificial stale element was accepted")
            } catch let error as ToolError {
                #expect(error.reason == .staleTarget)
            }
            #expect(inspected == expected)
        }
    }
}
