import Foundation
import HubCore
import HubIPC
import Synchronization

private struct LiveSession: Sendable {
    let channel: FrameChannel
    let areas: [any HubArea]
}

/// Keep a departing session visible until its last area finishes. App shutdown can
/// shorten an ongoing close, and owns all teardown for readers that end after it begins.
final class LiveSessions: Sendable {
    private struct State {
        var deadline: DispatchTime?
        var sessions: [ConnectionID: LiveSession] = [:]
    }

    private let state = Mutex(State())
    private let drained = DispatchGroup()

    // A closing reader stays registered through its last area.close().
    var hasSessions: Bool { state.withLock { !$0.sessions.isEmpty } }

    func insert(_ id: ConnectionID, channel: FrameChannel, areas: [any HubArea]) -> Bool {
        let session = LiveSession(channel: channel, areas: areas)
        let deadline = state.withLock { value -> DispatchTime? in
            if let deadline = value.deadline { return deadline }
            value.sessions[id] = session
            return nil
        }
        if let deadline {
            stop(session, until: deadline)
            return false
        }
        return true
    }

    /// Synchronous cancellation flags only. A browser waiting for approval sees
    /// cancellation before its Mac session starts releasing turns and consent.
    func interrupt() {
        let live = state.withLock { Array($0.sessions.values) }
        for session in live { for area in session.areas { area.interrupt() } }
    }

    func remove(_ id: ConnectionID) {
        let closing = state.withLock { value -> LiveSession? in
            guard value.deadline == nil, let session = value.sessions[id] else { return nil }
            drained.enter()
            return session
        }
        guard let closing else { return }
        for area in closing.areas { area.interrupt() }
        let finished = DispatchGroup()
        for area in closing.areas {
            finished.enter()
            Thread.detachNewThread {
                defer { finished.leave() }
                area.close()
            }
        }
        finished.notify(queue: .global(qos: .userInitiated)) { [self] in
            state.withLock { $0.sessions[id] = nil }
            drained.leave()
        }
    }

    func shutdown(until deadline: DispatchTime) {
        let sessions = state.withLock { value in
            value.deadline = deadline
            defer { value.sessions.removeAll() }
            return Array(value.sessions.values)
        }
        for session in sessions { stop(session, until: deadline) }
        _ = drained.wait(timeout: deadline)
    }

    private func stop(_ session: LiveSession, until deadline: DispatchTime) {
        for area in session.areas { area.interrupt() }
        session.channel.close()
        for area in session.areas {
            drained.enter()
            Thread.detachNewThread { [drained] in
                defer { drained.leave() }
                area.shutdown(until: deadline)
            }
        }
    }
}
