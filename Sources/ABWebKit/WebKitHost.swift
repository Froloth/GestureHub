public import ABCore
internal import AppKit
internal import CryptoKit
public import Foundation
internal import WebKit

/// The WebKit sessions of the daemon, on the main actor.
@MainActor
public final class WebKitHost {
    private var sessions: [String: WebKitSession] = [:]
    /// Where the generation of a closed session goes on when its name opens again.
    private var generations: [String: Int] = [:]
    /// The canonical BrowserHub home. Named profiles are keyed by it, so a test home never opens the user's data.
    private let home: String
    private var applicationStarted = false
    /// The idle time of a session, or nil for a host that keeps its sessions.
    private let idleAfter: Duration?
    private let closed: @Sendable (String) -> Void
    /// Runs while a session is open.
    private var idleWatch: Task<Void, Never>?

    /// `closed` is told the name of each session that ends.
    nonisolated public init(
        home: String, idleAfter: Duration? = nil, closed: @escaping @Sendable (String) -> Void = { _ in }
    ) {
        self.home = Self.canonical(home)
        self.idleAfter = idleAfter
        self.closed = closed
    }

    private func watchIdleSessions() {
        guard idleWatch == nil, let idleAfter else { return }
        idleWatch = Task { [weak self] in
            while true {
                try? await Task.sleep(for: min(idleAfter / 4, .seconds(5)))
                guard let self else { return }
                closeIdle(after: idleAfter, now: .now)
                if sessions.isEmpty {
                    idleWatch = nil
                    return
                }
            }
        }
    }

    /// Closes every session that was not used for `limit`. Control by a person stops the clock. It starts again at the
    /// handback.
    func closeIdle(after limit: Duration, now: ContinuousClock.Instant) {
        for session in sessions.values where now - session.lastUsed >= limit {
            if session.control.isHuman {
                session.lastUsed = now
            } else {
                try? close(session.name)
            }
        }
    }

    /// The real path of an existing folder (so `/tmp/x` and `/private/tmp/x` are one), else the path as given.
    /// `standardizedFileURL` would drop `/private` again, so it is not used.
    nonisolated public static func canonical(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    /// The identifier of the WebKit data store of a named profile: derived from the backend, the canonical home and
    /// the name, so two homes never share a store.
    nonisolated public static func storeIdentifier(home: String, profile: String) -> UUID {
        var bytes = Array(SHA256.hash(data: Data("BrowserHub\u{0}webkit\u{0}\(home)\u{0}\(profile)".utf8)).prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x50
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        let tuple = (
            bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]
        )
        return UUID(uuid: tuple)
    }

    /// AppKit runs on the main thread of the menu app already. `browserctl daemon` parks its main thread in a
    /// dispatch loop; the first WebKit session starts AppKit there, without a Dock icon and without taking focus.
    private func startApplication(visible: Bool) {
        let application = NSApplication.shared
        if visible, application.activationPolicy() == .prohibited { application.setActivationPolicy(.accessory) }
        guard !applicationStarted else { return }
        applicationStarted = true
        if application.isRunning { return }
        if !visible { application.setActivationPolicy(.prohibited) }
        application.finishLaunching()
        // Not from the main queue: a block that never returns would hold every later main-queue block back.
        CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue) {
            MainActor.assumeIsolated { NSApplication.shared.run() }
        }
        CFRunLoopWakeUp(CFRunLoopGetMain())
    }

    func session(_ name: String) throws(ABError) -> WebKitSession {
        guard let session = sessions[name] else {
            throw ABError(.sessionNotFound, "no webkit session \(name)", hint: "open a page in it first")
        }
        session.lastUsed = .now
        return session
    }

    func existing(_ name: String) -> WebKitSession? { sessions[name] }

    private static func check(
        _ session: WebKitSession, presentation: Presentation?, profile: ProfileChoice?
    ) throws(ABError) {
        if let presentation, presentation != session.presentation {
            throw ABError(
                .invalidArguments, "webkit session \(session.name) is \(session.presentation.rawValue)",
                hint: "quit it first or use another session name")
        }
        if let profile, profile != session.profile {
            throw ABError(
                .invalidArguments, "webkit session \(session.name) uses profile \(session.profile.name)",
                hint: "quit it first or use another session name")
        }
    }

    /// The session `name`, opened with `presentation` and `profile` when it is not open. An open session keeps its
    /// choices; asking for different ones is refused, never switched.
    func open(_ name: String, presentation: Presentation?, profile: ProfileChoice?) throws(ABError) -> WebKitSession {
        if let session = sessions[name] {
            try Self.check(session, presentation: presentation, profile: profile)
            session.lastUsed = .now
            return session
        }
        let chosenProfile = profile ?? .sessionDefault(name)
        let chosenPresentation = presentation ?? .offscreen
        guard Thread.isMainThread else { throw ABError(.internalError, "WebKit sessions open on the main thread") }
        // AppKit first: WebKit initializes against the running application.
        startApplication(visible: chosenPresentation == .visible)
        if case .named(let profileName) = chosenProfile,
            let holder = sessions.values.first(where: { $0.profile == chosenProfile }) {
            throw ABError(
                .profileInUse, "webkit profile \(profileName) is open in session \(holder.name)",
                hint: "one session writes a profile at a time")
        }
        let store: WKWebsiteDataStore
        switch chosenProfile {
        case .privateContext: store = .nonPersistent()
        case .named(let profileName):
            guard !home.isEmpty else { throw ABError(.internalError, "the WebKit host has no home") }
            store = WKWebsiteDataStore(forIdentifier: Self.storeIdentifier(home: home, profile: profileName))
        }
        let session = WebKitSession(name: name, presentation: chosenPresentation, profile: chosenProfile, store: store)
        session.control = BackendControl(generation: generations[name] ?? 0)
        session.addTab()
        if chosenPresentation == .visible {
            // The app is never active here, so a plain orderFront may leave the window off screen and the page hidden.
            session.window.center()
            session.window.orderFrontRegardless()
        }
        sessions[name] = session
        watchIdleSessions()
        return session
    }

