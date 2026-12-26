import ABCDP
@testable import ABChromium
import ABCore
@testable import ABDaemon
import ABProtocol
import Synchronization
import Testing

private extension SessionManager {
    /// A session whose browser shuts down until `stream` has an element.
    func holdClosing(_ id: SessionID, until stream: AsyncStream<Void>) {
        let task = Task {
            for await _ in stream { break }
            closing[id] = nil
        }
        closing[id] = Closing(task: task, profile: nil)
    }

    /// Runs `body` on this actor. Nothing else runs here between `begun` and the first wait of `body`.
    func onActor(
        begun: AsyncStream<Void>.Continuation, _ body: @Sendable (isolated SessionManager) async throws -> Void
    ) async throws {
        begun.yield()
        try await body(self)
    }

    /// Returns when this actor is free: whatever ran here before waits now.
    func pass() {}
}

/// The end of a connection cancels the task of its command. Nothing of that command may be sent afterwards.
struct CommandCancellationTests {
    private final class Probe: Sendable {
        let trace = Mutex<[String]>([])
        let started = AsyncStream<Void>.makeStream()
        let release = AsyncStream<Void>.makeStream()
        let ended = Mutex(false)

        /// Runs `body` for a caller whose connection ends when `ended` says so. Its task is never cancelled.
        func calling<T: Sendable>(_ body: @Sendable () async throws -> T) async throws -> T {
            try await CallerConnection.$ended.withValue({ self.ended.withLock { $0 } }, operation: {
                try await body()
            })
        }

        func add(_ entry: String) { trace.withLock { $0.append(entry) } }
    }

    private static func holding(_ queue: SessionCommandQueue, _ probe: Probe) async -> Task<Int, any Error> {
        let task = Task {
            try await queue.enqueue { () async -> Int in
                probe.started.continuation.yield()
                for await _ in probe.release.stream { break }
                return 1
            }
        }
        for await _ in probe.started.stream { break }
        return task
    }

    @Test func aQueuedCommandLeavesTheQueueWhenItsCallerLeaves() async throws {
        let queue = SessionCommandQueue(), probe = Probe()
        let holder = await Self.holding(queue, probe)
        let waiting = AsyncStream<Void>.makeStream()
        queue.observer.withLock { $0 = SessionCommandQueue.Observer { waiting.continuation.yield() } }
        let queued = Task {
            try await queue.enqueue { () async -> Int in
                probe.add("sent")
                return 2
            }
        }
        for await _ in waiting.stream { break }
        queued.cancel()
        // The command before it still runs: the answer does not wait for it.
        let failure = await #expect(throws: ABError.self) { try await queued.value }
        #expect(failure?.code == .interrupted)
        probe.release.continuation.yield()
        #expect(try await holder.value == 1)
        #expect(try await queue.enqueue { () async -> Int in 3 } == 3)
        #expect(probe.trace.withLock { $0 }.isEmpty)
        await queue.finish()
    }

    /// The connection ends while the command waits. Nobody told the queue, so the queue asks at the turn.
    @Test("browser-R21 result: queue") func aCommandAsksItsConnectionWhenItsTurnComes() async throws {
        let queue = SessionCommandQueue(), probe = Probe()
        let holder = await Self.holding(queue, probe)
        let waiting = AsyncStream<Void>.makeStream()
        queue.observer.withLock { $0 = SessionCommandQueue.Observer { waiting.continuation.yield() } }
        let queued = Task {
            try await probe.calling {
                try await queue.enqueue { () async -> Int in
                    probe.add("sent")
                    return 2
                }
            }
        }
        for await _ in waiting.stream { break }
        probe.ended.withLock { $0 = true }
        probe.release.continuation.yield()
        _ = try await holder.value
        let failure = await #expect(throws: ABError.self) { try await queued.value }
        #expect(failure?.code == .interrupted)
        #expect(probe.trace.withLock { $0 }.isEmpty)
        await queue.finish()
    }

    /// The session closed because its caller left. The next command of that caller must not open it again.
    @Test func noSessionOpensForACallerThatLeftDuringTheClose() async throws {
        try await NavigationPolicyTests.withBrowser { _, daemon, _, _ in
            let sessions = daemon.sessions, gone = try SessionID("gone"), probe = Probe()
            await sessions.holdClosing(gone, until: probe.release.stream)
            let call = Task {
                try await probe.calling {
                    try await sessions.onActor(begun: probe.started.continuation) { manager in
                        try await manager.withPage(of: gone, autoOpen: true) { _, _, _ in }
                    }
                }
            }
            for await _ in probe.started.stream { break }
            await sessions.pass()
            probe.ended.withLock { $0 = true }
            probe.release.continuation.yield()
            let failure = await #expect(throws: ABError.self) { try await call.value }
            #expect(failure?.code == .interrupted, "a launch would answer that there is no browser")
        }
    }

