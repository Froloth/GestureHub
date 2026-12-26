import Foundation
@testable import MacControl
import Testing

private func browserMessage(_ id: Int, _ engine: String) -> [String: Any] {
    [
        "id": id, "method": "tools/call",
        "params": ["name": "browser", "arguments": ["action": "click", "engine": engine]]
    ]
}

/// These calls name an engine that no other test has, and the catalog would refuse it.
func unchecked(_: String, _ input: [String: Any], _: CallerList) -> CheckedArguments { (input, []) }

extension AgentSession {
    func performUnchecked(_ msg: [String: Any], run: ([String: Any], MacCall) -> [String: Any]?) -> [String: Any]? {
        performRequest(msg, check: unchecked, acquire: { try $0.acquire($1) }, run: run)
    }
}

private func waitForSignal(_ signal: DispatchSemaphore) throws {
    try #require(signal.wait(timeout: .now() + 10) == .success)
}

final class ScriptBlock {
    let owner: AgentSession
    init(owner: AgentSession = AgentSession()) { self.owner = owner }
    let engine = UUID().uuidString
    let started = DispatchSemaphore(value: 0)
    let reply = DispatchSemaphore(value: 0)
    let release = DispatchSemaphore(value: 0)

    func start() throws {
        owner.dispatchQueue.async { [self] in
            _ = owner.performUnchecked(browserMessage(11, engine)) { _, call in
                do {
                    try MacScriptThread.shared.runScript(call: call) {
                        #expect(!Thread.isMainThread)
                        self.started.signal()
                        #expect(self.release.wait(timeout: .now() + 30) == .success)
                    }
                } catch let error as ToolError {
                    #expect(error.reason == .cancelled)
                } catch { Issue.record(error) }
                return nil
            }
            reply.signal()
        }
        try waitForSignal(started)
    }

    func cancel() throws {
        owner.cancelRequest(11)
        try waitForSignal(reply)
        #expect(coordination.holder(for: .browser(engine))?.sessionID == owner.activityID.uuidString)
    }
}

@Suite(.serialized)
struct ScriptTests {
    /// The test itself is on the main thread and goes on while the script runs. It does not wait for that thread from
    /// another one: a test that is on it can wait there for the turn of its own script, behind this one.
    @MainActor @Test func scriptDoesNotBlockMain() throws {
        let block = ScriptBlock()
        let closed = DispatchSemaphore(value: 0)
        defer { block.release.signal() }
        #expect(Thread.isMainThread)
        try block.start()
        try block.cancel()
        block.owner.finishConnection { closed.signal() }
        #expect(coordination.holder(for: .browser(block.engine)) != nil)
        block.release.signal()
        try waitForSignal(closed)
        #expect(coordination.holder(for: .browser(block.engine)) == nil)
    }

    @Test func runningScriptDelaysNextToolOnly() throws {
        let block = ScriptBlock()
        let owner = block.owner
        let waiting = DispatchSemaphore(value: 0)
        let ran = DispatchSemaphore(value: 0)
        defer { block.release.signal() }
        try block.start()
        try block.cancel()
        owner.dispatchQueue.async {
            #expect(owner.performRequest(["method": "ping", "id": 12])?.dict("result")?.isEmpty == true)
            #expect(owner.performRequest(["method": "tools/list", "id": 13])?.dict("result")?["tools"] != nil)
            owner.pendingWaitStarted = { waiting.signal() }
            _ = owner.performUnchecked(browserMessage(14, block.engine)) { _, _ in
                #expect(owner.pendingTurn == nil)
                ran.signal()
                return nil
            }
        }
        try waitForSignal(waiting)
        #expect(ran.wait(timeout: .now()) == .timedOut)
        block.release.signal()
        try waitForSignal(ran)
    }

    @Test func queuedScriptWithdraws() throws {
        let block = ScriptBlock()
        defer { block.release.signal() }
        try block.start()
        for cancel in [true, false] {
            let client = AgentSession()
            let ready = DispatchSemaphore(value: 0)
            let next = DispatchSemaphore(value: 0)
            let engine = UUID().uuidString
            client.dispatchQueue.async {
                _ = client.performUnchecked(browserMessage(1, engine)) { _, call in
                    checkWithdrawal(call, ready: ready, cancel: cancel)
                    return nil
                }
                #expect(client.pendingTurn == nil)
                _ = client.performUnchecked(browserMessage(2, engine)) { _, _ in
                    next.signal()
                    return nil
                }
            }
            try waitForSignal(ready)
            if cancel { client.cancelRequest(1) }
            try waitForSignal(next)
        }
        block.release.signal()
        try waitForSignal(block.reply)
    }

    private func checkWithdrawal(_ call: MacCall, ready: DispatchSemaphore, cancel: Bool) {
        let queued = { _ = ready.signal() }
        do {
            _ = try MacScriptThread.shared.runScript(call: call, startLimit: cancel ? 20 : 0, queued: queued) {
                Issue.record("A withdrawn script ran")
            }
            Issue.record("A queued script unexpectedly succeeded")
        } catch let error as ToolError {
            #expect(error.reason == (cancel ? .cancelled : .resourceBusy))
        } catch { Issue.record(error) }
    }

    @Test func runningScriptTimeoutIsUncertain() throws {
        let release = DispatchSemaphore(value: 0)
        let call = MacCall(AgentSession())
        defer { release.signal() }
        do {
            try MacScriptThread.shared.runScript(call: call, replyLimit: 0) {
                #expect(release.wait(timeout: .now() + 10) == .success)
            }
            Issue.record("Timed-out script succeeded")
        } catch let error as ToolError {
            #expect(error.reason == .partialExecution)
            #expect(error.message.contains("uncertain"))
        }
        release.signal()
        #expect(call.client.scripts.wait(timeout: .now() + 10) == .success)
    }
}
