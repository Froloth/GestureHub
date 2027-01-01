import AppKit
import BrowserPanel
import GestureKit
import MacPanel
import SimulatorPanel
import SwiftUI

/// 모든 영역을 합친 수. 한 에이전트가 시뮬레이터와 Mac을 함께 쓰면 세션 하나로 센다.
@MainActor
struct HubCounts: Equatable {
    var sessions = 0
    var held = 0
    var waiting = 0

    init(simulators: WorkspaceCoordinator, mac: MacPanelState?, browser: BrowserPanelState?) {
        self.init(simulatorPIDs: simulators.activeSessions.map(\.pid), leases: simulators.leasesByDevice.count,
                  waiting: simulators.queuesByDevice.values.reduce(0) { $0 + $1.count }, mac: mac, browser: browser,
                  real: simulators.realDevices.uses)
    }

    init(simulatorPIDs: [Int32], leases: Int, waiting: Int, mac: MacPanelState?, browser: BrowserPanelState? = nil,
         real: [PhysicalUse] = []) {
        sessions = Set(simulatorPIDs).union(mac?.sessions.map(\.pid) ?? []).union(browser?.agents.map(\.pid) ?? [])
            .union(real.flatMap(\.agents).map(\.pid)).count
        held = leases + (mac?.occupancy.filter { $0.holder != nil }.count ?? 0) + (browser?.heldCount ?? 0)
            + real.filter { !$0.isRevoked }.count
        self.waiting = waiting + (mac?.waiterCount ?? 0) + (browser?.waiterCount ?? 0)
    }
}

struct GestureHubMenuBarLabel: View {
    @ObservedObject var coordinator: WorkspaceCoordinator
    @ObservedObject var mac: MacPanelModel
    @ObservedObject var browser: BrowserPanelModel
    @ObservedObject var realDevices: RealDevicesModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        let counts = HubCounts(simulators: coordinator, mac: mac.state, browser: browser.state)
        HStack(spacing: 4) {
            Image(systemName: symbol(counts))
                .accessibilityLabel("GestureHub")
            if counts.waiting > 0 {
                Text("\(counts.sessions) · 대기 \(counts.waiting)")
            } else if counts.sessions > 0 {
                Text(verbatim: "\(counts.sessions)")
            }
        }
        .onAppear {
            coordinator.use(openWindow)
            coordinator.use(openSettings)
        }
    }

    private func symbol(_ counts: HubCounts) -> String {
        if counts.waiting > 0 { return "iphone.badge.exclamationmark" }
        return counts.sessions > 0 || counts.held > 0 ? "iphone.gen3.radiowaves.left.and.right" : "iphone.gen3"
    }
}

/// 메뉴 막대 항목 하나. 창 종류마다 구역이 하나씩 있다.
struct GestureHubMenuBarMenu: View {
    @ObservedObject var coordinator: WorkspaceCoordinator
    @ObservedObject var mac: MacPanelModel
    @ObservedObject var browser: BrowserPanelModel
    @ObservedObject var realDevices: RealDevicesModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        let counts = HubCounts(simulators: coordinator, mac: mac.state, browser: browser.state)
        Text("세션 \(counts.sessions) · 점유 \(counts.held) · 대기 \(counts.waiting) · 창 \(coordinator.openWindowCount)")
        ForEach(WindowKind.allCases) { kind in
            Divider()
            switch kind {
            case .simulator:
                SimulatorMenuSection(coordinator: coordinator)
                if !realDevices.uses.isEmpty {
                    Divider()
                    Section("실기기") { RealDeviceMenus(model: realDevices) }
                }
            case .mac:
                Section("Mac") {
                    MacMenuContent(model: mac)
                    KindWindowButton(title: "Mac 창 열기", kind: .mac, coordinator: coordinator)
                }
            case .browser:
                Section("브라우저") {
                    BrowserMenuContent(model: browser) { place in
                        coordinator.use(openWindow)
                        coordinator.openBrowserWindow(place)
                    }
                    KindWindowButton(title: "브라우저 창 열기", kind: .browser, coordinator: coordinator)
                    WindowKindCommands(kind: .browser, coordinator: coordinator)
                }
            }
        }

        Divider()
        Button("기기 추가…") {
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
            DeviceLibraryWindow.show()
        }
        PermissionsMenuItem(model: coordinator.permissions) {
            coordinator.use(openSettings)
            coordinator.openPermissions()
        }
        Button("설정…") {
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
            DispatchQueue.main.async { openSettings() }
        }
        Divider()
        Button("GestureHub 종료") { NSApp.terminate(nil) }
    }
}

private struct KindWindowButton: View {
    let title: LocalizedStringKey
    let kind: WindowKind
    let coordinator: WorkspaceCoordinator
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button(title) {
            coordinator.use(openWindow)
            coordinator.openWindow(kind)
        }
    }
}

/// 한 종류의 창을 정렬하고 닫는다. 다른 종류의 창은 건드리지 않는다.
struct WindowKindCommands: View {
    let kind: WindowKind
    @ObservedObject var coordinator: WorkspaceCoordinator
    var tileShortcut = false

