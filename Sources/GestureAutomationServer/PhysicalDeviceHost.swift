import Foundation
import PhysicalDeviceKit

/// One per verified app listener. A standalone server owns a private instance.
/// Only an explicit UUID selection can use a grant. No runner keys leave this process.
public final class PhysicalDeviceHost: @unchecked Sendable {
    package static let lifetime = TimeInterval(PhysicalRunnerRegistration.executionAllowance)
    private let lock = NSLock()
    private var grants: [UUID: Grant] = [:]
    private var closed = false
    private let lifetime: TimeInterval
    private let runners: PhysicalRunnerProcesses
    let devicectl: PhysicalDeviceManager.DeviceCtl?

    package init(lifetime: TimeInterval = PhysicalDeviceHost.lifetime,
                 runners: PhysicalRunnerProcesses = PhysicalRunnerProcesses(),
                 devicectl: PhysicalDeviceManager.DeviceCtl? = nil) {
        self.devicectl = devicectl
        self.lifetime = lifetime
        self.runners = runners
    }

    /// Never hold the registry lock across I/O. Serialize target changes and commands
    /// (including reads) per device so stale connections cannot act on another app.
    private final class Grant: @unchecked Sendable {
        let deadline: ContinuousClock.Instant
        let hardwareUDID: String?
        let turn = NSLock()
        var session: PhysicalXCTestSession?
        var binding = UUID()
        var timer: Task<Void, Never>?

        init(_ device: PhysicalDeviceInfo, lifetime: TimeInterval) {
            deadline = .now + .seconds(lifetime)
            hardwareUDID = device.hardwareUDID
        }

        func stop() -> Bool? {
            turn.withLock {
                defer { session = nil }
                return session?.stop()
            }
        }
    }

    private func current(_ id: UUID) -> Grant? {
        lock.withLock {
            guard let grant = grants[id], grant.deadline > .now else { return nil }
            return grant
        }
    }

    package var needsDrain: Bool { lock.withLock { !grants.isEmpty } || !runners.running.isEmpty }

    func approved(_ device: PhysicalDeviceInfo) -> Bool {
        guard let grant = current(device.identifier) else { return false }
        return grant.hardwareUDID == device.hardwareUDID
    }

    func selection() -> PhysicalDeviceAllowanceStore {
        PhysicalDeviceAllowanceStore { [weak self] device in
            guard let self else { throw CancellationError() }
            let grant = try self.authorize(device)
            return self.validity(of: grant, for: device.identifier)
        }
    }

    private func validity(of grant: Grant, for id: UUID) -> () -> Bool {
        { [weak self, weak grant] in
            guard let grant else { return false }
            return self?.current(id) === grant
        }
    }

    private func authorize(_ device: PhysicalDeviceInfo) throws -> Grant {
        let id = device.identifier
        var previous: Grant?
        let result = try lock.withLock {
            guard !closed else { throw CancellationError() }
            if let grant = grants[id] {
                if grant.deadline > .now && grant.hardwareUDID == device.hardwareUDID { return grant }
                previous = grant
                grant.timer?.cancel()
            }
            let grant = Grant(device, lifetime: lifetime)
            grants[id] = grant
            grant.timer = Task { [weak self, weak grant, deadline = grant.deadline] in
                do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
                guard let grant else { return }
                self?.revoke(id, matching: grant)
            }
            return grant
        }
        _ = previous?.stop()
        return result
    }

    @discardableResult
    private func revoke(_ id: UUID, matching expected: Grant?) -> Bool {
        let removed = lock.withLock { () -> Grant? in
            guard let grant = grants[id], expected == nil || grant === expected else { return nil }
            grant.timer?.cancel()
            return grants.removeValue(forKey: id)
        }
        _ = removed?.stop()
        return removed != nil
    }

    func revoke(_ id: UUID) -> Bool { revoke(id, matching: nil) }

    func stop(_ id: UUID) -> Bool? { current(id)?.stop() }

    typealias Launch = (PhysicalDeviceInfo, PhysicalDeviceManager, String, PhysicalRunnerProcesses) throws -> PhysicalXCTestSession

    func start(_ device: PhysicalDeviceInfo, target: String, manager: PhysicalDeviceManager,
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
            grant.session?.stop()
            grant.session = nil
            // The runner uses its own allowance bound to this grant, never the originating connection.
            let authorized = validity(of: grant, for: id)
            let allowance = PhysicalDeviceAllowanceStore { _ in authorized }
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
                throw PhysicalXCTestError.refused("No XCTest session for this target. Call physical xctest_start first.")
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
            grant.timer?.cancel()
            drained.enter()
            Thread.detachNewThread { _ = grant.stop(); drained.leave() }
        }
        _ = drained.wait(timeout: deadline - .seconds(1))
        runners.terminateAll(grace: 0)
        _ = drained.wait(timeout: deadline)
    }
}
