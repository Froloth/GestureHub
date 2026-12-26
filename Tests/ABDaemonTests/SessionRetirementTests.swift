import ABCDP
@testable import ABChromium
import ABCore
@testable import ABDaemon
import ABProtocol
import ABSystem
import Synchronization
import Testing

private extension SessionManager {
    func setRelaunching(_ id: SessionID, outgoing pid: Int32?) { relaunching[id] = pid }

    func beginStart(_ id: SessionID) { endedEarly[id] = [] }

    func install(_ id: SessionID, _ browser: ChromiumBrowser) {
        let info = BrowserInfo(product: "fake", protocolVersion: "1", pid: 0, headless: true)
        sessions[id] = Entry(
            info: SessionInfo(id: id, state: .running, browser: info, policy: PolicyEngine.permissive.config),
            browser: browser, queue: SessionCommandQueue(), lastUsed: .now, policy: .permissive)
    }
}

/// The end of a session and the changes of its lease run in one order. The end of its browser is never lost.
struct SessionRetirementTests {
    /// A command that keeps the queue of `id` until the stream has an element.
    private static func holding(
        _ id: SessionID, of sessions: SessionManager, until release: AsyncStream<Void>
    ) async throws -> Task<Void, any Error> {
        let queue = try #require(await sessions.sessions[id]?.queue)
        let started = AsyncStream<Void>.makeStream()
        let holder = Task {
            try await queue.enqueue { () async in
                started.continuation.yield()
                for await _ in release { break }
            }
        }
        for await _ in started.stream { break }
        return holder
    }

    /// A person asks for control behind a page command. The session closes before that command ends.
    @Test(.timeLimit(.minutes(1)), arguments: ["close", "idle"])
    func aTakeoverThatWaitsDoesNotOutliveTheSession(end: String) async throws {
        try await NavigationPolicyTests.withBrowser { _, daemon, _, _ in
            let sessions = daemon.sessions
            let queue = try #require(await sessions.sessions[.default]?.queue)
            let release = AsyncStream<Void>.makeStream(), queued = AsyncStream<Void>.makeStream()
            let holder = try await Self.holding(.default, of: sessions, until: release.stream)
            queue.observer.withLock { $0 = SessionCommandQueue.Observer { queued.continuation.yield() } }
            let takeover = Task { try await sessions.takeOver(.default, owner: .cli, headed: false) }
            for await _ in queued.stream { break }
            let closing = Task {
                if end == "close" { return try await sessions.close(.default) }
                let late = ContinuousClock.now + .seconds(3600)
                let closed = await sessions.closeIdle(after: .seconds(1800), now: late)
                #expect(closed == [.default])
            }
            while await !sessions.control.isRetiring(.default) { await Task.yield() }
            release.continuation.yield()
            try await holder.value
            await #expect(throws: ABError.self) { try await takeover.value }
            try await closing.value
            #expect(await !daemon.leaseEpoch(session: .default).human, "the next session of this name is free")
            #expect(await !sessions.control.isRetiring(.default))
        }
    }

    /// Two sessions are idle. While the first one closes, the second one is used and stops at a gate.
    @Test(.timeLimit(.minutes(1))) func anIdleCloseLeavesASessionThatIsInUseAgainAsItIs() async throws {
        try await NavigationPolicyTests.withBrowser { _, daemon, browser, _ in
            let sessions = daemon.sessions, second = try SessionID("second")
            await sessions.install(second, browser)
            let release = AsyncStream<Void>.makeStream()
            let holder = try await Self.holding(.default, of: sessions, until: release.stream)
            let closing = Task { await sessions.closeIdle(after: .seconds(1800), now: .now + .seconds(3600)) }
            while await sessions.closing[.default] == nil { await Task.yield() }
            try await sessions.withPage(of: second) { _, _, _ in }
            let gate = GateInfo(kind: .captcha, marker: "test")
            await sessions.control.update(second) { lease in _ = lease.request(.gateDetected(gate)) }
            let before = await sessions.control.settled(second)
            release.continuation.yield()
            try await holder.value
            #expect(await closing.value == [.default])
            #expect(before.lease.pendingGate == gate)
            #expect(await sessions.control.settled(second) == before, "the gate still stops the agent")
            #expect(await !sessions.control.isRetiring(second))
        }
    }

