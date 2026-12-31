import Foundation
import GestureCore
import PhysicalDeviceKit

/// One per verified app listener. A standalone server owns a private instance.
/// Only an explicit UUID selection can use a grant. No runner keys leave this process.
///
/// The person decides which devices agents may use. That stays until `revoke`, and a revoked device stays refused until a person
/// approves it again. With an `approvals` file both also outlive this process.
/// The agent decides how long its work takes. That belongs to the selection of its connection, which never outlives this process.
public final class PhysicalDeviceHost: @unchecked Sendable {
    /// A device that the person chose. The hardware UDID keeps an approval from passing to another device.
    private struct Approval: Codable, Hashable {
        let identifier: UUID
        let hardwareUDID: String?

        init(_ device: PhysicalDeviceInfo) { (identifier, hardwareUDID) = (device.identifier, device.hardwareUDID) }

        /// An inventory can leave the hardware out. Then the UUID alone decides, so that a revoke does not get lost.
        func canBe(_ other: Self) -> Bool {
            identifier == other.identifier && (hardwareUDID == nil || other.hardwareUDID == nil || hardwareUDID == other.hardwareUDID)
        }
    }

    /// The content of the file.
    private struct Decisions: Codable, Equatable {
        var approved: Set<Approval> = []
        var revoked: Set<Approval> = []

        init() {}

        /// The first form of the file was a list of the approved devices. The present one always has both keys, and no device
        /// in both. Everything else is damaged: a guess could lose a revoke.
        init(from decoder: any Decoder) throws {
            if let list = try? Set<Approval>(from: decoder) { approved = list; return }
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            approved = try fields.decode(Set<Approval>.self, forKey: .approved)
            revoked = try fields.decode(Set<Approval>.self, forKey: .revoked)
            guard !approved.contains(where: { device in revoked.contains { $0.canBe(device) } }) else {
                throw DecodingError.dataCorruptedError(forKey: .revoked, in: fields, debugDescription: "A device is approved and revoked.")
            }
        }
    }

    private let lock = NSLock()
    private var grants: [UUID: Grant] = [:]
    private var decisions = Decisions()
    private var closed = false
    private let approvals: URL?
    /// What the file has. `saving` guards it and is taken before `lock`, so the last write has the last change.
    private var saved = Decisions()
    /// The bytes that this process read or wrote last, `nil` when there was no file.
    private var content: Data?
    private var ownsFile = false
    private var isRead = false
    private var writeProblem: String?
    private let saving = NSLock()
    /// The selections of the connections, with the name of each. A closed connection drops out by itself.
    private var selections: [(name: String, store: Weak)] = []
    private struct Weak { weak var store: PhysicalDeviceAllowanceStore? }
    private let runners: PhysicalRunnerProcesses
    private let clock: PhysicalClockSource
    let devicectl: PhysicalDeviceManager.DeviceCtl?

    /// - Parameter approvals: the file that remembers approved devices. `nil` remembers them in this process only.
    package init(approvals: URL? = nil,
                 runners: PhysicalRunnerProcesses = PhysicalRunnerProcesses(),
                 devicectl: PhysicalDeviceManager.DeviceCtl? = nil, clock: PhysicalClockSource = PhysicalClockSource()) {
        self.approvals = approvals
        self.clock = clock
        self.devicectl = devicectl
        self.runners = runners
    }

    /// Reads the file. Only the process that owns the listener may call it: until then another one can still revoke
    /// an approval, and that change would be lost.
    package func openApprovals() {
        saving.withLock { ownsFile = true }
        try? readApprovals()
    }

    /// Reads the file until that has worked once. Only a missing file is an empty one. Until any other can be read, nobody
    /// knows what the person approved or revoked, so nothing is answered from memory and the file is not replaced.
    func readApprovals() throws {
        guard let approvals else { return }
        try saving.withLock {
            guard !isRead else { return }
            guard ownsFile else { throw Self.quitting }
            do {
                content = try Self.content(of: approvals)
                saved = try content.map { try JSONDecoder().decode(Decisions.self, from: $0) } ?? Decisions()
            } catch {
                let path = (approvals.path as NSString).abbreviatingWithTildeInPath
                throw GestureHubError("GestureHub cannot read which real devices are approved or revoked: \(error.localizedDescription) "
                    + "Nothing was changed. Each call tries again. The person must make \(path) readable. "
                    + "Without that file no device is approved and every revoke is forgotten.", code: "unavailable")
            }
            isRead = true
            lock.withLock { decisions = saved }
        }
    }

