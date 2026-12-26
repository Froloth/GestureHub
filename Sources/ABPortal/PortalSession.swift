internal import ABClient
internal import ABCore
internal import ABProtocol
internal import ABSystem
internal import CoreGraphics
internal import Foundation
package import HubIPC
internal import ImageIO
internal import Synchronization

/// One frame of the page, decoded: the whole viewport, of which the window shows a part.
package struct PortalFrame: Sendable {
    var image: CGImage
    /// The size of the viewport the frame shows, in CSS pixels. Pointer coordinates are in this space.
    var viewport: PortalSize
    var tab: TabID

    /// Decodes the PNG of a screencast answer away from the main thread. Nil without a usable picture.
    init?(_ result: ScreencastResult) {
        let options = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
        guard let base64 = result.imageBase64, let data = Data(base64Encoded: base64),
            let source = CGImageSourceCreateWithData(data as CFData, nil),
            let decoded = CGImageSourceCreateImageAtIndex(source, 0, options)
        else { return nil }
        let size = PortalSize(
            width: result.viewportWidth ?? Double(decoded.width),
            height: result.viewportHeight ?? Double(decoded.height))
        guard size.isValid else { return nil }
        image = decoded
        viewport = size
        tab = result.tab
    }
}

/// What a window asks of its session. The tests of a window use a link of their own.
package protocol PortalLink: AnyObject, Sendable {
    func start()
    func send(_ input: PortalInput)
    func end(_ ending: PortalEnding)
}

/// What the session tells the window, on the main actor.
@MainActor
package protocol PortalDisplay: AnyObject, Sendable {
    /// The session is taken over: the window opens.
    func portalDidOpen(_ status: PortalStatus)
    func portalDidReceive(_ frame: PortalFrame)
    func portalDidRead(_ status: PortalStatus)
    /// Everything owed to the daemon is done, or its time ran out: the app ends with `ending.exitCode`.
    func portalDidEnd(_ ending: PortalEnding)
}

/// The portal's side of the daemon: it takes the session over, reads frames and the gate on one connection
/// and sends the person's input on another, so a pointer move never waits behind a frame.
package final class PortalSession: PortalLink {
    /// How long leaving waits for the release, the stream stop and the handback.
    static let shutdownLimit: Duration = .milliseconds(1500)

    let options: PortalOptions
    private let client: DaemonClient
    private let display: any PortalDisplay
    private let state = Mutex(PortalSessionState())
    private let wake: AsyncStream<Void>
    private let wakeSignal: AsyncStream<Void>.Continuation
    /// Ends when the takeover is settled, with its handback when the end came first.
    private let takeoverSettled = AsyncStream.makeStream(of: Void.self)
    private let clock = ContinuousClock()

    init(options: PortalOptions, client: DaemonClient, display: any PortalDisplay) {
        let channel = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        self.options = options
        self.client = client
        self.display = display
        self.wake = channel.stream
        self.wakeSignal = channel.continuation
    }

    /// The daemon of this BrowserHub home over `daemon.sock`. The portal never starts a daemon: without one
    /// there is no session to show.
    static func client(environment: [String: String]) throws(ABError) -> DaemonClient {
        let paths = try AppPaths.resolve(environment: environment, userHome: CurrentProcess.userHomeDirectory)
        guard let executable = CurrentProcess.executablePath() else {
            throw ABError(.daemonUnreachable, "cannot determine the path of this executable")
        }
        let configuration = DaemonClientConfiguration(
            paths: paths, daemonExecutable: executable, environment: environment)
        return DaemonClient(configuration: configuration)
    }

    /// A session of the service that runs in this process. `dial` gives a connection to it, or nil when none runs.
    package static func hosted(
        options: PortalOptions, home: String, dial: @escaping @Sendable () throws -> FrameChannel?,
        display: any PortalDisplay
    ) throws -> PortalSession {
        let environment = [AppPaths.homeEnvironmentKey: home]
        let paths = try AppPaths.resolve(environment: environment, userHome: CurrentProcess.userHomeDirectory)
        var configuration = DaemonClientConfiguration(paths: paths, daemonExecutable: "", environment: environment)
        configuration.route = .hosted(home: { home }, dial: { _ in try dial() })
        return PortalSession(options: options, client: DaemonClient(configuration: configuration), display: display)
    }

    private static let daemonNotRunning = ABError(
        .daemonUnreachable, "the BrowserHub daemon is not running", hint: "open a session first")

    package func start() {
        Task { await self.runFrames() }
        if !options.isWatching { Task { await self.runInput() } }
    }

    /// Queues one input of the person. Safe from any thread; ignored once the session ends.
    package func send(_ input: PortalInput) {
        guard !options.isWatching else { return }
        let now = clock.now
        state.withLock { $0.enqueue(input, at: now) }
        wakeSignal.yield()
    }

    /// Ends the session once: no more input is taken, both loops stop, and what is owed to the daemon is
    /// settled within `shutdownLimit` before the display hears of the end.
    package func end(_ ending: PortalEnding) {
        guard let plan = state.withLock({ $0.begin(ending: ending) }) else { return }
        wakeSignal.finish()
        Task { await self.shutDown(plan, ending: ending) }
    }

    private var isEnding: Bool { state.withLock { $0.isEnding } }
}

