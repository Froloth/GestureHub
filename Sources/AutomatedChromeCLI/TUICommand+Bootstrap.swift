import ABClient
import ABCore
import ABProtocol
import ABTUI
import Synchronization
import TerminalDriver
import TerminalUI

/// What `tui` was asked to start with, checked before the daemon is reached.
struct TUILaunch: Sendable {
    var url: PageURL?
    var mode: BrowserTUIMode?
    var graphics = TerminalGraphicsProtocol.kitty
    var takeover = false
    var headed = false
    var showsLogs = true
    /// Where `o` and `:open` send a query, from `BROWSERHUB_SEARCH_URL`.
    var searchTemplate = OmniboxResolver.defaultSearchTemplate
}

extension TUICommand {
    /// The URL, view and image protocol of the command line, validated.
    func launchOptions(environment: [String: String]) throws(ABError) -> TUILaunch {
        var launch = TUILaunch(takeover: takeover, headed: headed, showsLogs: !hideLogs)
        if let url {
            guard let parsed = TUICommandLine.pageURL(url) else {
                throw ABError(
                    .invalidArguments, "not an http, https or about:blank URL: \(TUIText.clipped(url, to: 80))",
                    hint: "for example `browserctl tui example.com`")
            }
            launch.url = parsed
        }
        if let mode {
            guard let parsed = BrowserTUIMode(rawValue: mode.lowercased()) else {
                throw ABError(.invalidArguments, "invalid mode \(mode)", hint: "use semantic, reader, or pixel")
            }
            launch.mode = parsed
        }
        launch.graphics = try Self.graphicsProtocol(graphics, environment: environment)
        launch.searchTemplate = try OmniboxResolver.searchTemplate(environment: environment)
        return launch
    }

    /// `auto` asks the terminal's environment: Kitty and Ghostty draw images, every other terminal half blocks.
    static func graphicsProtocol(
        _ raw: String?, environment: [String: String]
    ) throws(ABError) -> TerminalGraphicsProtocol {
        switch raw?.lowercased() {
        case nil, "auto":
            return TerminalCapabilities.detectGraphics(environment: environment)
        case "kitty":
            return .kitty
        case "half-block", "halfblock":
            return .halfBlock
        case let other?:
            throw ABError(.invalidArguments, "invalid graphics \(other)", hint: "use auto, kitty, or half-block")
        }
    }
}

// MARK: - Bootstrap

extension TUISessionController {
    /// Attaches to the session, or starts a browser of the person's own.
    ///
    /// Without a URL, a running session is watched as it is, and taken over only when asked. With a URL,
    /// or when there is no daemon or no session, the daemon and the session are started, the page is
    /// opened, and this TUI takes control, so quitting hands it back.
    func bootstrap(_ launch: TUILaunch) async throws(ABError) {
        var exists = true
        do {
            try await checkSession()
        } catch {
            guard error.code == .sessionNotFound || error.code == .daemonUnreachable else { throw error }
            exists = false
        }
        guard launch.url != nil || !exists else {
            let textMode = BrowserTUIMode.defaultMode(
                hasURL: false, sessionExists: true, takeover: launch.takeover, headed: launch.headed)
            let mode = launch.mode ?? textMode
            store.commit { state in
                state.mode = mode
                state.lastTextMode = mode == .pixel ? textMode : mode
            }
            if launch.takeover || launch.headed {
                try await takeControl(headed: launch.headed)
                if launch.mode == nil, !launch.headed { presentCaptcha(on: nil) }
            }
            return
        }
        try await startOwnBrowser(launch, sessionExists: exists)
    }

    /// Reads who controls the session. Throws `session_not_found` when the session is not there.
    func checkSession() async throws(ABError) {
        let params = ControlStatusParams(session: session, owner: owner)
        let status = try await call { connection throws(ABError) in
            try await connection.call(.controlStatus, params: params, as: ControlStatusResult.self)
        }
        store.commit { $0.apply(control: status) }
    }

    private static func prefersPixelView(for gate: GateInfo?) -> Bool {
        gate?.kind == .captcha || gate?.kind == .payment
    }

