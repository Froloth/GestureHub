#if canImport(HubApproval)
import Foundation
import HubCore
import HubInput
import Synchronization

extension HostedMac {
    /// A turn of the process for a browser of any name, also of one without a Mac session.
    ///
    /// `call` is a number that the connection gives each of its calls, and never twice. All parts of one call have the
    /// same holder and pass each other. Another call waits for them, also one of the same connection. The queues know a
    /// holder once, so a call that takes a part a second time is refused, and one that takes a second app too.
    ///
    /// Enter in the order of `MacTurn.acquire`: foreground or app, then the queues of the browser, then the section of
    /// the app, and the front section last. A turn never asks the person for anything. `isCancelled` is read on other
    /// threads and under the lock of the queue, so it only looks at a flag.
    @available(*, noasync)
    package static func enter(_ turn: BrowserTurn, client: ClientConnection, call: Int, macSessionID: String?,
                              seconds: Double, isCancelled: @escaping @Sendable () -> Bool) throws -> BrowserGrant {
        let hold = BrowserHold(client, call: call, macSessionID: macSessionID, isCancelled: isCancelled)
        do { try hold.enter(turn, seconds: seconds) } catch {
            hold.release()
            throw error
        }
        return BrowserGrant(check: { try hold.check() }, release: { hold.release() }, notice: hold.notice)
    }

    /// The person takes the focus back from a browser. The ID is that of the connection, as the queue shows it, or that
    /// of its Mac session. The turn itself ends with the call, which first lifts what it pressed.
    static func stopBrowser(_ id: String) { BrowserHold.stop(id) }
}

/// For the code outside this module, which sees no `ToolError`.
extension ToolError: CustomNSError {
    var errorUserInfo: [String: Any] {
        [NSLocalizedDescriptionKey: message, "reason": reason.rawValue, "focusBlocksApproval": focusBlocksApproval]
    }
}

/// What one browser call holds with one turn.
private final class BrowserHold: @unchecked Sendable {
    private enum Part: Hashable {
        case desktop, sharedDesktop, app(String), appSection(String), frontSection

        var resource: CoordinationResource {
            switch self {
            case .desktop, .sharedDesktop, .frontSection: .desktopFocus
            case .app(let key), .appSection(let key): .app(key)
            }
        }
    }

    private struct Weak { weak var hold: BrowserHold? }
    /// Those that can send input to the app in front.
    private static let foreground = Mutex<[Weak]>([])

    private struct Claim: Hashable {
        let holder: String
        let part: Part
    }
    /// What the calls of the process have or wait for.
    private static let claims = Mutex<Set<Claim>>([])

    private let holder: CoordinationHolder
    private let macSessionID: String?
    private let isCancelled: @Sendable () -> Bool
    private let coordinator = coordination
    private let sections = macSections
    private let focus = MacDesktop.current.focus
    private let lock = NSLock()
    private var parts: [Part] = []
    private var hasEnded = false
    private var interruption: String?
    private var isTakenBack = false
    private var endWatch: (() -> Void)?
    /// Set before the caller has the grant.
    private(set) var notice: String?

    init(_ client: ClientConnection, call: Int, macSessionID: String?, isCancelled: @escaping @Sendable () -> Bool) {
        self.macSessionID = macSessionID
        self.isCancelled = isCancelled
        holder = CoordinationHolder(
            sessionID: "\(client.id.string)/\(call)", label: client.identity.label, agent: client.identity.agentName,
            project: client.identity.project, pid: client.pid, processStart: ProcessLiveness.startTime(of: client.pid),
            tool: "browser", acquiredAt: Date(), purpose: nil
        )
    }

    deinit { release() }

    /// Once for each hold.
    func enter(_ turn: BrowserTurn, seconds: Double) throws {
        let end = Date(timeIntervalSinceNow: seconds.isFinite ? seconds : 0)
        switch turn {
        case .foreground:
            // Before the queue shows this turn to the person.
            Self.foreground.withLock { $0 = $0.filter { $0.hold != nil } + [Weak(hold: self)] }
            try take(.desktop, until: end)
            watch()
        case .app(let name):
            // As a write of the Mac browser tool: no foreground chain of another session runs beside it.
            try take(.sharedDesktop, until: end)
            try take(.app(canonicalCoordinationAppKey(name)), until: end)
        case .appSection(let name): try take(.appSection(canonicalCoordinationAppKey(name)), until: end)
        case .frontSection: try take(.frontSection, until: end)
        }
    }

    // MARK: Queue

    private func take(_ part: Part, until end: Date) throws {
        let claim = Claim(holder: holder.sessionID, part: part)
        guard Self.claims.withLock({ $0.insert(claim).inserted }) else {
            throw ToolError("This browser call already has a turn for \(part.resource.agentLabel).")
        }
        var isTaken = false
        defer { if !isTaken { Self.claims.withLock { _ = $0.remove(claim) } } }
        // The queues look at a cancellation only when somebody wakes them, and this one comes from outside.
        let poll = DispatchSource.makeTimerSource(queue: .global(qos: .userInitiated))
        poll.schedule(deadline: .now() + 0.05, repeating: 0.05)
        poll.setEventHandler { [isCancelled, coordinator, sections] in
            guard isCancelled() else { return }
            coordinator.wakeWaiters()
            sections.wakeWaiters()
        }
        poll.activate()
        defer { poll.cancel() }

        let isDesktop = part == .desktop || part == .sharedDesktop
        var meetsOwnChain = false
        let outcome = wait(part, max(0, end.timeIntervalSinceNow)) {
            // An act of this connection ends by itself. The chain that it leaves open ends only with a call that comes
            // after this one. The queues ask again when that is decided.
            meetsOwnChain = isDesktop && self.macSessionID.map(self.focus.isKept) == true
            return meetsOwnChain || self.isCancelled()
        }
        if case .acquired = outcome {
            isTaken = true
            lock.withLock { parts.append(part) }
        }
        if meetsOwnChain { throw Self.ownChain }
        try MacTurn.check(outcome, part.resource, on: .new)
    }

