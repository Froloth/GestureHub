internal import BrowserKit
internal import Foundation
internal import Synchronization

/// How long a caller that left still waits for its cancelled work, so an input that began is
/// seen to end. It is less than the 5 seconds that the host gives a whole connection.
private let cancelledGrace = 2.0

/// Blocks only a dedicated connection, shell or shutdown thread. App shutdown may also call from
/// the main thread. The work must not depend on that thread. WebKit teardown runs outside this wait.
@available(*, noasync, message: "Run from a browser connection thread")
func waitFor<Value: Sendable>(_ work: @escaping @Sendable () async -> Value) -> Value {
    guard let value = waitFor(cancelled: nil, work) else { preconditionFailure("the task ended without a value") }
    return value
}

/// `waitFor` for a caller that can leave. It then cancels the work and returns nil when the work does not end soon.
@available(*, noasync, message: "Run from a browser connection thread")
func waitFor<Value: Sendable>(
    cancelled: (@Sendable () -> Bool)?, _ work: @escaping @Sendable () async -> Value
) -> Value? {
    let handoff = Handoff<Value>()
    let task = Task.detached {
        let value = await work()
        handoff.value.withLock { $0 = value }
        handoff.done.signal()
    }
    if let cancelled {
        while handoff.done.wait(timeout: .now() + .milliseconds(25)) == .timedOut {
            guard cancelled() else { continue }
            task.cancel()
            _ = handoff.done.wait(timeout: .now() + cancelledGrace)
            break
        }
    } else {
        handoff.done.wait()
    }
    return handoff.value.withLock { $0 }
}

private final class Handoff<Value: Sendable>: Sendable {
    let value = Mutex<Value?>(nil)
    // The waiting side is a plain thread, which cannot suspend.
    let done = DispatchSemaphore(value: 0)
}
