internal import ABCore
internal import Synchronization

/// Serialize the send with expiry on the waiting task.
final class ActionDispatch: Sendable {
    private let state = Mutex(ActionDispatchState.pending)

    func begin() throws(ABError) {
        try state.withLock { $0.begin() }.get()
        CommandDispatch.current?.record()
    }

    func expire() -> Bool {
        state.withLock { $0.expire() }
    }
}
