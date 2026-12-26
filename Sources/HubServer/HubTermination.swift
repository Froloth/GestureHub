public import AppKit
import Foundation

/// AppKit enters a modal loop after terminateLater. A main-queue callback alone
/// cannot guarantee delivery there, so the reply goes to that loop.
@MainActor
public final class HubTermination {
    private var started = false
    private var pending = false

    public init() {}

    public func request(_ server: HubListener, reply: @escaping @MainActor @Sendable () -> Void)
    -> NSApplication.TerminateReply {
        let deadline = DispatchTime.now() + 5
        return request(busy: server.needsDrain, shutdown: { server.shutdown(until: deadline) }, reply: reply)
    }

    package func request(busy: Bool, limit: TimeInterval = 5,
                         shutdown: @escaping @Sendable () -> Void,
                         reply: @escaping @MainActor @Sendable () -> Void) -> NSApplication.TerminateReply {
        guard !started else { return pending ? .terminateLater : .terminateNow }
        started = true
        pending = busy
        let finish: @Sendable () -> Void = { [self] in
            RunLoop.main.perform(inModes: [.common, .modalPanel]) {
                MainActor.assumeIsolated {
                    guard self.pending else { return }
                    self.pending = false
                    reply()
                }
            }
            CFRunLoopWakeUp(CFRunLoopGetMain())
        }
        let ended = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            shutdown()
            ended.signal()
        }
        // Its own thread keeps the limit when the threads of the global queue are all taken.
        if busy {
            Thread.detachNewThread {
                _ = ended.wait(timeout: .now() + limit)
                finish()
            }
        }
        return busy ? .terminateLater : .terminateNow
    }
}
