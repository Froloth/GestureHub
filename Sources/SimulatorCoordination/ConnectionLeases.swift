import Darwin
import Foundation
import HubCore

/// An old registry writer preserves tokens but may erase every connection ID.
/// Keep ownership in memory, including while DevicePool is still booting a device.
package final class ConnectionLeases: @unchecked Sendable {
    package let client: ClientConnection
    private let store: LeaseStore
    private let lock = NSLock()
    private var held: [String: Int32] = [:]
    private var closed = false
    private var borrowed: String?

    // Only the parent holds and releases the marker. Notice filtering in a child
    // still needs proof that this is the same lease when an old writer erased its ID.
    package func borrow(_ token: String?) {
        lock.withLock { borrowed = token }
    }

    package init(client: ClientConnection, store: LeaseStore) {
        self.client = client
        self.store = store
    }

    package func owns(_ lease: DeviceLease) -> Bool {
        lease.pid == client.pid && lock.withLock { held[lease.token] != nil || borrowed == lease.token }
    }

    // Each marker is empty. The kernel drops the lock on server death. A live server
    // must finish lifting inputs before a new reader can prune a dead client's lease.
    // A 2.3.0 reader ignores this lock. Expiration still wins in both versions.
    private static func marker(_ token: String, in directory: URL) -> String? {
        guard let uuid = UUID(uuidString: token) else { return nil }
        return directory.appendingPathComponent(".lease-\(uuid.uuidString)").path
    }

    static func fenced(_ token: String, in directory: URL, remove: Bool = true) -> Bool {
        guard let path = marker(token, in: directory) else { return false }
        let fd = open(path, O_RDONLY | O_NONBLOCK | O_EXLOCK | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return errno != ENOENT }
        if remove { unlink(path) }
        Self.unlockAndClose(fd)
        return false
    }

    package func isUnbound(_ lease: DeviceLease) -> Bool {
        guard lease.connection == nil, let path = Self.marker(lease.token, in: store.directory) else { return false }
        return access(path, F_OK) != 0 && errno == ENOENT
    }

    // Called under registry.lock. Never wait for the lock held by another server.
    func claim(_ token: String) throws -> Bool {
        try lock.withLock {
            guard !closed else { throw CancellationError() }
            if held[token] != nil { return true }
            guard let path = Self.marker(token, in: store.directory) else { return false }
            let fd = open(path, O_RDWR | O_CREAT | O_NONBLOCK | O_EXLOCK | O_NOFOLLOW | O_CLOEXEC, 0o600)
            guard fd >= 0 else {
                if errno == EWOULDBLOCK { return false }
                throw LeaseError.storage(String(cString: strerror(errno)))
            }
            held[token] = fd
            return true
        }
    }

    package func forget(_ token: String) {
        lock.withLock {
            guard let fd = held.removeValue(forKey: token) else { return }
            if let path = Self.marker(token, in: store.directory) { unlink(path) }
            Self.unlockAndClose(fd)
        }
    }

    // An interrupted acquire may have committed before sending its token. Only an
    // existing, unlocked marker distinguishes it from a one-shot CLI lease.
    private func abandoned(_ lease: DeviceLease) -> Bool {
        guard lease.kind == .agent, lease.pid == client.pid, let start = lease.processStart,
              ProcessLiveness.startTime(of: client.pid).map({ abs($0 - start) < 0.5 }) == true,
              let path = Self.marker(lease.token, in: store.directory) else { return false }
        let descriptor = open(path, O_RDONLY | O_NONBLOCK | O_EXLOCK | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { return false }
        defer { Self.unlockAndClose(descriptor) }
        return unlink(path) == 0
    }

    /// Commit each available marker immediately. Wait for a busy marker only outside registry.lock,
    /// with one deadline for the whole batch, so another server can finish its teardown.
    package func resume(tokens: Set<String>, accepted: (DeviceLease) throws -> Void) throws -> [String: String] {
        var pending = tokens
        var refused = Dictionary(uniqueKeysWithValues: tokens.map { ($0, "the lease is no longer in the registry") })
        let deadline = DispatchTime.now() + 5
        repeat {
            var retry = Set<String>()
            let resumed = try store.withRegistry { registry in
                var leases: [DeviceLease] = []
                for (key, var lease) in registry.leases {
                    let token = lease.token
                    guard tokens.contains(token) else {
                        if abandoned(lease) { registry.leases[key] = nil }
                        continue
                    }
                    guard pending.contains(token) else { continue }
                    guard lease.kind == .agent, lease.pid == client.pid,
                          ProcessLiveness.isAlive(pid: lease.pid, start: lease.processStart) else {
                        refused[token] = "the lease belongs to another client"
                        continue
                    }
                    do {
                        guard try claim(token) else {
                            retry.insert(token)
                            refused[token] = "the previous holder still has the lease marker after 5 seconds"
                            continue
                        }
                    } catch is LeaseError {
                        refused[token] = "the lease marker could not be opened"
                        continue
                    }
                    let ttl = LeaseStore.clampTTL(lease.expiresAt.timeIntervalSince(lease.renewedAt))
                    lease.renewedAt = Date()
                    lease.expiresAt = lease.renewedAt.addingTimeInterval(ttl)
                    lease.connection = client.id
                    registry.leases[key] = lease
                    leases.append(lease.canonical)
                }
                return leases
            }
            for lease in resumed {
                try accepted(lease)
                refused[lease.token] = nil
            }
            pending = retry
            guard !retry.isEmpty, DispatchTime.now() < deadline else { break }
            let remaining = Double(deadline.uptimeNanoseconds) - Double(DispatchTime.now().uptimeNanoseconds)
            Thread.sleep(forTimeInterval: max(0, min(0.05, remaining / 1e9)))
        } while true
        return refused
    }

    // The client still owns the registry rows and may have to reclaim the markers.
    package func yieldMarkers() {
        lock.withLock {
            held.values.forEach(Self.unlockAndClose)
            held.removeAll()
        }
    }

    package func releaseAll(keepingLeases: Bool = false) {
        let tokens = lock.withLock {
            closed = true
            return Set(held.keys)
        }
        _ = try? store.withRegistry { registry in
            if !keepingLeases { registry.leases = registry.leases.filter { !tokens.contains($0.value.token) } }
            for (key, tickets) in registry.queues {
                let rest = tickets.filter { $0.connection != client.id }
                registry.queues[key] = rest.isEmpty ? nil : rest
            }
        }
        if keepingLeases {
            yieldMarkers()
        } else {
            tokens.forEach(forget)
        }
    }

    deinit {
        held.values.forEach(Self.unlockAndClose)
    }

    private static func unlockAndClose(_ fd: Int32) {
        flock(fd, LOCK_UN)
        close(fd)
    }
}
