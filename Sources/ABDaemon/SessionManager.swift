internal import ABChromium
public import ABCore
public import ABProtocol
internal import ABReader
internal import ABSystem
internal import Foundation
internal import Synchronization

/// Owns every live session. One session owns one browser process and one profile directory.
public actor SessionManager {
    struct Entry {
        var info: SessionInfo
        var browser: ChromiumBrowser
        var queue: SessionCommandQueue
        var lastUsed: ContinuousClock.Instant
        var policy: PolicyEngine
        var grantingControl = false
        /// How often a takeover began.
        var grants = 0
    }

    struct Launch {
        var task: Task<SessionInfo, any Error>
        var profile: ProfileName?
        var policy: PolicyEngine
        var headless: Bool
    }

    let paths: AppPaths
    let environment: [String: String]
    /// The home froloth-browserd used before it became the browserctl daemon; see `ProfileMigration`.
    let retiredHome: String?
    let clock = ContinuousClock()

    var sessions: [SessionID: Entry] = [:]
    /// Launches in flight, so two concurrent opens of one session start one browser.
    var launching: [SessionID: Launch] = [:]
    /// Sessions whose browser is shutting down. Their name and profile are not free until that ends.
    var closing: [SessionID: Closing] = [:]
    /// The outgoing browser of each session being relaunched (its exit is expected).
    var relaunching: [SessionID: Int32] = [:]
    var endedEarly: [SessionID: Set<Int32>] = [:]
    var eventHubs: [SessionID: SessionEventHub] = [:]
    nonisolated let lastHoverEvent = Mutex<[SessionID: ContinuousClock.Instant]>([:])
    nonisolated let browserChanged = Mutex<BrowserChangeAction?>(nil)
    nonisolated let pressed = Mutex<[SessionID: [String: BrowserPage]]>([:])
    nonisolated let readBaselines = Mutex<[SessionID: [TabID: ReadBaseline]]>([:])
    nonisolated let feedSeenKeys = Mutex<[SessionID: [String: (url: String, keys: Set<String>)]]>([:])
    nonisolated let control = SessionControlCoordinator()
    nonisolated let diagnostics = SessionDiagnosticsCoordinator()

    public init(
        paths: AppPaths, environment: [String: String], retiredHome: String? = nil
    ) {
        self.paths = paths
        self.environment = environment
        self.retiredHome = retiredHome
    }

    public var isEmpty: Bool { sessions.isEmpty && launching.isEmpty && closing.isEmpty }

    public func list() -> [SessionInfo] {
        sessions.values.map(\.info).sorted { $0.id.rawValue < $1.id.rawValue }
    }

    /// Returns the running session, or starts a browser for it. A crashed session is started again.
    ///
    /// Without `profile` the session gets a profile that is deleted when it closes; an existing session
    /// is reused whatever its profile. With `profile` the session uses that named profile, which only
    /// one session can use at a time.
    ///
    /// A policy other than the permissive one applies to a new session; reusing a session with a different
    /// policy is an error. So is reusing a session in the other browser mode (`headless`; nil means either
    /// for a running session and headless for a new one).
    public func open(
        _ id: SessionID,
        profile: ProfileName? = nil,
        policy: PolicyEngine? = nil,
        headless: Bool? = nil
    ) async throws(ABError) -> SessionOpenResult {
        // A browser that is shutting down still owns its session directory and its profile.
        while let pending = closing[id] ?? closing.values.first(where: { profile != nil && $0.profile == profile }) {
            await pending.task.value
        }
        try checkReset()
        if let entry = sessions[id] {
            try Self.checkProfile(requested: profile, current: entry.info.profile, session: id)
            try Self.checkPolicy(requested: policy, current: entry.policy, session: id)
            try Self.checkLimits(entry.policy, session: id)
            if entry.info.state == .running {
                try Self.checkMode(requested: headless, current: entry.info.browser.headless, session: id)
                sessions[id]?.lastUsed = clock.now
                return SessionOpenResult(session: entry.info, created: false)
            }
        }
        do {
            if let inFlight = launching[id] {
                try Self.checkProfile(requested: profile, current: inFlight.profile, session: id)
                try Self.checkPolicy(requested: policy, current: inFlight.policy, session: id)
                try Self.checkLimits(inFlight.policy, session: id)
                try Self.checkMode(requested: headless, current: inFlight.headless, session: id)
                return SessionOpenResult(session: try await inFlight.task.value, created: false)
            }
            // The browser that was closing may have been closed because the caller left. It must not come back.
            try CallerConnection.check()
            let effectiveProfile = profile ?? sessions[id]?.info.profile
            if let effectiveProfile, let holder = holder(of: effectiveProfile, except: id) {
                throw ABError(
                    .profileInUse, "profile \(effectiveProfile) is in use by session \(holder)",
                    hint: "close that session, or open this one with another profile",
                    details: ["profile": .string(effectiveProfile.rawValue), "session": .string(holder.rawValue)])
            }
            let effectivePolicy = policy ?? sessions[id]?.policy ?? SessionLimits.current ?? .permissive
            let mode = headless ?? sessions[id]?.info.browser.headless ?? true
            // Other callers can wait for this launch, so it does not end with the one that began it.
            let task = CallerConnection.withoutCaller {
                Task<SessionInfo, any Error> {
                    try await self.launch(id, profile: effectiveProfile, policy: effectivePolicy, headless: mode)
                }
            }
            launching[id] = Launch(task: task, profile: effectiveProfile, policy: effectivePolicy, headless: mode)
            defer { launching[id] = nil }
            return SessionOpenResult(session: try await task.value, created: true)
        } catch let error as ABError {
            throw error
        } catch {
            throw ABError(.internalError, "session launch failed: \(error)")
        }
    }

    /// The policy of a live or starting session; the permissive policy when there is no such session.
    func policy(of id: SessionID) -> PolicyEngine {
        sessions[id]?.policy ?? launching[id]?.policy ?? .permissive
    }

    /// Runs a page command serialized inside the session's FIFO command queue. A read of a window that only looks is
    /// no use of the session (`countsAsUse`): the session still ends when nobody uses it.
    func withPage<T: Sendable>(
        of id: SessionID,
        autoOpen: Bool = false,
        timeout: Duration = .seconds(30),
        countsAsUse: Bool = true,
        _ body: @escaping @Sendable (ChromiumBrowser, String, PolicyEngine) async throws(ABError) -> T
    ) async throws(ABError) -> T {
        let entry = try await runningEntry(id, autoOpen: autoOpen)
        if countsAsUse { sessions[id]?.lastUsed = clock.now }
        let directory = paths.sessionDirectory(id)
        defer {
            if countsAsUse {
                sessions[id]?.lastUsed = clock.now
            }
        }
        let commandClock = clock
        return try await entry.queue.enqueue { () async throws(ABError) -> T in
            // A relaunch replaces the browser while later commands wait in the queue.
            let live = await self.sessions[id] ?? entry
            do {
                return try await withDeadline(timeout + .seconds(2), clock: commandClock, what: "page command") {
                    try await body(live.browser, directory, live.policy)
                }
            } catch let error as ABError {
                throw error
            } catch is CancellationError {
                throw ABError(.sessionNotFound, "the session is closing")
            } catch {
                throw ABError(.internalError, "page command failed: \(error)")
            }
        }
    }

    /// Waits for a closing or launching browser of the session, opens it when asked, and returns the
    /// session's entry once it is running.
    func runningEntry(_ id: SessionID, autoOpen: Bool) async throws(ABError) -> Entry {
        while let pending = closing[id] {
            await pending.task.value
        }
        if sessions[id] == nil {
            if let inFlight = launching[id] {
                do {
                    _ = try await inFlight.task.value
                } catch let error as ABError {
                    throw error
                } catch {
                    throw ABError(.internalError, "session launch failed: \(error)")
                }
            } else if autoOpen {
                if let saved = JournalStore.read(id, paths: paths) {
                    try Self.checkLimits(try PolicyEngine(saved.policy), session: id)
                    _ = try await resume(id, headless: nil)
                } else {
                    _ = try await open(id, profile: nil)
                }
            }
        }
        guard let entry = sessions[id] else {
            throw ABError(
                .sessionNotFound,
                "no session named \(id)",
                hint: "run `browserctl open <url>` or `browserctl session open`",
                details: ["session": .string(id.rawValue)]
            )
        }
        guard entry.info.state != .crashed else {
            throw ABError(
                .browserCrashed,
                "the browser of session \(id) has crashed",
                hint: "run `browserctl session open` to start a new browser",
                details: ["session": .string(id.rawValue)]
            )
        }
        try Self.checkLimits(entry.policy, session: id)
        return entry
    }

    var resetting = false

    func checkReset() throws(ABError) {
        if resetting { throw ABError(.busy, "Browser sessions are closing.", retryable: true) }
    }

    /// Closes every session that was not used for `limit`. Returns the sessions it closed. Control by a person stops
    /// the clock. It starts again at the handback.
    public func closeIdle(after limit: Duration, now: ContinuousClock.Instant) async -> [SessionID] {
        let idle = sessions.values
            .filter { now - $0.lastUsed >= limit }
            .sorted { $0.info.id.rawValue < $1.info.id.rawValue }
        var closed: [SessionID] = []
        for entry in idle {
            let id = entry.info.id
            let controlled = await control.lease(of: id).isHumanControlled
            // From here to the retirement nothing waits. A use since the look above, also by a takeover that has the
            // session's queue, keeps the session with its gate and its lease.
            guard let current = sessions[id], current.queue === entry.queue, !current.grantingControl,
                current.lastUsed == entry.lastUsed
            else {
                continue
            }
            guard !controlled else {
                sessions[id]?.lastUsed = now
                continue
            }
            sessions[id] = nil
            await retire(current)
            closed.append(id)
        }
        return closed
    }

    private func launch(
        _ id: SessionID,
        profile: ProfileName?,
        policy: PolicyEngine,
        headless: Bool
    ) async throws(ABError) -> SessionInfo {
        if let crashed = sessions.removeValue(forKey: id) {
            await retire(crashed)
        }
        endedEarly[id] = []
        defer { endedEarly[id] = nil }
        let browser = try await startBrowser(id, profile: profile, headless: headless)
        let info = Self.info(id, profile: profile, policy: policy, browser: browser)
        sessions[id] = Entry(
            info: info, browser: browser, queue: SessionCommandQueue(), lastUsed: clock.now, policy: policy)
        reportBrowserChange(of: id)
        announce(.sessionOpened, session: id, browser: browser)
        writeJournal(id, tabs: [])
        try await checkStarted(id, browser)
        return info
    }

    /// Marks a session crashed whose new browser ended before the session knew it.
    func checkStarted(_ id: SessionID, _ browser: ChromiumBrowser) async throws(ABError) {
        guard let pid = browser.process?.pid, endedEarly[id]?.contains(pid) == true else { return }
        await markCrashed(id)
        throw ABError(
            .browserCrashed, "the new browser of session \(id) ended at once",
            hint: "run `browserctl session open` to start a new browser",
            details: ["session": .string(id.rawValue)])
    }

    /// Marks the session crashed when its browser exits while the session is still registered.
    func browserExited(_ id: SessionID, pid: Int32) async {
        guard relaunching[id] != pid else { return }
        guard let entry = sessions[id], entry.info.browser.pid == pid else {
            endedEarly[id]?.insert(pid)
            return
        }
        await markCrashed(id)
    }

    /// The control of a person and the numbers of the pages end with their browser. Other sessions keep theirs.
    func markCrashed(_ id: SessionID) async {
        sessions[id]?.info.state = .crashed
        reportBrowserChange(of: id)
        await control.browserEnded(id)
    }

    func reportBrowserChange(of id: SessionID) {
        pressed.withLock { $0[id] = nil }
        readBaselines.withLock { $0[id] = nil }
        feedSeenKeys.withLock { $0[id] = nil }
        browserChanged.withLock { $0 }?.run(id)
    }
}