    /// The idle probe sees agent control after the browser check and before the coordinator grants control.
    @Test func anIdleProbeCannotRetireAGrantInProgress() async throws {
        try await NavigationPolicyTests.withBrowser { _, daemon, browser, _ in
            let sessions = daemon.sessions
            let before = await sessions.control.settled(.default)
            let changed = try await sessions.withTakeover(of: .default, browser: browser) { () async throws(ABError) in
                let closed = await sessions.closeIdle(after: .zero, now: .now)
                #expect(closed.isEmpty)
                return try await sessions.control.takeOver(.default, owner: .cli, currentURL: "", ended: before.ended)
            }
            #expect(changed)
            #expect(await daemon.leaseEpoch(session: .default).human)
            _ = try await sessions.handBack(.default, owner: .cli, force: false)
            #expect(await sessions.closeIdle(after: .zero, now: .now) == [.default])
        }
    }

    /// The page answers the takeover after the caller left or after its browser ended. Nobody gets the session.
    @Test(arguments: ["caller", "browser"]) func aTakeoverAsksAgainBeforeTheGrant(gone: String) async throws {
        let ended = Mutex(false), sessions = Mutex<SessionManager?>(nil), wire = Mutex<ScriptedTransport?>(nil)
        try await NavigationPolicyTests.withBrowser(intercept: { command in
            let expression = command.params?["expression"]?.stringValue ?? ""
            guard expression.contains("document.title"), let manager = sessions.withLock({ $0 }) else { return nil }
            let reply: JSONValue = [
                "id": .number(Double(command.id)),
                "result": ["result": ["type": "object", "value": ["url": "https://allowed.test/", "title": ""]]]
            ]
            guard gone == "browser" else {
                ended.withLock { $0 = true }
                return [reply]
            }
            let transport = wire.withLock { $0 }
            Task {
                await manager.browserExited(.default, pid: 0)
                transport?.deliver(reply)
            }
            return []
        }, { _, daemon, browser, transport in
            _ = try await browser.activePage().dialogStatus()
            wire.withLock { $0 = transport }
            sessions.withLock { $0 = daemon.sessions }
            let failure = await #expect(throws: ABError.self) {
                try await CallerConnection.$ended.withValue({ ended.withLock { $0 } }, operation: {
                    try await daemon.sessions.takeOver(.default, owner: .cli, headed: false)
                })
            }
            #expect(failure?.code == (gone == "caller" ? .interrupted : .sessionNotFound))
            #expect(await !daemon.leaseEpoch(session: .default).human)
            #expect(await daemon.sessions.list().map(\.state) == [gone == "caller" ? .running : .crashed])
        })
    }

    /// A read began before a takeover and ends after the close. The next session must not look like the first one.
    @Test func aGenerationNeverComesBack() async throws {
        try await NavigationPolicyTests.withBrowser { _, daemon, browser, _ in
            let before = await daemon.leaseEpoch(session: .default)
            try await NavigationPolicyTests.takeOver(daemon)
            let taken = await daemon.leaseEpoch(session: .default)
            try await daemon.sessions.close(.default)
            let closed = await daemon.leaseEpoch(session: .default)
            #expect(!closed.human && closed.epoch > taken.epoch && taken.epoch > before.epoch)
            await daemon.sessions.install(.default, browser)
            #expect(await daemon.leaseEpoch(session: .default) == closed)
        }
    }

    /// The new browser of a relaunch is known already while cookies and tabs come back. Its end is a crash.
    @Test func onlyTheOutgoingBrowserOfARelaunchMayEnd() async throws {
        try await NavigationPolicyTests.withBrowser { _, daemon, _, _ in
            let sessions = daemon.sessions
            await sessions.setRelaunching(.default, outgoing: 7)
            await sessions.browserExited(.default, pid: 7)
            #expect(await sessions.list().map(\.state) == [.running])
            await sessions.browserExited(.default, pid: 0)
            #expect(await sessions.list().map(\.state) == [.crashed])
            await sessions.setRelaunching(.default, outgoing: nil)
        }
    }

    /// A browser can end before its session knows its process.
    @Test func aBrowserThatEndedWhileItStartedIsACrash() async throws {
        try await NavigationPolicyTests.withBrowser(launched: true) { _, daemon, browser, _ in
            let sessions = daemon.sessions, child = try #require(browser.process)
            await sessions.beginStart(.default)
            try await sessions.checkStarted(.default, browser)
            await sessions.browserExited(.default, pid: child.pid)
            let failure = await #expect(throws: ABError.self) {
                try await sessions.checkStarted(.default, browser)
            }
            #expect(failure?.code == .browserCrashed)
            #expect(await sessions.list().map(\.state) == [.crashed])
        }
    }
}
