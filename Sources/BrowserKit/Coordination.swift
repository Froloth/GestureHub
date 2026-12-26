// Coordination between agent sessions that share a browser engine. Follows mac-pilot 6965390 CoordinationQueue.swift
// and Daemon.swift (see THIRD_PARTY_NOTICES.md): write actions hold `browser:<engine>` one session at a time in FIFO
// order, read actions never wait, and the holder's result names the sessions waiting behind it.
import Darwin
import Foundation

/// The agent session behind one MCP connection.
public struct SessionIdentity: Codable, Equatable, Sendable {
    public var agent: String, session: String, project: String, pid: Int32, processStart: Double?
    public init(agent: String, session: String, project: String, pid: Int32, processStart: Double?) {
        (self.agent, self.session, self.project, self.pid, self.processStart) = (agent, session, project, pid, processStart)
    }
    public var label: String { project.isEmpty ? agent : "\(agent) · \(project)" }
}

public func processStartTime(_ pid: Int32) -> Double? {
    var info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride, mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
    guard pid > 0, sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
    let tv = info.kp_proc.p_un.__p_starttime
    let value = Double(tv.tv_sec) + Double(tv.tv_usec) / 1_000_000
    return value > 0 ? value : nil
}
/// Whether `pid` still runs and, when `start` is known, is the same process.
func isProcessAlive(_ pid: Int32, start: Double?) -> Bool {
    guard pid > 0 else { return false }
    if kill(pid, 0) != 0 && errno == ESRCH { return false }
    guard let start, let now = processStartTime(pid) else { return true }
    return abs(now - start) < 0.5
}

/// Write actions of the `browser` tool. Every other action reads and never waits.
let browserReadActions: Set = ["tabs", "page", "screenshot", "network", "response_body", "console", "cookies", "wait"]

/// One session waiting for a resource that another session holds.
public struct CoordinationWait: Equatable {
    public let resource: String, waiter: SessionIdentity, position: Int
}

/// One caller of a queue. The connection holds the turn. The identity is only what other sessions read about it.
public struct BrowserCaller: Sendable {
    public let identity: SessionIdentity, owner: String?
    public let cancelled: @Sendable () -> Bool
    public init(_ identity: SessionIdentity, owner: String? = nil, cancelled: @escaping @Sendable () -> Bool = { false }) {
        (self.identity, self.owner, self.cancelled) = (identity, owner, cancelled)
    }
    /// The holder in the queue. The standalone daemon has no connection owner and keeps the session of its client.
    public var key: String { owner ?? identity.session }
}

/// Who may use a browser engine now: `QueueCoordination` in the standalone daemon, `AreaCoordination` in the app.
public protocol BrowserCoordination: AnyObject {
    /// The queue of `resource`. The standalone daemon keeps one queue for every Apple Events browser.
    func turn(for resource: String) -> String
    /// Waits in FIFO order up to `seconds` and takes `resource`. Returns the seconds waited.
    /// Throws `.busy` naming the holder when the time runs out.
    func acquire(_ resource: String, by caller: BrowserCaller, purpose: String, seconds: Double) throws -> Double
    func release(_ resource: String, by key: String)
    /// Sessions waiting for resources that the caller `key` holds now.
    func waiting(behind key: String) -> [CoordinationWait]
}
public extension BrowserCoordination {
    func turn(for resource: String) -> String { reportedResource(resource) }
}

/// The queue of a whole browser area, shared by its connections.
public protocol BrowserQueue: BrowserCoordination, Sendable {
    /// Gives back everything of a caller whose connection closed.
    func releaseAll(_ key: String)
    func snapshot() -> (holders: [String: SessionIdentity], queues: [String: [SessionIdentity]])
    /// Call it after a cancellation flag changed. A waiting call of that caller then ends at once.
    func wakeWaiters()
}
public extension BrowserQueue {
    func wakeWaiters() {}
}

/// Apple Events turns are per browser. Clients see the engine name that they know.
func reportedResource(_ resource: String) -> String {
    resource.hasPrefix("browser:apple_events/") ? "browser:apple_events" : resource
}

