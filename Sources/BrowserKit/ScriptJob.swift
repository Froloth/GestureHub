import Foundation
import HubCore
import Synchronization

/// A caller can withdraw a queued script. A running script belongs to the script thread until it returns.
final class ScriptJob<Value> {
    private enum State {
        case waiting, running(Date), left, finished(Value)
    }

    private let condition = NSCondition()
    private var state = State.waiting
    private var work: (() -> Value)?

    private let startBy: Date
    /// Whether the caller left before the script ran. The script thread asks it while it waits for its section.
    private let status = LeftFlag()
    /// Asks the connection of the caller. The script thread asks it too, right before the script starts: the caller
    /// that waits looks only from time to time.
    private let ended: @Sendable () -> Bool

    init(waiting: Double = 35, ended: @escaping @Sendable () -> Bool = { false }, work: @escaping () -> Value) {
        startBy = Date().addingTimeInterval(waiting)
        self.ended = ended
        self.work = work
    }

    /// Runs on the script thread. The other browser area of the process may run a script first. This job still counts
    /// as waiting then, so its caller can leave and nothing was sent.
    func run(limit: Double) {
        let left: @Sendable () -> Bool = { [status, ended] in status.value.withLock { $0 } || ended() }
        // A job that nobody waits for any more ends here. Its caller already has the answer.
        try? BrowserScriptSection.run(until: .now + .seconds(max(0, startBy.timeIntervalSinceNow)), cancelled: left) {
            execute(limit: limit)
        }
    }

    private func execute(limit: Double) {
        // The waiting caller finds the same answer at its next look.
        guard !ended() else { return }
        let operation = condition.withLock { () -> (() -> Value)? in
            guard case .waiting = state, Date() < startBy else { return nil }
            defer { work = nil }
            state = .running(Date().addingTimeInterval(limit))
            condition.broadcast()
            return work
        }
        guard let operation else { return }
        let result = operation()
        condition.withLock {
            if case .running = state { state = .finished(result) }
            condition.broadcast()
        }
    }

    /// Withdraws a script that did not start. Call it with the condition locked.
    private func leave() {
        if case .waiting = state { status.value.withLock { $0 = true } }
        work = nil
        state = .left
    }

    /// Waits for the result. The condition wakes for a change of the script. The end of the connection has no signal
    /// here, so `cancelled` is asked in short steps.
    func wait(cancelled: () -> Bool = { false }) throws -> Value {
        condition.lock()
        defer { condition.unlock() }
        func step(_ limit: Date) { _ = condition.wait(until: min(limit, Date().addingTimeInterval(0.025))) }
        while true {
            switch state {
            case .waiting:
                if cancelled() {
                    leave()
                    throw BrowserError.connectionEnded
                }
                if Date() >= startBy {
                    leave()
                    throw BrowserError(.busy, "The browser script thread is busy. Nothing was sent.", code: "resourceBusy")
                }
                step(startBy)
            case .running(let deadline):
                if Date() >= deadline || cancelled() {
                    leave()
                    throw BrowserError(.browser, "The browser did not answer. The effect is uncertain.",
                                       sent: ["started AppleScript"], code: "effect_unknown")
                }
                step(deadline)
            case .finished(let value): return value
            case .left: throw BrowserError(.refused, "The script caller left.")
            }
        }
    }
}

private final class LeftFlag: Sendable {
    let value = Mutex(false)
}
