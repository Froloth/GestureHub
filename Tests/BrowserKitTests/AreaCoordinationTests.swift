import ABCore
import Foundation
import HubCore
import Synchronization
import Testing
@testable import BrowserKit

/// Two connections of one agent print the same session. Only the connection may hold a turn.
private let agent = SessionIdentity(agent: "Codex", session: "thread-1", project: "app", pid: getpid(), processStart: nil)

private func areaContext(_ owner: String, cancelled: @escaping @Sendable () -> Bool = { false }) -> BrowserContext {
    BrowserContext(owner: owner, list: .browserHub, policy: .permissive,
                   enter: { _, _ in BrowserGrant(check: {}, release: {}) }, cancelled: cancelled)
}

private final class CountingEngine: HostedEngine {
    var started: [String] = []
    func resource(_ args: [String: Any]) -> String { "browser:automated_chrome/" + (args.str("session") ?? "default") }
    func engine(action: String, args: [String: Any]) throws -> BrowserEngine {
        started.append(args.str("session") ?? "default")
        throw BrowserError(.browser, "The fixture has no browser.")
    }
    func finished(action: String, args: [String: Any]) throws {}
    func label(_ args: [String: Any]) -> String? { nil }
    func quitText(_ args: [String: Any]) -> String { "" }
}

@Suite struct AreaTurns {
    private func session(_ owner: String, _ turns: AreaCoordination, _ engine: CountingEngine = CountingEngine()) -> BrowserSession {
        let tool = BrowserTool(home: BrowserHome(folder: URL(fileURLWithPath: "/nonexistent")), hosted: ["automated_chrome": engine])
        return BrowserSession(identity: agent, tool: tool, coordination: turns, context: areaContext(owner))
    }

    private func info(_ result: [String: Any]) -> [String: Any] { result["structuredContent"] as? [String: Any] ?? [:] }
    private func text(_ result: [String: Any]) -> String {
        ((result["content"] as? [[String: Any]])?.first?["text"] as? String) ?? ""
    }

    @Test func twoConnectionsOfOneAgentWaitForEachOther() throws {
        let turns = AreaCoordination(), engine = CountingEngine()
        let key = "browser:automated_chrome/work"
        _ = try turns.acquire(key, by: BrowserCaller(agent, owner: "connection-1"), purpose: "click", seconds: 0)
        let second = session("connection-2", turns, engine)
        let refused = second.call(["action": "click", "engine": "automated_chrome", "session": "work", "element": 1, "wait": 0])
        #expect(info(refused)["kind"] as? String == "busy")
        #expect(engine.started.isEmpty)
        #expect(text(refused) == "Browser engine automated_chrome/work is held by Codex · app (PID \(getpid())), queue #1. "
            + "Retry after they finish or increase wait.")
        _ = second.call(["action": "click", "engine": "automated_chrome", "session": "other", "element": 1, "wait": 0])
        #expect(engine.started == ["other"], "another browser session has its own turn")
        turns.releaseAll("connection-1")
        _ = second.call(["action": "click", "engine": "automated_chrome", "session": "work", "element": 1, "wait": 0])
        #expect(engine.started == ["other", "work"])
        #expect(turns.snapshot().holders.isEmpty)
    }

    @Test func aWaiterIsPrintedWithItsAgentSessionAndNeverWithItsConnection() async throws {
        let turns = AreaCoordination()
        _ = try turns.acquire("browser:devtools", by: BrowserCaller(agent, owner: "connection-1"), purpose: "click", seconds: 0)
        let done = Task.detached {
            await withCheckedContinuation { (result: CheckedContinuation<Bool, Never>) in
                Thread.detachNewThread {
                    let taken = try? turns.acquire("browser:devtools", by: BrowserCaller(agent, owner: "connection-2"), purpose: "fill", seconds: 10)
                    result.resume(returning: taken != nil)
                }
            }
        }
        let limit = ContinuousClock.now + .seconds(5)
        while turns.waiting(behind: "connection-1").isEmpty, ContinuousClock.now < limit { try await Task.sleep(for: .milliseconds(5)) }
        #expect(turns.waiting(behind: "connection-1") == [CoordinationWait(resource: "browser:devtools", waiter: agent, position: 1)])
        #expect(turns.snapshot().queues == ["browser:devtools": [agent]])
        turns.release("browser:devtools", by: "connection-1")
        #expect(await done.value)
        #expect(turns.snapshot().holders == ["browser:devtools": agent])
    }

    /// Both browsers are held, so no Apple event is ever sent.
    @Test func eachAppleEventsBrowserHasItsOwnTurnUnderTheOldName() throws {
        let turns = AreaCoordination()
        let chrome = "browser:apple_events/com.google.chrome", safari = "browser:apple_events/com.apple.safari"
        _ = try turns.acquire(safari, by: BrowserCaller(agent, owner: "connection-1"), purpose: "key", seconds: 0)
        _ = try turns.acquire(chrome, by: BrowserCaller(agent, owner: "connection-3"), purpose: "key", seconds: 0)
        let second = session("connection-2", turns)
        for browser in ["safari", "chrome"] {
            let refused = second.call(["action": "key", "engine": "apple_events", "browser": browser, "key": "Enter", "wait": 0])
            #expect(info(refused)["kind"] as? String == "busy")
            #expect(text(refused).hasPrefix("Browser engine apple_events is held by Codex · app"))
        }
        #expect(Set(turns.snapshot().holders.keys) == ["browser:apple_events", chrome], "no holder is lost under the shared name")
        #expect(QueueCoordination().turn(for: chrome) == "browser:apple_events", "the standalone daemon keeps one queue")
    }
}