func busyError(_ resource: String, holder: SessionIdentity?, position: Int) -> BrowserError {
    let who = holder.map { "\($0.label) (PID \($0.pid))" } ?? "another session"
    return BrowserError(.busy, "\(resourceLabel(resource)) is held by \(who), queue #\(position). Retry after they finish or increase wait.")
}
func resourceLabel(_ resource: String) -> String { resource.hasPrefix("browser:") ? "Browser engine \(resource.dropFirst(8))" : resource }

/// FIFO queue in one process (the daemon). Dead holders and waiters are dropped when their process is gone.
/// Its state is guarded by one condition lock, so the daemon's threads and tasks share it.
public final class QueueCoordination: BrowserQueue, @unchecked Sendable {
    private struct Ticket { let id = UUID(); let who: SessionIdentity }
    private let cond = NSCondition()
    private var holders: [String: SessionIdentity] = [:]
    private var queues: [String: [Ticket]] = [:]
    /// Called after any change, for a status view.
    public var onChange: (() -> Void)?
    public init() {}

    private func pruneLocked() {
        var changed = false
        for (r, h) in holders where !isProcessAlive(h.pid, start: h.processStart) { holders[r] = nil; changed = true }
        for (r, q) in queues {
            let live = q.filter { isProcessAlive($0.who.pid, start: $0.who.processStart) }
            if live.count != q.count { queues[r] = live; changed = true }
        }
        if changed { cond.broadcast() }
    }

    public func acquire(_ resource: String, by caller: BrowserCaller, purpose: String, seconds: Double) throws -> Double {
        try acquire(resource, by: caller.identity, purpose: purpose, seconds: seconds)
    }

    public func acquire(_ resource: String, by holder: SessionIdentity, purpose: String, seconds: Double) throws -> Double {
        let start = Date(), deadline = start.addingTimeInterval(max(0, seconds))
        let ticket = Ticket(who: holder)
        var announced = false
        cond.lock()
        defer { cond.unlock(); onChange?() }
        queues[resource, default: []].append(ticket)
        while true {
            pruneLocked()
            let free = holders[resource] == nil || holders[resource]?.session == holder.session
            if free, queues[resource]?.first?.id == ticket.id {
                queues[resource]?.removeFirst()
                holders[resource] = holder
                cond.broadcast()
                return Date().timeIntervalSince(start)
            }
            if Date() >= deadline {
                let position = (queues[resource]?.firstIndex { $0.id == ticket.id } ?? 0) + 1
                queues[resource]?.removeAll { $0.id == ticket.id }
                cond.broadcast()
                throw busyError(resource, holder: holders[resource] ?? queues[resource]?.first?.who, position: position)
            }
            if !announced { announced = true; cond.unlock(); onChange?(); cond.lock(); continue }
            _ = cond.wait(until: min(deadline, Date().addingTimeInterval(0.2)))
        }
    }

    public func release(_ resource: String, by session: String) {
        cond.withLock {
            if holders[resource]?.session == session { holders[resource] = nil; cond.broadcast() }
        }
        onChange?()
    }

    /// Releases everything of a session whose connection closed.
    public func releaseAll(_ session: String) {
        cond.withLock {
            for (r, h) in holders where h.session == session { holders[r] = nil }
            for (r, q) in queues { queues[r] = q.filter { $0.who.session != session } }
            cond.broadcast()
        }
        onChange?()
    }

    public func waiting(behind session: String) -> [CoordinationWait] {
        cond.withLock {
            pruneLocked()
            return holders.filter { $0.value.session == session }.keys.sorted().flatMap { r in
                (queues[r] ?? []).filter { $0.who.session != session }.enumerated().map { CoordinationWait(resource: r, waiter: $1.who, position: $0 + 1) }
            }
        }
    }

    /// Holders and queues, for the menu bar app and `browserctl status`.
    public func snapshot() -> (holders: [String: SessionIdentity], queues: [String: [SessionIdentity]]) {
        cond.withLock { pruneLocked(); return (holders, queues.mapValues { $0.map(\.who) }.filter { !$0.value.isEmpty }) }
    }
}
