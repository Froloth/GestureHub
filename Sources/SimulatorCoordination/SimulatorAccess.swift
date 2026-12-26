import Foundation
import GestureCore
import SimBridge
import SimulatorEngine

package protocol SimulatorIdentity {
    var udid: String { get }
    var name: String { get }
    var isBooted: Bool { get }
    /// Empty when the runtime is not on this Mac. Such a simulator cannot start.
    var runtimeName: String { get }
}

extension GHSimDeviceInfo: SimulatorIdentity {}

/// UDIDs take precedence even when a simulator has another simulator's UDID as its name.
/// A name never selects a simulator whose runtime is missing, unless it is booted. An exact UDID does.
package func resolveSimulator<Device: SimulatorIdentity>(_ value: String, in devices: [Device], changing: Bool,
                                                            caller: SimulatorCaller = .command) throws -> Device {
    if let exact = devices.first(where: { $0.udid.caseInsensitiveCompare(value) == .orderedSame }) { return exact }
    let matches = devices.filter {
        $0.name.caseInsensitiveCompare(value) == .orderedSame && ($0.isBooted || !$0.runtimeName.isEmpty)
    }
    guard !value.isEmpty, let first = matches.first else {
        throw GestureHubError("Unknown simulator \(value). \(caller.listCure)")
    }
    if changing, matches.count > 1 {
        throw GestureHubError("Several simulators are named \(value). Give one UDID: \(matches.map(\.udid).sorted().joined(separator: ", "))")
    }
    return matches.first(where: \.isBooted) ?? first
}

package enum SimulatorCaller {
    case mcp(legacy: Bool, owns: (DeviceLease) -> Bool)
    case command, web, remote

    package var listCure: String {
        switch self {
        case .mcp(let legacy, _): legacy ? "Use list_devices to find a UDID." : "Use device list to find a UDID."
        case .command: "Use gesturectl list to find a UDID."
        case .remote: "Use gesturectl-remote list to find a UDID."
        case .web: "Choose a simulator on the device page."
        }
    }

    var cure: String {
        switch self {
        case .mcp(let legacy, _): legacy ? "Use acquire_device on this connection." : "Use device acquire on this connection."
        case .command: "Acquire a lease and pass its token."
        case .web: "Choose a free simulator on the device page."
        case .remote: "Choose a free simulator with gesturectl-remote list."
        }
    }

    var canTake: Bool {
        switch self {
        case .command, .web: true
        case .mcp, .remote: false
        }
    }
}

package enum SimulatorIntent {
    case read
    /// A connection must already hold the lease. A command or web request can reserve a free simulator.
    case operate
    /// Pairing, restore and pool maintenance need no pre-existing lease, even over MCP.
    case change
    /// Only lifting previously held input is allowed after protection starts.
    case finish
}

extension LeaseStore {
    /// Check protection, ownership and the requested token in one locked snapshot. A nil answer never grants a
    /// borrowed token. Before operating without one, reserve the device with acquire, which repeats the checks.
    @discardableResult
    package func authorize(_ caller: SimulatorCaller, udid: String, intent: SimulatorIntent,
                           token: String? = nil, force: Bool = false) throws -> DeviceLease? {
        try withRegistry { registry in
            let id = udid.uppercased()
            let lease = registry.leases.first { $0.key.uppercased() == id }?.value.canonical
            if let token, lease?.token != token {
                throw GestureHubError("Unknown lease or wrong simulator \(id). " + caller.cure)
            }
            if force && !caller.canTake { throw GestureHubError("Cannot take another caller's lease. " + caller.cure) }
            if intent == .read && token == nil { return nil }
            if intent != .finish && intent != .read && registry.protected.keys.contains(where: { $0.uppercased() == id }) {
                throw GestureHubError("Simulator \(id) is protected. Ask the person to remove protection.")
            }
            if case .mcp(_, let owns) = caller {
                if let lease, owns(lease) { return lease }
                if intent == .change && lease == nil { return nil }
                throw GestureHubError("Simulator \(id) is not leased by this session. " + caller.cure)
            }
            if let lease {
                if token == lease.token { return lease }
                if !force { throw GestureHubError("Simulator \(id) is in use. " + caller.cure) }
            }
            return nil
        }
    }
}

extension LeaseStore {
    /// Reading a paused device requires a change first. Never wake another caller's simulator by inspecting it.
    package func wakeForRead(_ caller: SimulatorCaller, udid: String, token: String? = nil,
                             paused: (String) -> Bool, wake: (String) throws -> Bool) throws {
        try authorize(caller, udid: udid, intent: .read, token: token)
        guard paused(udid) else { return }
        do {
            try withAccess(caller, devices: [udid], intent: .operate, token: token, purpose: "resume") { _ in
                guard try wake(udid) else { throw GestureHubError("Resume failed.") }
            }
        } catch {
            throw GestureHubError("Simulator \(udid) is paused. " + error.localizedDescription)
        }
    }

    package static let commandReserve = 300.0