@Suite struct UnenforcedLimits {
    private final class FixedPage: HostedEngine {
        let enforcesLimits: Bool
        init(enforcesLimits: Bool) { self.enforcesLimits = enforcesLimits }
        func resource(_ args: [String: Any]) -> String { "browser:fixture" }
        func engine(action: String, args: [String: Any]) throws -> BrowserEngine { CDPEngine(FieldPage()) }
        func finished(action: String, args: [String: Any]) throws {}
        func label(_ args: [String: Any]) -> String? { nil }
        func quitText(_ args: [String: Any]) -> String { "" }
    }

    private func call(_ policy: PolicyConfig, enforced: Bool) -> [String: Any] {
        let context = BrowserContext(owner: "connection-1", list: .browserHub, policy: policy,
                                     enter: { _, _ in BrowserGrant(check: {}, release: {}) }, cancelled: { false })
        let tool = BrowserTool(home: BrowserHome(folder: URL(fileURLWithPath: "/nonexistent")),
                               hosted: ["devtools": FixedPage(enforcesLimits: enforced)])
        return BrowserSession(identity: agent, tool: tool, coordination: AreaCoordination(), context: context)
            .call(["engine": "devtools", "action": "tabs"])
    }

    @Test("browser-R18 result") func anEngineThatCannotEnforceALimitSaysSo() {
        let limits = PolicyConfig(denyDomains: ["ads.test"])
        func text(_ result: [String: Any]) -> String { (result["content"] as? [[String: Any]])?.first?.str("text") ?? "" }
        let open = call(limits, enforced: false)
        #expect((open["structuredContent"] as? [String: Any])?.str("limits") == "not_enforced")
        #expect(text(open) == "Tabs:\n\nThe domain and script limits of this client do not apply here: devtools cannot enforce them. "
            + "Only chromium can.")
        for result in [call(limits, enforced: true), call(.permissive, enforced: false)] {
            #expect(text(result) == "Tabs:")
            #expect((result["structuredContent"] as? [String: Any])?["limits"] == nil)
        }
    }
}

/// The end of a connection as the host reports it.
private final class Connection: Sendable {
    let ended = Atomic(false)
    func end() { ended.store(true, ordering: .releasing) }
    var context: BrowserContext { areaContext("connection-2") { self.ended.load(ordering: .acquiring) } }
}

