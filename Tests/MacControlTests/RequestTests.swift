import AppKit
@testable import MacControl
import Synchronization
import Testing

struct RequestTests {
    @Test func independentWorkers() throws {
        let first = DispatchSemaphore(value: 0)
        let second = DispatchSemaphore(value: 0)
        let done = DispatchGroup()
        for (ready, peer) in [(first, second), (second, first)] {
            let client = AgentSession()
            let msg: [String: Any] = [
                "id": 1, "method": "tools/call",
                "params": ["name": "act", "arguments": ["app": UUID().uuidString, "actions": [["type": "wait"]]]]
            ]
            client.dispatchQueue.async(group: done) {
                let result = client.performRequest(msg, acquire: { turn, args in
                    try turn.acquire(args, resolve: { $0 }, inputMode: { "background" })
                }, run: { _, _ in
                    ready.signal()
                    #expect(peer.wait(timeout: .now() + 10) == .success)
                    return ["ran": true]
                })
                #expect(result?["ran"] as? Bool == true)
            }
        }
        try #require(done.wait(timeout: .now() + 25) == .success)
    }

    @Test func expiryOnOwnerWorker() throws {
        let owner = AgentSession()
        let checks = FocusChecks(owner)
        let key = DispatchSpecificKey<String>()
        owner.dispatchQueue.setSpecific(key: key, value: "owner")
        let running = DispatchSemaphore(value: 0)
        let resume = DispatchSemaphore(value: 0)
        let returned = DispatchSemaphore(value: 0)
        let closed = DispatchSemaphore(value: 0)
        owner.dispatchQueue.async {
            _ = owner.performRequest(["id": 1], recorder: nil) { _, _ in
                running.signal()
                #expect(resume.wait(timeout: .now() + 10) == .success)
                return nil
            }
            for _ in 0..<3 { returned.signal() }
        }
        try #require(running.wait(timeout: .now() + 10) == .success)
        let close = {
            #expect(DispatchQueue.getSpecific(key: key) == "owner")
            #expect(returned.wait(timeout: .now()) == .success)
            _ = closed.signal()
        }
        checks.renew(for: .nanoseconds(0), close)
        checks.checkPopoverPresence(after: .nanoseconds(0), close)
        checks.invalidate(close)
        resume.signal()
        for _ in 0..<3 {
            try #require(closed.wait(timeout: .now() + 10) == .success)
        }
        withExtendedLifetime(checks) {}
    }

    /// A timer of `asyncAfter` comes about a fifteenth of its time late: 2 s for a chain. The least of three, because
    /// the Mac can be busy.
    @Test func chainEndsOnTime() throws {
        let late = Mutex<[Double]>([]), ended = DispatchGroup()
        let checks = (0..<3).map { _ in FocusChecks(AgentSession()) }
        for check in checks {
            ended.enter()
            let due = DispatchTime.now() + .seconds(6)
            check.renew(for: .seconds(6)) {
                late.withLock { $0.append(due.distance(to: .now()).seconds) }
                ended.leave()
            }
        }
        try #require(ended.wait(timeout: .now() + 30) == .success)
        #expect(try #require(late.withLock { $0.min() }) < 0.3)
        withExtendedLifetime(checks) {}
    }

    /// The time of a chain counts while the Mac is awake: the clock of `DispatchTime` stands still in sleep.
    @Test func holdCountsAwakeTime() throws {
        let checks = FocusChecks(AgentSession())
        let before = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        checks.renew {}
        let after = clock_gettime_nsec_np(CLOCK_UPTIME_RAW), hold = UInt64(MacLimits.chainSeconds) * 1_000_000_000
        let end = try #require(checks.deadline).uptimeNanoseconds
        #expect(before + hold <= end && end <= after + hold)
    }

    /// Each renewal takes the place of the one before, and the end waits for the call that runs.
    @Test func lastRenewalEndsTheHold() throws {
        let owner = AgentSession(), checks = FocusChecks(owner), ends = Mutex<[String]>([])
        let isDone = DispatchSemaphore(value: 0), resume = DispatchSemaphore(value: 0)
        owner.dispatchQueue.async {
            _ = resume.wait(timeout: .now() + 10)
            ends.withLock { $0.append("call") }
        }
        checks.renew(for: .milliseconds(50)) { ends.withLock { $0.append("first") } }
        checks.renew(for: .milliseconds(200)) {
            ends.withLock { $0.append("second") }
            isDone.signal()
        }
        let last = try #require(checks.deadline)
        #expect(isDone.wait(timeout: last + .milliseconds(300)) == .timedOut)
        resume.signal()
        try #require(isDone.wait(timeout: .now() + 10) == .success)
        #expect(ends.withLock(\.self) == ["call", "second"])
    }

    @Test func cancelHeldKey() throws {
        let owner = AgentSession()
        let log = EventLog()
        let running = DispatchSemaphore(value: 0)
        let resume = DispatchSemaphore(value: 0)
        let returned = DispatchSemaphore(value: 0)
        owner.dispatchQueue.async {
            defer { returned.signal() }
            _ = owner.performRequest(["id": 6], recorder: log.record) { _, call in
                do {
                    try call.bind(.background(-19))
                    let key = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 1, keyDown: true))
                    try call.deliver(key, to: -19)
                    running.signal()
                    #expect(resume.wait(timeout: .now() + 10) == .success)
                    #expect(log.types == [.keyDown, .keyUp])
                } catch { Issue.record(error) }
                return nil
            }
        }
        try #require(running.wait(timeout: .now() + 10) == .success)
        owner.cancelRequest(6)
        #expect(log.types == [.keyDown, .keyUp])
        resume.signal()
        try #require(returned.wait(timeout: .now() + 10) == .success)
        #expect(log.types == [.keyDown, .keyUp])
    }
}

private extension DispatchTimeInterval {
    var seconds: Double {
        switch self {
        case .seconds(let count): Double(count)
        case .milliseconds(let count): Double(count) / 1e3
        case .microseconds(let count): Double(count) / 1e6
        case .nanoseconds(let count): Double(count) / 1e9
        default: .infinity
        }
    }
}
