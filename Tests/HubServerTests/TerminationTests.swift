import AppKit
import Foundation
import HubServer
import Synchronization
import Testing

struct TerminationTests {
    @Test @MainActor func modalQuit() throws {
        for timeout in [false, true] {
            let quit = HubTermination()
            let released = DispatchSemaphore(value: 0)
            let running = DispatchSemaphore(value: 0)
            let ended = DispatchSemaphore(value: 0)
            let replies = Mutex(0)
            let start: @MainActor () -> NSApplication.TerminateReply = {
                quit.request(busy: true, limit: timeout ? 0 : 60, shutdown: {
                    #expect(!Thread.isMainThread)
                    running.signal()
                    if timeout { _ = released.wait(timeout: .now() + 10) }
                    ended.signal()
                }, reply: {
                    #expect(Thread.isMainThread)
                    replies.withLock { $0 += 1 }
                })
            }
            #expect(start() == .terminateLater)
            #expect(start() == .terminateLater)
            try #require(running.wait(timeout: .now() + 5) == .success)
            let deadline = Date().addingTimeInterval(5)
            let keeper = Timer(timeInterval: 10, repeats: false) { _ in }
            RunLoop.main.add(keeper, forMode: .modalPanel)
            defer { keeper.invalidate() }
            while replies.withLock({ $0 }) == 0 && Date() < deadline {
                _ = RunLoop.main.run(mode: .modalPanel, before: deadline)
            }
            released.signal()
            #expect(ended.wait(timeout: .now() + 5) == .success)
            #expect(start() == .terminateNow)
            #expect(running.wait(timeout: .now()) == .timedOut)
            #expect(replies.withLock { $0 } == 1)
        }
        let idle = HubTermination()
        #expect(idle.request(busy: false, shutdown: {}, reply: { Issue.record("Idle reply") }) == .terminateNow)
    }
}
