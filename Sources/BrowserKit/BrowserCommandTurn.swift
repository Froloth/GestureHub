import Foundation

extension BrowserSession {
    /// The command runs on the same connection thread as a numbered call. Capture the epoch
    /// before waiting for a writer, including when another client can take and release control.
    package func withCommandTurn<T>(
        in area: BrowserArea, resource: String, write: Bool, purpose: String,
        arrival: () throws -> UInt64, run: (UInt64) throws -> T
    ) throws -> T {
        try BrowserContext.$current.withValue(context) {
            try context.checkConnected()
            let epoch = try arrival()
            let caller = BrowserCaller(identity, owner: context.owner, cancelled: context.cancelled)
            let turn = area.queue.turn(for: resource)
            if write {
                _ = try area.queue.acquire(turn, by: caller, purpose: purpose, seconds: 15)
            }
            defer { if write { area.queue.release(turn, by: caller.key) } }
            try context.checkConnected()
            return try run(epoch)
        }
    }

    package static func commandFailure(_ error: BrowserError, name: String, writes: Bool) -> [String: Any] {
        errorInfo(error, action: name, writes: writes)
    }
}