    private static var ownChain: ToolError {
        ToolError("Desktop focus is held. End the foreground interaction before changing the browser.",
                  reason: .resourceBusy)
    }

    private func wait(_ part: Part, _ seconds: Double, isCancelled: () -> Bool) -> CoordinationAcquireOutcome {
        switch part {
        case .desktop, .app:
            coordinator.acquire(resource: part.resource, holder: holder, waitSeconds: seconds, isCancelled: isCancelled)
        case .sharedDesktop:
            coordinator.beginBackground(holder, waitSeconds: seconds, isCancelled: isCancelled)
        case .appSection(let key):
            sections.enter(.app(key), holder: holder, waitSeconds: seconds, isCancelled: isCancelled)
        case .frontSection:
            sections.enter(.front, holder: holder, waitSeconds: seconds, isCancelled: isCancelled)
        }
    }

    private func giveBack(_ part: Part) {
        let id = holder.sessionID
        switch part {
        case .desktop, .app: coordinator.release(resource: part.resource, sessionID: id)
        case .sharedDesktop: coordinator.endBackground(id)
        case .appSection(let key): sections.leave(.app(key), sessionID: id)
        case .frontSection: sections.leave(.front, sessionID: id)
        }
        // Not before: until then a second part would lose its turn with this one.
        Self.claims.withLock { _ = $0.remove(Claim(holder: id, part: part)) }
    }

    // MARK: Grant

    func check() throws {
        let (reason, isTakenBack, hasEnded) = lock.withLock { (interruption, self.isTakenBack, self.hasEnded) }
        if let reason { throw ToolError("Foreground input stopped: " + reason, reason: .cancelled) }
        // The words that a Mac action has for it.
        if isTakenBack { throw ToolError("Desktop input cancelled.", reason: .cancelled) }
        guard !hasEnded, !isCancelled() else { throw ToolError("Browser input cancelled.", reason: .cancelled) }
    }

    func release() {
        let (parts, endWatch) = lock.withLock {
            hasEnded = true
            defer { (self.parts, self.endWatch) = ([], nil) }
            return (self.parts, self.endWatch)
        }
        endWatch?()
        for part in parts.reversed() { giveBack(part) }
    }

    // MARK: Person

    static func stop(_ id: String) {
        // The last reference can end here, so not under the lock.
        for hold in foreground.withLock({ $0.compactMap(\.hold) }) {
            hold.lock.withLock {
                // Not by the Mac session: the row that the person saw can be of an act that has ended since.
                if hold.holder.sessionID == id { hold.isTakenBack = true }
            }
        }
    }

    private func watch() {
        let stop: (String) -> Void = { [weak self] reason in
            guard let self else { return }
            self.lock.withLock { self.interruption = self.interruption ?? reason }
        }
        let config = MacConfigurationSlot.process.value
        if let watch = MacDesktop.current.watchBrowserTurn {
            endWatch = watch(stop)
        } else if config?.liveEvents != false {
            endWatch = Self.startTap(stop)
        } else {
            return // No input is posted that the person could stop.
        }
        // As for act: the permission is optional, and the answer says what is missing.
        if endWatch == nil { notice = config?.inputMonitoringHelp }
    }

    private static func startTap(_ stop: @escaping (String) -> Void) -> (() -> Void)? {
        let tap = InputEventTap(tolerance: desktopPointerTolerance) { decision in
            switch decision {
            case .killswitch(let reason), .userTakeover(let reason): stop(reason)
            case .ignore: break
            }
        }
        var isWatching = false
        onMain { isWatching = tap.start() }
        guard isWatching else {
            fputs("mac-cu: \(tap.failure ?? "The input tap is unavailable.")\n", stderr)
            return nil
        }
        // The end of a turn never waits for the main thread, which can wait for the turns at quit.
        return { DispatchQueue.main.async { tap.stop() } }
    }
}

extension AgentSession {
    /// Work for this session that another thread of the connection needs. It has a call of its own, so a cancel of a
    /// Mac request does not end it. The caller leaves at once when it is cancelled.
    func runOnWorker(isCancelled: @escaping @Sendable () -> Bool, _ work: @escaping (MacCall) throws -> Void) throws {
        // The caller can use its flag again for its next call. For this one it stays.
        let end = ApprovalCancellation()
        let hasLeft = { end.isCancelled || self.isDisconnected || isCancelled() }
        let call = MacCall(self, on: list, isCancelled: hasLeft, request: UUID().uuidString)
        let done = DispatchSemaphore(value: 0)
        // Read only after the signal.
        var failure: (any Error)?
        dispatchQueue.async {
            do {
                try call.checkActive()
                try work(call)
            } catch { failure = error }
            call.closeInput()
            done.signal()
        }
        while done.wait(timeout: .now() + .milliseconds(50)) == .timedOut {
            guard hasLeft() else { continue }
            end.cancel()
            // Reaches the question, and waits for a consent that is just being written.
            call.closeInput()
            macSections.wakeWaiters()
            throw ToolError("Desktop input cancelled.", reason: .cancelled)
        }
        if let failure { throw failure }
    }
}
#endif
