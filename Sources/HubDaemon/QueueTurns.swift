public import ABCore
public import ABDaemon
public import BrowserKit
internal import Foundation
internal import Synchronization

/// The automated Chrome engine's write queue on BrowserKit's queue, so one queue, and
/// `browserctl status`, cover every engine.
public final class QueueTurns: WriteTurns {
    private let queue: any BrowserQueue

    public init(_ queue: any BrowserQueue) {
        self.queue = queue
    }

    public func take(
        _ resource: String, by holder: TurnHolder, purpose: String, seconds: Double,
        cancelled: @escaping @Sendable () -> Bool
    ) async throws(ABError) {
        let identity = SessionIdentity(
            agent: holder.agent, session: holder.session, project: holder.project, pid: holder.pid,
            processStart: holder.processStart)
        let left = CallerLeft()
        let caller = BrowserCaller(identity, owner: holder.owner) {
            left.value.load(ordering: .acquiring) || cancelled()
        }
        // `acquire` blocks its thread while it waits, so it gets one of its own instead of a pooled one.
        let outcome: Result<Void, ABError> = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                Thread.detachNewThread {
                    let taken = self.acquire(resource, by: caller, purpose: purpose, seconds: seconds)
                    continuation.resume(returning: taken)
                }
            }
        } onCancel: {
            left.value.store(true, ordering: .releasing)
            queue.wakeWaiters()
        }
        try outcome.get()
    }

    private func acquire(
        _ resource: String, by caller: BrowserCaller, purpose: String, seconds: Double
    ) -> Result<Void, ABError> {
        do {
            _ = try queue.acquire(resource, by: caller, purpose: purpose, seconds: seconds)
        } catch let error as BrowserError where error.kind == .busy {
            return .failure(ABError(.busy, error.message, hint: "retry once that session is done", retryable: true))
        } catch let error as BrowserError where error.code == ErrorCode.interrupted.rawValue {
            return .failure(.connectionEnded)
        } catch {
            return .failure(ABError(.internalError, "write queue: \(error)"))
        }
        // The queue of the standalone daemon does not know cancellation.
        guard caller.cancelled() else { return .success(()) }
        queue.release(resource, by: caller.key)
        return .failure(.connectionEnded)
    }

    private final class CallerLeft: Sendable {
        let value = Atomic(false)
    }

    // `release` and `releaseAll` never wait, so these satisfy the async requirements synchronously.
    public func give(_ resource: String, by key: String) {
        queue.release(resource, by: key)
    }

    public func giveAll(by key: String) {
        queue.releaseAll(key)
    }
}
