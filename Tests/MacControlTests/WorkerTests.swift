import AppKit
import HubApproval
import HubCore
@testable import MacControl
import Testing

private func keyDown(_ client: AgentSession, _ log: EventLog, pid: pid_t) throws -> MacCall {
    let call = MacCall(client, prepare: { _, _ in }, recorder: log.record)
    try call.bind(.background(pid))
    let key = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 1, keyDown: true))
    try call.deliver(key, to: pid)
    return call
}

private func checkedWait(_ gate: DispatchSemaphore) throws {
    try #require(gate.wait(timeout: .now() + 15) == .success)
}

struct WorkerTests {
    @Test func fenceAllRoutes() throws {
        for quit in [false, true] {
            let client = AgentSession()
            let first = EventLog()
            let second = EventLog()
            let calls = try [keyDown(client, first, pid: -11), keyDown(client, second, pid: -12)]
            if quit { fenceMacSessions([client]) } else { client.disconnect() }
            #expect(first.types == [.keyDown, .keyUp])
            #expect(second.types == [.keyDown, .keyUp])
            for call in calls {
                #expect(call.approvalCancellation.isCancelled)
                call.closeInput()
            }
            let late = MacCall(client)
            #expect(throws: ToolError.self) { try late.bind(.background(-13)) }
        }
    }

    @Test func disconnectOrder() throws {
        let owner = AgentSession()
        let slot = FocusSlot<AgentSession>()
        try slot.install(owner)
        let log = EventLog()
        let call = try keyDown(owner, log, pid: -14)
        let key = CoordinationResource.app(owner.activityID.uuidString)
        let holder = owner.coordinationHolder(tool: "act")
        _ = coordination.acquire(resource: key, holder: holder, waitSeconds: 0)
        let ready = DispatchSemaphore(value: 0)
        let done = DispatchSemaphore(value: 0)
        let closed = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            defer { done.signal() }
            let rival = AgentSession().coordinationHolder(tool: "act")
            let report: (Int) -> Void = { if $0 == 1 { ready.signal() } }
            let result = coordination.acquire(resource: key, holder: rival, waitSeconds: 15, onQueuePosition: report)
            #expect(slot.current == nil)
            guard case .acquired = result else {
                Issue.record("Rival stranded")
                return
            }
            coordination.release(resource: key, sessionID: rival.sessionID)
        }
        try checkedWait(ready)
        owner.finishConnection { client in
            #expect(log.types == [.keyDown, .keyUp])
            _ = slot.close(client, owner: holder.sessionID, coordinator: coordination) {
                #expect(coordination.holder(for: key) == holder)
                #expect(slot.current === owner)
                return true
            }
        } completion: {
            closed.signal()
        }
        try checkedWait(closed)
        try checkedWait(done)
        #expect(call.approvalCancellation.isCancelled)
    }

    @Test func browserSurvivesFence() throws {
        let client = AgentSession()
        let started = DispatchSemaphore(value: 0)
        let resume = DispatchSemaphore(value: 0)
        let ended = DispatchSemaphore(value: 0)
        let engine = UUID().uuidString
        let msg: [String: Any] = [
            "id": 1, "method": "tools/call",
            "params": ["name": "browser", "arguments": ["engine": engine, "action": "click"]]
        ]
        client.dispatchQueue.async {
            _ = client.performUnchecked(msg) { _, call in
                started.signal()
                #expect(resume.wait(timeout: .now() + 15) == .success)
                #expect(call.approvalCancellation.isCancelled)
                return nil
            }
        }
        try checkedWait(started)
        client.finishConnection { ended.signal() }
        #expect(coordination.holder(for: .browser(engine))?.sessionID == client.activityID.uuidString)
        resume.signal()
        try checkedWait(ended)
        #expect(coordination.holder(for: .browser(engine)) == nil)
    }

    @Test func midActReadExpires() throws {
        let call = try keyDown(AgentSession(), EventLog(), pid: -16)
        let middle = DesktopRevision(-16)
        let reader = UUID()
        #expect(middle.isCurrent(for: reader))
        call.closeInput()
        #expect(!middle.isCurrent(for: reader))
    }

    @Test func probeNeedsReply() {
        let shell = URL(fileURLWithPath: "/bin/sh")
        for script in ["exit 0", "echo grantedx", "echo granted && exit 1"] {
            #expect(!ScreenRecordingProbe.check(executable: shell, arguments: ["-c", script]))
        }
        #expect(ScreenRecordingProbe.check(executable: shell, arguments: ["-c", "echo granted"]))
    }

    @Test func refuseHost() {
        #expect(hostedConfiguration().isOwnTarget("GestureHub.app"))
        #expect(hostedConfiguration().isOwnTarget("dev.gesturehub.GestureHub.dev"))
        #expect(!hostedConfiguration().isOwnTarget("another"))
        #expect(hostedConfiguration().ownWindowRefusal.contains("GestureHub"))
    }
}
