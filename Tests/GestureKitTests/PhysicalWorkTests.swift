import Foundation
@testable import GestureAutomationServer
@testable import PhysicalDeviceKit
import os
import SimulatorCoordination
import Synchronization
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
            try fixture.host.withSession(fixture.device, binding: nil, check: { [fixture] in
                try agent.physicalAllowance.requireAllowed(fixture.device)
            }) { _ in }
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

    /// Somebody sets the wall clock of the Mac. The work ends when its seconds have passed, and it does not come back.
    @Test func theWallClockDoesNotMoveTheEnd() throws {
        let agent = fixture.connect()
        try allow(agent, 100)
        let runner = try #require(startRunner(agent))
        clock.setWall(by: 3_600)
        call(agent, "xctest_ping")
        // What a client reads fits the clock that it has now.
        #expect(try users(agent).map(end) == [100])
        clock.setWall(by: -7_200)
        clock.pass(100)
        #expect(runner.closed)
        clock.setWall(by: -50)
        #expect(error(agent, "xctest_start", ["bundle_id": "org.example.one"]).code == "work_time_ended")
        #expect(fixture.launches.count == 1)
    }

    /// `ends_at` is a whole second. The time is not longer than that when it starts or lasts for a part of one.
    @Test func thePublishedEndIsTheOneThatCounts() throws {
        let agent = fixture.connect()
        clock.pass(0.8)
        let shown = try Date(#require(call(agent, "allow", select.merging(["ttl_seconds": 5.5]) { $1 })["ends_at"] as? String), strategy: .iso8601)
        #expect(shown.timeIntervalSince(clock.now) >= 5.5)
        clock.pass(shown.timeIntervalSince(clock.now) - 0.02)
        #expect(call(agent, "list")["allowed"] as? String == fixture.device.uuidString)
        clock.pass(0.04)
        let refusal = error(agent, "screenshot")
        #expect(refusal.code == "work_time_ended" && refusal.text.contains(shown.formatted(.iso8601)), "\(refusal)")
    }

    /// A call that has its turn can still wait: for a ping, and for the answer whether the device is locked.
    @Test(arguments: ["xctest_tap", "xctest_activate", "xctest_start"]) func nothingIsSentAfterTheLastWait(_ action: String) throws {
        let agent = fixture.connect(), other = fixture.connect(), app: [String: Any] = ["bundle_id": "org.example.one"]
        try allow(other, 500)
        try allow(agent, 100)
        let runner = try #require(startRunner(agent)), sent = runner.requests.count
        fixture.onDevicectl = { [fixture, clock] question in
            guard question == "info" else { return }
            fixture.onDevicectl = nil
            clock.pass(100)
        }
        #expect(error(agent, action, ["xctest_tap": ["x": 0.5, "y": 0.5], "xctest_start": app][action] ?? [:]).code == "work_time_ended")
        #expect(fixture.onDevicectl == nil && runner.requests.count == sent && !runner.closed)
        // The runner is still good for the other connection.
        #expect(call(other, "xctest_start", app)["reused"] as? Bool == true)
    }

    /// What can end the right of a call to go on, and the answer then.
    private static let endings = ["time": "work_time_ended", "connection": "cancelled", "cancel": "cancelled"]

    private func end(_ agent: GestureMCPServer, by ending: String) {
        switch ending {
        case "time": clock.pass(100)
        case "cancel": _ = agent.handleRequest(["method": "notifications/cancelled", "params": ["requestId": 1]])
        default:
            // It waits for the call that is running.
            Thread.detachNewThread { agent.closeConnection() }
            while agent.connected { usleep(1_000) }
        }
    }

    /// The call of another connection has the runner. A call that waits for it may go on only when its connection still has the device.
    @Test(.watchdog, arguments: ["xctest_stop", "xctest_tap", "xctest_start"], endings)
    func aWaitingCallLooksAgainWhenItHasItsTurn(_ action: String, _ ending: (key: String, code: String)) throws {
        let agent = fixture.connect(), other = fixture.connect()
        try allow(other, 500)
        try allow(agent, 100)
        let runner = try #require(startRunner(other)), done = DispatchSemaphore(value: 0)
        let fields: [String: Any] = action == "xctest_tap" ? ["label": "Next"] : action == "xctest_start" ? ["bundle_id": "org.example.one"] : [:]
        call(agent, "xctest_start", ["bundle_id": "org.example.one"])
        let sent = runner.requests.count
        var code: String?
        runner.beforeReply = { [self] in
            guard $0 == "wait" else { return }
            Thread.detachNewThread {
                code = error(agent, action, fields).code
                done.signal()
            }
            #expect(done.wait(timeout: .now() + 0.05) == .timedOut)
            end(agent, by: ending.key)
        }
        call(other, "xctest_wait", ["label": "Done", "seconds": 1])
        done.wait()
        #expect(code == ending.code)
        #expect(!runner.closed && runner.requests.dropFirst(sent).map(\.action) == ["wait"])
        #expect(call(other, "xctest_stop")["stopped"] as? Bool == true && runner.closed)
    }

    /// After its limit a call has got an answer, but it still waits for its turn. Then a close has no request to cancel.
    @Test(.watchdog) func aCallOverItsLimitEndsWithItsConnection() throws {
        let agent = fixture.connect(callLimit: 0.05), other = fixture.connect()
        try allow(other, 500)
        try allow(agent, 100)
        let runner = try #require(startRunner(other)), busy = DispatchSemaphore(value: 0), goOn = DispatchSemaphore(value: 0)
        runner.beforeReply = { [self] in
            guard $0 == "wait" else { return }
            #expect(error(agent, "xctest_stop").code == "unreachable")
            // The next call of the connection is still running, so the close keeps the selection for now.
            agent.observe = { _, _ in busy.signal(); goOn.wait() }
            Thread.detachNewThread { _ = error(agent, "list") }
            busy.wait()
            end(agent, by: "connection")
        }
        call(other, "xctest_wait", ["label": "Done", "seconds": 1])
        // The limit is zero as long as the old call waits.
        while agent.physicalStopLimit == 0 { usleep(1_000) }
        #expect(agent.physicalAllowance.isAllowed(fixture.device) && !runner.closed)
        goOn.signal()
    }

    /// An idle ping has the runner but no turn, so a stop can pass its first look and wait then.
    @Test(.watchdog, arguments: endings) func aStopLooksAgainAfterAPing(_ ending: String, _ refusal: String) throws {
        fixture.interval = 0.05
        let agent = fixture.connect(), other = fixture.connect()
        try allow(other, 500)
        try allow(agent, 100)
        let runner = try #require(startRunner(other)), done = DispatchSemaphore(value: 0)
        let pinged = DispatchSemaphore(value: 0), goOn = DispatchSemaphore(value: 0), isHeld = Mutex(true)
        runner.beforeReply = {
            guard $0 == "ping" else { return }
            pinged.signal()
            if isHeld.withLock({ $0 }) { goOn.wait() }
        }
        pinged.wait()
        var code: String?
        Thread.detachNewThread { [self] in
            code = error(agent, "xctest_stop").code
            done.signal()
        }
        #expect(done.wait(timeout: .now() + 0.05) == .timedOut)
        end(agent, by: ending)
        isHeld.withLock { $0 = false }
        goOn.signal()
        done.wait()
        #expect(code == refusal)
        #expect(!runner.closed && !runner.requests.contains { $0.action == "stop" })
        // The runner is as before: the pings go on, and the other connection uses it.
        #expect(pinged.wait(timeout: .now() + 5) == .success)
        call(other, "xctest_tap", ["label": "Next"])
        #expect(call(other, "xctest_stop")["stopped"] as? Bool == true && runner.closed)
    }

    /// What ends before or after the first copy of a replay, the copies that go out, and the answer.
    @Test(arguments: [("time", false, 0, "work_time_ended"), ("time", true, 3, nil), ("revoke", false, 0, "not_allowed"),
                      ("revoke", true, 1, "not_allowed"), ("connection", true, 1, "cancelled")])
    func aReplayLooksBeforeEachCopy(_ what: String, _ hasBegun: Bool, _ copies: Int, _ code: String?) throws {
        let agent = fixture.connect(), other = fixture.connect()
        try allow(agent, 100)
        let revoke = select.merging(["revoke": true]) { $1 }
        let end = { [self] in
            switch what {
            case "time": clock.pass(100)
            case "revoke": call(other, "release", revoke)
            default: self.end(agent, by: what)
            }
        }
        // Directly after the check of the hardware, which is before the preparation of the files.
        if !hasBegun { fixture.onDevicectl = { [clock] _ in clock.afterNextRead(end) } }
        let sent = Mutex([Data]())
        agent.sensorCopies = .init(appDataContainer: { _, _ in throw CancellationError() }, devicectl: { arguments in
            let count = try sent.withLock { sent in
                if arguments[2] == "from" { try sent[0].write(to: URL(fileURLWithPath: arguments[14])) }
                sent.append(try Data(contentsOf: URL(fileURLWithPath: arguments[arguments[2] == "from" ? 14 : 12])))
                return sent.count
            }
            if hasBegun, count == 1 { end() }
        })
        let timeline: [String: Any] = ["version": 1, "events": [["offsetMs": 0, "location": ["latitude": 37.5, "longitude": 127]]]]
        let fields: [String: Any] = ["bundle_id": "org.example", "timeline": timeline]
        if let code { #expect(error(agent, "sensor_replay", fields).code == code) } else { call(agent, "sensor_replay", fields) }
        #expect(sent.withLock { $0.count } == copies)
    }

    /// The device is stopped in the menu after a renewal has got its approval, and before it has its new time.
    @Test(arguments: [false, true]) func aRevokeDuringARenewalIsItsAnswer(_ approvedOnly: Bool) throws {
        let agent = fixture.connect()
        try allow(agent, 100)
        fixture.onDevicectl = { [clock, host = fixture.host, id = fixture.device] _ in clock.afterNextRead { _ = try? host.revoke(id) } }
        let fields: [String: Any] = select.merging(["ttl_seconds": 200, "approved_only": approvedOnly]) { $1 }
        #expect(error(agent, "allow", fields).code == "approval_revoked")
    }

    /// The person allows the device again, and an agent selects it, while `list` puts its rows together.
    @Test func aRevokedRowHasNoUsers() throws {
        let reader = fixture.connect(), agent = fixture.connect()
        call(reader, "allow", ["device": Self.phone])
        try allow(agent)
        call(agent, "release", select.merging(["revoke": true]) { $1 })
        let again = select.merging(["undo_revoke": true]) { $1 }
        fixture.onDevicectl = { [self] _ in
            fixture.onDevicectl = nil
            clock.afterNextRead { call(agent, "allow", again) }
        }
        let rows = try #require(call(reader, "list")["devices"] as? [[String: Any]])
        let row = try #require(rows.first { $0["identifier"] as? String == fixture.device.uuidString })
        #expect(agent.physicalAllowance.isAllowed(fixture.device))
        #expect(row["revoked"] as? Bool == true && row["approved"] as? Bool == false && row["selected_by"] == nil, "\(row)")
        #expect(try users(reader).count == 1)
    }

    /// The cases of docs/INTEGRATION.md for `release` with `device`, and the fields that are not always there.
    @Test func whatTheContractSaysAboutReleaseAndMissingFields() throws {
        let agent = fixture.connect(), revoke = select.merging(["revoke": true]) { $1 }
        fixture.hardware = nil
        #expect(call(agent, "list")["allowed"] is NSNull)
        let answer = call(agent, "allow", select), device = try #require(answer["allowed"] as? [String: Any])
        #expect(answer["purpose"] == nil && answer["warning"] == nil && device["hardwareUDID"] == nil && device["connection_problem"] == nil)
        let row = try #require((call(agent, "list")["devices"] as? [[String: Any]])?.first { $0["selected_by"] != nil })
        #expect(row["connection_problem"] is NSNull && row["hardwareUDID"] == nil && row["revoked"] == nil && row["in_use"] == nil)
        #expect(try users(agent).map { $0.keys.sorted() } == [["ends_at", "name", "this_connection"]])

        clock.pass(day)
        #expect(error(agent, "release").code == "work_time_ended")
        #expect(call(agent, "release", select)["released"] as? Bool == true)
        #expect(error(agent, "screenshot").code == "not_allowed" && error(agent, "screenshot", select).code == "not_allowed")

        try allow(agent)
        call(fixture.connect(), "release", revoke)
        #expect(error(agent, "release").code == "approval_revoked")
        let again = call(agent, "release", revoke)
        #expect(again["released"] as? Bool == true && again["revoked"] as? Bool == false)
        #expect(error(agent, "screenshot").code == "not_allowed" && error(agent, "screenshot", select).code == "approval_revoked")
    }

    /// The real clock calls back for a moment that has passed, as after the sleep of the Mac. It does not need a thread of the shared
    /// queues, which can all be in use.
    @Test func aPassedMomentWakesAtOnce() {
        let woken = DispatchSemaphore(value: 0), queue = OSAllocatedUnfairLock(initialState: "")
        PhysicalClockSource().wake(.now - .seconds(60)) {
            queue.withLock { $0 = String(cString: __dispatch_queue_get_label(nil)) }
            woken.signal()
        }
        // Only a clock that does not wake reaches this limit.
        #expect(woken.wait(timeout: .now() + 30) == .success)
        #expect(queue.withLock { $0 } == "gesturehub.physical.end")
    }
}
