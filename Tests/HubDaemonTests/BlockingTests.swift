import ABCore
import ABDaemon
import ABWebKit
import BrowserKit
import Darwin
import Foundation
import HubCatalog
import Synchronization
import Testing

@testable import HubDaemon

/// The bridge from the plain browser thread to async daemon work. The tests run on such a thread too.
@Suite(.serialized) struct BlockingTests {
    private final class Connection: Sendable {
        let ended = Atomic(false)
        let sent = Atomic(0)
        var context: BrowserContext {
            BrowserContext(
                owner: "connection", list: .browserHub, policy: .permissive, enter: BrowserContext.standalone.enter
            ) { self.ended.load(ordering: .acquiring) }
        }
    }

    private static func onThread<Value: Sendable>(_ body: @escaping @Sendable () -> Value) async -> Value {
        await withCheckedContinuation { result in
            Thread.detachNewThread { result.resume(returning: body()) }
        }
    }

    private static func failure(
        _ connection: Connection, _ work: @escaping @Sendable () async -> Void
    ) -> BrowserError? {
        BrowserContext.$current.withValue(connection.context) {
            do {
                try blocking { () async throws(ABError) in
                    await work()
                    if Task.isCancelled { throw .connectionEnded }
                }
                return nil
            } catch { return error as? BrowserError }
        }
    }

    @Test func theEndOfTheConnectionCancelsTheWork() async {
        let connection = Connection()
        let error = await Self.onThread {
            Self.failure(connection) {
                connection.ended.store(true, ordering: .releasing)
                try? await Task.sleep(for: .seconds(60))
                if !Task.isCancelled { connection.sent.add(1, ordering: .relaxed) }
            }
        }
        #expect(error?.code == "interrupted")
        let seenSent = connection.sent.load(ordering: .relaxed)
        #expect(seenSent == 0)
    }

    @Test func noWorkBeginsAfterTheEnd() async {
        let connection = Connection()
        connection.ended.store(true, ordering: .releasing)
        let error = await Self.onThread {
            Self.failure(connection) { connection.sent.add(1, ordering: .relaxed) }
        }
        #expect(error?.code == "interrupted")
        let seenSent = connection.sent.load(ordering: .relaxed)
        #expect(seenSent == 0)
    }

    /// WebKit work runs on the main thread. It opens no session for a client that is gone.
    @Test func noWebKitSessionOpensAfterTheEnd() async {
        let connection = Connection(), route = WebKitBackendRoute(home: "")
        connection.ended.store(true, ordering: .releasing)
        let error = await Self.onThread { () -> BrowserError? in
            BrowserContext.$current.withValue(connection.context) {
                do {
                    _ = try route.engine(action: "tabs", args: [:])
                    return nil
                } catch { return error as? BrowserError }
            }
        }
        #expect(error?.code == "interrupted")
        await MainActor.run {
            #expect(route.host.summaries().isEmpty)
            route.closeAll()
        }
    }

    private static func open(_ route: WebKitBackendRoute) async throws {
        _ = try await MainActor.run {
            try route.host.admit("w", action: "page", presentation: .offscreen, profile: .privateContext, arrival: nil)
        }
    }

    /// The next session of the same name is another one, so its client reads again that nothing stays.
    @Test("browser-false-persistent-profile result: webkit") func eachWebKitSessionIsToldOnce() async throws {
        let route = WebKitBackendRoute(home: ""), home = BrowserHome(folder: URL(fileURLWithPath: "/nonexistent"))
        func open() async throws { try await Self.open(route) }
        try await open()
        // One tool stands for one connection: it says the note once for each session. A call leaves the main thread.
        let tool = Mutex(BrowserTool(home: home, hosted: ["backend:webkit": route]))
        func text(_ action: String) async throws -> String {
            let reply = await Self.onThread { () -> Result<String, any Error> in
                let call = ["action": action, "backend": "webkit", "session": "w"]
                return Result { try tool.withLock { try $0.call(call).text } }
            }
            return try reply.get()
        }
        let told = "temporary profile"
        #expect(try await text("tabs").contains(told))
        #expect(try await !text("tabs").contains(told))
        #expect(try await text("quit").contains("Closed webkit session"))
        try await open()
        #expect(try await text("tabs").contains(told))
        await MainActor.run { route.closeAll() }
    }

    /// The new list refuses a quit that names another profile than the open session. The old list closes it.
    @Test func aQuitOfAnotherProfileClosesNothing() async throws {
        let route = WebKitBackendRoute(home: "")
        try await Self.open(route)
        for list in [ToolList.new, .browserHub] {
            let error = await Self.onThread { () -> BrowserError? in
                let context = BrowserContext(
                    owner: "connection", list: list, policy: .permissive, enter: BrowserContext.standalone.enter
                ) { false }
                return BrowserContext.$current.withValue(context) {
                    do {
                        try route.engine(action: "quit", args: ["session": "w", "profile": "other"]).quit()
                        return nil
                    } catch { return error as? BrowserError }
                }
            }
            #expect((error?.message.contains("uses profile private") ?? false) == (list == .new))
            #expect((error == nil) == list.isOld)
            #expect(await MainActor.run { route.host.summaries().count } == (list == .new ? 1 : 0))
        }
        await MainActor.run { route.closeAll() }
    }

    /// The task of a JSON-RPC command waits in the queue of the area. Its cancellation ends the wait.
    @Test func aCancelledTaskLeavesTheWriteQueue() async throws {
        let queue = AreaCoordination(), turns = QueueTurns(queue)
        func holder(_ owner: String) -> TurnHolder {
            TurnHolder(
                agent: "Codex", session: "thread-1", project: "", pid: getpid(), processStart: nil, owner: owner)
        }
        let resource = AutomatedChrome.resource(session: "default")
        try await turns.take(resource, by: holder("one"), purpose: "click", seconds: 0)
        let second = holder("two")
        let waiting = Task { try await turns.take(resource, by: second, purpose: "click", seconds: 60) }
        let limit = ContinuousClock.now + .seconds(5)
        while queue.snapshot().queues.isEmpty, ContinuousClock.now < limit {
            try await Task.sleep(for: .milliseconds(5))
        }
        waiting.cancel()
        let failure = await #expect(throws: ABError.self) { try await waiting.value }
        #expect(failure?.code == .interrupted)
        #expect(queue.snapshot().queues.isEmpty)
        turns.giveAll(by: "one")
    }
}