    private func startOwnBrowser(_ launch: TUILaunch, sessionExists: Bool) async throws(ABError) {
        let policy = try PolicyConfig.fromEnvironment(context.environment)
        _ = try PolicyEngine(policy)
        // Under the standalone launcher (chromium by default) a TUI that starts the session opens the same
        // per-session profile the chromium backend would, so the agent's later calls find the same storage.
        var profile: ProfileName?
        if context.environment["BROWSERHUB_DEFAULT_BACKEND"] == "chromium",
            case .named(let name) = ProfileChoice.sessionDefault(session.rawValue) {
            profile = try ProfileName(name)
        }
        let opening = SessionOpenParams(
            session: session, profile: profile, policy: policy, headless: launch.headed ? false : nil)
        let page = launch.url.map { PageOpenParams(session: session, url: $0) }
        let lease = ControlTakeoverParams(session: session, owner: owner, headed: launch.headed ? true : nil)
        let result = try await context.daemon(autoStart: true) { connection throws(ABError) in
            if !sessionExists {
                _ = try await connection.call(.sessionOpen, params: opening, as: SessionOpenResult.self)
            }
            if let page {
                do throws(ABError) {
                    _ = try await connection.call(.pageOpen, params: page, as: PageNavigationResult.self)
                } catch {
                    // A gate paused the agent on that page; the person is about to take over anyway.
                    guard error.code == .humanRequired else { throw error }
                }
            }
            return try await connection.call(.controlTakeover, params: lease, as: ControlTakeoverResult.self)
        }
        tookControl.withLock { $0 = true }
        let textMode = BrowserTUIMode.defaultMode(
            hasURL: launch.url != nil, sessionExists: sessionExists, takeover: launch.takeover, headed: launch.headed)
        let mode = launch.mode ?? textMode
        store.commit { state in
            state.mode = mode
            state.lastTextMode = mode == .pixel ? textMode : mode
            state.headless = result.headless
            state.lease = TUILease(state: .humanControl, isHeldHere: true)
            // A session this TUI started has no agent attached: the person browses on their own.
            state.isStandalone = !sessionExists
            if launch.url == nil { state.status = "press o to open a URL · : for commands" }
        }
    }

    private func takeControl(headed: Bool) async throws(ABError) {
        let params = ControlTakeoverParams(session: session, owner: owner, headed: headed ? true : nil)
        let result = try await call { connection throws(ABError) in
            try await connection.call(.controlTakeover, params: params, as: ControlTakeoverResult.self)
        }
        tookControl.withLock { $0 = true }
        store.commit { state in
            state.headless = result.headless
            state.lease = TUILease(state: .humanControl, isHeldHere: true, gate: state.lease.gate)
            state.status = "you have control · h hands back"
        }
    }
}

// MARK: - Work connection

/// The connection the work task keeps open for its requests, so a drag does not open a socket and greet
/// the daemon again for every move. Only that task uses it.
final class WorkLink {
    let connection: DaemonConnection
    /// True once a request was lost on the way. The connection is then closed, and nothing is sent
    /// again on its behalf: the page may or may not have received what was lost.
    private(set) var isBroken = false

    init(_ connection: DaemonConnection) {
        self.connection = connection
    }

    func run<Result>(
        _ body: (DaemonConnection) async throws(ABError) -> Result
    ) async throws(ABError) -> Result {
        guard !isBroken else {
            throw ABError(.daemonUnreachable, "lost the connection to the daemon", retryable: true)
        }
        do {
            return try await body(connection)
        } catch {
            note(error)
            throw error
        }
    }

    /// Takes the failure of a request made on the connection. One that was lost on the way breaks it.
    func note(_ error: ABError) {
        if error.code == .daemonUnreachable { isBroken = true }
    }
}

// MARK: - Intents

extension TUISessionController {
    func perform(_ intent: BrowserTUIIntent, typedIntoPage: Bool, on link: WorkLink?) async {
        switch intent {
        case .refresh:
            await reload(on: link)
        case .takeover:
            await takeover(on: link)
        case .portal:
            await togglePortal(on: link)
        case .handback:
            await handback(on: link)
        case .setMode(.semantic), .setMode(.reader):
            await screencast(ScreencastParams(session: session, action: .stop), on: link)
            await refresh([.snapshot, .tabs], on: link)
        case .setMode(.pixel), .pixelViewport, .setGraphics, .pixelZoom:
            await performPixelIntent(intent, on: link)
        case .loadReaderImages:
            await loadReaderImages()
        case .redraw, .quit:
            // Quitting and repainting are the root view's.
            break
        default:
            // Page actions and the tab actions `newTab` and `closeTab` go through `control.humanInput`:
            // the daemon holds `tab.new` and `tab.close` back while a person has the lease.
            await act(intent, typedIntoPage: typedIntoPage, on: link)
        }
    }

    private func performPixelIntent(_ intent: BrowserTUIIntent, on link: WorkLink?) async {
        switch intent {
        case .setMode(.pixel):
            pixelSignal.yield()
        case let .pixelViewport(cols, rows):
            let cells = TerminalSize(width: cols, height: rows)
            pixelCells.withLock { $0 = cells }
            await startScreencast(cells: cells, on: link)
            pixelSignal.yield()
        case .setGraphics, .pixelZoom:
            await restartScreencastIfNeeded(on: link)
        default:
            break
        }
    }

    private func startScreencast(cells: TerminalSize, on link: WorkLink?) async {
        let graphics = store.state.graphics
        let zoom = store.state.pixelZoom.scale
        await screencast(
            TUIRequests.screencastStart(session: session, cells: cells, graphics: graphics, zoom: zoom), on: link)
    }

