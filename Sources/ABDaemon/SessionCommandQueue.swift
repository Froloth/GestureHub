internal import ABCore
internal import Synchronization

/// Serializes page commands per session on one consumer task so actor re-entrancy never interleaves
/// concurrent actions. A command whose caller left never runs, and one that runs already is cancelled, so it
/// stops before its next send.
final class SessionCommandQueue: Sendable {
    private struct PendingJob: Sendable {
        var caller: CommandCaller
        var run: @Sendable () async -> Void
        var cancel: @Sendable (ABError) -> Void
    }

    private struct State: Sendable {
        var accepting = true
        var cancelled = false
        var pending: [PendingJob] = []
        var waiter: CheckedContinuation<Void, Never>?
        var consumer: Task<Void, Never>?
    }

    private let state = Mutex(State())

    #if DEBUG
    /// Lets the isolation test establish that every connection is queued before probing another server.
    struct Observer: Sendable {
        let queued: @Sendable () -> Void
    }

    let observer = Mutex<Observer?>(nil)
    #endif

    init() {
        let consumer = Task { [weak self] in
            while let job = await self?.nextJob() {
                await job.run()
            }
        }
        state.withLock { $0.consumer = consumer }
    }

    private func nextJob() async -> PendingJob? {
        while true {
            let next: PendingJob? = state.withLock { state in
                if state.cancelled { return nil }
                if !state.pending.isEmpty {
                    return state.pending.removeFirst()
                }
                return nil
            }
            if let next {
                return next
            }
            let shouldExit = state.withLock { $0.cancelled || (!$0.accepting && $0.pending.isEmpty) }
            if shouldExit { return nil }
            await withCheckedContinuation { continuation in
                let wakeNow = state.withLock { state -> Bool in
                    if state.cancelled || !state.pending.isEmpty || (!state.accepting && state.pending.isEmpty) {
                        return true
                    }
                    state.waiter = continuation
                    return false
                }
                if wakeNow {
                    continuation.resume()
                }
            }
        }
    }

    /// With `stops` false a command that began runs to its end, such as the exchange of a browser.
    func enqueue<T: Sendable>(
        stops: Bool = true, _ work: @escaping @Sendable () async throws(ABError) -> T
    ) async throws(ABError) -> T {
        let caller = CommandCaller()
        let outcome: Result<T, ABError> = await withTaskCancellationHandler {
            await submit(work, stops: stops, for: caller)
        } onCancel: {
            caller.leave()
            withdraw(caller)
        }
        switch outcome {
        case .success(let value): return value
        case .failure(let error): throw error
        }
    }

    private func submit<T: Sendable>(
        _ work: @escaping @Sendable () async throws(ABError) -> T, stops: Bool, for caller: CommandCaller
    ) async -> Result<T, ABError> {
        await withCheckedContinuation { resume in
            let job = PendingJob(
                caller: caller,
                run: { resume.resume(returning: await caller.run(stops: stops, work)) },
                cancel: { resume.resume(returning: .failure($0)) }
            )
            let queued = state.withLock { state -> Bool in
                guard state.accepting, !state.cancelled else { return false }
                state.pending.append(job)
                state.waiter?.resume()
                state.waiter = nil
                return true
            }
            #if DEBUG
            if queued { observer.withLock { $0 }?.queued() }
            #endif
            if !queued { job.cancel(Self.closing) }
            // The caller may have left before the command was in the queue.
            if caller.left { withdraw(caller) }
        }
    }

    /// Takes a waiting command out of the queue. A command that runs is cancelled by its caller instead.
    private func withdraw(_ caller: CommandCaller) {
        let dropped = state.withLock { state -> PendingJob? in
            guard let index = state.pending.firstIndex(where: { $0.caller === caller }) else { return nil }
            return state.pending.remove(at: index)
        }
        dropped?.cancel(.connectionEnded)
    }

    private static let closing = ABError(
        .sessionNotFound, "the session is closing", hint: "open the session again")

    func finish() async {
        let consumer = state.withLock { state -> Task<Void, Never>? in
            state.accepting = false
            state.waiter?.resume()
            state.waiter = nil
            return state.consumer
        }
        await consumer?.value
    }

    func cancel() {
        let (dropped, consumer) = state.withLock { state -> ([PendingJob], Task<Void, Never>?) in
            state.accepting = false
            state.cancelled = true
            let dropped = state.pending
            state.pending.removeAll()
            state.waiter?.resume()
            state.waiter = nil
            return (dropped, state.consumer)
        }
        consumer?.cancel()
        for job in dropped {
            job.cancel(Self.closing)
        }
    }
}

/// Whether the caller of one command is still there. The command may be waiting or running when it leaves.
final class CommandCaller: Sendable {
    /// The queue runs commands in a task of its own, so the connection comes along with the command.
    private let ended = CallerConnection.ended
    private let dispatch = CommandDispatch.current

    private struct State: Sendable {
        var left = false
        var stop: (@Sendable () -> Void)?
    }

    private let state = Mutex(State())

    var left: Bool { state.withLock { $0.left } }

    /// Runs the command in a task of its own. When the caller left after the queue took it, nothing runs.
    func run<T: Sendable>(
        stops: Bool, _ work: @escaping @Sendable () async throws(ABError) -> T
    ) async -> Result<T, ABError> {
        // A command that must run to its end belongs to nobody from its begin on.
        let nobody: @Sendable () -> Bool = { false }
        let caller = stops ? ended : nobody
        let started = state.withLock { state -> Task<Result<T, ABError>, Never>? in
            guard !state.left, !ended() else { return nil }
            let command = CommandDispatch.$current.withValue(dispatch) {
                CallerConnection.$ended.withValue(caller) {
                    Task { () async -> Result<T, ABError> in
                        do throws(ABError) {
                            return .success(try await work())
                        } catch {
                            return .failure(error)
                        }
                    }
                }
            }
            if stops { state.stop = { command.cancel() } }
            return command
        }
        guard let started else { return .failure(.connectionEnded) }
        // Closing the session cancels the consumer, and with it the command that runs.
        let result = await withTaskCancellationHandler {
            await started.value
        } onCancel: {
            started.cancel()
        }
        guard left || ended(), case .failure(let error) = result else { return result }
        // A stopped command keeps what it had sent. The text says why it stopped.
        var stopped = ABError.connectionEnded
        stopped.details = error.details
        return .failure(stopped)
    }

    func leave() {
        let stop = state.withLock { state in
            state.left = true
            return state.stop
        }
        stop?()
    }
}