/// A page with one text field. It records the input that reaches it.
private final class FieldPage: CDPTransport {
    var world: IsolatedWorld?, sent: [String] = []
    var onPress: (() throws -> Void)?, onKey: (() throws -> Void)?
    /// Runs before each script of the page.
    var onScript: (() -> Void)?
    var appName: String { "Fixture" }
    var pid: pid_t? { nil }
    func requests() throws -> [[String: Any]] { [] }
    func tabs() throws -> String { "Tabs:" }
    func nav(_ action: String, _ argument: String) throws { sent.append(action) }
    func quit() throws {}
    func cdp(_ method: String, _ params: [String: Any]) throws -> [String: Any] {
        switch method {
        case "Page.getFrameTree": return ["frameTree": ["frame": ["id": "main"]]]
        case "Page.createIsolatedWorld": return ["executionContextId": 1]
        case "Runtime.evaluate":
            onScript?()
            let source = params.str("expression") ?? ""
            if source.contains("return center();") {
                return ["result": ["value": ["x": 4.0, "y": 7.0, "documentID": "one", "link": false] as [String: Any]]]
            }
            return ["result": ["value": source.contains("isContentEditable") ? "field" : "other"]]
        default:
            sent.append(params.str("type") ?? method)
            if params.str("type") == "mousePressed" { try onPress?() }
            if params.str("type") == "rawKeyDown" { try onKey?() }
            return [:]
        }
    }
}

@Suite struct AreaCancellation {
    @Test func aClickThatWaitsForItsTurnIsNeverSentAfterTheConnectionEnds() async throws {
        let turns = AreaCoordination(), connection = Connection(), key = "browser:automated_chrome/default"
        _ = try turns.acquire(key, by: BrowserCaller(agent, owner: "connection-1"), purpose: "click", seconds: 0)
        let answer = Task.detached {
            await withCheckedContinuation { (result: CheckedContinuation<(Bool, Int), Never>) in
                Thread.detachNewThread {
                    let engine = CountingEngine()
                    let tool = BrowserTool(home: BrowserHome(folder: URL(fileURLWithPath: "/nonexistent")), hosted: ["automated_chrome": engine])
                    let session = BrowserSession(identity: agent, tool: tool, coordination: turns, context: connection.context)
                    let reply = session.call(["action": "click", "engine": "automated_chrome", "element": 1, "wait": 20])
                    result.resume(returning: (interrupted(reply), engine.started.count))
                }
            }
        }
        let limit = ContinuousClock.now + .seconds(5)
        while turns.waiting(behind: "connection-1").isEmpty, ContinuousClock.now < limit { try await Task.sleep(for: .milliseconds(5)) }
        connection.end()
        turns.wakeWaiters()
        let clock = ContinuousClock(), began = clock.now
        let (ended, started) = await answer.value
        #expect(ended && started == 0)
        #expect(clock.now - began < .seconds(5), "the holder still has the turn")
        #expect(turns.snapshot().queues.isEmpty)
        #expect(turns.snapshot().holders.count == 1)
    }

