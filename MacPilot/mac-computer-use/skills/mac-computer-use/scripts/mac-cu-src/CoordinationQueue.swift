public import Foundation

/// Use one instance for the server. Only dispatch workers block on these deadlines.
/// Connection workers own their grants until cleanup, independent of the client PID.
/// Standalone callers without a connection lifetime can supply a liveness probe.
public final class CoordinationCoordinator {
    private var background: [String: CoordinationHolder] = [:]
    private var generation: UInt64 = 0
    private enum Access { case exclusive, observe, background }

    private let cond = NSCondition()
    private let isAlive: (Int32, Double?) -> Bool
    private let focusIsHeld: () -> Bool
    private let nowProvider: () -> Date
    private var holders: [CoordinationResource: CoordinationHolder] = [:]
    private var queues: [CoordinationResource: [CoordinationWaiter]] = [:]
    private var changeHandler: (() -> Void)?
    // The daemon may already be accepting clients when the menu registers its callback.
    // Copy under the condition and invoke only after unlocking.
    public var onChange: (() -> Void)? {
        get { cond.withLock { changeHandler } }
        set { cond.withLock { changeHandler = newValue } }
    }

    public init(
        isAlive: @escaping (Int32, Double?) -> Bool = { _, _ in true },
        now: @escaping () -> Date = { Date() }, focusIsHeld: @escaping () -> Bool = { false }
    ) {
        self.focusIsHeld = focusIsHeld
        self.isAlive = isAlive
        self.nowProvider = now
    }

    private func pruneLocked(now: Date) -> Bool {
        var changed = false
        for (resource, holder) in holders where !isAlive(holder.pid, holder.processStart) {
            // A dead client can still have input and focus restoration pending in the daemon.
            if resource == .desktopFocus && focusIsHeld() { continue }
            holders.removeValue(forKey: resource)
            changed = true
        }
        for (resource, list) in queues {
            let live = list.filter { $0.deadline > now && isAlive($0.pid, $0.processStart) }
            if live.count != list.count { changed = true }
            if live.isEmpty { queues.removeValue(forKey: resource) } else { queues[resource] = live }
        }
        if changed { changedLocked() }
        return changed
    }

    private func removeTicketLocked(_ ticketID: UUID, from resource: CoordinationResource) -> Bool {
        guard var list = queues[resource], let idx = list.firstIndex(where: { $0.ticketID == ticketID }) else {
            return false
        }
        list.remove(at: idx)
        if list.isEmpty { queues.removeValue(forKey: resource) } else { queues[resource] = list }
        changedLocked()
        return true
    }

    private func currentHolderLocked(for resource: CoordinationResource, excluding ticketID: UUID?)
        -> CoordinationHolder? {
        if let holder = holders[resource] { return holder }
        if let first = queues[resource]?.first(where: { $0.ticketID != ticketID }) {
            return CoordinationHolder(
                sessionID: first.sessionID, label: first.label, agent: first.agent,
                project: first.project, pid: first.pid, processStart: first.processStart,
                tool: "queued", acquiredAt: first.enqueuedAt, purpose: nil)
        }
        return nil
    }

    private func changedLocked() {
        generation &+= 1
        cond.broadcast()
    }

    /// Signal after changing a cancellation flag or a liveness probe.
    public func wakeWaiters() {
        cond.withLock { changedLocked() }
    }

    public func acquire(
        resource: CoordinationResource, holder: CoordinationHolder, waitSeconds: Double,
        isCancelled: () -> Bool = { false }, onQueuePosition: ((Int) -> Void)? = nil
    ) -> CoordinationAcquireOutcome {
        runWait(
            Request(resource: resource, holder: holder, access: .exclusive), waitSeconds, isCancelled,
            onQueuePosition)
    }

    public func waitUntilFree(
        resource: CoordinationResource, waiter: CoordinationHolder, waitSeconds: Double,
        isCancelled: () -> Bool = { false }, onQueuePosition: ((Int) -> Void)? = nil
    ) -> CoordinationAcquireOutcome {
        runWait(
            Request(resource: resource, holder: waiter, access: .observe), waitSeconds, isCancelled,
            onQueuePosition)
    }

