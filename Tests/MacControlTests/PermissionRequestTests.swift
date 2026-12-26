import Foundation
import HubCore
@testable import MacControl
import Testing

struct PermissionRequestTests {
    @Test func setupDoesNotInterrupt() {
        let client = AgentSession()
        let queue = CoordinationCoordinator()
        let holder = AgentSession().coordinationHolder(tool: "act")
        _ = queue.acquire(resource: .desktopFocus, holder: holder, waitSeconds: 0)
        var requests = PermissionRequests()
        var asked = 0
        requests.current = { (true, false) }
        requests.accessibility = { asked += 1; return true }
        requests.screen = { _ in
            #expect(queue.hasBackgroundGrant(client.activityID.uuidString))
            asked += 1
            return true
        }
        let denied = requests.reply(client, coordinator: queue, waitSeconds: 0)
        #expect(denied.bool("accessibility") == true && denied.bool("screenRecording") == false && asked == 0)
        #expect(denied.str("text")?.contains("No settings were opened. Desktop focus") == true)
        queue.release(resource: .desktopFocus, sessionID: holder.sessionID)
        let allowed = requests.reply(client, coordinator: queue, waitSeconds: 0)
        #expect(allowed.bool("screenRecording") == true && asked == 2)
        #expect(!queue.hasBackgroundGrant(client.activityID.uuidString))
    }

    /// The guide opens once. A later answer must not say that it is there.
    @Test("mac-R8 result") func laterAnswersOpenNothing() throws {
        try MacConfigurationSlot.process.install(hostedConfiguration(AreaTests.areaURL))
        for asked in [(false, false), (true, false), (false, true)] {
            var requests = PermissionRequests()
            requests.current = { (false, false) }
            requests.asked = { asked }
            requests.accessibility = { false }
            requests.screen = { _ in false }
            let answer = requests.reply(AgentSession(), coordinator: CoordinationCoordinator(), waitSeconds: 0)
            let lines = try #require(answer.str("text")).split(separator: "\n")
            #expect(lines.map { $0.contains("does not open again") } == [asked.0, asked.1], "mac-R8")
        }
    }

    @Test func guideAfterInputClose() {
        let client = AgentSession()
        let queue = CoordinationCoordinator()
        let other = AgentSession().coordinationHolder(tool: "act")
        let turn = MacTurn(client, tool: "act", args: [:], coordinator: queue)
        let call = MacCall(client)
        call.turn = turn
        call.closeInput()
        var settings = SettingsActivation()
        var activate: (() -> Void)?
        var checked = false
        settings.front = { false }
        settings.observe = { body in
            activate = body
            return {}
        }
        settings.waitForActivation = { gate in
            #expect(queue.hasBackgroundGrant(client.activityID.uuidString))
            #expect(gate.wait(timeout: .now()) == .timedOut)
            activate?()
            #expect(gate.wait(timeout: .now()) == .success)
            checked = true
        }
        _ = queue.acquire(resource: .desktopFocus, holder: other, waitSeconds: 0)
        _ = requestScreenRecording(call: call, settings: settings, guide: {}, request: { _ in
            Issue.record("Asked without focus")
            return false
        })
        queue.release(resource: .desktopFocus, sessionID: other.sessionID)
        _ = requestScreenRecording(call: call, settings: settings, guide: {}, request: { ask in
            ask()
            return false
        })
        #expect(checked)
        turn.finish()
        #expect(!queue.hasBackgroundGrant(client.activityID.uuidString))
    }

    @Test func waitOnlyAfterPrompt() throws {
        try MacConfigurationSlot.process.install(hostedConfiguration(AreaTests.areaURL))
        for cancel in [true, false] {
            let client = AgentSession()
            let queue = CoordinationCoordinator()
            let ready = DispatchSemaphore(value: 0)
            let done = DispatchSemaphore(value: 0)
            var activate: (() -> Void)?
            var removed = false
            var requests = PermissionRequests()
            requests.accessibility = { true }
            requests.screen = { call in
                var settings = SettingsActivation()
                settings.observe = { body in
                    activate = body
                    return { removed = true }
                }
                settings.front = { false }
                settings.waitForActivation = { gate in
                    ready.signal()
                    #expect(gate.wait(timeout: .now() + 10) == .success)
                }
                let granted = requestScreenRecording(call: call, settings: settings, guide: {}, request: { _ in true })
                #expect(granted && activate == nil)
                return requestScreenRecording(call: call, settings: settings, guide: {}, request: { ask in
                    ask()
                    return false
                })
            }
            let fixture = requests
            client.dispatchQueue.async {
                _ = fixture.reply(client, coordinator: queue)
                done.signal()
            }
            try #require(ready.wait(timeout: .now() + 10) == .success)
            #expect(queue.hasBackgroundGrant(client.activityID.uuidString))
            if cancel { client.disconnect() } else { activate?() }
            try #require(done.wait(timeout: .now() + 10) == .success)
            #expect(removed && !queue.hasBackgroundGrant(client.activityID.uuidString))
        }
    }
}