    /// An operation either borrows an authorized lease or holds a fresh one until cleanup has finished.
    /// For a batch, check every member before taking even the first one.
    package func withAccess<T>(_ caller: SimulatorCaller, devices: [String], intent: SimulatorIntent = .change,
                               token: String? = nil, force: Bool = false, wait: Double = 0,
                               owner: String? = nil, purpose: String? = nil, identity: AgentIdentity? = nil,
                               cancel: CancellationFlag? = nil, pairOwner: String? = nil,
                               granted: ([DeviceLease]) -> Void = { _ in },
                               perform: ([DeviceLease]) throws -> T) throws -> T {
        let ids = Set(devices.map { $0.uppercased() }).sorted()
        let tokens = try token.map { value -> DeviceLease in
            guard let lease = try checkedLease(token: value), ids.contains(lease.udid) else {
                throw GestureHubError("Unknown lease or wrong simulator. " + caller.cure)
            }
            return lease
        }
        var borrowed: [DeviceLease] = [], reserved: [DeviceLease] = []
        defer { for lease in reserved { _ = try? release(token: lease.token) } }
        guard !force || caller.canTake else { throw GestureHubError("Cannot take another caller's lease. " + caller.cure) }
        for id in ids {
            var supplied = tokens?.udid == id ? token : nil
            // Pairing has one --lease for two members. Without a token, use the identity of lease acquire.
            if case .command = caller, let pairOwner, supplied == nil, let member = lease(for: id) {
                let sameHolder = member.owner == (tokens?.owner ?? pairOwner) && member.pid == (tokens?.pid ?? 0)
                    && member.kind == (tokens?.kind ?? .agent) && member.connection == tokens?.connection
                if sameHolder { supplied = member.token }
            }
            if case .command = caller, supplied == nil, wait > 0, ids.count == 1, !force {
                // acquire enqueues this command and repeats the protection check on every pass.
                continue
            }
            if let lease = try authorize(caller, udid: id, intent: intent, token: supplied, force: force) {
                borrowed.append(lease)
            }
        }
        for id in ids where !borrowed.contains(where: { $0.udid == id }) {
            let name = (owner ?? "temporary") + "-" + UUID().uuidString
            let agent: AgentIdentity?
            switch caller {
            case .command: agent = owner.map { CommandIdentity.agent(owner: $0) }
            case .remote, .web: agent = owner.map { AgentIdentity(agentName: $0, provider: "remote-http", sessionID: $0) }
            case .mcp: agent = nil
            }
            let request = Request(udid: id, owner: name, purpose: purpose, kind: .command, ttl: 3600,
                                  pid: getpid(), wait: wait, force: force, ignoreProtection: intent == .finish, identity: identity ?? agent)
            reserved.append(try acquire(request, cancel: cancel))
        }
        for lease in reserved + borrowed {
            try authorize(.command, udid: lease.udid, intent: intent, token: lease.token)
        }
        try cancel?.check()
        switch caller {
        case .command, .remote, .web:
            for lease in borrowed { _ = try renew(token: lease.token, ttl: Self.commandReserve) }
        case .mcp: break
        }
        let keepers = (reserved + borrowed).map {
            LeaseKeeper(store: self, token: $0.token, ttl: max(5, $0.remaining))
        }
        defer { keepers.forEach { $0.stop() } }
        granted(reserved + borrowed)
        return try perform(borrowed)
    }
}

package enum CommandIdentity {
    package static func owner(_ option: String?, environment: String?, parent: String, pid: Int32) -> String {
        if let option, !option.isEmpty { return option }
        if let environment, !environment.isEmpty { return environment }
        return "gesturectl(\(parent)-\(pid))"
    }

    package static func agent(owner: String) -> AgentIdentity {
        var identity = AgentIdentity.detectedFromEnvironment()
        if identity.sessionID == "pid-\(getpid())" { identity.sessionID = owner }
        return identity
    }
}

/// A supplied token is a claim. The shell variable is only a default for work that uses the lease.
package enum CommandLease {
    package enum Use { case ignore, operate, read, release, poolDown }

    package static func use(_ words: [String], named: Bool, force: Bool) -> Use {
        switch words.joined(separator: " ") {
        case "lease release", "pool release": return force && named ? .ignore : .release
        case "boot", "shutdown", "restart", "freeze", "thaw", "saved save", "lease renew": return .operate
        case "saved restore": return named ? .operate : .ignore
        case "lease status": return named ? .ignore : .operate
        case "displays", "caps": return .read
        case "pool down": return .poolDown
        default: return .ignore
        }
    }

    package static func select(_ use: Use, explicit: String?, inherited: String?, target: String?,
                               store: LeaseStore, release: Bool = false) throws -> String? {
        guard let token = explicit ?? (use == .ignore ? nil : inherited) else { return nil }
        guard let lease = try store.checkedLease(token: token) else {
            if release || use == .release { return token }
            if explicit == nil && (use == .read || use == .poolDown) { return nil }
            throw LeaseError.unknownToken(token)
        }
        if let target, target.uppercased() != lease.udid {
            if explicit == nil && use == .read { return nil }
            throw LeaseError.wrongDevice(token: token, leased: lease.udid, requested: target)
        }
        if explicit == nil && use == .poolDown {
            if store.isProtected(lease.udid) || !store.poolDevices().contains(where: { $0.udid == lease.udid }) { return nil }
        }
        return token
    }
}
