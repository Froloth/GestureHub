import ABClient
import ABCore
import ABProtocol
import ABTUI
import Synchronization
import TerminalUI

// MARK: - Live pixel stream & popup handoff

extension TUISessionController {
    /// How often tabs, the gate and the dialog are read again beside the frames.
    private static let metadataWait: Duration = .milliseconds(1200)
    /// The same while the left button is held on the picture.
    private static let heldMetadataWait: Duration = .seconds(5)

    /// Streams screencast frames and refreshes tab, gate and dialog state while the pixel view is shown.
    ///
    /// Waits with zero CPU and zero RPCs while the user stays in the semantic or reader views.
    func followPixelStream() async {
        for await _ in pixelWake {
            while !Task.isCancelled, store.state.mode == .pixel, store.state.connection == .connected {
                await runPixelStreamConnection()
                if store.state.mode == .pixel, store.state.connection == .connected, !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(250))
                }
            }
        }
    }

    private func runPixelStreamConnection() async {
        do {
            _ = try await call { connection throws(ABError) in
                try await self.pumpPixelFrames(on: connection)
            }
        } catch {
            // Connection loss is surfaced through followEvents and user actions; idle loop exits when disconnected.
        }
    }

    private func pumpPixelFrames(on connection: DaemonConnection) async throws(ABError) {
        var lastSeq = store.state.pixel?.sequence ?? 0
        var lastMetadataCheck = ContinuousClock.now
        while !Task.isCancelled, store.state.mode == .pixel, store.state.connection == .connected {
            let result = try await connection.call(
                .pageScreencast, params: ScreencastParams(session: session, action: .frame),
                as: ScreencastResult.self)
            if !result.active {
                if let restarted = try await startScreencastIfSized(on: connection) {
                    lastSeq = restarted.sequence
                    store.commit { $0.apply(screencast: restarted) }
                }
            } else if result.sequence != lastSeq, result.imageBase64 != nil {
                lastSeq = result.sequence
                store.commit { $0.apply(screencast: result) }
            }
            // Tabs, the gate and the dialog are read through the command queue of the session, where the
            // moves of a drag would wait behind them. They wait for the release instead; frames go on. A
            // press whose release the terminal never reported holds them back no longer than the limit.
            let wait = store.state.isDraggingPixel ? Self.heldMetadataWait : Self.metadataWait
            if ContinuousClock.now - lastMetadataCheck >= wait {
                lastMetadataCheck = ContinuousClock.now
                await refreshPixelMetadata(on: connection)
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    private func startScreencastIfSized(on connection: DaemonConnection) async throws(ABError) -> ScreencastResult? {
        guard let cells = pixelCells.withLock({ $0 }) else { return nil }
        let graphics = store.state.graphics
        let zoom = store.state.pixelZoom.scale
        let params = TUIRequests.screencastStart(session: session, cells: cells, graphics: graphics, zoom: zoom)
        return try await connection.call(.pageScreencast, params: params, as: ScreencastResult.self)
    }

    private func refreshPixelMetadata(on connection: DaemonConnection) async {
        var reading = TUIReading()
        reading.tabs = try? await connection.call(
            .tabList, params: TabListParams(session: session), as: TabListResult.self
        ).tabs
        if store.state.lease.isHeldHere {
            reading.control = try? await connection.call(
                .controlStatus, params: ControlStatusParams(session: session, owner: owner),
                as: ControlStatusResult.self)
        }
        if store.state.openDialog != nil || store.state.lease.isHeldHere {
            if let status = try? await connection.call(
                .dialogStatus, params: DialogParams(session: session), as: DialogStatusResult.self) {
                reading.dialog = status.dialog
                reading.hasDialogUpdate = true
            }
        }
        guard !Task.isCancelled else { return }
        store.commit { state in
            if let tabs = reading.tabs { state.apply(tabs: tabs) }
            if let control = reading.control { state.apply(control: control) }
            if reading.hasDialogUpdate { state.apply(dialog: reading.dialog) }
        }
    }

    /// Switches immediately to a popup or new tab opened by a human action so OAuth/login popups work seamlessly.
    func switchToOpenedPopup(_ opened: TabID, on link: WorkLink?) async {
        let params = HumanInputParams(session: session, owner: owner, action: .tabSwitch, tab: opened)
        _ = try? await call(on: link) { connection throws(ABError) in
            try await connection.call(.controlHumanInput, params: params, as: HumanInputResult.self)
        }
        store.commit { $0.status = "switched to popup \(opened.rawValue) · 1-9 switches tabs" }
        await restartScreencastIfNeeded(on: link)
        await refresh(.page, on: link)
    }

    /// Restarts the active screencast when switching tabs or changing software zoom in the pixel view.
    func restartScreencastIfNeeded(on link: WorkLink?) async {
        guard store.state.mode == .pixel, let cells = pixelCells.withLock({ $0 }) else { return }
        let graphics = store.state.graphics
        let zoom = store.state.pixelZoom.scale
        await screencast(
            TUIRequests.screencastStart(session: session, cells: cells, graphics: graphics, zoom: zoom), on: link)
        pixelSignal.yield()
    }
}