    /// `r`: reads everything again. After a lost connection it loads from the start and, when the
    /// event stream has ended too, opens it again.
    private func reload(on link: WorkLink?) async {
        guard case .disconnected = store.state.connection else {
            await refresh(.everything, on: link)
            return
        }
        store.commit { $0.connection = .connecting }
        if !isStreaming.withLock({ $0 }) { retry.yield() }
        await load(on: link)
    }

    private func takeover(on link: WorkLink?) async {
        let params = ControlTakeoverParams(session: session, owner: owner)
        do {
            let result = try await call(on: link) { connection throws(ABError) in
                try await connection.call(.controlTakeover, params: params, as: ControlTakeoverResult.self)
            }
            tookControl.withLock { $0 = true }
            store.commit { state in
                state.headless = result.headless
                state.lease.state = .humanControl
                state.lease.isHeldHere = true
                state.status = result.changed ? "you have control · h hands back" : "you already have control"
            }
            presentCaptcha(on: link)
        } catch {
            fail(error)
            return
        }
        await refresh(.everything, on: link)
    }

    private func presentCaptcha(on link: WorkLink?) {
        let state = store.state
        guard Self.prefersPixelView(for: state.lease.gate), state.mode != .pixel else { return }
        if isPortalAllowed {
            openPortalForCaptcha(on: link)
        } else {
            showPixelView()
        }
    }

    private func handback(on link: WorkLink?) async {
        await closePortal()
        let params = ControlHandbackParams(session: session, owner: owner)
        do {
            _ = try await call(on: link) { connection throws(ABError) in
                try await connection.call(.controlHandback, params: params, as: ControlHandbackResult.self)
            }
            tookControl.withLock { $0 = false }
            store.commit { $0.status = "control is back with the agent" }
        } catch {
            fail(error)
            return
        }
        await refresh(.everything, on: link)
    }

    /// One action of the person on the page. The summary the daemon answers with is already redacted.
    /// A key sent from pixel insert mode reads nothing back and leaves the status line alone: the
    /// event it causes shows on the page. A move of a drag marks nothing busy and writes no status
    /// either: there is one for every cell the pointer crosses, and the picture is what shows it.
    private func act(_ intent: BrowserTUIIntent, typedIntoPage: Bool, on link: WorkLink?) async {
        guard let params = intent.humanInput(session: session, owner: owner) else { return }
        if !intent.isDragMove { store.commit { $0.isBusy = true } }
        let reply: HumanInputResult
        do {
            reply = try await call(on: link) { connection throws(ABError) in
                try await connection.call(.controlHumanInput, params: params, as: HumanInputResult.self)
            }
        } catch {
            fail(error)
            return
        }
        finish(intent, reply: reply, typedIntoPage: typedIntoPage)
        if let opened = reply.openedTab, store.state.lease.isHeldHere {
            await switchToOpenedPopup(opened, on: link)
            return
        }
        if Self.switchesTab(intent) {
            await restartScreencastIfNeeded(on: link)
        }
        if reply.dialog != nil { return }
        if Self.isKeystroke(intent), store.state.mode == .pixel { return }
        // While dragging in the pixel view, the concurrent pixel stream supplies frames without stalling moves.
        if intent.isMidPress, store.state.mode == .pixel { return }
        // Between a press and its release the page is the same document: only the picture is read again.
        await refresh(intent.isMidPress ? .frame : .page, on: link)
    }

    /// Writes what the daemon answered: the status line, and a dialog the action opened or closed.
    private func finish(_ intent: BrowserTUIIntent, reply: HumanInputResult, typedIntoPage: Bool) {
        let handledDialog = Self.updatesDialog(intent)
        guard !intent.isDragMove || reply.dialog != nil else { return }
        let status = intent.status(forReply: reply.summary)
        store.commit { state in
            if !intent.isDragMove { state.finishHumanInput(summary: status, typedIntoPage: typedIntoPage) }
            if let dialog = reply.dialog {
                state.apply(dialog: dialog)
            } else if handledDialog {
                state.apply(dialog: nil)
            }
        }
    }

    private static func updatesDialog(_ intent: BrowserTUIIntent) -> Bool {
        switch intent {
        case .dialogAccept, .dialogDismiss: true
        default: false
        }
    }

    private static func switchesTab(_ intent: BrowserTUIIntent) -> Bool {
        switch intent {
        case .switchTab, .newTab, .closeTab: true
        default: false
        }
    }

    private static func isKeystroke(_ intent: BrowserTUIIntent) -> Bool {
        switch intent {
        case .press(_, nil), .insertText: true
        default: false
        }
    }

    func screencast(_ params: ScreencastParams, on link: WorkLink? = nil) async {
        do {
            let result = try await call(on: link) { connection throws(ABError) in
                try await connection.call(.pageScreencast, params: params, as: ScreencastResult.self)
            }
            store.commit { $0.apply(screencast: result) }
        } catch {
            fail(error)
        }
    }
}
