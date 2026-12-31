import Foundation
import GestureCore
import PhysicalDeviceKit

/// One per verified app listener. A standalone server owns a private instance.
/// Only an explicit UUID selection can use a grant. No runner keys leave this process.
///
/// An approval has no time limit. It ends with `revoke`. With an `approvals` file it also outlives this process,
/// but a grant never does: after a restart each connection must select its device again.
public final class PhysicalDeviceHost: @unchecked Sendable {
    /// A device that the person chose. The hardware UDID keeps an approval from passing to another device.
    private struct Approval: Codable, Hashable {
        let identifier: UUID
        let hardwareUDID: String?

        init(_ device: PhysicalDeviceInfo) { (identifier, hardwareUDID) = (device.identifier, device.hardwareUDID) }
    }

    private let lock = NSLock()
    private var grants: [UUID: Grant] = [:]
    private var approved: Set<Approval> = []
    private var closed = false
    private let approvals: URL?
    /// What the file has. `saving` guards it and is taken before `lock`, so the last write has the last change.
    private var saved: Set<Approval> = []
    private var ownsFile = false
    private let saving = NSLock()
    /// The selections of the connections, with the name of each. A closed connection drops out by itself.
    private var selections: [(name: String, store: Weak)] = []
    private struct Weak { weak var store: PhysicalDeviceAllowanceStore? }
    private let runners: PhysicalRunnerProcesses
    let devicectl: PhysicalDeviceManager.DeviceCtl?

    /// - Parameter approvals: the file that remembers approved devices. `nil` remembers them in this process only.
    package init(approvals: URL? = nil,
                 runners: PhysicalRunnerProcesses = PhysicalRunnerProcesses(),
                 devicectl: PhysicalDeviceManager.DeviceCtl? = nil) {
        self.approvals = approvals
        self.devicectl = devicectl
        self.runners = runners
    }

    /// Reads the file. Only the process that owns the listener may call it: until then another one can still revoke
    /// an approval, and that change would be lost.
    package func openApprovals() {
        guard let approvals else { return }
        saving.withLock {
            // A missing or damaged file means that the person is asked again.
            let data = try? Data(contentsOf: approvals)
            saved = data.flatMap { try? JSONDecoder().decode(Set<Approval>.self, from: $0) } ?? []
            ownsFile = true
            lock.withLock { approved = saved }
        }
    }

    /// Ends the writing. Call it before this process gives the listener up, because the next owner reads the file then.
    package func closeApprovals() { saving.withLock { ownsFile = false } }

    /// Whether an approval is still there after a restart.
    func isSaved(_ device: PhysicalDeviceInfo) -> Bool { saving.withLock { saved.contains(Approval(device)) } }

    func saveApprovals() throws {
        guard let approvals else { return }
        try saving.withLock {
            let current = lock.withLock { approved }
            guard current != saved else { return }
            guard ownsFile else { throw GestureHubError("GestureHub is quitting. Call again.", code: "unavailable") }
            try JSONEncoder().encode(current).write(to: approvals, options: .atomic)
            saved = current
        }
    }

    /// Never hold the registry lock across I/O. Serialize target changes and commands
    /// (including reads) per device so stale connections cannot act on another app.
    private final class Grant: @unchecked Sendable {
        let hardwareUDID: String?
        let turn = NSLock()
        var session: PhysicalXCTestSession?
        var binding = UUID()

        init(_ device: PhysicalDeviceInfo) { hardwareUDID = device.hardwareUDID }

        func stop() -> Bool? {
            turn.withLock {
                defer { session = nil }
                return session?.stop()
            }
        }
    }

    private func current(_ id: UUID) -> Grant? { lock.withLock { grants[id] } }

    package var needsDrain: Bool { lock.withLock { !grants.isEmpty } || !runners.running.isEmpty }

    /// The person chose this device before and did not revoke it.
    func isApproved(_ device: PhysicalDeviceInfo) -> Bool { lock.withLock { approved.contains(Approval(device)) } }

    func selection(name: String) -> PhysicalDeviceAllowanceStore {
        let store = PhysicalDeviceAllowanceStore { [weak self] device, approvedOnly in
            guard let self else { throw CancellationError() }
            let grant = try self.authorize(device, approvedOnly: approvedOnly)
            return self.validity(of: grant, for: device.identifier)
        }
        lock.withLock {
            selections.removeAll { $0.store.store == nil }
            selections.append((name, Weak(store: store)))
        }
        return store
    }