    var body: some View {
        Group {
            Button("창 나란히 정렬") { coordinator.controller(kind).arrange(.tile) }
                .keyboardShortcut(tileShortcut ? KeyboardShortcut("t", modifiers: [.command, .option]) : nil)
            Button("창 계단식 정렬") { coordinator.controller(kind).arrange(.cascade) }
            Button(kind.closeAllTitle) { coordinator.controller(kind).closeAll() }
        }
        .disabled(coordinator.controller(kind).ownVisible.isEmpty)
    }
}

private struct SimulatorMenuSection: View {
    @ObservedObject var coordinator: WorkspaceCoordinator
    @Environment(\.openWindow) private var openWindow

    private var occupiedUDIDs: [String] {
        let all = Set(coordinator.leasesByDevice.keys).union(coordinator.queuesByDevice.keys)
        return all.sorted { coordinator.deviceName(for: $0) < coordinator.deviceName(for: $1) }
    }

    var body: some View {
        Section("시뮬레이터") {
            sessions
            occupancy
            handoffs
            windows
        }
    }

    private func open(_ udid: String?) {
        coordinator.use(openWindow)
        coordinator.openSimulatorWindow(udid: udid, activate: true)
    }

    private var sessions: some View {
        ForEach(coordinator.activeSessions) { session in
            Menu("\(session.identity.label) · \(session.state.summary)") {
                Text("PID \(session.pid) · \(session.identity.sessionID)")
                Text("상태: \(session.state.summary)")
                if !session.leasedUDIDs.isEmpty {
                    Divider()
                    ForEach(session.leasedUDIDs, id: \.self) { udid in
                        Button("\(coordinator.deviceName(for: udid)) 창 열기") { open(udid) }
                    }
                }
            }
        }
    }

    private var occupancy: some View {
        ForEach(occupiedUDIDs, id: \.self) { udid in
            let lease = coordinator.leasesByDevice[udid]
            let queue = coordinator.queuesByDevice[udid] ?? []
            let holder = lease?.holder ?? String(localized: "대기열")
            let suffix = queue.isEmpty ? "" : String(localized: " (대기 \(queue.count))")
            Menu("\(coordinator.deviceName(for: udid)) · \(holder)\(suffix)") {
                if let lease {
                    Text("점유: \(holder) · PID \(lease.pid)")
                    if let purpose = lease.purpose { Text("작업: \(purpose)") }
                    Text("남은 시간: \(max(0, Int(lease.remaining)))초")
                }
                if !queue.isEmpty {
                    Divider()
                    Text("대기열 (\(queue.count))")
                    ForEach(queue) { entry in
                        let purposeText = entry.purpose.map { " (\($0))" } ?? ""
                        Text("#\(entry.position) \(entry.label) · PID \(entry.pid)\(purposeText)")
                    }
                }
                Divider()
                Button("창으로 보기") { open(udid) }
                if let lease, lease.kind != .human {
                    Button("양보 요청") { coordinator.requestHandoff(udid: udid) }
                }
                if lease != nil {
                    Button("임대 강제 해제", role: .destructive) { coordinator.forceRelease(udid: udid) }
                        .disabled(coordinator.isActing(udid: udid))
                }
            }
        }
    }

    private var handoffs: some View {
        ForEach(coordinator.pendingHandoffs) { req in
            Menu("넘김 요청: \(coordinator.deviceName(for: req.udid)) ← \(req.from.label)") {
                if let reason = req.reason { Text("사유: \(reason)") }
                if coordinator.canYield(req) {
                    Button("양보하기") { coordinator.yieldHandoff(request: req) }
                        .disabled(coordinator.isActing(udid: req.udid))
                }
                Button("바쁨 거절") { coordinator.declineHandoff(request: req, reason: "메뉴바에서 거절") }
            }
        }
    }

    @ViewBuilder private var windows: some View {
        let booted = coordinator.devices.filter(\.isBooted)
        // 메뉴는 긴 글을 가운데에서 자른다. 까닭과 할 일은 새 창이 모두 보인다.
        if coordinator.simulatorProblem != nil {
            Button("시뮬레이터를 쓸 수 없음: 까닭 보기…") { open(nil) }
        }
        Button("새 시뮬레이터 창") { open(nil) }
        Menu("기기 창 열기") {
            if !booted.isEmpty {
                Section("실행 중") {
                    ForEach(booted, id: \.udid) { device in
                        let openSuffix = coordinator.openWindowUDIDs.contains(device.udid) ? String(localized: " (열림)") : ""
                        Button("\(device.name) · \(device.runtimeName)\(openSuffix)") { open(device.udid) }
                    }
                }
            }
            Section("부팅해서 열기") {
                let families = Dictionary(grouping: coordinator.devices.filter { !$0.isBooted }, by: \.productFamily)
                ForEach(["iPhone", "iPad", "Apple Watch", "Apple TV", "Apple Vision"], id: \.self) { family in
                    if let list = families[family], !list.isEmpty {
                        Menu(family) {
                            ForEach(list, id: \.udid) { device in
                                Button("\(device.name) · \(device.runtimeName)") {
                                    coordinator.use(openWindow)
                                    coordinator.bootDevice(device)
                                }
                            }
                        }
                    }
                }
            }
        }
        Button("부팅된 기기 모두 열기") {
            coordinator.use(openWindow)
            coordinator.openAllBootedWindows()
        }
        .disabled(booted.isEmpty)
        WindowKindCommands(kind: .simulator, coordinator: coordinator)
        Toggle("에이전트 임대 시 창 자동 열기", isOn: $coordinator.autoOpenOnAgentLease)
    }
}
