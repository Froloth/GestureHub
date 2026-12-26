import ABCore
import ABDaemon
import BrowserKit
import Darwin
import Foundation
import HubCatalog
import HubCore
import Synchronization
import Testing

@testable import HubDaemon

/// A WebKit session without a window: the real one comes to the front when a person takes it. The rules are those of
/// `WebKitHost`, the page is a fake.
private final class WindowlessWebKit: HostedEngine, Sendable {
    private let control = Mutex(BackendControl())
    private let page: AutomatedChromeEngine

    init(_ backend: FakeBackend) { page = AutomatedChromeEngine(backend: backend) }

    func resource(_: [String: Any]) -> String { "browser:backend/webkit/default" }
    func arrival(_: [String: Any]) -> String? { String(control.withLock { $0.generation }) }
    func generation(_ args: [String: Any]) -> String? { arrival(args) }
    func finished(action _: String, args _: [String: Any]) {}
    func label(_: [String: Any]) -> String? { nil }
    func quitText(_: [String: Any]) -> String { "" }

    func lease(_: [String: Any]) -> SessionLease? {
        control.withLock { SessionLease(human: $0.isHuman, generation: String($0.generation)) }
    }

    func engine(action: String, args: [String: Any]) throws -> any BrowserEngine {
        let now = control.withLock { $0 }
        let arrival = (args["_arrival"] as? String).flatMap(Int.init) ?? now.generation
        if let refusal = now.admission(of: action, session: "default")
            ?? now.intentionCheck(arrival: arrival, action: action, session: "default") {
            throw BrowserError(.refused, refusal.message)
        }
        return try page.engine(action: action, args: args)
    }

    func perform(action: String, args: [String: Any]) throws -> String? {
        guard action == "control" else { return nil }
        let request = try BackendArguments.control(args)
        try control.withLock { control in
            switch request.op {
            case "take": try control.take(owner: request.owner)
            case "release": try control.release(owner: request.owner, force: request.force)
            default: break
            }
        }
        return "done"
    }
}

/// The control calls of the person take no turn of the queue of the agents. The lease keeps the order instead.
@Suite(.serialized) struct ControlTurnTests {
    private final class Area: Sendable {
        let backend = FakeBackend()
        let queue = AreaCoordination()
        let kind: String
        private let route: any HostedEngine & Sendable
        private let isWriting = Mutex(false)
        private let goOn = DispatchSemaphore(value: 0)

        init(_ kind: String) {
            self.kind = kind
            route = kind == "webkit" ? WindowlessWebKit(backend) : ChromiumBackendRoute(
                chrome: AutomatedChromeEngine(backend: backend),
                environment: ["BROWSERHUB_AUTOMATED_CHROME": "/usr/bin/true"], home: "/nonexistent")
            // The first script runs until the test lets it go on.
            backend.during.withLock { moment in
                moment = PageMoment { [self] method in
                    guard method == "Runtime.evaluate", isWriting.withLock({ value in
                        defer { value = true }
                        return !value
                    }) else { return }
                    _ = goOn.wait(timeout: .now() + 40)
                }
            }
        }

        var isBusy: Bool { isWriting.withLock { $0 } }
        func finishTheWrite() { goOn.signal() }

        /// The text of the answer, and whether it is an error. A session of the tool belongs to one thread.
        func call(_ name: String, _ arguments: [String: any Sendable]) async -> (text: String, isError: Bool) {
            await withCheckedContinuation { result in
                Thread.detachNewThread { [self] in
                    let who = SessionIdentity(agent: name, session: name, project: "", pid: getpid(), processStart: nil)
                    let context = BrowserContext(
                        owner: name, list: .browserHub, policy: .permissive,
                        enter: { _, _ in BrowserGrant(check: {}, release: {}) }, cancelled: { false })
                    let tool = BrowserTool(home: BrowserHome(folder: URL(fileURLWithPath: "/nonexistent")),
                                           hosted: [backendEngineName(kind): route])
                    let session = BrowserSession(identity: who, tool: tool, coordination: queue, context: context)
                    let reply = session.call(arguments.merging(["backend": kind]) { $1 })
                    let text = (reply["content"] as? [[String: Any]])?.first?["text"] as? String ?? ""
                    result.resume(returning: (text, reply["isError"] as? Bool == true))
                }
            }
        }

        func control(_ operation: String) async -> (text: String, isError: Bool) {
            let owner = operation == "status" ? [:] : ["owner": "GestureHub"]
            return await call("person", owner.merging(
                ["action": "control", "op": operation, "_interface": "terminal"]) { $1 })
        }

        /// The names in the queue: who holds the session, and who waits for it.
        var turns: [[String]] {
            let now = queue.snapshot()
            return [now.holders.values.map(\.agent), now.queues.values.flatMap { $0.map(\.agent) }]
        }
    }

    private func eventually(_ condition: () -> Bool) async -> Bool {
        let end = ContinuousClock.now + .seconds(10)
        while !condition(), ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(5)) }
        return condition()
    }

    @Test(arguments: ["chromium", "webkit"])
    func thePersonNeverWaitsBehindAnAgent(kind: String) async throws {
        let area = Area(kind)
        async let long = area.call("writer", ["action": "js", "code": "1"])
        try #require(await eventually { area.isBusy })
        async let late = area.call("waiter", ["action": "key", "key": "Enter", "wait": 30])
        try #require(await eventually { area.turns == [["writer"], ["waiter"]] })

        for operation in ["status", "take", "status"] {
            let begin = ContinuousClock.now
            let answer = await area.control(operation)
            #expect(!answer.isError && ContinuousClock.now - begin < .seconds(5), "\(operation): \(answer.text)")
            #expect(area.turns == [["writer"], ["waiter"]], "the person is in no list")
        }
        area.finishTheWrite()
        _ = await long
        let refused = await late
        #expect(refused.isError, "a write from before the takeover does not run: \(refused.text)")
        #expect(!area.backend.calls.withLock { $0.contains { $0.contains("dispatchKeyEvent") } })
        #expect(area.turns == [[], []])

        #expect(await !area.control("release").isError)
        let next = await area.call("waiter", ["action": "key", "key": "Enter"])
        #expect(!next.isError, "\(next.text)")
        #expect(area.turns == [[], []])
    }
}
