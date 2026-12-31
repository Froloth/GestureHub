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
    fileprivate struct Approval: Codable, Hashable {
        let identifier: UUID
        let hardwareUDID: String?

        init(_ identifier: UUID, _ hardwareUDID: String?) { (self.identifier, self.hardwareUDID) = (identifier, hardwareUDID) }
        init(_ device: PhysicalDeviceInfo) { self.init(device.identifier, device.hardwareUDID) }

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

        /// Moves a device to the approved ones.
        mutating func approve(_ approval: Approval) throws {
            let ended = revoked.filter { $0.canBe(approval) }
            // Two devices had this UUID. Without the hardware nobody knows which one the person means.
            guard ended.count < 2 || approval.hardwareUDID != nil else {
                throw PhysicalDeviceError.unavailable("two devices with this UUID were revoked, and devicectl does not say now which one this is. "
                    + "Nothing was approved. Unlock the device, connect it with a cable, and call again when physical list has its hardwareUDID")
            }
            revoked.subtract(ended)
            approved = approved.filter { $0.identifier != approval.identifier }
            approved.insert(approval)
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
    /// The selections of the connections. A closed connection drops out by itself.
    private var selections: [Connection] = []
    private struct Connection {
        let name: String
        /// How the menus of the app call the agent, as in the lease of a simulator.
        let label: String
        let pid: Int32
        weak var store: PhysicalDeviceAllowanceStore?
    }
    /// The names of the devices that this process has seen. The file has none.
    private var names: [Approval: String] = [:]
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

    func saveApprovals() throws { try saving.withLock { try save(lock.withLock { decisions }) } }

    /// `saving` is held.
    private func save(_ new: Decisions) throws {
        guard let approvals, new != saved else { return }
        do {
            guard ownsFile else { throw Self.quitting }
            // Another program can have written a revoke that this process does not know.
            guard try Self.content(of: approvals) == content else {
                throw GestureHubError("Another program changed the file while GestureHub.app was running, so it was not replaced. "
                    + "Quit GestureHub.app and open it again, so that it reads the file.")
            }
            let bytes = try JSONEncoder().encode(new)
            try bytes.write(to: approvals, options: .atomic)
            content = bytes
        } catch {
            writeProblem = error.localizedDescription
            throw error
        }
        (saved, writeProblem) = (new, nil)
    }

    /// Never hold the registry lock across I/O. Serialize target changes and commands
    /// (including reads) per device so stale connections cannot act on another app.
    private final class Grant: @unchecked Sendable {
        let hardwareUDID: String?
        let turn = NSLock()
        private let running = NSLock()
        private var runner: (session: PhysicalXCTestSession, since: ContinuousClock.Instant)?
        var binding = UUID()
        /// The last end that each connection stated, also after its `release`. `PhysicalDeviceHost.lock` guards both.
        var ends: [UUID: ContinuousClock.Instant] = [:]
        var wake: ContinuousClock.Instant?

        init(_ device: PhysicalDeviceInfo) { hardwareUDID = device.hardwareUDID }

        /// Only the owner of the turn uses the session. `running` lets `liveRunner` look at it without the turn.
        var session: PhysicalXCTestSession? { running.withLock { runner?.session } }

        func setSession(_ session: (PhysicalXCTestSession, since: ContinuousClock.Instant)?) { running.withLock { runner = session } }

        /// The start of a runner that is still there. It does not wait for an input.
        var liveRunner: ContinuousClock.Instant? {
            guard let runner = running.withLock({ runner }), runner.session.isLive else { return nil }
            return runner.since
        }

        func stop() -> Bool? {
            turn.withLock {
                defer { setSession(nil) }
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

    func selection(name: String, label: String? = nil, pid: Int32 = getpid()) -> PhysicalDeviceAllowanceStore {
        let connection = UUID()
        let store = PhysicalDeviceAllowanceStore(clock: clock) { [weak self] device, choice in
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
            selections.removeAll { $0.store == nil }
            selections.append(Connection(name: name, label: label ?? name, pid: pid, store: store))
        }
        return store
    }

    /// The connections that have selected a device, the first end first. The same UUID with other hardware is another device.
    func users(of device: PhysicalDeviceInfo) -> [(name: String, store: PhysicalDeviceAllowanceStore, selection: PhysicalSelection)] {
        // Outside the lock: a store asks `current` whether its selection is still valid.
        let all = lock.withLock { selections }
        return all.compactMap { row in
            guard let store = row.store, let selection = store.current, Approval(selection.device) == Approval(device) else { return nil }
            return (row.name, store, selection)
        }.sorted { ($0.selection.end, $0.name) < ($1.selection.end, $1.name) }
    }

    /// Wakes at the latest end that a connection stated for a device. An earlier call is enough, because it looks again.
    private func watch(_ grant: Grant) {
        let end: ContinuousClock.Instant? = lock.withLock {
            guard let last = grant.ends.values.max(), grant.wake.map({ last < $0 }) ?? true else { return nil }
            grant.wake = last
            return last
        }
        if let end { clock.wake(end) { [weak self, weak grant] in grant.map { self?.endRunner(of: $0, at: end) } } }
    }

    /// Nobody works with the device any more, so its runner stops. The turn lets a running input end first.
    private func endRunner(of grant: Grant, at end: ContinuousClock.Instant) {
        grant.turn.withLock {
            let isOver = lock.withLock {
                if grant.wake == end { grant.wake = nil }
                return grant.ends.values.allSatisfy { $0 <= clock.now() }
            }
            guard isOver else { return watch(grant) }
            grant.session?.stop()
            grant.setSession(nil)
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
            guard choice == .undoRevoke || !decisions.revoked.contains(where: { $0.canBe(approval) }) else {
                throw PhysicalDeviceError.approvalRevoked(id)
            }
            guard choice != .approvedOnly || decisions.approved.contains(approval) else { throw PhysicalDeviceError.notApproved(id) }
            if choice != .approvedOnly { try decisions.approve(approval) }
            names[approval] = device.name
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
    func revoke(_ id: UUID) throws -> Bool { try revoke { $0.identifier == id } }

    private func revoke(where isMeant: (Approval) -> Bool) throws -> Bool {
        try readApprovals()
        let (grant, known) = lock.withLock { () -> (Grant?, Bool) in
            let ended = decisions.approved.filter(isMeant)
            decisions.approved.subtract(ended)
            decisions.revoked.formUnion(ended)
            let id = grants.first { isMeant(Approval($0.key, $0.value.hardwareUDID)) }?.key
            return (id.flatMap { grants.removeValue(forKey: $0) }, !ended.isEmpty)
        }
        _ = grant?.stop()
        do { try saveApprovals() } catch {
            throw GestureHubError("The device is revoked until GestureHub.app quits, but that could not be saved: "
                + "\(error.localizedDescription) Call release with revoke:true again.")
        }
        return known
    }

    /// Says whether a call may still go out. Its connection, its time and its selection can end while it waits for the turn, and
    /// again while it waits for the session. So it is asked after both.
    typealias CallerCheck = @Sendable () throws -> Void

    /// A connection stops the runner. When that is refused, the others keep it.
    func stop(_ id: UUID, check: @escaping CallerCheck) throws -> Bool? {
        guard let grant = current(id) else { throw PhysicalDeviceError.notAllowed(id) }
        return try grant.turn.withLock {
            try check()
            let isClean = try PhysicalXCTestSession.$checkCaller.withValue(check) { try grant.session?.stopForCaller() }
            grant.setSession(nil)
            return isClean
        }
    }

    typealias Launch = (PhysicalDeviceInfo, PhysicalDeviceManager, String, PhysicalRunnerProcesses) throws -> PhysicalXCTestSession

    /// With `reuseOnly` it never launches a runner: that can ask the person for approval on the device.
    func start(_ device: PhysicalDeviceInfo, target: String, manager: PhysicalDeviceManager, reuseOnly: Bool = false,
               check: @escaping CallerCheck, launch: Launch) throws -> (session: PhysicalXCTestSession, binding: UUID, reused: Bool) {
        let id = device.identifier
        guard let grant = current(id) else { throw PhysicalDeviceError.notAllowed(id) }
        return try grant.turn.withLock {
            try check()
            guard current(id) === grant else { throw PhysicalDeviceError.notAllowed(id) }
            if let session = grant.session, session.state != .stopped {
                let changed = session.targetBundleID != target
                try PhysicalXCTestSession.$checkCaller.withValue(check) { try session.resume(target: target) }
                if changed { grant.binding = UUID() }
                return (session, grant.binding, true)
            }
            guard !reuseOnly else {
                throw PhysicalXCTestError.noRunner("No live XCTest runner for this device. Nothing was started.")
            }
            grant.session?.stop()
            grant.setSession(nil)
            // The runner uses its own allowance bound to this grant, never the originating connection.
            let authorized = validity(of: grant, for: id)
            // It has no end of its own: `endRunner` stops the runner.
            let allowance = PhysicalDeviceAllowanceStore { _, _ in PhysicalAccess(isValid: authorized) }
            try allowance.allow(deviceID: id.uuidString, in: [device], for: PhysicalWork(seconds: PhysicalWork.endless))
            let owner = PhysicalDeviceManager(allowance: allowance, devicectl: manager.devicectl)
            let session = try launch(device, owner, target, runners)
            guard current(id) === grant else {
                session.stop()
                throw PhysicalDeviceError.notAllowed(id)
            }
            grant.setSession((session, since: clock.now()))
            grant.binding = UUID()
            return (session, grant.binding, false)
        }
    }

    func withSession<T>(_ id: UUID, binding: UUID?, check: @escaping CallerCheck,
                        _ body: (PhysicalXCTestSession) throws -> T) throws -> T {
        guard let grant = current(id) else { throw PhysicalDeviceError.notAllowed(id) }
        return try grant.turn.withLock {
            try check()
            guard current(id) === grant, grant.binding == binding, let session = grant.session else {
                throw PhysicalXCTestError.noSession("No XCTest session for this target. Call physical xctest_start first.")
            }
            return try PhysicalXCTestSession.$checkCaller.withValue(check) { try body(session) }
        }
    }

    // MARK: - The menus of the app

    /// What the person sees: each device that a connection has selected or that has a live runner, and each revoked one.
    /// It waits for the file, so not on the main thread.
    package func uses() -> [PhysicalUse] {
        let saved = approvals == nil ? nil : saving.withLock { self.saved.revoked }
        let (connections, runners, revoked, names) = lock.withLock { (selections, grants, decisions.revoked, self.names) }
        let now = clock.now()
        var rows: [Approval: PhysicalUse] = [:]
        for device in revoked {
            rows[device] = PhysicalUse(approval: device, name: names[device], isRevoked: true, isUnsaved: saved?.contains(device) == false)
        }
        // Outside the lock: a session and a store ask the host whether they are still valid.
        for (id, grant) in runners {
            guard let start = grant.liveRunner else { continue }
            let device = Approval(id, grant.hardwareUDID)
            let end = lock.withLock { grant.ends.values.max() } ?? now
            let last = min(end, start + .seconds(PhysicalRunnerRegistration.executionAllowance))
            rows[device] = PhysicalUse(approval: device, name: names[device], runnerSecondsLeft: PhysicalUse.seconds(from: now, to: last))
        }
        for connection in connections {
            guard let selection = connection.store?.current else { continue }
            let device = Approval(selection.device)
            rows[device, default: PhysicalUse(approval: device, name: selection.device.name)].agents
                .append(.init(label: connection.label, pid: connection.pid, purpose: selection.purpose,
                              secondsLeft: PhysicalUse.seconds(from: now, to: selection.end)))
        }
        return rows.values.sorted { ($0.isRevoked ? 1 : 0, $0.name ?? "", $0.id) < ($1.isRevoked ? 1 : 0, $1.name ?? "", $1.id) }
    }

    /// The person stops the use of a device: a revoke. It waits for an input that is going out. A row that somebody has changed since
    /// the menu was drawn does nothing.
    package func stop(_ use: PhysicalUse) throws { _ = try revoke { $0 == use.approval } }

    /// The person allows a revoked device again. It counts when it is saved. Until then, and when that fails, the device stays
    /// revoked, because it would be so after a restart.
    package func allowAgain(_ use: PhysicalUse) throws {
        try readApprovals()
        let other = try saving.withLock { () -> Grant? in
            func approved() throws -> Decisions? {
                // Somebody else can have done it since the menu was drawn.
                guard !closed, decisions.revoked.contains(use.approval) else { return nil }
                var new = decisions
                try new.approve(use.approval)
                return new
            }
            guard let new = try lock.withLock(approved) else { return nil }
            try save(new)
            // Another device can have changed meanwhile.
            return try lock.withLock {
                guard let new = try approved() else { return nil }
                decisions = new
                return grants.removeValue(forKey: use.approval.identifier)
            }
        }
        _ = other?.stop()
    }

    /// Reads the names of the devices, for those that this process knows from the file only.
    package func readNames() {
        let manager = PhysicalDeviceManager(allowance: PhysicalDeviceAllowanceStore(), devicectl: devicectl)
        guard let devices = try? manager.listDevices() else { return }
        lock.withLock { for device in devices { names[Approval(device)] = device.name } }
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

/// A real device as the person sees it in the menus of the app.
package struct PhysicalUse: Identifiable, Equatable, Sendable {
    package struct Agent: Equatable, Sendable {
        package let label: String
        package let pid: Int32
        package let purpose: String?
        package let secondsLeft: Int
    }

    fileprivate let approval: PhysicalDeviceHost.Approval
    /// `nil` while this process has not seen the device.
    package let name: String?
    /// The connections that have selected the device.
    package fileprivate(set) var agents: [Agent] = []
    /// How long a live runner stays when no agent works with the device.
    package var runnerSecondsLeft: Int?
    package var isRevoked = false
    /// The file does not have the revoke, so a restart of the app would forget it.
    package var isUnsaved = false

    package var id: String { approval.identifier.uuidString + (approval.hardwareUDID.map { " " + $0 } ?? "") }
    package var device: UUID { approval.identifier }
    package var hardwareUDID: String? { approval.hardwareUDID }

    /// Whole minutes, and seconds in the last one. So the value changes only when the person sees another one.
    fileprivate static func seconds(from now: ContinuousClock.Instant, to end: ContinuousClock.Instant) -> Int {
        let left = max(0, Int(now.duration(to: end).components.seconds))
        return left < 60 ? left : left - left % 60
    }
}
