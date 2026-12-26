@testable import ABChromium
import ABCore
@testable import ABDaemon
import ABProtocol
import Synchronization
import Testing

private extension SessionManager {
    /// A second open session. It shares the scripted browser, so it leaves before the daemon stops.
    func addNeighbour(_ id: SessionID) throws {
        var entry = try #require(sessions[.default])
        entry.info = SessionInfo(id: id, state: .running, browser: entry.info.browser, policy: entry.policy.config)
        entry.queue = SessionCommandQueue()
        sessions[id] = entry
    }

    func removeNeighbour(_ id: SessionID) async {
        await sessions.removeValue(forKey: id)?.queue.finish()
    }
}

struct SessionIdleTests {
    /// browser-R10: control by a person stops the clock, and the handback starts it again.
    @Test("browser-R10 result: chromium") func aControlledSessionIsNeverIdle() async throws {
        try await NavigationPolicyTests.withBrowser { _, daemon, _, _ in
            let sessions = daemon.sessions, limit = Duration.seconds(1800)
            let start = ContinuousClock.now
            try await NavigationPolicyTests.takeOver(daemon)
            #expect(await sessions.closeIdle(after: limit, now: start + limit * 2).isEmpty)
            #expect(await sessions.list().count == 1)

            _ = try await sessions.control.release(.default, owner: .cli, force: false, currentURL: "")
            #expect(await sessions.closeIdle(after: limit, now: start + limit * 2 + .seconds(1)).isEmpty,
                    "the time under control does not count")
            #expect(await sessions.closeIdle(after: limit, now: start + limit * 4) == [.default])
            #expect(await sessions.list().isEmpty)
        }
    }

    @Test("browser-R16 result") func aDeadBrowserTakesOnlyItsOwnControlAndNumbers() async throws {
        try await NavigationPolicyTests.withBrowser { _, daemon, _, _ in
            let sessions = daemon.sessions, other = try SessionID("other")
            let changed = Mutex<[SessionID]>([])
            daemon.onBrowserChange { id in changed.withLock { $0.append(id) } }
            try await sessions.addNeighbour(other)
            #expect(await !daemon.leaseEpoch(session: .default).asksForPerson)
            _ = try await sessions.requestHuman(.default, reason: "sign in")
            #expect(await daemon.leaseEpoch(session: .default).asksForPerson)
            try await NavigationPolicyTests.takeOver(daemon)
            #expect(await !daemon.leaseEpoch(session: .default).asksForPerson)
            try await sessions.control.update(other) { lease throws(ABError) in
                _ = try lease.takeOver(owner: ControlOwner("person"), preTakeoverURL: "")
            }
            let before = await daemon.leaseEpoch(session: .default).epoch

            await sessions.browserExited(.default, pid: 1)
            #expect(await daemon.leaseEpoch(session: .default).human, "another process ended")
            await sessions.browserExited(.default, pid: 0)
            let after = await daemon.leaseEpoch(session: .default)
            #expect(!after.human)
            #expect(after.epoch > before, "a write that waited under the old control is refused")
            #expect(await daemon.leaseEpoch(session: other).human)
            #expect(changed.withLock { $0 } == [.default])
            #expect(await sessions.list().map(\.state) == [.crashed, .running])
            await sessions.removeNeighbour(other)
        }
    }
}
