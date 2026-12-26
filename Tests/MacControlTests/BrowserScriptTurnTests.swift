import CoreFoundation
import Foundation
import HubCore
@testable import MacControl
import Synchronization
import Testing

extension ScriptTests {
    private static func section(_ seconds: Double, _ body: () -> Void) throws {
        try BrowserScriptSection.run(until: .now + .seconds(seconds), cancelled: { false }, body)
    }

    /// The other browser code runs a script. This one is only queued, so nothing was sent.
    @Test func aScriptWaitsForTheOtherBrowserCode() throws {
        for isCancelled in [false, true] {
            let runs = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0), done = DispatchGroup()
            DispatchQueue.global().async(group: done) {
                #expect(throws: Never.self) {
                    try Self.section(20) {
                        runs.signal()
                        _ = release.wait(timeout: .now() + 20)
                    }
                }
            }
            try #require(runs.wait(timeout: .now() + 25) == .success)
            let client = AgentSession(), call = MacCall(client)
            if isCancelled { DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { client.disconnect() } }
            let error = #expect(throws: ToolError.self) {
                try MacScriptThread.shared.runScript(call: call, startLimit: isCancelled ? 20 : 0.3) {
                    Issue.record("Two scripts at a time")
                }
            }
            #expect(error?.reason == (isCancelled ? .cancelled : .resourceBusy) && error?.target == .unknown)
            #expect(client.scripts.wait(timeout: .now()) == .success)
            release.signal()
            #expect(done.wait(timeout: .now() + 10) == .success)
            var hasRun = false
            try MacScriptThread.shared.runScript(call: MacCall(AgentSession())) { hasRun = true }
            #expect(hasRun)
        }
    }

    @Test func anAbandonedScriptKeepsItsTurn() throws {
        let block = ScriptBlock()
        defer { block.release.signal() }
        try block.start()
        try block.cancel()
        #expect(throws: BrowserScriptSection.Failure.self) {
            try Self.section(0.2) { Issue.record("Two scripts at a time") }
        }
        block.release.signal()
        try Self.section(20) {}
    }

    /// The first script runs the loop of its thread while it waits for the reply.
    @Test func aScriptNeverRunsInsideAnother() throws {
        let runs = DispatchSemaphore(value: 0), queued = DispatchSemaphore(value: 0), done = DispatchGroup()
        let order = Mutex<[Int]>([])
        DispatchQueue.global().async(group: done) {
            #expect(throws: Never.self) {
                try MacScriptThread.shared.runScript(call: MacCall(AgentSession())) {
                    runs.signal()
                    _ = queued.wait(timeout: .now() + 10)
                    CFRunLoopRunInMode(.defaultMode, 0.3, false)
                    order.withLock { $0.append(1) }
                }
            }
        }
        try #require(runs.wait(timeout: .now() + 30) == .success)
        let second = MacCall(AgentSession())
        try MacScriptThread.shared.runScript(call: second, startLimit: 10, queued: { _ = queued.signal() }, operation: {
            order.withLock { $0.append(2) }
        })
        #expect(done.wait(timeout: .now() + 10) == .success)
        #expect(order.withLock { $0 } == [1, 2])
    }
}
