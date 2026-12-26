public import ABCore
internal import BrowserKit
internal import Dispatch
internal import Foundation
internal import Synchronization

/// Runs WebKit work on the main actor from a daemon thread and waits for its answer with a deadline. WKWebView lives
/// only on the main thread, which runs AppKit (the menu app) or a dispatch main loop (`browserctl daemon`).
///
/// The main thread can be late. Work that did not begin before its caller left or its time ran out never begins, so a
/// session does not open, change hands or close for somebody who is gone.
public enum MainHop {
    private final class Box<T: Sendable>: Sendable {
        let value = Mutex<Result<T, ABError>?>(nil)
        let done = DispatchSemaphore(value: 0)
        let begun = Mutex(ActionDispatchState.pending)
        /// The body came back, so an input that it owed was given to its view.
        let delivered = Atomic(false)
    }

    /// The error of a hop that ran out of time. After input was sent, its effect is unknown.
    public static func timedOut(_ seconds: Double) -> ABError {
        ABError(
            .timeout, "the WebKit host did not answer within \(Int(seconds)) s",
            hint: "read the page before you retry; the effect is unknown")
    }

    /// Calls `body` on the main actor and waits up to `seconds` until it calls its completion, or until the caller of
    /// this thread leaves. With `owed` the body runs also when it is late: the end of an input that began, or the end
    /// of the host itself. With `delivers` the caller stays until the body ran, however late the main thread is: nobody
    /// else gets the session while an input is owed. `begun` tells a caller that gets an error whether the body ran.
    public static func run<T: Sendable>(
        seconds: Double = 20, owed: Bool = false, delivers: Bool = false, begun: ((Bool) -> Void)? = nil,
        _ body: @escaping @MainActor @Sendable (_ finish: @escaping @Sendable (Result<T, ABError>) -> Void) -> Void
    ) throws(ABError) -> T {
        guard !Thread.isMainThread else {
            throw ABError(.internalError, "a WebKit call came from the main thread, which would wait for itself")
        }
        let cancelled = BrowserContext.current.cancelled
        let box = Box<T>(), late = owed || delivers
        let deadline = DispatchTime.now() + seconds
        DispatchQueue.main.async {
            defer { box.delivered.store(true, ordering: .releasing) }
            // The clock itself is asked: the waiting thread can be late too.
            guard late || (!cancelled() && .now() < deadline) else { return }
            let inTime = box.begun.withLock { (try? $0.begin().get()) != nil }
            guard inTime || late else { return }
            MainActor.assumeIsolated {
                body { result in
                    let first = box.value.withLock { stored in
                        guard stored == nil else { return false }
                        stored = result
                        return true
                    }
                    if first { box.done.signal() }
                }
            }
        }
        // A caller that stays after the deadline still rests between two looks.
        func nextLook() -> DispatchTime {
            let rest = DispatchTime.now() + .milliseconds(25)
            return delivers ? rest : min(deadline, rest)
        }
        while box.done.wait(timeout: nextLook()) == .timedOut {
            let left = cancelled()
            guard left || .now() >= deadline else { continue }
            if delivers, !box.delivered.load(ordering: .acquiring) { continue }
            let started = box.begun.withLock { $0.expire() }
            begun?(started)
            throw left ? .connectionEnded : timedOut(seconds)
        }
        begun?(true)
        guard let result = box.value.withLock({ $0 }) else { throw timedOut(seconds) }
        return try result.get()
    }

    /// Calls a synchronous `body` on the main actor.
    public static func sync<T: Sendable>(
        seconds: Double = 20, owed: Bool = false, begun: ((Bool) -> Void)? = nil,
        _ body: @escaping @MainActor @Sendable () throws(ABError) -> T
    ) throws(ABError) -> T {
        try run(seconds: seconds, owed: owed, begun: begun) { finish in
            do throws(ABError) {
                finish(.success(try body()))
            } catch {
                finish(.failure(error))
            }
        }
    }
}