    /// The names of the other connections that have selected a device. The same UUID with other hardware is another device.
    func others(using device: PhysicalDeviceInfo, than own: PhysicalDeviceAllowanceStore) -> [String] {
        // Outside the lock: a store asks `current` whether its selection is still valid.
        let all = lock.withLock { selections }
        return all.filter { $0.store.store !== own && $0.store.store?.allowedDevice.map(Approval.init) == Approval(device) }
            .map(\.name).sorted()
    }

    private func validity(of grant: Grant, for id: UUID) -> () -> Bool {
        { [weak self, weak grant] in
            guard let grant else { return false }
            return self?.current(id) === grant
        }
    }

    /// The approval is checked and made under one lock, so a revoke is never undone by a caller that saw the approval before.
    /// The caller saves it.
    private func authorize(_ device: PhysicalDeviceInfo, approvedOnly: Bool) throws -> Grant {
        let id = device.identifier
        var previous: Grant?
        let result = try lock.withLock {
            guard !closed else { throw CancellationError() }
            guard !approvedOnly || approved.contains(Approval(device)) else { throw PhysicalDeviceError.notApproved(id) }
            if let grant = grants[id] {
                if grant.hardwareUDID == device.hardwareUDID { return grant }
                previous = grant
            }
            let grant = Grant(device)
            grants[id] = grant
            if !approvedOnly {
                approved = approved.filter { $0.identifier != id }
                approved.insert(Approval(device))
            }
            return grant
        }
        _ = previous?.stop()
        return result
    }

    /// Ends the approval, every selection and the runner of a device.
    /// Throws when the approval cannot be removed from the file, because it would return after a restart.
    func revoke(_ id: UUID) throws -> Bool {
        let (grant, known) = lock.withLock { () -> (Grant?, Bool) in
            let known = approved.contains { $0.identifier == id }
            approved = approved.filter { $0.identifier != id }
            return (grants.removeValue(forKey: id), known)
        }
        _ = grant?.stop()
        try saveApprovals()
        return known
    }

    func stop(_ id: UUID) -> Bool? { current(id)?.stop() }

    typealias Launch = (PhysicalDeviceInfo, PhysicalDeviceManager, String, PhysicalRunnerProcesses) throws -> PhysicalXCTestSession

    /// With `reuseOnly` it never launches a runner: that can ask the person for approval on the device.
    func start(_ device: PhysicalDeviceInfo, target: String, manager: PhysicalDeviceManager, reuseOnly: Bool = false,
               launch: Launch) throws -> (session: PhysicalXCTestSession, binding: UUID, reused: Bool) {
        let id = device.identifier
        guard let grant = current(id) else { throw PhysicalDeviceError.notAllowed(id) }
        return try grant.turn.withLock {
            try manager.allowance.requireAllowed(id)
            guard current(id) === grant else { throw PhysicalDeviceError.notAllowed(id) }
            if let session = grant.session, session.state != .stopped {
                let changed = session.targetBundleID != target
                try session.resume(target: target)
                if changed { grant.binding = UUID() }
                return (session, grant.binding, true)
            }
            guard !reuseOnly else {
                throw PhysicalXCTestError.noRunner("No live XCTest runner for this device. Nothing was started.")
            }
            grant.session?.stop()
            grant.session = nil
            // The runner uses its own allowance bound to this grant, never the originating connection.
            let authorized = validity(of: grant, for: id)
            let allowance = PhysicalDeviceAllowanceStore { _, _ in authorized }
            try allowance.allow(deviceID: id.uuidString, in: [device])
            let owner = PhysicalDeviceManager(allowance: allowance, devicectl: manager.devicectl)
            let session = try launch(device, owner, target, runners)
            guard current(id) === grant else {
                session.stop()
                throw PhysicalDeviceError.notAllowed(id)
            }
            grant.session = session
            grant.binding = UUID()
            return (session, grant.binding, false)
        }
    }

    func withSession<T>(_ id: UUID, binding: UUID?, _ body: (PhysicalXCTestSession) throws -> T) throws -> T {
        guard let grant = current(id) else { throw PhysicalDeviceError.notAllowed(id) }
        return try grant.turn.withLock {
            guard current(id) === grant, grant.binding == binding, let session = grant.session else {
                throw PhysicalXCTestError.noSession("No XCTest session for this target. Call physical xctest_start first.")
            }
            return try body(session)
        }
    }

    package func shutdown(until deadline: DispatchTime) {
        runners.close()
        let pending = lock.withLock {
            closed = true
            defer { grants.removeAll() }
            return Array(grants.values)
        }
        let drained = DispatchGroup()
        for grant in pending {
            drained.enter()
            Thread.detachNewThread { _ = grant.stop(); drained.leave() }
        }
        _ = drained.wait(timeout: deadline - .seconds(1))
        runners.terminateAll(grace: 0)
        _ = drained.wait(timeout: deadline)
    }
}
