import AppKit
import BrowserPanel
import Foundation
import GestureKit
import MacPanel
import SimBridge
import SimulatorPanel
import SwiftUI

/// 앱 전체의 메뉴바 상주, 열린 시뮬레이터 창, 에이전트 세션·임대·대기열 감시를 한 곳에서 조율한다.
@MainActor
final class WorkspaceCoordinator: ObservableObject, SimulatorWindows {
    static let shared = WorkspaceCoordinator()

    let leaseStore = LeaseStore.shared
    let handoffStore = HandoffStore.shared
    let sessionStore = SessionPresenceStore.shared
    let budget = SimulatorBudgetMonitor()

    private(set) var hub: SimulatorHub?

    /// Why there are no simulators, for the menu.
    @Published private(set) var simulatorProblem: String?
    private var lastConnection = Date.distantPast
    @Published private(set) var devices: [GHSimDeviceInfo] = []
    @Published private(set) var leasesByDevice: [String: DeviceLease] = [:]
    @Published private(set) var queuesByDevice: [String: [LeaseQueueEntry]] = [:]
    @Published private(set) var activeSessions: [AgentSessionRecord] = []
    @Published private(set) var pendingHandoffs: [HandoffRequest] = []
    @Published private(set) var openWindowUDIDs: [String] = []
    @Published var autoOpenOnAgentLease: Bool {
        didSet { UserDefaults.standard.set(autoOpenOnAgentLease, forKey: "autoOpenOnAgentLease") }
    }

    /// 설정 창의 탭. 설정 창이 이미 있어도 바로 바뀌도록 `@AppStorage` 대신 여기에 두고, 값만 저장한다.
    @Published var selectedSettingsTab: SettingsTab {
        didSet { defaults.set(selectedSettingsTab.rawValue, forKey: SettingsTab.storageKey) }
    }

    /// Mac 창과 메뉴의 Mac 구역이 함께 읽는다.
    let mac = HubLaunch.makeMacPanel()
    /// 시뮬레이터 창의 기기 메뉴와 메뉴 막대가 함께 읽는다.
    let realDevices = HubLaunch.makeRealDevices()
    /// 설정의 권한 탭, Mac 창, 메뉴가 함께 읽는다.
    let permissions: PermissionsModel
    /// 브라우저 창과 메뉴의 브라우저 구역이 함께 읽는다.
    let browser = HubLaunch.makeBrowserWindows()
    /// 마지막으로 앞에 있던 창의 종류. Dock에서 다시 열 때와 창 메뉴가 이 종류를 쓴다.
    @Published private(set) var lastUsedKind = WindowKind.lastUsed()
    private let controllers = Dictionary(uniqueKeysWithValues: WindowKind.allCases.map { ($0, WindowKindController(kind: $0)) })
    private var simulatorWindows: [WindowKindController.Entry] { controllers[.simulator]?.entries ?? [] }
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

    private var presentWindow: ((WindowKind, String) -> Void)?
    private var presentSettings: (() -> Void)?
    private var wantsPermissions = false
    private let defaults: UserDefaults
    private let activation: Activation
    var developerDir: String { hub?.developerDir ?? "-" }

    /// 앱을 Dock에 보이고 앞으로 가져오는 일. 검사는 사람의 화면을 바꾸지 않도록 바꿔 끼운다.
    struct Activation {
        var show: () -> Void = { NSApp.setActivationPolicy(.regular) }
        var bringToFront: () -> Void = { NSApp.activate(ignoringOtherApps: true) }
    }

    private convenience init() {
        self.init(permissions: HubLaunch.makePermissions(), defaults: .standard, activation: Activation())
        connectSimulators()
    }

    /// 시뮬레이터에는 붙지 않는다.
    init(permissions: PermissionsModel, defaults: UserDefaults, activation: Activation) {
        self.permissions = permissions
        self.defaults = defaults
        self.activation = activation
        selectedSettingsTab = defaults.string(forKey: SettingsTab.storageKey).flatMap(SettingsTab.init) ?? .general
        autoOpenOnAgentLease = UserDefaults.standard.bool(forKey: "autoOpenOnAgentLease")
    }

