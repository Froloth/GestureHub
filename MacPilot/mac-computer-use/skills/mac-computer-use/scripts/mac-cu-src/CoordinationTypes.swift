// Resource coordination: exclusive ownership, FIFO usage queues, dead-PID pruning and cooperative notices.
// Pure Foundation only so it runs and unit-tests headlessly without AppKit.
public import Foundation

public enum CoordinationResource: Hashable {
    case desktopFocus
    case device(String)
    case app(String)
    case browser(String)
    case tutor

    public var key: String {
        switch self {
        case .desktopFocus: return "desktop_focus"
        case .device(let udid): return "device:" + udid
        case .app(let name): return "app:" + name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        case .browser(let engine):
            if engine.hasPrefix("browser:") { return engine }
            return "browser:" + engine.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        case .tutor: return "tutor"
        }
    }

    /// Apple Events queues are per app, but clients see the original engine identifier.
    public var reportKey: String {
        if case .browser(let engine) = self, engine.hasPrefix("apple_events/") { return "browser:apple_events" }
        return key
    }

    public var label: String {
        switch self {
        case .desktopFocus: return "데스크톱 포커스"
        case .device(let udid): return "Device · " + udid
        case .app(let name): return "앱 · \(name)"
        case .browser(let engine) where engine.hasPrefix("apple_events/"): return "브라우저 · apple_events"
        case .browser(let engine): return "브라우저 · \(engine)"
        case .tutor: return "튜터"
        }
    }

    /// The name in an answer to an agent. `label` is for the menus of the person, and for the old list of tools.
    public var agentLabel: String {
        switch self {
        case .desktopFocus: return "Desktop focus"
        case .device(let udid): return "Device \(udid)"
        case .app(let name): return "App \(name)"
        case .browser: return "Browser engine \(reportKey.dropFirst("browser:".count))"
        case .tutor: return "Tutor"
        }
    }

    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.key == rhs.key }
    public func hash(into hasher: inout Hasher) { hasher.combine(key) }
}

public struct CoordinationHolder: Equatable {
    public var sessionID: String
    public var label: String
    public var agent: String
    public var project: String
    public var pid: Int32
    public var processStart: Double?
    public var tool: String
    public var acquiredAt: Date
    public var purpose: String?

    public init(
        sessionID: String, label: String, agent: String, project: String, pid: Int32,
        processStart: Double?, tool: String, acquiredAt: Date, purpose: String?
    ) {
        self.sessionID = sessionID
        self.label = label
        self.agent = agent
        self.project = project
        self.pid = pid
        self.processStart = processStart
        self.tool = tool
        self.acquiredAt = acquiredAt
        self.purpose = purpose
    }

    public var json: [String: Any] {
        var output: [String: Any] = [
            "session": sessionID, "label": label, "agent": agent, "project": project,
            "pid": Int(pid), "tool": tool, "acquiredAt": Int(acquiredAt.timeIntervalSince1970)
        ]
        if let purpose, !purpose.isEmpty { output["purpose"] = purpose }
        return output
    }
}

public struct CoordinationWaiter: Equatable {
    public var ticketID: UUID
    public var sessionID: String
    public var label: String
    public var agent: String
    public var project: String
    public var pid: Int32
    public var processStart: Double?
    public var enqueuedAt: Date
    public var deadline: Date

    public var json: [String: Any] {
        [
            "session": sessionID, "label": label, "agent": agent, "project": project,
            "pid": Int(pid), "enqueuedAt": Int(enqueuedAt.timeIntervalSince1970)
        ]
    }
}

public struct CoordinationSnapshot: Equatable {
    public var holders: [CoordinationResource: CoordinationHolder]
    public var queues: [CoordinationResource: [CoordinationWaiter]]

    public var totalWaiters: Int { queues.values.reduce(0) { $0 + $1.count } }
    public func waitingCount(for resource: CoordinationResource) -> Int { queues[resource]?.count ?? 0 }
}

public enum CoordinationAcquireOutcome: Equatable {
    case acquired(waitedSeconds: Double)
    case timedOut(holder: CoordinationHolder, position: Int)
    case cancelled
}

public enum CoordinationSection: Hashable {
    case front
    case approval
    case app(String)
    case browser(String)
    case tutor

    var resource: CoordinationResource {
        switch self {
        case .front: return .desktopFocus
        case .approval: return .device("approval")
        case .app(let key): return .app(key)
        case .browser(let key): return .browser(key)
        case .tutor: return .tutor
        }
    }
}
