import AppKit
import Foundation
import GestureKit
import SimBridge
import SwiftUI

/// 앱 전체의 메뉴바 상주, 열린 시뮬레이터 창, 에이전트 세션·임대·대기열 감시를 한 곳에서 조율한다.
@MainActor
final class WorkspaceCoordinator: ObservableObject {
    static let shared = WorkspaceCoordinator()

    let leaseStore = LeaseStore.shared
    let handoffStore = HandoffStore.shared
    let sessionStore = SessionPresenceStore.shared
    let budget = SimulatorBudgetMonitor()

    private(set) var hub: SimulatorHub?

    @Published private(set) var devices: [GHSimDeviceInfo] = []
    @Published private(set) var leasesByDevice: [String: DeviceLease] = [:]
    @Published private(set) var queuesByDevice: [String: [LeaseQueueEntry]] = [:]
    @Published private(set) var activeSessions: [AgentSessionRecord] = []
    @Published private(set) var pendingHandoffs: [HandoffRequest] = []
    @Published private(set) var openWindowUDIDs: [String] = []
    @Published var autoOpenOnAgentLease: Bool {
        didSet { UserDefaults.standard.set(autoOpenOnAgentLease, forKey: "autoOpenOnAgentLease") }
    }

    struct ManagedWindow {
        let id: UUID
        weak var window: NSWindow?
        weak var model: AppModel?
    }

    private var windows: [UUID: ManagedWindow] = [:]
    private var windowOrder: [UUID] = []
    private var started = false
    private var hasSeededLeases = false
    private var knownLeasedUDIDs: Set<String> = []
    private var pollTimer: Timer?
    private var dirWatcher: DispatchSourceFileSystemObject?
    private var dirFD: Int32 = -1
    private var windowCloseObserver: NSObjectProtocol?
    private var windowKeyObserver: NSObjectProtocol?
    private var coordinationScanQueued = false
    private static let coordinationIOQueue = DispatchQueue(label: "gesturehub.coordination.io", qos: .utility)

    var openWindowHandler: ((String) -> Void)?
    var developerDir: String { hub?.developerDir ?? "-" }

    private init() {
        autoOpenOnAgentLease = UserDefaults.standard.bool(forKey: "autoOpenOnAgentLease")
        hub = try? SimulatorHub()
    }

    func start() {
        guard !started else { return }
        started = true
        if hub == nil { hub = try? SimulatorHub() }
        devices = hub?.devices() ?? []

        // 기기 세트·런타임 감시는 앱 전역에서 한 번만 등록하고 모든 창 모델에 전파한다.
        DeviceLibraryModel.shared.attach { [weak self] in
            self?.handleDeviceLibraryChange()
        }

        // 유휴 종료 모니터 역시 전역에서 한 번만 돌리고, 현재 열려 있는 모든 창과 재연결 대상 기기를 보호한다.
        budget.start(
            devices: { [weak self] in self?.hub?.devices() ?? [] },
            exempt: { [weak self] in
                guard let self else { return [] }
                var udids = Set<String>()
                for entry in self.windows.values {
                    if let udid = entry.model?.selectedUDID { udids.insert(udid) }
                    if let reconnect = entry.model?.reconnectTargetUDID { udids.insert(reconnect) }
                }
                return udids
            },
            onShutdown: { [weak self] in self?.handleDeviceLibraryChange() }
        )

        refreshCoordination(allowAutoOpen: false)
        startCoordinationWatcher()

        // 파일 변경은 dirWatcher가 즉시 감지하므로, 주기적 타이머는 TTL 만료 정리용(5초)으로만 가볍게 돈다.
        let timer = Timer(timeInterval: 5.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.refreshActivationPolicy()
                if self.hasAnyVisibleSimulatorWindow || !self.leasesByDevice.isEmpty || !self.activeSessions.isEmpty || !self.pendingHandoffs.isEmpty {
                    self.refreshCoordination(allowAutoOpen: true)
                }
            }
        }
        timer.tolerance = 1.0
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer

        windowCloseObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: nil, queue: .main
        ) { [weak self] _ in
            DispatchQueue.main.async { self?.refreshActivationPolicy() }
        }
        windowKeyObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshActivationPolicy() }
        }
    }

    private func startCoordinationWatcher() {
        let dir = leaseStore.directory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fd = Darwin.open(dir.path, O_EVTONLY)
        guard fd >= 0 else { return }
        dirFD = fd
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .delete, .extend, .attrib],
            queue: Self.coordinationIOQueue
        )
        source.setEventHandler { [weak self] in
            DispatchQueue.main.async {
                self?.refreshCoordination(allowAutoOpen: true)
            }
        }
        source.setCancelHandler { [weak self] in
            DispatchQueue.main.async {
                if let fd = self?.dirFD, fd >= 0 {
                    Darwin.close(fd)
                    self?.dirFD = -1
                }
            }
        }
        source.resume()
        dirWatcher = source
    }

    var hasAnyVisibleSimulatorWindow: Bool {
        for entry in windows.values {
            if let win = entry.window, win.isVisible, win.occlusionState.contains(.visible) {
                return true
            }
        }
        return false
    }

    func isWindowVisible(for model: AppModel) -> Bool {
        guard !windows.isEmpty else { return true }
        for entry in windows.values where entry.model === model {
            guard let win = entry.window else { return true }
            return win.isVisible && win.occlusionState.contains(.visible)
        }
        return true
    }

    func handleDeviceLibraryChange() {
        devices = hub?.devices() ?? []
        for entry in windows.values {
            entry.model?.refreshDeviceListLive()
        }
        syncOpenWindowUDIDs()
    }

    /// 임대·대기열·세션·넘김 JSON 디스크 읽기를 백그라운드 유틸리티 큐에서 수행하고 변경분만 메인 액터로 반영한다.
    func refreshCoordination(allowAutoOpen: Bool = true) {
        guard !coordinationScanQueued else { return }
        coordinationScanQueued = true
        let lStore = leaseStore
        let sStore = sessionStore
        let hStore = handoffStore

        Self.coordinationIOQueue.async { [weak self] in
            let leases = lStore.leases()
            let byDevice = Dictionary(uniqueKeysWithValues: leases.map { ($0.udid, $0) })
            let protected = Set(lStore.protections().map(\.udid))
            let queues = lStore.allQueues()
            let sessions = sStore.activeSessions()
            let handoffs = hStore.requests().filter { $0.status == .pending }

            DispatchQueue.main.async {
                guard let self else { return }
                self.coordinationScanQueued = false
                if byDevice != self.leasesByDevice {
                    self.leasesByDevice = byDevice
                }
                if queues != self.queuesByDevice {
                    self.queuesByDevice = queues
                }
                if sessions != self.activeSessions {
                    self.activeSessions = sessions
                }
                if handoffs != self.pendingHandoffs {
                    self.pendingHandoffs = handoffs
                }
                for entry in self.windows.values {
                    entry.model?.applyCoordinationSnapshot(byDevice: byDevice, protected: protected, queues: queues)
                }

                if self.hasSeededLeases, allowAutoOpen, self.autoOpenOnAgentLease {
                    let currentLeased = Set(byDevice.keys)
                    let newlyLeased = currentLeased.subtracting(self.knownLeasedUDIDs)
                    for udid in newlyLeased {
                        if let lease = byDevice[udid], lease.kind == .agent, !self.openWindowUDIDs.contains(udid) {
                            self.openSimulatorWindow(udid: udid, activate: false)
                        }
                    }
                }
                self.knownLeasedUDIDs = Set(byDevice.keys)
                self.hasSeededLeases = true
            }
        }
    }

    // MARK: - Window lifecycle & activation policy

    func registerWindow(id: UUID, window: NSWindow, model: AppModel) {
        let existing = windows[id]
        windows[id] = ManagedWindow(id: id, window: window, model: model)
        if existing == nil && !windowOrder.contains(id) {
            windowOrder.append(id)
        }
        syncOpenWindowUDIDs()
        refreshActivationPolicy()
    }

    func unregisterWindow(id: UUID) {
        windows.removeValue(forKey: id)
        windowOrder.removeAll { $0 == id }
        syncOpenWindowUDIDs()
        DispatchQueue.main.async { [weak self] in
            self?.refreshActivationPolicy()
        }
    }

    func modelSelectionChanged() {
        syncOpenWindowUDIDs()
    }

    private func syncOpenWindowUDIDs() {
        var result: [String] = []
        for id in windowOrder {
            if let udid = windows[id]?.model?.selectedUDID, !result.contains(udid) {
                result.append(udid)
            }
        }
        if result != openWindowUDIDs { openWindowUDIDs = result }
    }

    func refreshActivationPolicy() {
        let hasVisibleAppWindow = NSApp.windows.contains { window in
            guard window.isVisible, window.styleMask.contains(.titled) else { return false }
            let className = NSStringFromClass(type(of: window))
            if className.contains("StatusBar") || className.contains("MenuBarExtra") { return false }
            return true
        }
        let desired: NSApplication.ActivationPolicy = hasVisibleAppWindow ? .regular : .accessory
        if NSApp.activationPolicy() != desired {
            NSApp.setActivationPolicy(desired)
        }
    }

    var openWindowCount: Int {
        windowOrder.compactMap { windows[$0]?.window }.filter(\.isVisible).count
    }

    // MARK: - Multi-simulator opening & layout

    func preferredInitialUDID(requested: String?) -> String? {
        if devices.isEmpty { devices = hub?.devices() ?? [] }
        let booted = devices.filter(\.isBooted)
        if let requested, !requested.isEmpty, devices.contains(where: { $0.udid == requested }) {
            return requested
        }
        let alreadyOpen = Set(windows.values.compactMap { $0.model?.selectedUDID })
        if alreadyOpen.isEmpty {
            let envPreferred = [ProcessInfo.processInfo.environment["GESTUREHUB_UDID"],
                                UserDefaults.standard.string(forKey: "lastUDID")]
                .compactMap { $0 }
                .first { udid in booted.contains(where: { $0.udid == udid }) }
            return envPreferred ?? booted.first?.udid
        }
        if let unopened = booted.first(where: { !alreadyOpen.contains($0.udid) }) {
            return unopened.udid
        }
        return booted.first?.udid
    }

    func openSimulatorWindow(udid: String?, activate: Bool = true) {
        devices = hub?.devices() ?? devices
        if let udid, !udid.isEmpty,
           let existing = windows.values.first(where: { $0.model?.selectedUDID == udid }),
           let window = existing.window {
            NSApp.setActivationPolicy(.regular)
            window.makeKeyAndOrderFront(nil)
            if activate { NSApp.activate(ignoringOtherApps: true) }
            return
        }
        let target = (udid?.isEmpty == false) ? udid! : (preferredInitialUDID(requested: nil) ?? "")
        NSApp.setActivationPolicy(.regular)
        openWindowHandler?(target)
        if activate {
            DispatchQueue.main.async {
                NSApp.setActivationPolicy(.regular)
                NSApp.activate(ignoringOtherApps: true)
            }
        }
    }

    func openAllBootedWindows() {
        devices = hub?.devices() ?? devices
        let booted = devices.filter(\.isBooted)
        guard !booted.isEmpty else {
            openSimulatorWindow(udid: nil, activate: true)
            return
        }
        let openSet = Set(windows.values.compactMap { $0.model?.selectedUDID })
        for device in booted where !openSet.contains(device.udid) {
            openSimulatorWindow(udid: device.udid, activate: true)
        }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func arrangeWindows(_ mode: SimulatorWindowArrangement) {
        let managed = windowOrder.compactMap { id -> (window: NSWindow, aspect: CGFloat)? in
            guard let entry = windows[id], let window = entry.window, window.isVisible else { return nil }
            let aspect = CGFloat(entry.model?.geometry.aspect ?? 0.85)
            return (window, aspect)
        }
        guard !managed.isEmpty,
              let screen = managed.first?.window.screen ?? NSScreen.main ?? NSScreen.screens.first else { return }
        let visibleFrame = screen.visibleFrame
        let frames: [CGRect]
        switch mode {
        case .tile:
            frames = WindowArranger.tileFrames(
                count: managed.count,
                aspectRatios: managed.map(\.aspect),
                in: visibleFrame
            )
        case .cascade:
            let baseSize = managed.first?.window.frame.size ?? CGSize(width: 900, height: 760)
            frames = WindowArranger.cascadeFrames(
                count: managed.count,
                windowSize: baseSize,
                in: visibleFrame
            )
        }
        NSApp.setActivationPolicy(.regular)
        for (entry, frame) in zip(managed, frames) {
            entry.window.setFrame(frame, display: true, animate: true)
            entry.window.orderFrontRegardless()
        }
        managed.last?.window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func closeAllSimulatorWindows() {
        let list = windowOrder.compactMap { windows[$0]?.window }
        for window in list {
            window.close()
        }
    }

    // MARK: - Menu-bar lease, handoff & device actions

    func deviceName(for udid: String) -> String {
        devices.first { $0.udid == udid }?.name ?? udid
    }

    func forceRelease(udid: String) {
        _ = try? leaseStore.forceRelease(udid: udid)
        refreshCoordination(allowAutoOpen: false)
        for entry in windows.values { entry.model?.refreshLeasesNow() }
    }

    func requestHandoff(udid: String) {
        _ = try? handoffStore.requestHandoff(udid: udid, from: AppModel.humanIdentity, reason: nil)
        refreshCoordination(allowAutoOpen: false)
    }

    func yieldHandoff(request: HandoffRequest) {
        if let entry = windows.values.first(where: { $0.model?.selectedUDID == request.udid }),
           let model = entry.model {
            model.yieldHandoff()
            refreshCoordination(allowAutoOpen: false)
            return
        }
        if let lease = leaseStore.lease(for: request.udid), lease.kind == .human {
            _ = try? handoffStore.releaseTo(token: lease.token, recipientOwner: request.from.sessionID, store: leaseStore)
        } else {
            _ = try? leaseStore.forceRelease(udid: request.udid)
        }
        refreshCoordination(allowAutoOpen: false)
    }

    func declineHandoff(request: HandoffRequest, reason: String) {
        let note = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        _ = try? handoffStore.declineHandoff(requestID: request.id, by: AppModel.humanIdentity, note: note.isEmpty ? nil : note)
        refreshCoordination(allowAutoOpen: false)
    }

    func bootDevice(_ device: GHSimDeviceInfo) {
        if device.isBooted {
            openSimulatorWindow(udid: device.udid, activate: true)
            return
        }
        let udid = device.udid
        let target = SimulatorBudgetDevice(device)
        let all = (hub?.devices() ?? devices).map(SimulatorBudgetDevice.init)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let verdict = BootBudgetGate.evaluate(device: target, devices: all)
            guard case .allowed = verdict else { return }
            _ = try? Shell.run("/usr/bin/xcrun", ["simctl", "boot", udid])
            _ = try? Shell.run("/usr/bin/xcrun", ["simctl", "bootstatus", udid, "-b"])
            DispatchQueue.main.async {
                self?.handleDeviceLibraryChange()
                self?.openSimulatorWindow(udid: udid, activate: true)
            }
        }
    }
}