    /// Xcode can come while the app runs. Without a simulator window one look in a minute is enough.
    private func connectSimulators() {
        guard hub == nil, Date().timeIntervalSince(lastConnection) >= (hasAnyVisibleSimulatorWindow ? 4 : 60) else { return }
        lastConnection = Date()
        do {
            hub = try SimulatorHub()
            simulatorProblem = nil
            guard started else { return }
            DeviceLibraryModel.shared.connect(hub)
            handleDeviceLibraryChange()
        } catch {
            simulatorProblem = SimulatorConnection.problem(error)
        }
    }

    func start() {
        guard !started else { return }
        started = true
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
                for entry in self.simulatorWindows {
                    if let udid = entry.model?.selectedUDID { udids.insert(udid) }
                    if let reconnect = entry.model?.reconnectTargetUDID { udids.insert(reconnect) }
                }
                return udids
            },
            onShutdown: { [weak self] in self?.handleDeviceLibraryChange() }
        )

        refreshCoordination(allowAutoOpen: false)
        realDevices.refresh()
        startCoordinationWatcher()
        mac.start()
        permissions.start()
        browser.open = { [weak self] place, activate in self?.openBrowserWindow(place, activate: activate) ?? false }
        browser.close = { [weak self] id in
            self?.controller(.browser).entries.first { $0.id == id }?.window?.close()
        }
        browser.panel.start()

        // 파일 변경은 dirWatcher가 즉시 감지하므로, 주기적 타이머는 TTL 만료 정리용(5초)으로만 가볍게 돈다.
        let timer = Timer(timeInterval: 5.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.refreshActivationPolicy()
                self.permissions.refresh()
                self.connectSimulators()
                self.realDevices.refresh()
                if self.hasAnyVisibleSimulatorWindow || !self.leasesByDevice.isEmpty || !self.activeSessions.isEmpty || !self.pendingHandoffs.isEmpty
                    || !self.realDevices.uses.isEmpty {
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
            DispatchQueue.main.async {
                self?.objectWillChange.send()
                self?.refreshActivationPolicy()
            }
        }
        windowKeyObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main
        ) { [weak self] note in
            MainActor.assumeIsolated {
                if let window = note.object as? NSWindow { self?.windowBecameKey(window) }
                self?.refreshActivationPolicy()
            }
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
                // 실기기를 고른 호출도 이 폴더에 세션을 적는다.
                self?.realDevices.refresh()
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
        for entry in simulatorWindows {
            if let win = entry.window, win.isVisible, win.occlusionState.contains(.visible) {
                return true
            }
        }
        return false
    }

    func isWindowVisible(for model: AppModel) -> Bool {
        guard !simulatorWindows.isEmpty else { return true }
        for entry in simulatorWindows where entry.model === model {
            guard let win = entry.window else { return true }
            return win.isVisible && win.occlusionState.contains(.visible)
        }
        return true
    }

    func isKeyWindow(for model: AppModel) -> Bool {
        simulatorWindows.contains { $0.model === model && $0.window?.isKeyWindow == true }
    }

    func handleDeviceLibraryChange() {
        devices = hub?.devices() ?? []
        for entry in simulatorWindows {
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
                for entry in self.simulatorWindows {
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

    func controller(_ kind: WindowKind) -> WindowKindController {
        guard let controller = controllers[kind] else { preconditionFailure("Every window kind has a controller.") }
        return controller
    }

    func registerWindow(kind: WindowKind, id: UUID, window: NSWindow, model: AppModel?) {
        objectWillChange.send()
        controller(kind).register(id: id, window: window, model: model)
        // 창이 등록되기 전에 이미 앞에 왔을 수 있다.
        if window.isKeyWindow { windowBecameKey(window) }
        syncOpenWindowUDIDs()
        refreshActivationPolicy()
    }

    func unregisterWindow(kind: WindowKind, id: UUID) {
        objectWillChange.send()
        controller(kind).unregister(id: id)
        syncOpenWindowUDIDs()
        DispatchQueue.main.async { [weak self] in
            self?.refreshActivationPolicy()
        }
    }

    private func windowBecameKey(_ window: NSWindow) {
        adoptWebKitWindows()
        guard let kind = controllers.values.first(where: { $0.owns(window) })?.kind else { return }
        guard kind != lastUsedKind else { return }
        lastUsedKind = kind
        kind.saveAsLastUsed()
    }

    /// 창을 여는 SwiftUI 동작을 받는다. 메뉴 막대 항목은 늘 있으므로 앱이 뜰 때 받고, 창과 메뉴도 자기 것을 준다.
    func use(_ openWindow: OpenWindowAction) {
        presentWindow = { kind, value in
            switch kind {
            case .simulator: openWindow(id: kind.sceneID, value: value)
            case .mac: openWindow(id: kind.sceneID)
            case .browser: openWindow(id: kind.sceneID, value: value)
            }
        }
    }

    /// 설정 창을 여는 SwiftUI 동작도 메뉴 막대 항목이 앱이 뜰 때 주고, Mac 창도 자기 것을 준다.
    func use(_ openSettings: OpenSettingsAction) { use(settings: { openSettings() }) }

    func use(settings present: @escaping () -> Void) {
        presentSettings = present
        if wantsPermissions { openPermissions() }
    }

    /// 설정의 권한 탭을 연다. 앱이 막 떠서 설정을 열 수 없으면 열 수 있을 때 연다.
    func openPermissions() {
        selectedSettingsTab = .permissions
        permissions.refresh(.everything)
        wantsPermissions = presentSettings == nil
        guard let presentSettings else { return }
        activation.show()
        DispatchQueue.main.async { [activation] in
            // 메뉴 막대로만 뜬 앱은 창이 생긴 다음에 앞으로 와야 그 창이 키 창이 된다.
            presentSettings()
            activation.bringToFront()
        }
    }

    func openWindow(_ kind: WindowKind, activate: Bool = true) {
        switch kind {
        case .simulator: openSimulatorWindow(udid: nil, activate: activate)
        case .mac: present(kind, value: "", activate: activate)
        case .browser: openBrowserWindow(nil, activate: activate)
        }
    }

    /// 한 세션에 창 하나다. 세션을 고르지 않으면 열린 창을 앞으로 가져오고, 없으면 첫 세션을 보여 준다.
    @discardableResult
    func openBrowserWindow(_ place: BrowserPlace?, activate: Bool = true) -> Bool {
        guard presentWindow != nil else { return false }
        // 사람이 시키지 않았으면 이미 열린 창을 움직이지 않는다.
        if !activate, place.map({ browser.window(showing: $0) != nil }) ?? !controller(.browser).ownVisible.isEmpty { return true }
        if place == nil, let window = controller(.browser).ownVisible.last?.window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return true
        }
        let wanted = place ?? browser.panel.state?.sessions.first.map { .session($0.id) }
        present(.browser, value: wanted?.value ?? "", activate: activate)
        return true
    }

    /// 보이는 WebKit 세션의 창도 브라우저 창이다: Dock 아이콘, 창 수, 정렬, 모두 닫기에 든다.
    private func adoptWebKitWindows() {
        controller(.browser).adopt(NSApp.windows.filter { $0.isVisible && WebKitWindow.owns($0) })
    }

    private func present(_ kind: WindowKind, value: String, activate: Bool) {
        let used = NSApp.keyWindow
        NSApp.setActivationPolicy(.regular)
        presentWindow?(kind, value)
        guard activate else {
            // SwiftUI는 연 창을 앞의 키 창으로 만든다. 사람이 시키지 않았으면 쓰던 창의 뒤로 보내고 키보드를 돌려준다.
            guard let used else { return }
            DispatchQueue.main.async {
                if let opened = NSApp.keyWindow, opened !== used { opened.order(.below, relativeTo: used.windowNumber) }
                used.makeKey()
            }
            return
        }
        DispatchQueue.main.async {
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    func modelSelectionChanged() {
        syncOpenWindowUDIDs()
    }

    private func syncOpenWindowUDIDs() {
        var result: [String] = []
        for entry in simulatorWindows {
            if let udid = entry.model?.selectedUDID, !result.contains(udid) {
                result.append(udid)
            }
        }
        if result != openWindowUDIDs { openWindowUDIDs = result }
    }

    func refreshActivationPolicy() {
        mac.setShown(openWindowCount(.mac) > 0)
        adoptWebKitWindows()
        browser.panel.setShown(openWindowCount(.browser) > 0)
        let hasVisibleAppWindow = NSApp.windows.contains { window in
            guard window.identifier?.rawValue != "GestureHub.MacApproval" else { return false }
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

    func openWindowCount(_ kind: WindowKind) -> Int { controller(kind).visible.count }
    var openWindowCount: Int { WindowKind.allCases.reduce(0) { $0 + openWindowCount($1) } }

    // MARK: - Multi-simulator opening & layout

    func preferredInitialUDID(requested: String?) -> String? {
        if devices.isEmpty { devices = hub?.devices() ?? [] }
        let booted = devices.filter(\.isBooted)
        if let requested, !requested.isEmpty, devices.contains(where: { $0.udid == requested }) {
            return requested
        }
        let alreadyOpen = Set(simulatorWindows.compactMap { $0.model?.selectedUDID })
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
           let existing = simulatorWindows.first(where: { $0.model?.selectedUDID == udid }),
           let window = existing.window {
            NSApp.setActivationPolicy(.regular)
            window.makeKeyAndOrderFront(nil)
            if activate { NSApp.activate(ignoringOtherApps: true) }
            return
        }
        let target = (udid?.isEmpty == false) ? udid! : (preferredInitialUDID(requested: nil) ?? "")
        present(.simulator, value: target, activate: activate)
    }

    func openAllBootedWindows() {
        devices = hub?.devices() ?? devices
        let booted = devices.filter(\.isBooted)
        guard !booted.isEmpty else {
            openSimulatorWindow(udid: nil, activate: true)
            return
        }
        let openSet = Set(simulatorWindows.compactMap { $0.model?.selectedUDID })
        for device in booted where !openSet.contains(device.udid) {
            openSimulatorWindow(udid: device.udid, activate: true)
        }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: - Menu-bar lease, handoff & device actions

    func deviceName(for udid: String) -> String {
        devices.first { $0.udid == udid }?.name ?? udid
    }

    /// 앱 동작이 도는 사람 임대는 동작이 끝날 때까지 풀거나 넘기지 않는다.
    func isActing(udid: String) -> Bool {
        leasesByDevice[udid].map { HumanLeaseHold.shared.isRunning($0.token) } ?? false
    }

    func forceRelease(udid: String) {
        if let lease = leaseStore.lease(for: udid), HumanLeaseHold.shared.isRunning(lease.token) { return }
        _ = try? leaseStore.forceRelease(udid: udid)
        refreshCoordination(allowAutoOpen: false)
        for entry in simulatorWindows { entry.model?.refreshLeasesNow() }
    }

    func requestHandoff(udid: String) {
        _ = try? handoffStore.requestHandoff(udid: udid, from: AppModel.humanIdentity, reason: nil)
        refreshCoordination(allowAutoOpen: false)
    }

    func yieldHandoff(request: HandoffRequest) {
        if let entry = simulatorWindows.first(where: { $0.model?.selectedUDID == request.udid }),
           let model = entry.model {
            model.yieldHandoff()
            refreshCoordination(allowAutoOpen: false)
            return
        }
        Self.yield(request, leases: leaseStore, handoffs: handoffStore)
        refreshCoordination(allowAutoOpen: false)
    }

    /// 사람은 자기 임대만 양보한다. 에이전트가 쥔 기기는 그대로 둔다.
    static func yield(_ request: HandoffRequest, leases: LeaseStore, handoffs: HandoffStore) {
        guard let lease = leases.lease(for: request.udid), lease.kind == .human,
              !HumanLeaseHold.shared.isRunning(lease.token) else { return }
        _ = try? handoffs.releaseTo(token: lease.token, recipientOwner: request.from.sessionID, store: leases)
    }

    /// 사람이 쥔 기기만 양보할 수 있다.
    func canYield(_ request: HandoffRequest) -> Bool { leasesByDevice[request.udid]?.kind == .human }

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
