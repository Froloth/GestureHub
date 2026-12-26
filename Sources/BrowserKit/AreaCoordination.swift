import Foundation
import HubCore
import Synchronization

/// The turns of the browser area inside the app. Its coordinator is its own instance: the Mac area uses the same key
/// strings for another Chrome. The holder is the connection, so two connections of one agent wait for each other.
/// The coordinator guards its state with its own condition, and nothing else here is mutable without the mutex.
public final class AreaCoordination: BrowserQueue, @unchecked Sendable {
    private let turns = CoordinationCoordinator()
    /// What each connection prints. The coordinator knows only the connection.
    private let printed = Mutex<[String: SessionIdentity]>([:])
    public init() {}

    public func turn(for resource: String) -> String { resource }

    public func acquire(_ resource: String, by caller: BrowserCaller, purpose: String, seconds: Double) throws -> Double {
        let who = caller.identity
        printed.withLock { $0[caller.key] = who }
        let holder = CoordinationHolder(
            sessionID: caller.key, label: who.label, agent: who.agent, project: who.project, pid: who.pid,
            processStart: who.processStart, tool: "browser", acquiredAt: Date(), purpose: purpose)
        switch turns.acquire(
            resource: .browser(resource), holder: holder, waitSeconds: seconds, isCancelled: caller.cancelled) {
        case let .acquired(waited): return waited
        case let .timedOut(holder, position):
            throw busyError(reportedResource(resource), holder: identity(holder), position: position)
        case .cancelled:
            throw BrowserError.connectionEnded
        }
    }

    public func release(_ resource: String, by key: String) {
        turns.release(resource: .browser(resource), sessionID: key)
    }

    public func releaseAll(_ key: String) {
        turns.releaseAll(sessionID: key)
        printed.withLock { $0[key] = nil }
    }

    public func wakeWaiters() { turns.wakeWaiters() }

    public func waiting(behind key: String) -> [CoordinationWait] {
        turns.waiters(for: key).flatMap { resource, waiters in
            waiters.enumerated().map {
                CoordinationWait(resource: reportedResource(resource.key), waiter: identity($1), position: $0 + 1)
            }
        }
    }

    public func snapshot() -> (holders: [String: SessionIdentity], queues: [String: [SessionIdentity]]) {
        let now = turns.snapshot()
        // Two Apple Events browsers share one printed name. The second keeps its full key, so no holder is lost.
        var names: [String: String] = [:]
        for key in Set(now.holders.keys).union(now.queues.keys).map(\.key).sorted() {
            let name = reportedResource(key)
            names[key] = names.values.contains(name) ? key : name
        }
        return (
            Dictionary(uniqueKeysWithValues: now.holders.map { (names[$0.key.key]!, identity($0.value)) }),
            Dictionary(uniqueKeysWithValues: now.queues.map { (names[$0.key.key]!, $0.value.map(identity)) })
        )
    }

    private func identity(_ holder: CoordinationHolder) -> SessionIdentity {
        identity(holder.sessionID, holder.agent, holder.project, holder.pid, holder.processStart)
    }

    private func identity(_ waiter: CoordinationWaiter) -> SessionIdentity {
        identity(waiter.sessionID, waiter.agent, waiter.project, waiter.pid, waiter.processStart)
    }

    /// The connection key never leaves this file.
    private func identity(_ key: String, _ agent: String, _ project: String, _ pid: Int32, _ start: Double?) -> SessionIdentity {
        printed.withLock { $0[key] }
            ?? SessionIdentity(agent: agent, session: "pid \(pid)", project: project, pid: pid, processStart: start)
    }
}
