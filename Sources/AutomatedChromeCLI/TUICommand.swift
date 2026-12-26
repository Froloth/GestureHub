import ABClient
import ABCore
import ABProtocol
import ABSystem
import ABTUI
import Foundation
import HubCLI
import Synchronization
import TerminalDriver
import TerminalUI

/// `browserctl tui [url]`: a terminal web browser, and a console to watch or take over a session.
struct TUICommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "tui",
        abstract: "Browse in the terminal, or watch and take over a browser session.",
        discussion: """
            With a URL, or when the session does not exist yet, starts the daemon and the session, opens \
            the page in the reader view and takes control. Without one, watches the running session in the \
            semantic view until t takes control; --takeover or --headed takes it at once and opens the \
            reader view. Shows the page as a tree of @eN refs (v toggles the reader view) or as pixels \
            (p), with the action, console and network logs (l toggles them; below 100 columns they start \
            hidden). Return acts on the focused element, / finds text (n, N), f shows link hints, i sends \
            keys straight to the page in the pixel view, h hands control back, : opens a command line, \
            ? lists every key and command, Ctrl+L redraws the screen, and q quits. Text typed into a \
            password field or in pixel insert mode is never written to the terminal, a log or an event.
            """
    )

    @OptionGroup var options: GlobalOptions

    @Argument(help: "Optional URL to open (http, https, or about:blank; bare hosts default to https://).")
    var url: String?

    @Option(name: .long, help: "Owner token of the person at this TUI. Defaults to one for this process.")
    var owner: String?

    @Flag(name: .long, help: "Take human control immediately.")
    var takeover = false

    @Flag(name: .long, help: "Start or relaunch the session with a visible browser window.")
    var headed = false

    @Option(name: .long, help: "Initial view mode: semantic, reader, or pixel.")
    var mode: String?

    @Option(name: .long, help: "Pixel graphics protocol: auto, kitty, or half-block.")
    var graphics: String?

    @Flag(name: .long, help: "Hide the side log column on startup.")
    var hideLogs = false

    mutating func run() async throws {
        do {
            try await open()
        } catch {
            var message = "error: \(error.message) [\(error.code.rawValue)]"
            if let hint = error.hint { message += "\nhint: \(hint)" }
            FileHandle.standardError.write(Data((message + "\n").utf8))
            throw CommandExit(code: error.code.exitCode)
        }
    }

    private func open() async throws(ABError) {
        let context = try CommandContext.make()
        let session = try options.sessionID(environment: context.environment)
        let person = try ControlOwner(owner ?? "tui-\(CurrentProcess.pid)")
        let launch = try launchOptions(environment: context.environment)
        guard isatty(STDIN_FILENO) == 1, isatty(STDOUT_FILENO) == 1 else {
            throw ABError(
                .invalidArguments, "tui needs an interactive terminal on stdin and stdout",
                hint: "in a script use `browserctl snapshot` and `browserctl events --watch`")
        }
        var state = BrowserTUIState(session: session)
        state.utcOffsetSeconds = TimeZone.current.secondsFromGMT()
        state.graphics = launch.graphics
        state.detectedGraphics = TerminalCapabilities.detectGraphics(environment: context.environment)
        state.showsLogs = launch.showsLogs
        state.searchTemplate = launch.searchTemplate
        let controller = TUISessionController(store: ObservableStore(state), context: context, owner: person)
        // Attach to the session, or start it, before the screen is taken: a failure prints plainly.
        try await controller.bootstrap(launch)
        var driverOptions = TerminalDriverOptions.default
        driverOptions.graphicsProtocol = launch.graphics
        let terminal: LiveTerminalDriver
        do {
            terminal = try LiveTerminalDriver(inputFD: STDIN_FILENO, outputFD: STDOUT_FILENO, options: driverOptions)
        } catch {
            await controller.leave()
            throw ABError(.invalidArguments, "cannot use the terminal: \(error)")
        }
        // The logs start hidden in a terminal too narrow to read them beside the page, and in a browser of
        // the person's own; `l` shows them.
        let width = (try? terminal.size()).flatMap { $0.area > 0 ? $0.width : nil } ?? TerminalHost.fallbackSize.width
        let showsLogs = MainPanes.defaultShowsLogs(
            forWidth: width, hideLogsFlag: !launch.showsLogs, isStandalone: controller.store.state.isStandalone)
        controller.store.commit { $0.showsLogs = showsLogs }
        let view = BrowserTUIView(store: controller.store, driver: controller.driver)
        do {
            try await TerminalHost.run(rootView: view, driver: terminal)
        } catch is CancellationError {
            // The command was cancelled; leave the session clean below.
        } catch {
            await controller.leave()
            throw ABError(.internalError, "the terminal failed: \(error)")
        }
        await controller.leave()
    }
}