// MARK: - Frames and status

extension PortalSession {
    /// The latest frame the window was given.
    private struct FrameCursor {
        var tab: TabID?
        var sequence = 0
    }

    private func runFrames() async {
        let ending: PortalEnding
        do {
            let result = try await client.withConnection(autoStart: false) { connection throws(ABError) in
                guard try await self.open(on: connection) else { return PortalEnding.controlLost }
                return try await self.pumpFrames(on: connection)
            }
            ending = result ?? .failed(Self.daemonNotRunning)
        } catch {
            ending = .failed(error)
        }
        end(ending)
    }

    /// Takes the session over, reads where it stands and starts the pixel stream. False when the lease is
    /// not this owner's after all.
    private func open(on connection: DaemonConnection) async throws(ABError) -> Bool {
        guard try await takeOver(on: connection) else { return true }
        guard let status = try await readStatus(on: connection) else { return false }
        await display.portalDidOpen(status)
        try await startStream(on: connection)
        return true
    }

    /// False when the portal ended meanwhile. A portal that only watches takes nothing.
    private func takeOver(on connection: DaemonConnection) async throws(ABError) -> Bool {
        guard !options.isWatching else { return !isEnding }
        let isLate = state.withLock { state in
            state.isTakingOver = !state.isEnding
            return state.isEnding
        }
        guard !isLate else { return false }
        defer {
            state.withLock { $0.isTakingOver = false }
            takeoverSettled.continuation.finish()
        }
        let takeover = try await connection.call(
            .controlTakeover, params: ControlTakeoverParams(session: options.session, owner: options.owner),
            as: ControlTakeoverResult.self)
        let endedMeanwhile = state.withLock { state in
            state.acquiredLease = takeover.changed
            return state.isEnding
        }
        guard !endedMeanwhile else {
            // The end was planned before the lease was known: hand it back here.
            if takeover.changed { await handBack(on: connection) }
            return false
        }
        return true
    }

    private func pumpFrames(on connection: DaemonConnection) async throws(ABError) -> PortalEnding {
        var pacer = PortalFramePacer()
        var cursor = FrameCursor()
        var lastStatusAt = clock.now
        while !isEnding {
            let advanced = try await readFrame(on: connection, cursor: &cursor)
            let sinceStatus = clock.now - lastStatusAt
            if state.withLock({ $0.isStatusDue(sinceLast: sinceStatus) }) {
                lastStatusAt = clock.now
                guard let status = try await readStatus(on: connection) else { return .controlLost }
                await display.portalDidRead(status)
                if options.isAutoGate, state.withLock({ $0.progress.isConfirmedCleared }) { return .gateCleared }
            }
            let now = clock.now
            let isInteracting = state.withLock { $0.isInteracting(at: now) }
            try? await Task.sleep(for: pacer.interval(frameAdvanced: advanced, isInteracting: isInteracting))
        }
        return .closed
    }

    /// Reads the newest frame of the active tab and shows it when it is a new one. A stream that stopped,
    /// or that runs on another tab after a popup, is started again.
    private func readFrame(
        on connection: DaemonConnection, cursor: inout FrameCursor
    ) async throws(ABError) -> Bool {
        if state.withLock({ $0.takeRestartRequest() }) { try await startStream(on: connection) }
        let result: ScreencastResult
        do {
            result = try await connection.call(
                .pageScreencast, params: read(ScreencastParams(session: options.session, action: .frame)),
                as: ScreencastResult.self)
        } catch {
            guard !PortalSessionState.isFatal(error) else { throw error }
            state.withLock { $0.requestStatus() }
            return false
        }
        guard result.active else {
            try await startStream(on: connection)
            return false
        }
        guard result.tab != cursor.tab || result.sequence != cursor.sequence, let frame = PortalFrame(result)
        else { return false }
        cursor = FrameCursor(tab: result.tab, sequence: result.sequence)
        await display.portalDidReceive(frame)
        return true
    }

    private func read<Params: Encodable>(_ params: Params) -> PortalRead<Params> {
        PortalRead(params: params, isWatching: options.isWatching)
    }

