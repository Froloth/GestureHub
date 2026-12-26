import Foundation
import HubCore
import Testing

@Suite struct BrowserScriptSectionTests {
    private let active: @Sendable () -> Bool = { false }
    private let cancelled: @Sendable () -> Bool = { true }

    @Test func skipsCancelledAndExpiredScriptsAndReleasesAfterFailure() throws {
        let deadline = ContinuousClock.now + .seconds(2)
        #expect(throws: CancellationError.self) {
            try BrowserScriptSection.run(until: deadline, cancelled: cancelled) { Issue.record("Ran cancelled script") }
        }
        #expect(throws: BrowserScriptSection.Failure.timedOut) {
            try BrowserScriptSection.run(until: .now, cancelled: active) { Issue.record("Ran expired script") }
        }
        #expect(throws: CancellationError.self) {
            try BrowserScriptSection.run(until: deadline, cancelled: active) { throw CancellationError() }
        }
        let answer = try BrowserScriptSection.run(until: deadline, cancelled: active) { 42 }
        #expect(answer == 42)
    }

    @Test func anotherScriptCannotEnterWhileOneRuns() throws {
        let deadline = ContinuousClock.now + .seconds(2)
        try BrowserScriptSection.run(until: deadline, cancelled: active) {
            let ended = DispatchSemaphore(value: 0)
            Thread.detachNewThread { [active] in
                defer { ended.signal() }
                #expect(throws: BrowserScriptSection.Failure.timedOut) {
                    try BrowserScriptSection.run(until: .now + .milliseconds(100), cancelled: active) {
                        Issue.record("Two scripts overlapped")
                    }
                }
            }
            #expect(ended.wait(timeout: .now() + 1) == .success)
        }
    }
}