/// Rules for reusing a session and its profile.
extension SessionManager {
    static func checkProfile(
        requested: ProfileName?,
        current: ProfileName?,
        session: SessionID
    ) throws(ABError) {
        guard let requested, requested != current else { return }
        throw ABError(
            .invalidArguments,
            "session \(session) is open with \(current.map { "profile \($0)" } ?? "a temporary profile")",
            hint: "close the session first, or leave out the profile to reuse it",
            details: ["session": .string(session.rawValue)])
    }

    static func checkPolicy(
        requested: PolicyEngine?,
        current: PolicyEngine,
        session: SessionID
    ) throws(ABError) {
        guard let requested, !requested.config.isPermissive, requested != current else { return }
        throw ABError(
            .invalidArguments, "session \(session) is open with a different policy",
            hint: "close the session first, or open it without policy options to reuse it",
            details: ["session": .string(session.rawValue)])
    }

    /// Refuses a session that allows more than the client of this tool call may do.
    static func checkLimits(_ policy: PolicyEngine, session: SessionID) throws(ABError) {
        guard let limits = SessionLimits.current, !policy.covers(limits) else { return }
        throw ABError(
            .policyBlocked, "session \(session) allows more than the limits of this client; nothing was sent",
            hint: "use another session name, or ask a person to close this session",
            details: ["session": .string(session.rawValue)])
    }