    private static func content(of file: URL) throws -> Data? {
        do { return try Data(contentsOf: file) } catch CocoaError.fileReadNoSuchFile { return nil }
    }

    private static let quitting = GestureHubError("GestureHub is quitting. Call again.", code: "unavailable")

    /// Ends the writing. Call it before this process gives the listener up, because the next owner reads the file then.
    package func closeApprovals() { saving.withLock { ownsFile = false } }

    /// Whether the approval of this device is in the file now, and when it is not, why the last write failed.
    func durability(of device: PhysicalDeviceInfo) -> (isSaved: Bool, problem: String?) {
        saving.withLock { saved.approved.contains(Approval(device)) ? (true, nil) : (false, writeProblem) }
    }

    func saveApprovals() throws {
        guard let approvals else { return }
        try saving.withLock {
            let current = lock.withLock { decisions }
            guard current != saved else { return }
            do {
                guard ownsFile else { throw Self.quitting }
                // Another program can have written a revoke that this process does not know.
                guard try Self.content(of: approvals) == content else {
                    throw GestureHubError("Another program changed the file while GestureHub.app was running, so it was not replaced. "
                        + "Quit GestureHub.app and open it again, so that it reads the file.")
                }
                let new = try JSONEncoder().encode(current)
                try new.write(to: approvals, options: .atomic)
                content = new
            } catch {
                writeProblem = error.localizedDescription
                throw error
            }
            (saved, writeProblem) = (current, nil)
        }
    }

    /// Never hold the registry lock across I/O. Serialize target changes and commands
    /// (including reads) per device so stale connections cannot act on another app.
    private final class Grant: @unchecked Sendable {
        let hardwareUDID: String?
        let turn = NSLock()
        var session: PhysicalXCTestSession?
        var binding = UUID()
        /// The last end that each connection stated, also after its `release`. `PhysicalDeviceHost.lock` guards both.
        var ends: [UUID: Date] = [:]
        var wake: Date?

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

    /// What the person decided about each device, all from one moment.
    func decided() -> (PhysicalDeviceInfo) -> (isApproved: Bool, isRevoked: Bool) {
        let now = lock.withLock { decisions }
        return { device in
            let row = Approval(device)
            return (now.approved.contains(row), now.revoked.contains { $0.canBe(row) })
        }
    }

    func isRevoked(_ id: UUID) -> Bool {
        lock.withLock { decisions.revoked.contains { $0.identifier == id } && !decisions.approved.contains { $0.identifier == id } }
    }

    func selection(name: String) -> PhysicalDeviceAllowanceStore {
        let connection = UUID()
        let store = PhysicalDeviceAllowanceStore(now: clock.now) { [weak self] device, choice in
            guard let self else { throw CancellationError() }
            let grant = try self.authorize(device, as: choice)
            return PhysicalAccess(isValid: self.validity(of: grant, for: device.identifier)) { [weak self] end in
                guard let self else { return }
                self.lock.withLock {
                    grant.ends = grant.ends.filter { $0.value > self.clock.now() }
                    grant.ends[connection] = end
                }
                self.watch(grant)
            }
        }
        lock.withLock {
            selections.removeAll { $0.store.store == nil }
            selections.append((name, Weak(store: store)))
        }
        return store
    }

    /// The connections that have selected a device, the first end first. The same UUID with other hardware is another device.
    func users(of device: PhysicalDeviceInfo) -> [(name: String, store: PhysicalDeviceAllowanceStore, selection: PhysicalSelection)] {
        // Outside the lock: a store asks `current` whether its selection is still valid.
        let all = lock.withLock { selections }
        return all.compactMap { row in
            guard let store = row.store.store, let selection = store.current, Approval(selection.device) == Approval(device) else { return nil }
            return (row.name, store, selection)
        }.sorted { ($0.selection.end, $0.name) < ($1.selection.end, $1.name) }
    }

