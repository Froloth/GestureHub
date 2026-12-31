import Foundation
@testable import GestureAutomationServer
@testable import PhysicalDeviceKit
import os
import SimulatorCoordination
import Testing

/// The time of the work on a real device. The agent sets it for its own connection. The approval belongs to the person.
struct PhysicalWorkTests {
    private let fixture = PhysicalFixture(device: UUID())
    /// Another device of the inventory.
    private static let phone = "11111111-2222-3333-4444-555555555555"
    private let day = PhysicalWork.usualSeconds
    private var clock: ManualClock { fixture.clock }
    private var select: [String: Any] { ["device": fixture.device.uuidString] }

    private func reply(_ server: GestureMCPServer, _ action: String, _ fields: [String: Any]) -> [String: Any] {
        connectionCall(server, fields.merging(["action": action]) { $1 }, tool: "physical")
    }

    @discardableResult
    private func call(_ server: GestureMCPServer, _ action: String, _ fields: [String: Any] = [:]) -> [String: Any] {
        let reply = reply(server, action, fields)
        #expect(reply["isError"] as? Bool == false, "\(action): \(reply)")
        return reply["structuredContent"] as? [String: Any] ?? [:]
    }

    private func error(_ server: GestureMCPServer, _ action: String, _ fields: [String: Any] = [:]) -> (code: String?, text: String) {
        let error = (reply(server, action, fields)["structuredContent"] as? [String: Any])?["error"] as? [String: Any]
        return (error?["code"] as? String, error?["message"] as? String ?? "")
    }

    /// `allow` on the device. Returns the seconds until the end that the result has.
    @discardableResult
    private func allow(_ server: GestureMCPServer, _ seconds: Int? = nil, _ purpose: String? = nil, approvedOnly: Bool = false) throws -> TimeInterval {
        var fields = select
        fields["ttl_seconds"] = seconds
        fields["purpose"] = purpose
        if approvedOnly { fields["approved_only"] = true }
        return try end(call(server, "allow", fields))
    }