    public func closeAll() {
        for name in Array(sessions.keys) { try? close(name) }
    }

    func close(_ name: String) throws(ABError) {
        let session = try session(name)
        for tab in session.tabs { tab.close() }
        session.window.orderOut(nil)
        session.detachSelected()
        session.tabs.removeAll()
        // The control of a person ends here, which is a change of hands.
        if session.control.isHuman { session.control.reset() }
        generations[name] = session.control.generation
        sessions[name] = nil
        closed(name)
    }

    /// The control generation of a session, or the one that it opens with.
    public func generation(of name: String) -> Int { sessions[name]?.control.generation ?? generations[name] ?? 0 }

    /// Whether a person controls the session.
    public func isControlled(_ name: String) -> Bool { sessions[name]?.control.isHuman == true }

    /// The presentation of an open session, or nil.
    public func presentation(of name: String) -> Presentation? { sessions[name]?.presentation }

    /// Admits one call: opens the session unless the action only reads tabs or quits, refuses the action while a
    /// person controls the session, and refuses a write whose caller arrived under an earlier generation. Returns
    /// the generation the call runs under. With `checksQuit` a quit that names another presentation or profile than the
    /// open session closes nothing.
    public func admit(
        _ name: String, action: String, presentation: Presentation?, profile: ProfileChoice?, arrival: Int?,
        checksQuit: Bool = false
    ) throws(ABError) -> Int {
        let session =
            if action == "quit" || action == "tabs" { try self.session(name) } else {
                try open(name, presentation: presentation, profile: profile)
            }
        if checksQuit, action == "quit" {
            try Self.check(session, presentation: presentation, profile: profile)
        }
        if let refusal = session.control.admission(of: action, session: name) { throw refusal }
        if BackendActions.writes.contains(action), let arrival,
            let refusal = session.control.intentionCheck(arrival: arrival, action: action, session: name) {
            throw refusal
        }
        return session.control.generation
    }

    /// A person takes control: the window comes to the front, also for an offscreen session.
    public func take(_ name: String, owner: String) throws(ABError) -> Bool {
        let session = try session(name)
        let changed = try session.control.take(owner: owner)
        if NSApplication.shared.activationPolicy() == .prohibited {
            NSApplication.shared.setActivationPolicy(.accessory)
        }
        NSApplication.shared.activate()
        session.window.makeKeyAndOrderFront(nil)
        session.window.orderFrontRegardless()
        return changed
    }

    public func release(_ name: String, owner: String, force: Bool) throws(ABError) {
        let session = try session(name)
        try session.control.release(owner: owner, force: force)
        session.dismissDialog()
        if session.presentation == .offscreen { session.window.orderOut(nil) }
    }

    /// The open sessions, for the menu and `control status`.
    public func summaries() -> [WebKitSessionSummary] {
        sessions.values.sorted { $0.name < $1.name }.map { session in
            let owner: String? =
                if case .human(let owner) = session.control.state { owner } else { nil }
            return WebKitSessionSummary(
                name: session.name, lifetime: session.lifetime, presentation: session.presentation,
                profile: session.profile.name,
                tabs: session.tabs.count, humanOwner: owner, generation: session.control.generation,
                url: session.selectedView?.url?.absoluteString, window: windowState(session))
        }
    }
}

extension WebKitHost {
    /// Facts about the session's window that decide whether WebKit reports the page visible.
    private func windowState(_ session: WebKitSession) -> String {
        let application = NSApplication.shared
        let policy =
            switch application.activationPolicy() {
            case .regular: "regular"
            case .accessory: "accessory"
            case .prohibited: "prohibited"
            @unknown default: "unknown"
            }
        let window = session.window
        return "window visible=\(window.isVisible) occlusionVisible=\(window.occlusionState.contains(.visible)) "
            + "onScreen=\(window.screen != nil) key=\(window.isKeyWindow) "
            + "viewInWindow=\(session.selectedView?.window === window) "
            + "appRunning=\(application.isRunning) appActive=\(application.isActive) policy=\(policy)"
    }
}

/// What the menu and `control status` show of a WebKit session. It holds no page content.
public struct WebKitSessionSummary: Sendable, Equatable {
    public let name: String
    public let lifetime: UUID
    public let presentation: Presentation
    public let profile: String
    public let tabs: Int
    public let humanOwner: String?
    public let generation: Int
    public let url: String?
    /// Window and application state, for diagnosing a page that reports itself hidden.
    public let window: String
}
