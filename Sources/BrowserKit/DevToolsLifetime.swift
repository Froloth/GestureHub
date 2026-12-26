import Darwin
import Foundation
import Synchronization

/// Start time of a process, which tells a reused pid from the original one.
func startIdentity(_ pid: pid_t) -> [UInt64]? {
    var info = proc_bsdinfo()
    let size = Int32(MemoryLayout<proc_bsdinfo>.size)
    guard pid > 0, proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size, info.pbi_start_tvsec > 0 else { return nil }
    return [info.pbi_start_tvsec, info.pbi_start_tvusec]
}

/// The browser section can be held for an entire CDP timeout. The quit watchdog must be able
/// to check the identity of the owned child independently, even while launch is still connecting.
final class DevToolsLifetime: Sendable {
    private struct Child: Sendable {
        let pid: pid_t
        let start: [UInt64]

        func end() {
            guard pid > 1, pid != getpid(), startIdentity(pid) == start else { return }
            // Never signal a group inherited from the app or a different group leader.
            kill(getpgid(pid) == pid ? -pid : pid, SIGKILL)
        }
    }

    private struct State {
        var children = [pid_t: Child]()
        var expired = false
    }
    private let state = Mutex(State())

    func record(_ pid: pid_t, start: [UInt64]) throws {
        let child = Child(pid: pid, start: start)
        let active = state.withLock { state in
            guard !state.expired else { return false }
            state.children = state.children.filter { startIdentity($0.key) == $0.value.start }
            state.children[pid] = child
            return true
        }
        if !active {
            child.end()
            throw BrowserError(.refused, "The browser service is stopping.")
        }
    }

    func stop(until deadline: DispatchTime) {
        // A stalled engine thread or cooperative pool must not postpone the last resort beyond app quit.
        DispatchQueue.global().asyncAfter(deadline: deadline - .milliseconds(500)) { [self] in expire() }
    }

    func expire() {
        let children = state.withLock { state in
            state.expired = true
            defer { state.children.removeAll() }
            return Array(state.children.values)
        }
        for child in children { child.end() }
    }
}