    /// Shared until the worker finishes. A queued foreground writer stops new readers barging.
    public func beginBackground(
        _ holder: CoordinationHolder, waitSeconds: Double,
        isCancelled: () -> Bool, onQueuePosition: ((Int) -> Void)? = nil
    ) -> CoordinationAcquireOutcome {
        runWait(
            Request(resource: .desktopFocus, holder: holder, access: .background), waitSeconds, isCancelled,
            onQueuePosition)
    }

    public func hasBackgroundGrant(_ sessionID: String) -> Bool {
        cond.withLock { background[sessionID] != nil }
    }

    public func endBackground(_ sessionID: String) {
        cond.withLock {
            if background.removeValue(forKey: sessionID) != nil { changedLocked() }
        }
    }

    private func admit(
        _ resource: CoordinationResource, _ holder: CoordinationHolder, _ access: Access,
        _ ticket: UUID
    ) -> Bool {
        if let current = holders[resource] {
            guard current.sessionID == holder.sessionID else { return false }
        } else if let head = queues[resource]?.first, head.ticketID != ticket {
            return false
        }
        switch access {
        case .exclusive:
            if resource == .desktopFocus && background.keys.contains(where: { $0 != holder.sessionID }) { return false }
            var updated = holder
            updated.acquiredAt = holders[resource]?.acquiredAt ?? holder.acquiredAt
            holders[resource] = updated
        case .background:
            background[holder.sessionID] = holder
        case .observe: break
        }
        return true
    }

    private struct Request {
        let resource: CoordinationResource
        let holder: CoordinationHolder
        let access: Access
        let ticket = UUID()
    }

    private func timeout(_ request: Request, position: Int) -> CoordinationAcquireOutcome {
        let resource = request.resource
        let busy = holders[resource] ?? (resource == .desktopFocus ? background.values.first : nil)
        let current = busy ?? currentHolderLocked(for: resource, excluding: request.ticket) ?? request.holder
        return .timedOut(holder: current, position: position)
    }

    private func runWait(
        _ request: Request, _ seconds: Double, _ cancelled: () -> Bool, _ report: ((Int) -> Void)?
    ) -> CoordinationAcquireOutcome {
        let start = nowProvider()
        let deadline = start.addingTimeInterval(seconds.isFinite ? max(0, seconds) : 0)
        let ticket = request.ticket
        let resource = request.resource
        let holder = request.holder
        var position = 0
        cond.lock()
        defer {
            _ = removeTicketLocked(ticket, from: resource)
            cond.unlock()
            onChange?()
            if position > 0 { report?(0) }
        }
        while true {
            let now = nowProvider()
            _ = pruneLocked(now: now)
            if cancelled() { return .cancelled }
            if position > 0, now >= deadline { return timeout(request, position: position) }
            if admit(resource, holder, request.access, ticket) {
                return .acquired(waitedSeconds: position == 0 ? 0 : max(0, now.timeIntervalSince(start)))
            }
            let index = queues[resource]?.firstIndex { $0.ticketID == ticket }
            let next = (index ?? queues[resource]?.count ?? 0) + 1
            if now >= deadline { return timeout(request, position: next) }
            if index == nil {
                queues[resource, default: []].append(
                    CoordinationWaiter(
                        ticketID: ticket, sessionID: holder.sessionID, label: holder.label, agent: holder.agent,
                        project: holder.project, pid: holder.pid, processStart: holder.processStart,
                        enqueuedAt: now, deadline: deadline
                    ))
            }
            if next != position {
                position = next
                let observed = generation
                cond.unlock()
                if index == nil { onChange?() }
                report?(next)
                cond.lock()
                if generation != observed { continue }
            }
            _ = cond.wait(until: deadline)
        }
    }

    @discardableResult
    public func release(resource: CoordinationResource, sessionID: String) -> Bool {
        let changed = cond.withLock { () -> Bool in
            guard holders[resource]?.sessionID == sessionID else { return false }
            holders.removeValue(forKey: resource)
            changedLocked()
            return true
        }
        if changed { onChange?() }
        return changed
    }