    static func checkMode(requested: Bool?, current: Bool, session: SessionID) throws(ABError) {
        guard let requested, requested != current else { return }
        throw ABError(
            .invalidArguments, "session \(session) is running \(current ? "headless" : "headed")",
            hint: "run `browserctl session relaunch --\(requested ? "headless" : "headed")` to switch modes",
            details: ["session": .string(session.rawValue)])
    }

    func holder(of profile: ProfileName, except id: SessionID) -> SessionID? {
        let live = sessions.values.first { $0.info.profile == profile && $0.info.id != id }?.info.id
        return live ?? launching.first { $0.value.profile == profile && $0.key != id }?.key
    }
}

extension SessionManager {
    func withPage<T: Sendable>(
        of id: SessionID,
        autoOpen: Bool = false,
        timeout: Duration = .seconds(30),
        _ body: @escaping @Sendable (ChromiumBrowser, String) async throws(ABError) -> T
    ) async throws(ABError) -> T {
        try await withPage(
            of: id, autoOpen: autoOpen, timeout: timeout
        ) { browser, directory, _ async throws(ABError) in
            try await body(browser, directory)
        }
    }

    func hasJournal(_ id: SessionID) -> Bool {
        JournalStore.read(id, paths: paths) != nil
    }

    /// Resolves a requested session/profile pair to the single serialized session ID owning that profile.
    public func resolveSession(requested: SessionID?, profile: ProfileName?) -> SessionID {
        guard let profile else { return requested ?? .default }
        if let requested, requested.rawValue != profile.rawValue {
            if let existing = sessions[requested], existing.info.profile == profile {
                return requested
            }
        }
        if let active = holder(of: profile, except: SessionID.default),
           active.rawValue != SessionID.default.rawValue {
            return active
        }
        if let defaultHolder = sessions[.default], defaultHolder.info.profile == profile {
            return .default
        }
        if let journaled = JournalStore.findSession(forProfile: profile, paths: paths) {
            return journaled.session
        }
        return requested ?? (try? SessionID(profile.rawValue)) ?? .default
    }
}