    /// The same for a browser that runs elsewhere: it is not contacted.
    @Test func noBrowserIsContactedForACallerThatLeftDuringTheClose() async throws {
        try await NavigationPolicyTests.withBrowser { _, daemon, _, _ in
            let sessions = daemon.sessions, gone = try SessionID("gone"), probe = Probe()
            await sessions.holdClosing(gone, until: probe.release.stream)
            let call = Task {
                try await probe.calling {
                    try await sessions.onActor(begun: probe.started.continuation) { manager in
                        _ = try await manager.connect(gone, endpoint: "ws://127.0.0.1:1/")
                    }
                }
            }
            for await _ in probe.started.stream { break }
            await sessions.pass()
            probe.ended.withLock { $0 = true }
            probe.release.continuation.yield()
            let failure = await #expect(throws: ABError.self) { try await call.value }
            #expect(failure?.code == .interrupted, "an attachment would answer that there is no browser")
        }
    }

    /// The queue took the command out, and its caller left before it began.
    @Test(arguments: [true, false]) func aCommandOfACallerThatLeftNeverBegins(stops: Bool) async {
        let caller = CommandCaller(), probe = Probe()
        caller.leave()
        let result = await caller.run(stops: stops) { () async -> Int in
            probe.add("sent")
            return 1
        }
        #expect(throws: ABError.self) { try result.get() }
        #expect(probe.trace.withLock { $0 }.isEmpty)
    }

    /// The command began, but it did not send yet.
    @Test func aCommandThatWasTakenStopsBeforeItsSend() async throws {
        let queue = SessionCommandQueue(), probe = Probe()
        let taken = Task {
            try await queue.enqueue { () async throws(ABError) -> Int in
                probe.started.continuation.yield()
                try? await Task.sleep(for: .seconds(30))
                if Task.isCancelled { throw .connectionEnded }
                probe.add("sent")
                return 1
            }
        }
        for await _ in probe.started.stream { break }
        taken.cancel()
        let failure = await #expect(throws: ABError.self) { try await taken.value }
        #expect(failure?.code == .interrupted)
        #expect(probe.trace.withLock { $0 }.isEmpty)
        await queue.finish()
    }

    /// A relaunch closes one browser and starts the next. Half of it would lose the session.
    @Test func anExchangeThatBeganRunsToItsEnd() async throws {
        let queue = SessionCommandQueue(), probe = Probe()
        let exchange = Task {
            try await queue.enqueue(stops: false) { () async -> Bool in
                probe.started.continuation.yield()
                for await _ in probe.release.stream { break }
                return Task.isCancelled
            }
        }
        for await _ in probe.started.stream { break }
        exchange.cancel()
        probe.release.continuation.yield()
        #expect(try await exchange.value == false)
        await queue.finish()
    }

    @Test func aPressedButtonIsReleasedWhenTheCallerLeaves() async throws {
        let pressed = AsyncStream<Void>.makeStream()
        try await NavigationPolicyTests.withBrowser(intercept: { command in
            guard command.params?["type"] == "mousePressed" else { return nil }
            pressed.continuation.yield()
            return []
        }, { _, daemon, _, transport in
            let click = Task {
                try await daemon.router.withPage(of: .default, tab: nil) { page async throws(ABError) in
                    try await ActionExecutor.dispatchMouseClick(
                        point: TargetResolver.Point(x: 4, y: 7), button: .left, count: 2, sessionID: "main", on: page)
                }
            }
            for await _ in pressed.stream { break }
            click.cancel()
            await #expect(throws: ABError.self) { try await click.value }
            func types() -> [String] {
                transport.sentCommands.filter { $0.method == "Input.dispatchMouseEvent" }
                    .compactMap { $0.params?["type"]?.stringValue }
            }
            #expect(types() == ["mouseMoved", "mousePressed", "mouseReleased"],
                    "the release went out before the turn was free, and the second click is never sent")
        })
    }

    @Test func aRouterRefusesTheRequestOfAConnectionThatEnded() async throws {
        try await NavigationPolicyTests.withBrowser { _, daemon, _, transport in
            var connection = ConnectionState(greeted: true)
            connection.cancelled = { true }
            let before = transport.sentCommands.count
            let request = RPCRequest(id: 1, method: "page.reload", params: ["session": "default"])
            let reply = await daemon.router.respond(to: request, connection: &connection)
            let failure = #expect(throws: ABError.self) { try reply.response.get() }
            #expect(failure?.code == .interrupted)
            #expect(transport.sentCommands.count == before)
        }
    }
}