    private func startStream(on connection: DaemonConnection) async throws(ABError) {
        let started: ScreencastResult
        do {
            started = try await connection.call(
                .pageScreencast, params: read(PortalRequests.screencastStart(session: options.session)),
                as: ScreencastResult.self)
        } catch {
            // A page that cannot stream right now is tried again with the next frame.
            guard !PortalSessionState.isFatal(error) else { throw error }
            return
        }
        let (previous, endedMeanwhile) = state.withLock { ($0.noteStreamStarted(on: started.tab), $0.isEnding) }
        if let previous { await stopStream(tab: previous, on: connection) }
        // The end was planned before this stream was known: stop it here.
        if endedMeanwhile { await stopStream(tab: started.tab, on: connection) }
    }

    /// The lease, the gate, the tabs and the dialog. Nil when this owner no longer controls the session.
    private func readStatus(on connection: DaemonConnection) async throws(ABError) -> PortalStatus? {
        let navigated = state.withLock { $0.beginStatusRead() }
        let control = try await connection.call(
            .controlStatus, params: ControlStatusParams(session: options.session, owner: options.owner),
            as: ControlStatusResult.self)
        guard options.isWatching || PortalSessionState.holdsLease(control) else { return nil }
        let tabs = try? await connection.call(
            .tabList, params: read(TabListParams(session: options.session)), as: TabListResult.self
        ).tabs
        guard !options.isWatching else {
            // A person who only looks answers no dialog.
            return state.withLock { $0.status(control: control, tabs: tabs, dialog: nil, navigated: navigated) }
        }
        let dialog = try? await connection.call(
            .dialogStatus, params: DialogParams(session: options.session), as: DialogStatusResult.self)
        return state.withLock { $0.status(control: control, tabs: tabs, dialog: dialog, navigated: navigated) }
    }
}

// MARK: - Input

extension PortalSession {
    private func runInput() async {
        do {
            let result: Bool? = try await client.withConnection(autoStart: false) { connection throws(ABError) in
                for await _ in self.wake {
                    while let input = self.state.withLock({ $0.queue.next() }) {
                        try await self.perform(input, on: connection)
                    }
                }
                return true
            }
            if result == nil { end(.failed(Self.daemonNotRunning)) }
        } catch {
            end(.failed(error))
        }
    }

    private func perform(_ input: PortalInput, on connection: DaemonConnection) async throws(ABError) {
        let params = PortalRequests.humanInput(for: input, session: options.session, owner: options.owner)
        var result: HumanInputResult?
        var failure: ABError?
        do {
            result = try await connection.call(.controlHumanInput, params: params, as: HumanInputResult.self)
        } catch {
            failure = error
        }
        let opened = state.withLock { $0.finish(input, result: result) }
        if let failure, PortalSessionState.isFatal(failure) { throw failure }
        guard let opened else { return }
        // A login popup: the person goes on in it, as in a browser window.
        let follow = HumanInputParams(session: options.session, owner: options.owner, action: .tabSwitch, tab: opened)
        _ = try? await connection.call(.controlHumanInput, params: follow, as: HumanInputResult.self)
    }
}

// MARK: - Leaving

extension PortalSession {
    private func shutDown(_ plan: PortalShutdownPlan, ending: PortalEnding) async {
        if !plan.isEmpty {
            let settled = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
            Task {
                await self.settle(plan)
                settled.continuation.yield()
            }
            Task {
                try? await Task.sleep(for: Self.shutdownLimit)
                settled.continuation.yield()
            }
            for await _ in settled.stream { break }
        }
        await display.portalDidEnd(ending)
    }

    /// The release of a held button, the stop of the stream and the handback, in this order, each at best effort.
    private func settle(_ plan: PortalShutdownPlan) async {
        if plan.awaitsTakeover {
            for await _ in takeoverSettled.stream {}
        }
        guard plan.release != nil || plan.stopStream || plan.handBack else { return }
        _ = try? await client.withConnection(autoStart: false) { connection in
            if let release = plan.release {
                let params = PortalRequests.humanInput(
                    for: .mouseUp(x: release.x, y: release.y, tab: release.tab), session: self.options.session,
                    owner: self.options.owner)
                _ = try? await connection.call(.controlHumanInput, params: params, as: HumanInputResult.self)
            }
            if plan.stopStream, let tab = plan.streamTab { await self.stopStream(tab: tab, on: connection) }
            if plan.handBack { await self.handBack(on: connection) }
        }
    }

    private func stopStream(tab: TabID, on connection: DaemonConnection) async {
        let params = ScreencastParams(session: options.session, action: .stop, tab: tab)
        _ = try? await connection.call(.pageScreencast, params: read(params), as: ScreencastResult.self)
    }

    private func handBack(on connection: DaemonConnection) async {
        let params = ControlHandbackParams(session: options.session, owner: options.owner)
        _ = try? await connection.call(.controlHandback, params: params, as: ControlHandbackResult.self)
    }
}
