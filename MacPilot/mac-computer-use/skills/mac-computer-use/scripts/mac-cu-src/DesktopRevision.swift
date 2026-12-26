import Foundation

/// Per-PID write history. A read is valid until a different connection writes.
/// Remember the last change of writer as well, so A writing after B cannot revive A's older capture.
struct DesktopRevision {
    private struct Write {
        let number: UInt64
        let owner: UUID
        let lastOther: UInt64
    }

    private static let lock = NSLock()
    private static var writes: [pid_t: Write] = [:]
    private let pid: pid_t
    private let number: UInt64

    init(_ pid: pid_t) {
        self.pid = pid
        number = Self.lock.withLock { Self.writes[pid]?.number ?? 0 }
    }

    static func record(_ pid: pid_t, owner: UUID) {
        lock.withLock {
            let previous = writes[pid]
            let last = previous?.number ?? 0
            let other = previous.flatMap { $0.owner == owner ? $0.lastOther : nil } ?? last
            writes[pid] = Write(number: last + 1, owner: owner, lastOther: other)
        }
    }

    func isCurrent(for owner: UUID) -> Bool {
        Self.lock.withLock {
            guard let latest = Self.writes[pid] else { return true }
            return number >= (latest.owner == owner ? latest.lastOther : latest.number)
        }
    }
}
