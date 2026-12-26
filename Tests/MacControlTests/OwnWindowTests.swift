import AppKit
import HubCore
@testable import MacControl
import Testing

struct OwnWindowTests {
    @Test func rejectOwnTargets() {
        let config = hostedConfiguration()
        let gate = PermissionGate()
        _ = gate.requestOnce(.accessibility, granted: { false }, ask: {})
        for tool in ["get_app_state", "act", "browser", "tutor"] {
            let blocked = tool == "act" || tool == "browser"
            for name in ["GestureHub.app", "test.host", "Fixture.app", "HOST"] {
                let args = [tool == "browser" ? "browser" : "app": name]
                let result = callTool(tool, args, call: MacCall(AgentSession()), configuration: config) {
                    gate.requestOnce(.accessibility, granted: { false }, ask: { Issue.record("Unexpected prompt") })
                }
                let reason = result.dict("structuredContent")?.dict("recovery")?.str("reason")
                #expect(reason == (blocked ? "protected_surface" : "accessibility_required"))
                if blocked {
                    #expect(result.dicts("content")?.first?.str("text")?.contains("GestureHub") == true)
                }
            }
            if blocked {
                #expect(throws: ToolError.self) { try config.checkExternal(tool, name: "alias", pid: getpid()) }
            }
        }
    }

    @Test func pointerLayerOrder() {
        func window(_ pid: pid_t, _ id: Int, x: Double = 0) -> [String: Any] {
            [kCGWindowOwnerPID as String: pid, kCGWindowNumber as String: id,
             kCGWindowBounds as String: CGRect(x: x, y: 0, width: 50, height: 50).dictionaryRepresentation]
        }
        let dock = window(1, 1), panel = window(2, 2), spotlight = window(2, 3), target = window(3, 4)
        func refused(_ windows: [[String: Any]]) -> Bool {
            hitsOwnWindow(CGPoint(x: 10, y: 10), over: 3, windows: windows, clickThrough: [3]) { $0 == 2 }
        }
        #expect(refused([dock, panel, target]))
        #expect(!refused([spotlight, target]))
        #expect(refused([spotlight, panel, target]))
        #expect(!refused([target, panel]))
        #expect(!refused([dock, target]))
        #expect(!refused([window(2, 5, x: 50), dock]))
    }

    @Test func panelAboveTarget() throws {
        let point = CGPoint(x: 23, y: 57)
        let log = EventLog()
        let client = AgentSession()
        let call = MacCall(client, ownHit: { place, target, _ in place == point && target == -5 ? "GestureHub" : nil },
                           prepare: { _, _ in }, recorder: log.record)
        defer { call.closeInput() }
        #expect(throws: ToolError.self) { try call.bind(.background(getpid())) }
        try call.bind(.background(-5))
        let click = try #require(CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown,
                                         mouseCursorPosition: point, mouseButton: .left))
        do {
            try call.deliver(click, to: -5)
            Issue.record("Clicked a panel")
        } catch let failure as ToolError { #expect(failure.message.contains("GestureHub")) }
        #expect(log.types.isEmpty && call.desktopEffects == 0)
    }

    /// Only the main thread knows the windows that a click goes through, and it can be busy. While a button is down
    /// nothing may ask it: neither a drag nor the lift.
    @Test func pressedButtonNeverWaits() throws {
        let log = EventLog()
        var asked = 0
        var seen: [Set<Int>] = []
        let call = MacCall(AgentSession(), ownHit: { place, _, through in
            seen.append(through)
            return place.x > 100 ? "GestureHub" : nil
        }, clickThrough: {
            asked += 1
            return [asked]
        }, prepare: { _, _ in }, recorder: log.record)
        defer { call.closeInput() }
        try call.bind(.background(-5))
        func send(_ type: CGEventType, x: Double = 10) throws {
            let place = CGPoint(x: x, y: 10)
            try call.deliver(#require(CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: place,
                                              mouseButton: .left)), to: -5)
        }
        try send(.leftMouseDown)
        try send(.leftMouseDragged)
        #expect(throws: ToolError.self) { try send(.leftMouseDragged, x: 200) }
        try send(.leftMouseUp, x: 200)
        #expect(log.types == [.leftMouseDown, .leftMouseDragged, .leftMouseUp])
        #expect(asked == 1 && seen == [[1], [1], [1]])
        try send(.leftMouseDown)
        #expect(asked == 2 && seen.last == [2])
    }
}

extension OwnWindowTests {
    @Test func preserveHostWindow() {
        #expect(HostFocus.capture(-15) == nil)
        #expect(HostFocus.mayRestore(hadWindow: false, visible: false, changed: false))
        #expect(HostFocus.mayRestore(hadWindow: true, visible: true, changed: false))
        #expect(!HostFocus.mayRestore(hadWindow: true, visible: false, changed: false))
        #expect(!HostFocus.mayRestore(hadWindow: true, visible: true, changed: true))
    }
}
