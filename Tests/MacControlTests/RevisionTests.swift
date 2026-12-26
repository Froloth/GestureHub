import AppKit
import CryptoKit
@testable import MacControl
import Testing

struct RevisionTests {
    @Test func crossConnectionWrite() throws {
        let owner = AgentSession()
        let rival = AgentSession()
        let pid: pid_t = -8301
        let session = owner.desktop.session(.current, pid: pid)
        try #require(session.pid == pid)
        let window = AXUIElementCreateApplication(-123)
        let id = owner.activityID
        let attempt = DesktopAttempt(
            owner: id, session: session, window: window, controls: [], operation: SHA256.hash(data: Data()),
            writes: DesktopRevision(session.pid), observed: true
        )
        owner.desktop.attempts[session.pid] = attempt
        _ = session.recordCapture(client: id, window: window, bounds: .zero)
        let capture = try #require(session.captures[id]?.first)
        let snapshot = DesktopSnapshot(owner: id, session: session)
        try writeAX(owner, pid: session.pid)
        let otherSession = rival.desktop.session(.current, pid: pid)
        let otherRead = DesktopSnapshot(owner: rival.activityID, session: otherSession)
        try writeAX(rival, pid: -303)
        try capture.validate(for: id, geometryMatches: true)
        try snapshot.validate(for: id, windowMatches: true)
        #expect(attempt.writes.isCurrent(for: id))
        let call = MacCall(rival, recorder: EventLog().record)
        try call.bind(.background(session.pid))
        let event = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 1, keyDown: true))
        try call.deliver(event, to: session.pid)
        call.closeInput()
        #expect(throws: ToolError.self) { try capture.validate(for: id, geometryMatches: true) }
        #expect(throws: ToolError.self) { try snapshot.validate(for: id, windowMatches: true) }
        do {
            _ = try desktopConsumeAttempt(owner, session, [], receipt: attempt.token, expected: "on", observed: "off")
            Issue.record("Accepted another connection's stale retry")
        } catch let error as ToolError {
            #expect(error.reason == .receiptInvalid)
        }
        try writeAX(owner, pid: session.pid)
        #expect(throws: ToolError.self) { try otherRead.validate(for: rival.activityID, windowMatches: true) }
        #expect(throws: ToolError.self) { try capture.validate(for: id, geometryMatches: true) }
        try DesktopSnapshot(owner: id, session: session).validate(for: id, windowMatches: true)
    }

    /// An act of another session that is refused before it sends anything leaves a receipt. One that sends ends it.
    @Test func onlyADispatchEndsAReceipt() throws {
        let owner = AgentSession(), rival = AgentSession(), pid: pid_t = -8302
        let writes = DesktopRevision(pid)
        let refused = MacCall(rival, recorder: EventLog().record)
        try refused.bind(.background(pid))
        refused.closeInput()
        #expect(refused.performAX { .success } == .failure)
        #expect(writes.isCurrent(for: owner.activityID))
        try writeAX(rival, pid: pid)
        #expect(!writes.isCurrent(for: owner.activityID))
    }

    private func writeAX(_ client: AgentSession, pid: pid_t) throws {
        let call = MacCall(client, recorder: EventLog().record)
        try call.bind(.background(pid))
        #expect(call.performAX { .success } == .success)
        call.closeInput()
    }
}
