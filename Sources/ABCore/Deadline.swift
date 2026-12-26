/// Runs `operation` and fails with `ABError(.timeout)` if it has not finished within `duration`.
///
/// The operation is cancelled and has ended when this returns. What it sent before that is in the error (`sent`).
/// The clock is injected so tests can drive time manually.
public func withDeadline<T: Sendable, C: Clock>(
    _ duration: C.Duration,
    clock: C,
    what: String,
    operation: @escaping @Sendable () async throws -> T
) async throws -> T where C.Duration == Duration {
    try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask { try await operation() }
        group.addTask {
            try await clock.sleep(for: duration)
            throw ABError(.timeout, "\(what) did not finish within \(duration)", retryable: true)
        }
        defer { group.cancelAll() }
        // The group always has two tasks, so `nextResult()` cannot return nil here.
        guard let first = await group.nextResult() else {
            throw ABError(.timeout, "\(what) did not finish within \(duration)", retryable: true)
        }
        guard case .failure(let error) = first else { return try first.get() }
        group.cancelAll()
        guard case .failure(let late as ABError)? = await group.nextResult(), let sent = late.details?["sent"] else {
            throw error
        }
        // The timer, or the cancellation of both, came first. Only the operation knows what went out.
        guard var failure = error as? ABError else { throw late }
        failure.details = (failure.details ?? [:]).merging(["sent": sent]) { old, _ in old }
        throw failure
    }
}
