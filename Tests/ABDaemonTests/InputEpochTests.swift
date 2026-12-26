import ABCDP
@testable import ABChromium
import ABCore
@testable import ABDaemon
import ABProtocol
import Synchronization
import Testing

struct InputEpochTests {
    /// A person takes and returns control while the write waits in the queue of the session.
    @Test func aWriteOfTheEarlierControlIsRefusedAtItsTurn() async throws {
        try await NavigationPolicyTests.withBrowser { _, daemon, _, transport in
            let queue = try #require(await daemon.sessions.sessions[.default]?.queue)
            let started = AsyncStream<Void>.makeStream(), release = AsyncStream<Void>.makeStream()
            let queued = AsyncStream<Void>.makeStream()
            let holder = Task {
                try await queue.enqueue { () async in
                    started.continuation.yield()
                    for await _ in release.stream { break }
                }
            }
            for await _ in started.stream { break }
            let epoch = await daemon.leaseEpoch(session: .default).epoch
            queue.observer.withLock { $0 = SessionCommandQueue.Observer { queued.continuation.yield() } }
            let write = Task {
                try await daemon.withActivePage(
                    session: .default, checkingLease: true, expectedEpoch: epoch, input: true
                ) { page async throws(ABError) in
                    try await page.send("Input.dispatchMouseEvent", params: ["type": "mousePressed"])
                }
            }
            for await _ in queued.stream { break }
            try await NavigationPolicyTests.takeOver(daemon)
            _ = try await daemon.sessions.control.release(.default, owner: .cli, force: false, currentURL: "")
            release.continuation.yield()
            try await holder.value
            let failure = await #expect(throws: ABError.self) { try await write.value }
            #expect(failure?.code == .staleRef)
            #expect(!transport.sentCommands.contains { $0.method.hasPrefix("Input.") })
        }
    }

    /// The admission of a numbered `quit` is behind it, and then a person takes the session. The router gets the close
    /// as `HostedDaemon.command` gives it after its own look.
    @Test(arguments: ["taken", "returned"]) func aQuitOfTheEarlierControlClosesNothing(step: String) async throws {
        try await NavigationPolicyTests.withBrowser { _, daemon, _, _ in
            var numbered = daemon.router
            numbered.expectedEpoch = await daemon.leaseEpoch(session: .default).epoch
            try await NavigationPolicyTests.takeOver(daemon)
            if step == "returned" {
                _ = try await daemon.sessions.control.release(.default, owner: .cli, force: false, currentURL: "")
            }
            #expect(await Self.close(numbered) == .staleRef)
            #expect(await daemon.sessions.list().map(\.state) == [.running])
            #expect(await daemon.leaseEpoch(session: .default).human == (step == "taken"))
            // `browserctl session close` has no number and closes also the session of a person.
            #expect(await Self.close(daemon.router) == nil)
            #expect(await daemon.sessions.list().isEmpty)
        }
    }

    /// The close looks at the lease while the takeover is granted.
    @Test func aQuitBesideAGrantClosesNothing() async throws {
        try await NavigationPolicyTests.withBrowser { _, daemon, browser, _ in
            let sessions = daemon.sessions, before = await sessions.control.settled(.default)
            let changed = try await sessions.withTakeover(of: .default, browser: browser) { () async throws(ABError) in
                let failure = await #expect(throws: ABError.self) {
                    try await sessions.close(.default, expectedEpoch: before.epoch)
                }
                #expect(failure?.code == .staleRef)
                return try await sessions.control.takeOver(.default, owner: .cli, currentURL: "", ended: before.ended)
            }
            #expect(changed)
            #expect(await daemon.leaseEpoch(session: .default).human)
            _ = try await sessions.handBack(.default, owner: .cli, force: false)
            let now = await daemon.leaseEpoch(session: .default).epoch
            try await sessions.close(.default, expectedEpoch: now)
            #expect(await sessions.list().isEmpty)
        }
    }

    private static func close(_ router: Router) async -> ErrorCode? {
        var connection = ConnectionState(greeted: true)
        let request = RPCRequest(id: 0, method: RPCMethod.sessionClose.rawValue, params: ["session": "default"])
        do throws(ABError) {
            _ = try await router.respond(to: request, connection: &connection).response.get()
            return nil
        } catch { return error.code }
    }
}