    @discardableResult
    public func forceRelease(resource: CoordinationResource) -> CoordinationHolder? {
        let removed = cond.withLock { () -> CoordinationHolder? in
            let prev = holders.removeValue(forKey: resource)
            if prev != nil { changedLocked() }
            return prev
        }
        if removed != nil { onChange?() }
        return removed
    }

    public func releaseAll(sessionID: String) {
        let changed = cond.withLock { () -> Bool in
            var any = background.removeValue(forKey: sessionID) != nil
            for (resource, holder) in holders where holder.sessionID == sessionID {
                holders.removeValue(forKey: resource)
                any = true
            }
            for (resource, list) in queues {
                let filtered = list.filter { $0.sessionID != sessionID }
                if filtered.count != list.count {
                    any = true
                    if filtered.isEmpty {
                        queues.removeValue(forKey: resource)
                    } else {
                        queues[resource] = filtered
                    }
                }
            }
            if any { changedLocked() }
            return any
        }
        if changed { onChange?() }
    }

}

extension CoordinationCoordinator {
    public func holder(for resource: CoordinationResource) -> CoordinationHolder? {
        let (holder, changed) = cond.withLock { () -> (CoordinationHolder?, Bool) in
            let changed = pruneLocked(now: nowProvider())
            return (holders[resource], changed)
        }
        if changed { onChange?() }
        return holder
    }

    /// Returns waiting sessions for every resource currently held by `sessionID` (excluding `sessionID` itself).
    public func waiters(for sessionID: String) -> [(
        resource: CoordinationResource, waiters: [CoordinationWaiter]
    )] {
        let (result, changed) = cond.withLock { () -> ([(CoordinationResource, [CoordinationWaiter])], Bool) in
            let changed = pruneLocked(now: nowProvider())
            var out: [(CoordinationResource, [CoordinationWaiter])] = []
            for (resource, holder) in holders where holder.sessionID == sessionID {
                let list = (queues[resource] ?? []).filter { $0.sessionID != sessionID }
                if !list.isEmpty { out.append((resource, list)) }
            }
            out.sort { $0.0.key < $1.0.key }
            return (out, changed)
        }
        if changed { onChange?() }
        return result
    }

    public func snapshot() -> CoordinationSnapshot {
        let (snap, changed) = cond.withLock { () -> (CoordinationSnapshot, Bool) in
            let changed = pruneLocked(now: nowProvider())
            return (CoordinationSnapshot(holders: holders, queues: queues), changed)
        }
        if changed { onChange?() }
        return snap
    }

    public func statusJSON(sessions: [[String: Any]]) -> [String: Any] {
        let snap = snapshot()
        let holderRows = snap.holders.sorted { $0.key.key < $1.key.key }.map { res, holder in
            var row = holder.json
            row["resource"] = res.reportKey
            row["resourceLabel"] = res.label
            return row
        }
        let queueRows = snap.queues.sorted { $0.key.key < $1.key.key }.map { res, list in
            [
                "resource": res.reportKey,
                "resourceLabel": res.label,
                "waiters": list.enumerated().map { idx, waiter in
                    var row = waiter.json
                    row["position"] = idx + 1
                    return row
                }
            ] as [String: Any]
        }
        return [
            "sessions": sessions,
            "holders": holderRows,
            "queues": queueRows
        ]
    }
}

/// Separate FIFO queues, invisible in resource notices. Sections end on worker return.
public final class CoordinationSections {
    private let turns = CoordinationCoordinator()

    public init() {}

    public func enter(
        _ section: CoordinationSection, holder: CoordinationHolder, waitSeconds: Double,
        isCancelled: () -> Bool, onQueuePosition: ((Int) -> Void)? = nil
    ) -> CoordinationAcquireOutcome {
        turns.acquire(
            resource: section.resource, holder: holder, waitSeconds: waitSeconds,
            isCancelled: isCancelled, onQueuePosition: onQueuePosition)
    }

    public func leave(_ section: CoordinationSection, sessionID: String) {
        turns.release(resource: section.resource, sessionID: sessionID)
    }

    public func wakeWaiters() { turns.wakeWaiters() }
}