/// Does what the TUI asks of the daemon and writes the answers into the store.
///
/// One task runs the requests in the order they were asked, on one connection it keeps open; another
/// follows the event stream of the session and asks for what an event made stale. Nothing runs on a
/// timer: while the session is quiet, both tasks wait.
final class TUISessionController: Sendable {
    private enum Work: Sendable {
        case load
        case refresh
        /// `typedIntoPage`: the key was typed from pixel insert mode, read when it was sent, since the
        /// person may have left insert mode by the time the daemon answers.
        case intent(BrowserTUIIntent, typedIntoPage: Bool)
    }

    let store: ObservableStore<BrowserTUIState>
    let context: CommandContext
    let session: SessionID
    let owner: ControlOwner
    private let work: AsyncStream<Work>
    private let queue: AsyncStream<Work>.Continuation
    private let retries: AsyncStream<Void>
    let retry: AsyncStream<Void>.Continuation
    let pixelWake: AsyncStream<Void>
    let pixelSignal: AsyncStream<Void>.Continuation
    /// What events made stale since the last round of reads. A burst of events becomes one round.
    private let pending = Mutex<TUIRefresh>([])
    /// Counts the intents and stale events asked for. A blank page stops being read again once it moves:
    /// the newer work reads the page itself.
    private let requestCount = Mutex<UInt64>(0)
    let isStreaming = Mutex(false)
    /// True when this TUI took the lease, so quitting hands it back.
    let tookControl = Mutex(false)
    let portalPID = Mutex<Int32?>(nil)
    /// The cells of the pixel pane, so the stream can restart at the size another image protocol needs.
    let pixelCells = Mutex<TerminalSize?>(nil)
    /// The intents in the work queue, so a drag move with a newer one right behind it is not sent.
    private let backlog = Mutex(IntentBacklog())

    init(store: ObservableStore<BrowserTUIState>, context: CommandContext, owner: ControlOwner) {
        let workChannel = AsyncStream.makeStream(of: Work.self)
        let retryChannel = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        let pixelChannel = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        self.store = store
        self.context = context
        self.session = store.state.session
        self.owner = owner
        self.work = workChannel.stream
        self.queue = workChannel.continuation
        self.retries = retryChannel.stream
        self.retry = retryChannel.continuation
        self.pixelWake = pixelChannel.stream
        self.pixelSignal = pixelChannel.continuation
        workChannel.continuation.yield(.load)
        retryChannel.continuation.yield()
        pixelChannel.continuation.yield()
    }

    var driver: BrowserTUIDriver {
        BrowserTUIDriver(
            dispatch: { [self] intent in
                requestCount.withLock { $0 &+= 1 }
                let typedIntoPage = store.state.isTypingIntoPage
                // Noted and queued under one lock, so the backlog and the queue keep the same order.
                backlog.withLock { waiting in
                    waiting.enqueue(intent)
                    _ = queue.yield(.intent(intent, typedIntoPage: typedIntoPage))
                }
            },
            watch: { [self] in await watch() })
    }

    /// Stop the window and screencast before returning control to the agent.
    func leave() async {
        await closePortal()
        let state = store.state
        if state.mode == .pixel {
            await screencast(ScreencastParams(session: session, action: .stop))
        }
        if tookControl.withLock({ $0 }), state.lease.isHeldHere {
            let params = ControlHandbackParams(session: session, owner: owner)
            _ = try? await call { connection throws(ABError) in
                try await connection.call(.controlHandback, params: params, as: ControlHandbackResult.self)
            }
        }
    }

