public import ABCore
internal import Synchronization

/// Something a tab reports on its own, outside any command: a console message, a finished request, or a
/// JavaScript dialog opening or closing.
public enum PageSignal: Sendable, Equatable {
    case console(ConsoleEntry)
    /// A request that finished or failed. Its sensitive headers are already redacted.
    case network(NetworkRecord)
    case dialogOpened(PendingDialog)
    case dialogClosed
}

/// Hands the signals of every tab of a browser to one receiver, synchronously and in order.
///
/// A tab calls `emit` from its actor while it handles a CDP event, so the receiver must not block; the
/// daemon's receiver only appends to an `AsyncStream`.
public final class PageSignalRelay: Sendable {
    public typealias Receiver = @Sendable (TabID, PageSignal) -> Void

    /// Wraps the closure in a nominal box so `Mutex.withLock` never reabstracts a bare function type
    /// across its generic `inout` boundary on every `emit`.
    private struct State: Sendable {
        var receiver: Receiver?
        var policy = PolicyEngine.permissive
    }

    private let state = Mutex(State())

    public init() {}

    /// Replaces the receiver. Nil stops delivery.
    public func connect(policy: PolicyEngine = .permissive, _ newReceiver: Receiver?) {
        state.withLock { $0 = State(receiver: newReceiver, policy: policy) }
    }

    func allows(document: String, source: String?) -> Bool {
        let policy = state.withLock { $0.policy }
        guard policy.restrictsDomains else { return true }
        return !Self.denied(document, by: policy) && !Self.denied(source ?? "", by: policy)
    }

    private static func denied(_ url: String, by policy: PolicyEngine) -> Bool {
        !url.isEmpty && policy.violation(forURL: url) != nil
    }

    /// Check at emission, before the document can change and before the event enters either log.
    /// Returns whether the original entry can be retained in the tab's own ring.
    @discardableResult
    func emit(_ signal: PageSignal, from tab: TabID, document: String = "") -> Bool {
        let current = state.withLock { $0 }
        let blocked = current.policy.restrictsDomains && Self.denied(document, by: current.policy)
        guard let receiver = current.receiver else { return !blocked }
        guard current.policy.restrictsDomains else {
            receiver(tab, signal)
            return true
        }
        switch signal {
        case .network where blocked:
            return false
        case .console(var entry) where blocked:
            entry.text = ""
            receiver(tab, .console(entry))
        case .dialogOpened(var dialog) where blocked || current.policy.violation(forURL: dialog.url) != nil:
            dialog.message = ""
            dialog.defaultPrompt = nil
            receiver(tab, .dialogOpened(dialog))
        default:
            receiver(tab, signal)
        }
        return !blocked
    }
}

/// Network, console, interception, and emulation state of one tab. See `BrowserPage+Telemetry` and
/// `BrowserPage+InterceptionAndEmulation`.
struct PageTelemetry {
    var network = TelemetryRing<NetworkRecord>(capacity: TelemetryLimits.networkRecords)
    var console = TelemetryRing<ConsoleEntry>(capacity: TelemetryLimits.consoleEntries)
    /// `requestWillBeSentExtraInfo` headers that arrived before their request, by request id.
    var earlyRequestHeaders: [String: [HTTPHeader]] = [:]
    var routes = RouteTable()
    /// True while `Fetch` interception is enabled on the tab's session.
    var fetchEnabled = false
    /// Checked for document requests while interception is enabled.
    var requestPolicy = PolicyEngine.permissive
    var emulation = EmulationState()
}