    /// Wakes at the latest end that a connection stated for a device. An earlier call is enough, because it looks again.
    private func watch(_ grant: Grant) {
        let end: Date? = lock.withLock {
            guard let last = grant.ends.values.max(), grant.wake.map({ last < $0 }) ?? true else { return nil }
            grant.wake = last
            return last
        }
        if let end { clock.wake(end) { [weak self, weak grant] in grant.map { self?.endRunner(of: $0, at: end) } } }
    }

    /// Nobody works with the device any more, so its runner stops. The turn lets a running input end first.
    private func endRunner(of grant: Grant, at end: Date) {
        grant.turn.withLock {
            let isOver = lock.withLock {
                if grant.wake == end { grant.wake = nil }
                return grant.ends.values.allSatisfy { $0 <= clock.now() }
            }
            guard isOver else { return watch(grant) }
            grant.session?.stop()
            grant.session = nil
        }
    }

    private func validity(of grant: Grant, for id: UUID) -> () -> Bool {
        { [weak self, weak grant] in
            guard let grant else { return false }
            return self?.current(id) === grant
        }
    }

    /// The approval is checked and made under one lock, so a revoke is never undone by a caller that saw the approval before.
    /// The caller saves it.
    private func authorize(_ device: PhysicalDeviceInfo, as choice: PhysicalDeviceChoice) throws -> Grant {
        try readApprovals()
        let id = device.identifier, approval = Approval(device)
        var previous: Grant?
        let result = try lock.withLock {
            guard !closed else { throw CancellationError() }
            let revoked = decisions.revoked.filter { $0.canBe(approval) }
            guard choice == .undoRevoke || revoked.isEmpty else { throw PhysicalDeviceError.approvalRevoked(id) }
            guard choice != .approvedOnly || decisions.approved.contains(approval) else { throw PhysicalDeviceError.notApproved(id) }
            // Two devices had this UUID. Without the hardware nobody knows which one the person means.
            guard revoked.count < 2 || approval.hardwareUDID != nil else {
                throw PhysicalDeviceError.unavailable("two devices with this UUID were revoked, and devicectl does not say now which one this is. "
                    + "Nothing was approved. Unlock the device, connect it with a cable, and call again when physical list has its hardwareUDID")
            }
            if choice != .approvedOnly {
                decisions.revoked.subtract(revoked)
                decisions.approved = decisions.approved.filter { $0.identifier != id }
                decisions.approved.insert(approval)
            }
            if let grant = grants[id] {
                if grant.hardwareUDID == device.hardwareUDID { return grant }
                previous = grant
            }
            let grant = Grant(device)
            grants[id] = grant
            return grant
        }
        _ = previous?.stop()
        return result
    }

    /// Ends the approval, every selection and the runner of a device, and remembers that.
    /// Throws when the file cannot say so, because the approval would return after a restart.
    func revoke(_ id: UUID) throws -> Bool {
        try readApprovals()
        let (grant, known) = lock.withLock { () -> (Grant?, Bool) in
            let ended = decisions.approved.filter { $0.identifier == id }
            decisions.approved.subtract(ended)
            decisions.revoked.formUnion(ended)
            return (grants.removeValue(forKey: id), !ended.isEmpty)
        }
        _ = grant?.stop()
        do { try saveApprovals() } catch {
            throw GestureHubError("The device is revoked until GestureHub.app quits, but that could not be saved: "
                + "\(error.localizedDescription) Call release with revoke:true again.")
        }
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
            // It has no end of its own: `endRunner` stops the runner.
            let allowance = PhysicalDeviceAllowanceStore { _, _ in PhysicalAccess(isValid: authorized) }
            try allowance.allow(deviceID: id.uuidString, in: [device], for: PhysicalWork(seconds: .infinity))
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

    func withSession<T>(_ id: UUID, binding: UUID?, allowance: PhysicalDeviceAllowanceStore,
                        _ body: (PhysicalXCTestSession) throws -> T) throws -> T {
        guard let grant = current(id) else { throw PhysicalDeviceError.notAllowed(id) }
        return try grant.turn.withLock {
            // The time can end while the call waits for its turn.
            try allowance.requireAllowed(id)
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