    @Test func aCallThatWaitsForASectionEndsWithItsConnection() async throws {
        let connection = Connection(), section = NSRecursiveLock()
        let held = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
        let ended: Bool = await withCheckedContinuation { result in
            Thread.detachNewThread {
                Thread.detachNewThread {
                    section.withLock {
                        held.signal()
                        _ = release.wait(timeout: .now() + 20)
                    }
                }
                held.wait()
                Thread.detachNewThread {
                    usleep(100_000)
                    connection.end()
                }
                let failure = #expect(throws: BrowserError.self) {
                    try BrowserContext.$current.withValue(connection.context) { try enterSection(section) }
                }
                release.signal()
                result.resume(returning: failure?.code == "interrupted")
            }
        }
        #expect(ended)
    }

    /// Every release follows its press. Nothing else of the fill is sent.
    @Test(arguments: [false, true])
    func aPressedButtonIsLiftedAndTheRestIsNotSent(replyLost: Bool) throws {
        let connection = Connection(), page = FieldPage()
        page.onPress = {
            connection.end()
            guard replyLost else { return }
            var lost = BrowserError.connectionEnded
            lost.commandDispatched = true
            throw lost
        }
        let failure = #expect(throws: BrowserError.self) {
            try BrowserContext.$current.withValue(connection.context) { try CDPEngine(page).fill(1, "text") }
        }
        #expect(page.sent == ["mouseMoved", "mousePressed", "mouseReleased"])
        #expect(failure?.sent == ["fill"])
    }

    /// The client is still there. Only the answer of the press is lost, so its release belongs to it all the same.
    @Test("browser-R15 result", arguments: [true, false]) func aPressThatWentOutHasExactlyOneRelease(wentOut: Bool) {
        var failure = BrowserError(.browser, "No answer.")
        failure.commandDispatched = wentOut
        let page = FieldPage()
        page.onPress = { throw failure }
        page.onKey = { throw failure }
        #expect(throws: BrowserError.self) { try CDPEngine(page).click(1) }
        #expect(page.sent == ["mouseMoved", "mousePressed"] + (wentOut ? ["mouseReleased"] : []))
        page.sent = []
        #expect(throws: BrowserError.self) { try CDPEngine(page).press("cmd+a") }
        #expect(page.sent == ["rawKeyDown"] + (wentOut ? ["keyUp"] : []))
    }

    /// The connection ends between the check of the document and cmd+a. A key that never went down does not go up.
    @Test func anEndBetweenTwoPressesSendsNoRelease() {
        let connection = Connection(), page = FieldPage(), engine = CDPEngine(page)
        engine.expectedDocument = "other"
        page.onScript = { if page.sent.last == "mouseReleased" { connection.end() } }
        let failure = #expect(throws: BrowserError.self) {
            try BrowserContext.$current.withValue(connection.context) { try engine.fill(1, "text") }
        }
        #expect(page.sent == ["mouseMoved", "mousePressed", "mouseReleased"])
        #expect(failure?.code == "interrupted")
        #expect(failure?.sent == ["moved the pointer to element 1", "clicked element 1"])
    }

    /// The caller looks at its connection only from time to time. The script thread asks it itself before the start.
    @Test("browser-R21 result: script") func aScriptAsksTheConnectionRightBeforeItStarts() {
        let connection = Connection(), ran = Atomic(false)
        let context = areaContext("connection-2") {
            if Thread.current === AppleScriptThread.shared { connection.end() }
            return connection.ended.load(ordering: .acquiring)
        }
        let failure = #expect(throws: BrowserError.self) {
            try BrowserContext.$current.withValue(context) {
                try AppleScriptThread.shared.sync { ran.store(true, ordering: .releasing) }
            }
        }
        #expect(failure?.code == "interrupted")
        let seen = ran.load(ordering: .acquiring)
        #expect(!seen)
    }

    /// A section of this process has a bound too. The caller learns that nothing was sent.
    @Test func aPrivateSectionIsNotWaitedForWithoutEnd() async {
        let section = NSRecursiveLock(), held = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
        let code: String? = await withCheckedContinuation { result in
            Thread.detachNewThread {
                Thread.detachNewThread {
                    section.withLock {
                        held.signal()
                        release.wait()
                    }
                }
                held.wait()
                let failure = #expect(throws: BrowserError.self) { try enterSection(section, seconds: 0.05) }
                release.signal()
                result.resume(returning: failure?.kind == .busy ? failure?.code : nil)
            }
        }
        #expect(code == "resourceBusy")
        #expect(sectionWait == 35)
    }

    @Test func aScriptLeavesTheScriptThreadWithItsConnection() throws {
        let job = ScriptJob { Issue.record("a script without a caller ran") }
        let failure = #expect(throws: BrowserError.self) { try job.wait(cancelled: { true }) }
        #expect(failure?.code == "interrupted")
        job.run(limit: 35)
    }

    @Test func waitingForAPageEndsWithItsConnection() {
        let connection = Connection(), page = FieldPage()
        connection.end()
        let failure = #expect(throws: BrowserError.self) {
            try BrowserContext.$current.withValue(connection.context) {
                try waitForPage(CDPEngine(page), selector: nil, seconds: 30, sleep: { _ in })
            }
        }
        #expect(failure?.code == "interrupted")
    }
}

private func interrupted(_ result: [String: Any]) -> Bool {
    (result["structuredContent"] as? [String: Any])?.str("code") == "interrupted"
}