    private func watch() async {
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await self.runWork() }
            group.addTask { await self.followEvents() }
            group.addTask { await self.followPixelStream() }
        }
    }

    /// Runs the work in the order it was asked for. The connection opens with the first piece of work
    /// and stays open for the ones that follow. When a request is lost on it, that work reports the
    /// failure and is not sent again; the next piece of work opens another connection.
    private func runWork() async {
        var items = work.makeAsyncIterator()
        while !Task.isCancelled, let first = await items.next() {
            var isOpen = false
            _ = try? await context.daemonIfRunning { connection in
                let link = WorkLink(connection)
                isOpen = true
                await self.run(first, on: link)
                while !link.isBroken, !Task.isCancelled, let item = await items.next() {
                    await self.run(item, on: link)
                }
            }
            // No daemon answered: the work fails as any request without a daemon does, and says so.
            if !isOpen { await run(first, on: nil) }
        }
    }

    private func run(_ item: Work, on link: WorkLink?) async {
        switch item {
        case .load:
            await load(on: link)
        case .refresh:
            let stale = pending.withLock { waiting in
                defer { waiting = [] }
                return waiting
            }
            await refresh(stale, on: link)
        case let .intent(intent, typedIntoPage):
            // The hand is ahead of the daemon: the page gets the newer position of the drag instead.
            if backlog.withLock({ $0.dequeueIsSuperseded() }) { return }
            await perform(intent, typedIntoPage: typedIntoPage, on: link)
        }
    }

    /// Follows the event stream. When it ends, the scene says so and the next retry opens it again.
    private func followEvents() async {
        let params = EventsSubscribeParams(session: session)
        for await _ in retries {
            isStreaming.withLock { $0 = true }
            var failure: ABError?
            do {
                _ = try await call { connection throws(ABError) in
                    try await connection.streamEvents(params) { event in self.receive(event) }
                }
            } catch {
                failure = error
            }
            isStreaming.withLock { $0 = false }
            guard !Task.isCancelled else { return }
            store.commit { state in
                if let failure { state.apply(failure: failure) }
                if case .disconnected = state.connection { return }
                state.connection = .disconnected("the event stream of the session ended")
            }
        }
    }

    private func receive(_ event: SessionEvent) {
        let stale = store.commit { $0.apply(event: event) }
        if !stale.isEmpty { ask(for: stale) }
    }

    private func ask(for stale: TUIRefresh) {
        pending.withLock { $0.formUnion(stale) }
        requestCount.withLock { $0 &+= 1 }
        queue.yield(.refresh)
    }

    /// Runs `body` on the connection of the work task, or on a connection of its own without one: the
    /// event stream, the pixel stream and leaving the session never share the work task's connection.
    func call<Result: Sendable>(
        on link: WorkLink? = nil, _ body: (DaemonConnection) async throws(ABError) -> Result
    ) async throws(ABError) -> Result {
        guard let link else { return try await CLIValidation.withExistingSession(session, in: context, body) }
        return try await link.run(body)
    }

    func fail(_ error: ABError) {
        guard !Task.isCancelled else { return }
        store.commit { $0.apply(failure: error) }
    }
}

// MARK: - Reads

extension TUISessionController {
    /// Reads what is wanted. A snapshot that comes back blank while its document is still on its way, after
    /// a form submit or a redirect, is read again a few times before the round ends; the busy mark ends
    /// with the round either way.
    func refresh(_ wanted: TUIRefresh, on link: WorkLink?) async {
        guard !wanted.isEmpty else { return }
        let mode = store.state.mode
        let round = requestCount.withLock { $0 }
        store.commit { $0.isBusy = true }
        let first = await readRound(wanted, mode: mode, on: link)
        let settled = await TUISettle.settle(
            first,
            // A newer intent, or an event that left a refresh waiting, reads the page again itself.
            isCurrent: { requestCount.withLock { $0 } == round && pending.withLock { $0.isEmpty } },
            readAgain: { await readRound(.snapshot, mode: mode, on: link) })
        guard !Task.isCancelled else { return }
        let result = settled.reading
        store.commit { $0.apply(reading: result) }
        // A reader page with image slots waiting for their picture loads them right after its text.
        await loadReaderImages()
    }

    private func readRound(_ wanted: TUIRefresh, mode: BrowserTUIMode, on link: WorkLink?) async -> TUIReading {
        do {
            let reading = try await call(on: link) { connection in
                await self.read(wanted, mode: mode, on: connection)
            }
            // `read` keeps its failure in the reading, so the connection hears of it here.
            if let failure = reading.failure { link?.note(failure) }
            return reading
        } catch {
            var reading = TUIReading()
            reading.failure = error
            return reading
        }
    }

    /// Reads what is wanted and what the mode shows: the tree in the text views, the frame in the pixel
    /// view.
    private func read(
        _ wanted: TUIRefresh, mode: BrowserTUIMode, on connection: DaemonConnection
    ) async -> TUIReading {
        var reading = TUIReading()
        do {
            if wanted.contains(.lease) {
                let params = ControlStatusParams(session: session, owner: owner)
                let status = try await connection.call(.controlStatus, params: params, as: ControlStatusResult.self)
                reading.control = status
            }
            if wanted.contains(.tabs) {
                let params = TabListParams(session: session)
                reading.tabs = try await connection.call(.tabList, params: params, as: TabListResult.self).tabs
            }
            if wanted.contains(.snapshot), mode != .pixel {
                let params = TUIRequests.snapshot(session: session, mode: mode)
                reading.snapshot = try await connection.call(.pageSnapshot, params: params, as: Snapshot.self)
            }
            if wanted.contains(.frame), mode == .pixel {
                let params = ScreencastParams(session: session, action: .frame)
                reading.frame = try await connection.call(.pageScreencast, params: params, as: ScreencastResult.self)
            }
            if wanted.contains(.lease) || store.state.openDialog != nil {
                if let status = try? await connection.call(
                    .dialogStatus, params: DialogParams(session: session), as: DialogStatusResult.self) {
                    reading.dialog = status.dialog
                    reading.hasDialogUpdate = true
                }
            }
        } catch {
            reading.failure = error
        }
        return reading
    }
}
