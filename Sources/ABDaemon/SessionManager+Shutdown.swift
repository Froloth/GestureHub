internal import ABChromium
public import ABCore
internal import ABProtocol
internal import ABSystem
public import Dispatch
internal import Synchronization

extension SessionManager {
    struct Closing {
        var process: ChildProcess?
        var task: Task<Void, Never>
        var profile: ProfileName?
    }

    /// With `expectedEpoch` the session stays open when control changed hands since that epoch.
    public func close(_ id: SessionID, expectedEpoch: UInt64? = nil) async throws(ABError) {
        var entry = try openEntry(id)
        if let expectedEpoch {
            let epoch = await control.settled(id).epoch
            // From here to the removal nothing waits. A takeover that began since the look above counts as a change.
            let seen = entry
            entry = try openEntry(id)
            guard epoch == expectedEpoch, entry.queue === seen.queue, entry.grants == seen.grants,
                !entry.grantingControl
            else { throw HostedDaemon.staleIntention(id) }
        }
        try CallerConnection.check()
        sessions[id] = nil
        await retire(entry)
    }

    /// The entry of a session that the caller may close.
    private func openEntry(_ id: SessionID) throws(ABError) -> Entry {
        guard let entry = sessions[id] else {
            throw ABError(
                .sessionNotFound, "no session named \(id)", hint: "run `browserctl session list`",
                details: ["session": .string(id.rawValue)])
        }
        try Self.checkLimits(entry.policy, session: id)
        return entry
    }

    public func closeAll(resettingDaemon: Bool = false, deadline: DispatchTime? = nil) async {
        resetting = true
        // Standalone resets reuse the manager. A hosted stop permanently retires this generation,
        // including for an old worker that resumes after the children have gone.
        defer { if deadline == nil { resetting = false } }
        // A stalled cooperative executor must not defer a child's last resort beyond app termination.
        // ChildProcess rechecks exit status under its own lock. External browsers have no process.
        if let deadline {
            let running = sessions.values.compactMap(\.browser.process)
            for process in running + closing.values.compactMap(\.process) {
                DispatchQueue.global().asyncAfter(deadline: deadline - .milliseconds(500)) {
                    process.signal(Signals.kill, group: true)
                }
            }
        }
        for launch in launching.values { launch.task.cancel() }
        for launch in launching.values { _ = try? await launch.task.value }
        let earlier = Array(closing.values)
        let entries = Array(sessions.values)
        sessions.removeAll()
        await withTaskGroup(of: Void.self) { group in
            for pending in earlier { group.addTask { await pending.task.value } }
            for entry in entries { group.addTask { await self.retire(entry, deadline: deadline) } }
        }
        if resettingDaemon {
            await diagnostics.reset()
            await closeEventHubs()
        }
    }

    /// Shuts down the browser of a session that was already taken out of `sessions`. The session
    /// directory goes with it, except the journal of a session with a named profile; the profile stays.
    func retire(_ entry: Entry, deadline: DispatchTime? = nil) async {
        let id = entry.info.id
        let directory = paths.sessionDirectory(id)
        lastHoverEvent.withLock { $0[id] = nil }
        readBaselines.withLock { $0[id] = nil }
        feedSeenKeys.withLock { $0[id] = nil }
        eventHubs[id]?.post(SessionEvent(.sessionClosed, session: id))
        // A closed session has no lease: whoever waits for a person to finish is released. A takeover that still waits
        // in the queue is refused, and the next session of this name starts with a free lease.
        let task = CallerConnection.withoutCaller {
            Task { [control] in
                await control.beginRetirement(id)
                // A task group would wait for the drain even after the deadline. Cancel the consumer itself.
                let expiry = Task {
                    do { try await Task.sleep(for: .seconds(2)) } catch { return }
                    entry.queue.cancel()
                }
                await entry.queue.finish()
                expiry.cancel()
                await expiry.value
                if let deadline {
                    let left = Int64(deadline.uptimeNanoseconds) - Int64(DispatchTime.now().uptimeNanoseconds)
                    await entry.browser.close(gracePeriod: .nanoseconds(max(1, left - 750_000_000)))
                } else {
                    await entry.browser.close()
                }
                JournalStore.clearSessionDirectory(directory, keepingJournal: entry.info.profile != nil)
                await control.reset(id)
            }
        }
        closing[id] = Closing(process: entry.browser.process, task: task, profile: entry.info.profile)
        await task.value
        closing[id] = nil
    }
}