    private func end(_ fields: [String: Any]) throws -> TimeInterval {
        try Date(#require(fields["ends_at"] as? String), strategy: .iso8601).timeIntervalSince(clock.now)
    }

    /// The connections that `list` shows for the device.
    private func users(_ server: GestureMCPServer) throws -> [[String: Any]] {
        let rows = try #require(call(server, "list")["devices"] as? [[String: Any]])
        return try #require(rows.first { $0["identifier"] as? String == fixture.device.uuidString })["selected_by"] as? [[String: Any]] ?? []
    }

    private func startRunner(_ server: GestureMCPServer) -> FakeRunnerTransport? {
        call(server, "xctest_start", ["bundle_id": "org.example.one"])
        call(server, "xctest_status")
        return fixture.launches.last
    }

    @Test func theAgentSetsTheTimeAndAWrongValueChangesNothing() throws {
        let agent = fixture.connect()
        for wrong in [4, 0, -1, PhysicalWork.range.upperBound + 1, "soon"] as [Any] {
            #expect(error(agent, "allow", select.merging(["ttl_seconds": wrong]) { $1 }).code == "invalid_arguments", "\(wrong)")
        }
        #expect(agent.physicalAllowance.lastDevice == nil && !fixture.host.needsDrain)

        // A caller of 3.0 says no time.
        #expect(try allow(agent) == day)
        // The limit is far above a day, because the agent decides.
        #expect(PhysicalWork.range.upperBound == 30 * day)
        for seconds in [30 * Int(day), 5, 600] { #expect(try allow(agent, seconds, "Check the login") == TimeInterval(seconds)) }

        clock.pass(100)
        // Without the arguments the selection stays as it is.
        #expect(try allow(agent) == 500)
        #expect(try #require(users(agent).first)["purpose"] as? String == "Check the login")
        #expect(error(agent, "allow", select.merging(["ttl_seconds": 4]) { $1 }).code == "invalid_arguments")
        #expect(try end(#require(users(agent).first)) == 500)
        // A selection of another device has a time of its own.
        call(agent, "allow", ["device": Self.phone])
        #expect(try allow(agent) == day)
        #expect(try #require(users(agent).first)["purpose"] == nil)
    }

    @Test func eachConnectionHasATimeOfItsOwn() throws {
        let first = fixture.connect(owner: "first"), second = fixture.connect(owner: "second")
        try allow(first, 1_000, "Long test")
        try allow(second, 100)
        try allow(second, 300, "Look")
        func seen(_ server: GestureMCPServer) throws -> [String] {
            try users(server).map { user in
                let own = user["this_connection"] as? Bool == true ? " own" : ""
                return "\(user["name"] ?? "") \(Int(try end(user))) \(user["purpose"] ?? "-")\(own)"
            }
        }
        #expect(try seen(first) == ["second 300 Look", "first 1000 Long test own"])
        #expect(try seen(second) == ["second 300 Look own", "first 1000 Long test"])

        clock.pass(300)
        #expect(try seen(first) == ["first 700 Long test own"])
        #expect(call(second, "list")["allowed"] is NSNull)
        #expect(second.physicalAllowance.allowedDevice == nil && first.physicalAllowance.isAllowed(fixture.device))
        #expect(error(second, "xctest_start", ["bundle_id": "org.example.one"]).code == "work_time_ended")
        call(first, "xctest_start", ["bundle_id": "org.example.one"])
        call(first, "release")
        #expect(try seen(second).isEmpty)
    }

    @Test func afterTheEndTheAgentGoesOnWithoutAPerson() throws {
        let agent = fixture.connect()
        try allow(agent, 60)
        let ended = clock.now + 60
        clock.pass(60)
        for (action, fields) in [("screenshot", [:]), ("xctest_status", [:]), ("tap", ["x": 1, "y": 1]), ("release", [:]),
                                 ("ocr", select)] as [(String, [String: Any])] {
            let refusal = error(agent, action, fields)
            #expect(refusal.code == "work_time_ended", "\(action): \(refusal)")
            #expect(refusal.text.contains(ended.formatted(.iso8601)) && refusal.text.contains("ttl_seconds"), "\(refusal.text)")
        }
        // A device that this connection never selected is another case.
        #expect(error(agent, "screenshot", ["device": Self.phone]).code == "not_allowed")
        // The approval of the person is still there, so a script can go on too.
        #expect(try allow(agent, 90, approvedOnly: true) == 90)
        call(agent, "xctest_start", ["bundle_id": "org.example.one"])
        clock.pass(90)
        // Nobody had a later end, so the runner is gone. The work goes on with a new one.
        #expect(try allow(agent) == day)
        #expect(call(agent, "xctest_start", ["bundle_id": "org.example.one"])["reused"] as? Bool == false)
    }

    @Test func aScriptStatesItsTimeButApprovesNothing() throws {
        let script = fixture.connect(), agent = fixture.connect()
        let fields: [String: Any] = select.merging(["approved_only": true, "ttl_seconds": 50, "purpose": "Nightly test"]) { $1 }
        #expect(error(script, "allow", fields).code == "not_approved")
        #expect(script.physicalAllowance.lastDevice == nil)
        try allow(agent)
        let answer = call(script, "allow", fields)
        #expect(try end(answer) == 50 && answer["purpose"] as? String == "Nightly test")
    }

    /// The end does not cut what is going out, and does not let anything start that waits.
    @Test(.watchdog) func theEndLetsARunningInputFinishAndAWaitingOneNotStart() throws {
        let agent = fixture.connect()
        try allow(agent, 100)
        let runner = try #require(startRunner(agent))
        // The clock wakes the host in the middle of the input. The runner may stop only after it.
        let woken = DispatchSemaphore(value: 0), clock = clock, end = clock.now + 100
        runner.beforeReply = { [unowned runner] action in
            guard action == "tap" else { return }
            Thread.detachNewThread { clock.pass(100); woken.signal() }
            while clock.now < end { usleep(1_000) }
            #expect(woken.wait(timeout: .now() + 0.05) == .timedOut)
            #expect(!runner.closed)
        }
        #expect(call(agent, "xctest_tap", ["x": 0.5, "y": 0.5])["acknowledged"] as? Bool == true)
        woken.wait()
        #expect(runner.closed)

        try allow(agent, 100)
        let next = try #require(startRunner(agent)), other = fixture.connect()
        try allow(other, 500)
        let second = clock.now + 100
        let giveUp = try other.beginDeviceWrite(fixture.device, action: "xctest_tap")
        agent.queuedDevice = { _ in
            if clock.now < second { clock.pass(100) }
            giveUp()
        }
        #expect(error(agent, "xctest_tap", ["x": 0.5, "y": 0.5]).code == "work_time_ended")
        // A read has no place in that queue. It waits for the runner, and looks at the time again when it has it.
        #expect(throws: PhysicalDeviceError.workTimeEnded(fixture.device, second)) {
            try fixture.host.withSession(fixture.device, binding: nil, allowance: agent.physicalAllowance) { _ in }
        }
        #expect(!next.closed && !next.requests.contains { $0.action == "tap" })
    }

    @Test func theRunnerStaysUntilTheLatestEndOfAConnection() throws {
        let first = fixture.connect(), second = fixture.connect()
        try allow(first, 300)
        let runner = try #require(startRunner(first))
        try allow(second, 100)
        call(first, "release")
        second.closeConnection()
        clock.pass(200)
        #expect(!runner.closed)
        clock.pass(99)
        #expect(!runner.closed)
        clock.pass(1)
        #expect(runner.closed)

        // A new time replaces the earlier one of the same connection, in both directions.
        try allow(first, 1_000)
        let next = try #require(startRunner(first))
        try allow(first, 50)
        try allow(first, 200)
        clock.pass(100)
        #expect(!next.closed)
        clock.pass(100)
        #expect(next.closed && clock.wakes.allSatisfy { $0 > clock.now })
        #expect(error(first, "xctest_start", ["bundle_id": "org.example.one"]).code == "work_time_ended")
    }

    /// XCTest ends a runner after a day. That does not end longer work.
    @Test func longWorkStartsANewRunner() throws {
        let agent = fixture.connect()
        try allow(agent, 3 * Int(day))
        let runner = try #require(startRunner(agent))
        clock.pass(TimeInterval(PhysicalRunnerRegistration.executionAllowance))
        #expect(!runner.closed)
        runner.beforeReply = { _ in throw PhysicalXCTestError.ended("The runner has ended.") }
        _ = error(agent, "xctest_ping")
        #expect(try users(agent).map(end) == [2 * day])
        #expect(call(agent, "xctest_start", ["bundle_id": "org.example.one"])["reused"] as? Bool == false)
        #expect(fixture.launches.count == 2)
    }

    @Test func aRevokeWinsOverEveryTime() throws {
        let first = fixture.connect(), second = fixture.connect(), late = fixture.connect()
        try allow(first, 1_000)
        try allow(second, 2_000)
        try allow(late, 10)
        clock.pass(10)
        let runner = try #require(startRunner(second))
        #expect(call(first, "release", select.merging(["revoke": true]) { $1 })["revoked"] as? Bool == true)
        #expect(runner.closed)
        for server in [second, late] { #expect(error(server, "xctest_start", ["bundle_id": "org.example.one"]).code == "approval_revoked") }
        #expect(error(second, "allow", select.merging(["ttl_seconds": 100]) { $1 }).code == "approval_revoked")
        // The time from before the revoke does not come back with a new approval.
        #expect(try end(call(second, "allow", select.merging(["undo_revoke": true]) { $1 })) == day)
    }

    /// The real clock calls back for a moment that has passed, as after the sleep of the Mac. It does not need a thread of the shared
    /// queues, which can all be in use.
    @Test func aPassedMomentWakesAtOnce() {
        let woken = DispatchSemaphore(value: 0), queue = OSAllocatedUnfairLock(initialState: "")
        PhysicalClockSource().wake(Date(timeIntervalSinceNow: -60)) {
            queue.withLock { $0 = String(cString: __dispatch_queue_get_label(nil)) }
            woken.signal()
        }
        // Only a clock that does not wake reaches this limit.
        #expect(woken.wait(timeout: .now() + 30) == .success)
        #expect(queue.withLock { $0 } == "gesturehub.physical.end")
    }
}
