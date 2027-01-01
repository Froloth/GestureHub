import AppKit
import GestureKit
import GestureStageKit
import SwiftUI

// MARK: - Main window

package struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var themes: ThemeStore
    @Environment(\.openSettings) private var openSettings

    private var sidebarVisibility: Binding<NavigationSplitViewVisibility> {
        Binding(
            get: { model.sidebarShown ? .all : .detailOnly },
            set: { newValue in
                let shown = (newValue != .detailOnly)
                if model.sidebarShown != shown {
                    model.sidebarShown = shown
                }
            }
        )
    }

    private let selectSettings: (SettingsTab) -> Void

    package init(selectSettings: @escaping (SettingsTab) -> Void) { self.selectSettings = selectSettings }

    package var body: some View {
        NavigationSplitView(columnVisibility: sidebarVisibility) {
            HubSidebarView()
                .navigationSplitViewColumnWidth(min: 224, ideal: 248, max: 320)
        } detail: {
            ScreenArea()
                .inspector(isPresented: $model.inspectorShown) {
                    Inspector()
                        .inspectorColumnWidth(min: 310, ideal: 360, max: 480)
                }
                .toolbar { MainToolbar() }
                .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
                .navigationTitle(model.windowTitle)
        }
        .navigationSplitViewStyle(.balanced)
        .sheet(isPresented: $model.showHelp) { HelpView() }
        .sheet(item: $model.bootBlock) { block in BootBudgetSheet(block: block) }
        .alert("에이전트에게서 기기를 가져올까요?", isPresented: $model.confirmTakeOver, presenting: model.agentLease) { lease in
            Button("가져오기", role: .destructive) { model.takeOver() }
            Button("취소", role: .cancel) {}
        } message: { lease in
            Text("\(lease.owner)이(가) \(lease.purpose ?? "작업")에 쓰고 있습니다. 가져오면 그 에이전트의 다음 조작은 거절되고, 진행 중이던 작업이 실패할 수 있습니다.")
        }
        .onChange(of: themes.notice) { _, notice in
            // 설정 창이 앞에 있으면 그쪽에 안내가 뜨므로 여기서는 띄우지 않는다.
            guard let notice, NSApp.keyWindow?.identifier?.rawValue.localizedCaseInsensitiveContains("settings") != true else { return }
            model.showToast(notice)
        }
        .task {
            // 화면 확인용: --appearance dark|light, --theme <id>는 ThemeStore가 읽는다.
            // --open-settings [general|permissions|theme|advanced]로 설정 창을 연다.
            let args = ProcessInfo.processInfo.arguments
            if let tab = SettingsTab.requested(arguments: args) {
                selectSettings(tab)
                openSettings()
            }
            InteractionSelfTest.runIfRequested(model: model)
            ReconnectSelfTest.runIfRequested(model: model)
            ViewInspectorSelfTest.runIfRequested(model: model)
        }
    }
}

// MARK: - Toolbar

struct MainToolbar: ToolbarContent {
    @EnvironmentObject var model: AppModel
    @State private var showWebShare = false

    var body: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            DevicePicker()
        }

        ToolbarSpacer(.flexible)

        // 생명주기 빠른 조작 (simbox 상단 Restart / Stop + Freeze)
        ToolbarItemGroup {
            if model.isRunning {
                Button("멈추기", systemImage: "xmark.octagon.fill", role: .destructive) { model.stop() }
                    .help("실행 중인 제스처·시나리오 멈추기 (⌘.)")
            }
            if let selected = model.selectedDevice, selected.isBooted {
                Button("기본 상태", systemImage: "arrow.counterclockwise") {
                    model.resetDeviceToDefaultState()
                }
                .help("기기 방향·3D 회전·위치·줌을 기본 상태로 되돌리기 (⌘0)")
                .disabled(model.controller == nil || model.isRunning)

                Button(model.isCurrentDeviceFrozen ? "깨우기" : "일시정지",
                       systemImage: model.isCurrentDeviceFrozen ? "play.fill" : "snowflake") {
                    model.toggleFreeze()
                }
                .help(model.isCurrentDeviceFrozen ? "시뮬레이터 즉시 깨우기 (<10ms)" : "시뮬레이터 CPU 0% 일시정지")

                Button("재시작", systemImage: "arrow.clockwise") {
                    model.restartSelectedDevice()
                }
                .help("시뮬레이터 재시작")
                .disabled(model.isRunning)

                Button("종료", systemImage: "stop.fill") {
                    model.shutdown(selected)
                }
                .help("시뮬레이터 종료")
                .disabled(model.isRunning)
            }
        }

        ToolbarSpacer(.fixed)

        // 보기·공유
        ToolbarItemGroup {
            if model.isFoldable {
                Toggle("3D 힌지", systemImage: "cube.transparent", isOn: $model.fold3DEnabled)
                    .help("iPhone Duo V68 3D 힌지 뷰 전환")
            }
            Toggle("기기 프레임", systemImage: "iphone.gen3", isOn: $model.showFrame)
                .help("기기 프레임 보기 (⇧⌘F)")
            Toggle("손가락 표시", systemImage: "hand.point.up.braille", isOn: $model.showTouches)
                .help("손가락 위치와 궤적 표시 (⇧⌘T)")
            if model.hasTrackpadModes {
                TrackpadModeMenu(model: model)
            }

            Button("웹 공유", systemImage: model.webHubStatus.running ? "antenna.radiowaves.left.and.right" : "globe") {
                showWebShare.toggle()
            }
            .help("Mac·Linux·Windows 브라우저 원격 조작 웹 허브")
            .popover(isPresented: $showWebShare, arrowEdge: .bottom) {
                WebHubPopoverView()
                    .environmentObject(model)
            }
        }

        ToolbarSpacer(.fixed)

        ToolbarItem {
            Button("인스펙터", systemImage: "sidebar.trailing") { model.inspectorShown.toggle() }
                .help("인스펙터 보기/가리기 (⌥⌘I)")
        }
    }
}

func deviceSymbol(_ family: String) -> String {
    switch family {
    case "iPad": return "ipad"
    case "Apple Watch": return "applewatch"
    case "Apple TV": return "appletv"
    case "Apple Vision": return "visionpro"
    default: return "iphone"
    }
}

/// Xcode의 실행 대상 선택처럼 툴바에서 기기를 고른다.
struct DevicePicker: View {
    @Environment(\.theme) private var theme
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Menu {
            let booted = model.devices.filter(\.isBooted)
            Section("실행 중") {
                if booted.isEmpty { Text("실행 중인 시뮬레이터가 없습니다") }
                ForEach(booted, id: \.udid) { device in
                    Button {
                        model.open(device)
                    } label: {
                        Label(deviceMenuTitle(device),
                              systemImage: model.selectedUDID == device.udid ? "checkmark" : deviceSymbol(device.productFamily))
                    }
                }
            }
            if !booted.isEmpty {
                Menu("새 창에서 열기") {
                    ForEach(booted, id: \.udid) { device in
                        Button {
                            model.windows?.use(openWindow)
                            model.windows?.openSimulatorWindow(udid: device.udid, activate: true)
                        } label: {
                            Label(deviceMenuTitle(device), systemImage: deviceSymbol(device.productFamily))
                        }
                    }
                }
            }
            if let real = model.windows?.realDevices { AgentUseSection(real: real) }
            Section("부팅해서 열기") {
                let families = Dictionary(grouping: model.devices.filter { !$0.isBooted }, by: \.productFamily)
                ForEach(["iPhone", "iPad", "Apple Watch", "Apple TV", "Apple Vision"], id: \.self) { family in
                    if let list = families[family], !list.isEmpty {
                        Menu {
                            ForEach(list, id: \.udid) { device in
                                Button("\(device.name)  ·  \(device.runtimeName)") { model.boot(device) }
                            }
                        } label: {
                            Label(family, systemImage: deviceSymbol(family))
                        }
                    }
                }
            }
            Divider()
            if let device = model.selectedDevice {
                Button("GestureLab 설치·실행") { model.installLab() }
                Toggle("에이전트 사용 금지(보호 기기)", isOn: Binding(
                    get: { model.isProtected(device.udid) },
                    set: { model.setProtected(device.udid, $0) }))
                Button("\(device.name) 종료") { model.shutdown(device) }
            }
            Button("목록 새로고침") { model.reloadDevices() }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: model.isCurrentDeviceFrozen ? "snowflake" : deviceSymbol(model.selectedDevice?.productFamily ?? "iPhone"))
                    .foregroundStyle(model.isCurrentDeviceFrozen ? .cyan : theme.accent)
                Text(model.selectedDevice?.name ?? String(localized: "기기 선택"))
                    .fontWeight(.semibold)
                if let device = model.selectedDevice {
                    Text(device.runtimeName)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .menuIndicator(.visible)
        .fixedSize()
        .help("조작할 시뮬레이터")
    }

    private func deviceMenuTitle(_ device: GHSimDeviceInfo) -> String {
        var title = "\(device.name)  ·  \(device.runtimeName)"
        if let lease = model.leasesByDevice[device.udid], lease.owner != AppModel.humanOwner { title += "  ·  " + String(localized: "\(lease.owner) 사용 중") }
        if model.isProtected(device.udid) { title += "  ·  " + String(localized: "보호") }
        return title
    }
}

/// 에이전트가 빌린 시뮬레이터와 고른 실기기. 하나도 없으면 구역도 없다.
private struct AgentUseSection: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var real: RealDevicesModel

    var body: some View {
        if !model.leasesByDevice.isEmpty || !real.uses.isEmpty {
            Section("에이전트 사용 현황") {
                ForEach(model.leasesByDevice.values.sorted { $0.acquiredAt < $1.acquiredAt }) { lease in
                    let name = model.devices.first { $0.udid == lease.udid }?.name ?? lease.udid
                    Menu("\(name)  ·  \(lease.holder)") {
                        if let purpose = lease.purpose { Text(purpose) }
                        Text("남은 시간 \(Int(max(0, lease.remaining)) / 60)분")
                        Button("임대 강제로 풀기", role: .destructive) { model.forceRelease(lease.udid) }
                    }
                }
                RealDeviceMenus(model: real, isMixed: true)
            }
        }
    }
}

/// 에이전트가 고른 기기를 쓰고 있을 때 화면 위에 띄우는 안내. 이때 화면 조작은 막힌다.
struct AgentLeaseBanner: View {
    @EnvironmentObject var model: AppModel
    let lease: DeviceLease

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "person.badge.key.fill")
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 1) {
                Text("\(lease.owner) 사용 중").font(.system(size: 13, weight: .semibold))
                Text(detail).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            // 협력: 먼저 양보를 요청하고, 급할 때만 강제로 가져온다.
            HandoffRequestButton()
            Button("가져오기") { model.confirmTakeOver = true }
                .buttonStyle(.glass)
                .controlSize(.small)
                .help("확인을 거쳐 강제로 가져옵니다. 에이전트의 진행 중 작업이 실패할 수 있습니다")
        }
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .glassEffect(.regular, in: .capsule)
        .help("화면 조작은 이 에이전트가 기기를 돌려줄 때까지 막힙니다")
    }

    private var detail: String {
        let minutes = Int(max(0, lease.remaining)) / 60
        let left = minutes > 0 ? String(localized: "\(minutes)분 남음") : String(localized: "1분 안에 만료")
        if model.outgoingHandoff != nil {
            return [String(localized: "양보 요청을 보냈습니다 · 응답 기다리는 중"), left].joined(separator: "  ·  ")
        }
        if let reply = model.handoffReply, reply.udid == lease.udid {
            return String(localized: "요청 거절됨: \(reply.message)")
        }
        return [lease.purpose, left, String(localized: "보기만 가능")].compactMap { $0 }.joined(separator: "  ·  ")
    }
}

// MARK: - Canvas

struct ScreenArea: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            CanvasBackground()
            if model.controller != nil {
                if model.isFoldable && model.fold3DEnabled {
                    Foldable3DStageView(model: model)
                        .padding(.trailing, 36)
                } else {
                    ScreenView(model: model)
                        .padding(.trailing, 46)
                }

                // 오른쪽 베젤 옆 simbox 스타일 2단 세로 플로팅 독
                HStack {
                    Spacer()
                    DeviceControlBar()
                        .padding(.trailing, 14)
                }

                // 상단 배너·좌표 칩 & 하단 3D/멀티터치 상태 칩
                VStack(spacing: 8) {
                    ZStack(alignment: .topTrailing) {
                        HStack {
                            Spacer()
                            VStack(spacing: 6) {
                                if let lease = model.agentLease {
                                    AgentLeaseBanner(lease: lease)
                                        .transition(.opacity)
                                } else if let notice = model.incomingHandoff {
                                    IncomingHandoffBanner(notice: notice)
                                        .id(notice.id)
                                        .transition(.opacity)
                                } else if model.isCurrentDeviceFrozen {
                                    FrozenDeviceBanner()
                                        .transition(.opacity)
                                } else if model.family != .tv && model.family != .vision {
                                    HintPill(live: model.live)
                                }
                                if !model.queueWaiters.isEmpty {
                                    QueueWaitersBadge(waiters: model.queueWaiters)
                                        .transition(.opacity)
                                }
                            }
                            Spacer()
                        }
                        HStack(spacing: 8) {
                            if model.isVideoRecording { VideoRecordingBadge() }
                            if model.isRecording { RecordingBadge() }
                            CoordinateChip(live: model.live)
                        }
                    }
                    Spacer()
                    if model.isFoldable && model.fold3DEnabled {
                        Fold3DControlBar()
                    }
                }
                .padding(14)
                .animation(reduceMotion ? nil : .snappy, value: model.agentLease?.token)
                .animation(reduceMotion ? nil : .snappy, value: model.incomingHandoff?.id)
                .animation(reduceMotion ? nil : .snappy, value: model.queueWaiters.count)
                .animation(reduceMotion ? nil : .snappy, value: model.isCurrentDeviceFrozen)
            } else {
                EmptyDeviceView()
            }
            VStack {
                if let toast = model.toast {
                    ToastView(toast: toast)
                        .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                        .padding(.top, 56)
                }
                Spacer()
            }
            .allowsHitTesting(false)
        }
        .overlay(alignment: .bottomLeading) {
            if model.hasTrackpadModes {
                TrackpadModeBadge(mode: model.trackpadMode)
                    .padding(14)
                    .padding(.bottom, model.isFoldable && model.fold3DEnabled ? 44 : 0)
            }
        }
    }
}

/// 3D 폴더블 스테이지 하단 플로팅 조작 바: [터치 | 위치 이동 | 회전] 모드 전환과 현재 힌지 각도를 유지한 채 회전·위치를 초기화하는 [기본 상태] 버튼을 제공한다.
struct Fold3DControlBar: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.theme) private var theme

    private var needsResetHighlight: Bool {
        model.is3DCameraDisplaced || model.deviceOrientation != .portrait || model.fold3DLandscapeTilt
    }

    var body: some View {
        HStack(spacing: 6) {
            HStack(spacing: 3) {
                ForEach(Fold3DInteractionMode.allCases) { mode in
                    modePill(mode)
                }
            }

            Divider()
                .frame(height: 18)
                .padding(.horizontal, 2)

            actionPill(
                title: String(localized: "기본 상태"),
                symbol: "arrow.counterclockwise",
                emphasized: needsResetHighlight,
                help: String(localized: "현재 접힘 각도는 유지하고 회전·위치·줌·방향을 기본 상태로 되돌립니다 (⌘0 · 빈 곳 더블클릭)")
            ) {
                model.resetDeviceToDefaultState()
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .glassPanel()
        .animation(.snappy(duration: 0.2), value: model.fold3DMode)
        .animation(.snappy(duration: 0.2), value: needsResetHighlight)
    }

    private func modePill(_ mode: Fold3DInteractionMode) -> some View {
        let selected = model.fold3DMode == mode
        return Button {
            model.fold3DMode = mode
        } label: {
            Label(mode.label, systemImage: mode.symbol)
                .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                .foregroundStyle(selected ? Color.white : Color.primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    Capsule()
                        .fill(selected ? theme.accent : Color.primary.opacity(0.06))
                )
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(mode.help)
    }

    private func actionPill(title: String, symbol: String, emphasized: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(emphasized ? Color.white : Color.primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    Capsule()
                        .fill(emphasized ? theme.accent : Color.primary.opacity(0.09))
                )
                .overlay(
                    Capsule()
                        .strokeBorder(Color.primary.opacity(emphasized ? 0 : 0.12), lineWidth: 0.8)
                )
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

struct FrozenDeviceBanner: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "snowflake")
                .foregroundStyle(.cyan)
            Text("일시정지됨 (CPU 0%)")
                .font(.system(size: 12.5, weight: .semibold))
            Button("즉시 깨우기") { model.toggleFreeze() }
                .buttonStyle(.borderedProminent)
                .tint(.cyan)
                .controlSize(.small)
        }
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .padding(.vertical, 6)
        .glassPanel()
    }
}

struct VideoRecordingBadge: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Button {
            model.stopVideoRecording()
        } label: {
            HStack(spacing: 6) {
                Circle().fill(.red).frame(width: 8, height: 8)
                Text("MP4 녹화 중 · 저장")
                    .font(.system(size: 11.5, weight: .semibold))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .glassPanel()
        }
        .buttonStyle(.plain)
    }
}

struct CanvasBackground: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.theme) private var theme
    @Environment(\.themeTranslucency) private var translucency

    var body: some View {
        ZStack {
            // simbox 스타일의 차분하고 깊이감 있는 무배경 매트 스테이지(기기 베젤과 화면에 시선 집중).
            let matte = scheme == .dark
                ? Color(red: 0.065, green: 0.070, blue: 0.082)
                : theme.canvas
            matte.opacity(1 - 0.55 * translucency)
            RadialGradient(
                colors: [glow, glow.opacity(0)],
                center: .center,
                startRadius: 40,
                endRadius: 560
            )
        }
        .ignoresSafeArea()
    }

    private var glow: Color {
        theme.followsSystemAccent ? theme.accent.opacity(scheme == .dark ? 0.07 : 0.05) : theme.canvasGlow.opacity(0.55)
    }
}

/// 유리 질감의 떠 있는 패널. macOS 26 이상에서는 Liquid Glass를 쓴다.
struct GlassBackground: ViewModifier {
    var cornerRadius: CGFloat?

    func body(content: Content) -> some View {
        if let cornerRadius {
            content.glassEffect(.regular, in: .rect(cornerRadius: cornerRadius))
        } else {
            content.glassEffect(.regular, in: .capsule)
        }
    }
}

extension View {
    func glassPanel(cornerRadius: CGFloat? = nil) -> some View { modifier(GlassBackground(cornerRadius: cornerRadius)) }
}

/// 캔버스 왼쪽의 도구 팔레트.
struct ToolPalette: View {
    @Environment(\.theme) private var theme
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 6) {
            ForEach(PointerMode.allCases) { mode in
                ToolButton(symbol: mode.symbol, selected: model.pointerMode == mode, help: toolHelp(mode)) {
                    model.pointerMode = mode
                }
            }

            Divider().frame(width: 30).padding(.vertical, 4)

            // 드래그할 때 함께 닿는 손가락 수
            VStack(spacing: 2) {
                ToolButton(symbol: "plus", selected: false, help: String(localized: "손가락 하나 더 (⌘1~⌘5)"), small: true) {
                    model.directFingers = min(5, model.directFingers + 1)
                }
                .disabled(model.directFingers >= 5)
                VStack(spacing: 0) {
                    Text("\(model.directFingers)")
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    Text("손가락")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .frame(width: 40, height: 34)
                .help("드래그할 때 함께 닿는 손가락 수")
                ToolButton(symbol: "minus", selected: false, help: String(localized: "손가락 하나 덜"), small: true) {
                    model.directFingers = max(1, model.directFingers - 1)
                }
                .disabled(model.directFingers <= 1)
            }

            if !model.pins.isEmpty {
                Divider().frame(width: 30).padding(.vertical, 4)
                VStack(spacing: 2) {
                    ZStack(alignment: .topTrailing) {
                        Image(systemName: "hand.raised.fingers.spread")
                            .font(.system(size: 15, weight: .medium))
                            .frame(width: 40, height: 30)
                        Text("\(model.pins.count)")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 16, height: 16)
                            .background(Circle().fill(theme.accent))
                            .offset(x: 2, y: -2)
                    }
                    .help("고정한 손가락 \(model.pins.count)개")
                    ToolButton(symbol: "xmark", selected: false, help: String(localized: "고정 손가락 모두 지우기 (Esc)"), small: true) {
                        model.clearPins()
                    }
                }
                .transition(.scale.combined(with: .opacity))
            }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 6)
        .glassPanel(cornerRadius: 22)
        .animation(.snappy, value: model.pins.isEmpty)
        .animation(.snappy, value: model.directFingers)
    }

    private func toolHelp(_ mode: PointerMode) -> String {
        switch mode {
        case .touch: return String(localized: "직접 터치: 드래그로 터치, ⇧클릭으로 손가락 고정, ⌥로 핀치·회전")
        case .pin: return String(localized: "손가락 배치: 클릭으로 손가락을 놓고 드래그로 옮김. 직접 터치 도구로 돌아가 드래그하면 모두 함께 닿음")
        case .pick: return String(localized: "제스처 위치 지정: 인스펙터에서 고른 제스처의 시작점·끝점을 화면에서 지정")
        }
    }
}

struct ToolButton: View {
    @Environment(\.theme) private var theme
    let symbol: String
    let selected: Bool
    let help: String
    var small = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: small ? 12 : 16, weight: small ? .bold : .medium))
                .frame(width: 40, height: small ? 24 : 40)
                .foregroundStyle(selected ? Color.white : Color.primary)
                .background {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(selected ? theme.accent : (hovering ? Color.primary.opacity(0.08) : .clear))
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(Text(help.components(separatedBy: ":").first ?? help))
    }
}

/// 위쪽 가운데: 지금 마우스와 조합키로 무엇을 하게 되는지 알려 준다.
struct HintPill: View {
    @Environment(\.theme) private var theme
    @ObservedObject var live: LiveState
    @EnvironmentObject var model: AppModel

    var body: some View {
        if !live.hint.isEmpty {
            let idleSymbol = (model.isFoldable && model.fold3DEnabled) ? model.fold3DMode.symbol : model.pointerMode.symbol
            HStack(spacing: 8) {
                Image(systemName: live.touches.isEmpty ? idleSymbol : "hand.tap.fill")
                    .foregroundStyle(live.touches.isEmpty ? theme.accent : Color.green)
                Text(live.hint)
                    .lineLimit(1)
            }
            .font(.system(size: 12.5, weight: .medium))
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .glassPanel()
        }
    }
}

/// 위쪽 오른쪽: 커서 위치(포인트).
struct CoordinateChip: View {
    @Environment(\.theme) private var theme
    @ObservedObject var live: LiveState
    @EnvironmentObject var model: AppModel

    var body: some View {
        if let p = live.hover, let controller = model.controller {
            let pt = controller.pointSize
            HStack(spacing: 5) {
                Text(String(format: "%.0f, %.0f", p.x * pt.width, p.y * pt.height))
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                Text("pt").foregroundStyle(.secondary)
                if let edge = live.hoverEdge {
                    Text("· \(edge.label) 가장자리")
                        .foregroundStyle(theme.accent)
                }
            }
            .font(.system(size: 11))
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .glassPanel()
        }
    }
}

/// simbox 스타일의 베젤 밀착형 2단 세로 플로팅 컨트롤 독.
/// 1단(하드웨어·회전·레이어·키보드)과 2단(멀티터치 도구·비디오 녹화·제스처 녹화·스크린샷·더보기)으로 나뉜다.
struct DeviceControlBar: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.theme) private var theme
    @State private var showTouchPopover = false

    var body: some View {
        VStack(spacing: 10) {
            // 1단 알약: 하드웨어 버튼 · 레이어 · 방향 · 키보드
            VStack(spacing: 2) {
                switch model.family {
                case .watch:
                    barButton("digitalcrown.horizontal.press.fill", String(localized: "크라운 누르기"), "⇧⌘H") { model.control(.crownPress(hold: 0.1)) }
                    barButton("arrow.up", String(localized: "크라운 위로"), String(localized: "스크롤")) { model.control(.crown(steps: 3)) }
                    barButton("arrow.down", String(localized: "크라운 아래로"), String(localized: "스크롤")) { model.control(.crown(steps: -3)) }
                    barButton("button.vertical.right.press.fill", String(localized: "사이드 버튼"), "") { model.control(.sideButton(hold: 0.1)) }
                    divider
                    barButton("hand.pinch.fill", String(localized: "더블 탭"), "") { model.control(.watchGesture(.doubleTap)) }
                    barButton("hand.wave.fill", String(localized: "손목 플릭"), "") { model.control(.watchGesture(.wristFlick)) }
                case .tv:
                    barButton("tv", String(localized: "TV(홈)"), "⇧⌘H") { model.control(.remote(.home)) }
                    barButton("chevron.backward.circle", String(localized: "뒤로(메뉴)"), "Esc") { model.control(.remote(.back)) }
                    barButton("playpause.fill", String(localized: "재생/일시정지"), "Space") { model.control(.remote(.playPause)) }
                case .vision:
                    barButton("digitalcrown.horizontal.press.fill", String(localized: "크라운 누르기(홈)"), "⇧⌘H") { model.control(.crownPress(hold: 0.1)) }
                    barButton("minus.circle", String(localized: "몰입 줄이기"), String(localized: "스크롤")) { model.control(.crown(steps: -3)) }
                    barButton("plus.circle", String(localized: "몰입 늘리기"), String(localized: "스크롤")) { model.control(.crown(steps: 3)) }
                default:
                    barButton("house", String(localized: "홈"), "⇧⌘H") { model.press(.home) }
                    barButton("lock", String(localized: "잠금"), "⌘L") { model.press(.lock) }
                    barButton("speaker.plus", String(localized: "볼륨 높이기"), "⇧⌘↑") { model.press(.volumeUp) }
                    barButton("speaker.minus", String(localized: "볼륨 낮추기"), "⇧⌘↓") { model.press(.volumeDown) }

                    // 레이어 검사 메뉴 (3D 뷰 계층 검사 · AX 번호 상자 · 격자)
                    Menu {
                        Button("3D 뷰 계층 검사…") { model.openViewInspector() }
                            .disabled(!model.canOpenViewInspector)
                        Toggle("접근성 번호 상자", isOn: Binding(get: { model.ax.showGuides }, set: { model.ax.showGuides = $0 }))
                        Toggle("포인트 격자", isOn: Binding(get: { model.ax.showGrid }, set: { model.ax.showGrid = $0 }))
                        Divider()
                        Button("접근성 요소 읽기") {
                            model.inspectorShown = true
                            model.inspectorTab = .accessibility
                            model.ax.refresh(controller: model.controller)
                        }
                        if model.isFoldable {
                            Divider()
                            Toggle("Duo 3D 힌지 스테이지", isOn: $model.fold3DEnabled)
                            ForEach(HingePosture.allCases) { posture in
                                Button(posture.label) { model.setHinge(posture.position) }
                            }
                        }
                    } label: {
                        Image(systemName: "square.3.layers.3d")
                            .frame(width: 32, height: 30)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .frame(width: 32, height: 30)
                    .help("레이어 · 3D 뷰 검사 · 접근성 안내선")

                    divider
                    barButton("rotate.left", String(localized: "왼쪽으로 돌리기"), "⌘←") { model.rotateDevice(clockwise: false) }
                    barButton("rotate.right", String(localized: "오른쪽으로 돌리기"), "⌘→") { model.rotateDevice(clockwise: true) }
                    if model.isFoldable && model.fold3DEnabled && model.is3DCameraDisplaced {
                        Button {
                            model.reset3DFoldView()
                        } label: {
                            Image(systemName: "viewfinder")
                                .foregroundStyle(theme.accent)
                                .frame(width: 32, height: 30)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .help("3D 정면 시점으로 복귀 (⌥⌘0)")
                        .accessibilityLabel(Text("3D 정면 복귀"))
                    }
                    barButton("arrow.counterclockwise.circle", String(localized: "기본 상태로 되돌리기"), "⌘0") { model.resetDeviceToDefaultState() }
                    barButton("iphone.radiowaves.left.and.right", String(localized: "흔들기"), "⌃⌘Z") { model.run(.shake) }
                    barButton("keyboard", String(localized: "화면 키보드 보이기·숨기기"), "⌘K") { model.toggleSoftwareKeyboard() }
                }
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 5)
            .glassPanel(cornerRadius: 18)

            // 2단 알약: 멀티터치 손가락 · 비디오 녹화 · 시나리오 녹화 · 스크린샷 · 더보기
            VStack(spacing: 2) {
                if model.hasTrackpadModes {
                    TrackpadModeMenu(model: model)
                        .labelStyle(.iconOnly)
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .frame(width: 32, height: 30)
                }
                if model.family != .tv && model.family != .vision {
                    Button {
                        showTouchPopover.toggle()
                    } label: {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: model.pointerMode.symbol)
                                .font(.system(size: 13.5, weight: .medium))
                                .frame(width: 32, height: 30)
                            if model.directFingers > 1 || !model.pins.isEmpty {
                                Text("\(model.pins.isEmpty ? model.directFingers : model.pins.count)")
                                    .font(.system(size: 9, weight: .bold).monospacedDigit())
                                    .foregroundStyle(.white)
                                    .frame(width: 14, height: 14)
                                    .background(Circle().fill(theme.accent))
                                    .offset(x: 1, y: 1)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .help("멀티터치 도구 · 손가락 수 (⌘1~⌘5)")
                    .popover(isPresented: $showTouchPopover, arrowEdge: .leading) {
                        ToolPalette()
                            .environmentObject(model)
                            .padding(6)
                    }
                    divider
                }

                // 화면 MP4 비디오 녹화
                Button {
                    model.toggleVideoRecording()
                } label: {
                    Image(systemName: model.isVideoRecording ? "stop.circle.fill" : "video")
                        .foregroundStyle(model.isVideoRecording ? Color.red : Color.primary)
                        .frame(width: 32, height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .help(model.isVideoRecording ? "화면 비디오 녹화 멈추고 저장" : "화면 비디오 녹화 시작 (MP4)")
                .accessibilityLabel(Text("화면 비디오 녹화"))

                // 터치 시나리오 녹화
                Button {
                    model.toggleRecording()
                } label: {
                    Image(systemName: model.isRecording ? "record.circle.fill" : "record.circle")
                        .foregroundStyle(model.isRecording ? Color.orange : Color.primary)
                        .frame(width: 32, height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .help("직접 조작을 녹화해 시나리오로 저장 (⇧⌘R)")
                .accessibilityLabel(Text("직접 조작 녹화"))

                barButton("camera", String(localized: "스크린샷 저장(데스크톱)"), "⌘S") { model.saveScreenshot() }

                Menu {
                    Button("스크린샷 클립보드 복사") { model.copyScreenshot() }
                    Button("스크린샷 다른 이름으로 저장…") { model.saveScreenshotAs() }
                    Divider()
                    Button("Face ID 일치") { model.triggerBiometric(.match, kind: .face) }
                    Button("Face ID 불일치") { model.triggerBiometric(.noMatch, kind: .face) }
                    Divider()
                    Button("성능 벤치마크 실행") { model.runLiveBenchmark() }
                    Button("GestureLab 설치·실행") { model.installLab() }
                } label: {
                    Image(systemName: "ellipsis")
                        .frame(width: 32, height: 28)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(width: 32, height: 28)
                .help("추가 작업")
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 5)
            .glassPanel(cornerRadius: 18)
        }
        .font(.system(size: 13.5, weight: .medium))
        .disabled(model.isRunning)
    }

    private var divider: some View {
        Divider().frame(width: 20).padding(.vertical, 3)
    }

    private func barButton(_ symbol: String, _ title: String, _ shortcut: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .frame(width: 32, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(shortcut.isEmpty ? title : "\(title) (\(shortcut))")
        .accessibilityLabel(Text(title))
    }
}

struct RecordingBadge: View {
    @EnvironmentObject var model: AppModel
    @State private var pulse = false

    var body: some View {
        Button {
            model.toggleRecording()
        } label: {
            HStack(spacing: 7) {
                Circle().fill(.red).frame(width: 8, height: 8)
                    .opacity(pulse ? 0.3 : 1)
                    .animation(.easeInOut(duration: 0.8).repeatForever(), value: pulse)
                Text("녹화 중 · 멈추기")
                    .font(.system(size: 12, weight: .semibold))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .glassPanel()
        }
        .buttonStyle(.plain)
        .onAppear { pulse = true }
        .help("녹화를 멈추고 시나리오에 추가 (⇧⌘R)")
    }
}

struct ToastView: View {
    let toast: Toast

    var body: some View {
        Label(toast.text, systemImage: toast.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
            .symbolRenderingMode(.multicolor)
            .font(.system(size: 13, weight: .medium))
            .lineLimit(2)
            .frame(maxWidth: 520)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .glassPanel()
    }
}

struct EmptyDeviceView: View {
    @Environment(\.theme) private var theme
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "iphone.gen3.radiowaves.left.and.right")
                .font(.system(size: 54, weight: .light))
                .foregroundStyle(theme.accent)
            VStack(spacing: 6) {
                if let name = model.reconnectingName {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("\(name)에 다시 연결하는 중").font(.title2.weight(.semibold))
                    }
                    Text("시뮬레이터가 꺼지거나 다시 시작되어 연결이 끊겼습니다. 다시 켜지면 자동으로 연결합니다.")
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                } else {
                    Text("조작할 시뮬레이터를 고르세요").font(.title2.weight(.semibold))
                    Text(model.connectionError ?? String(localized: "실행 중인 시뮬레이터를 고르거나, 꺼진 기기를 바로 부팅할 수 있습니다."))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            }
            let booted = model.devices.filter(\.isBooted)
            let candidates = model.devices.filter { !$0.isBooted && ($0.productFamily == "iPhone" || $0.productFamily == "iPad") }.prefix(5)
            VStack(spacing: 8) {
                ForEach(booted, id: \.udid) { device in deviceButton(device, primary: true) }
                ForEach(Array(candidates), id: \.udid) { device in deviceButton(device, primary: false) }
            }
            .frame(width: 340)
        }
        .padding(40)
    }

    private func deviceButton(_ device: GHSimDeviceInfo, primary: Bool) -> some View {
        Button {
            if device.isBooted { model.open(device) } else { model.boot(device) }
        } label: {
            HStack {
                Image(systemName: deviceSymbol(device.productFamily)).frame(width: 22)
                VStack(alignment: .leading, spacing: 1) {
                    Text(device.name).font(.system(size: 13, weight: .semibold))
                    Text(device.runtimeName).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer()
                Text(device.isBooted ? "열기" : "부팅")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(device.isBooted ? theme.accent : .secondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(primary ? 0.07 : 0.035)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Help

struct HelpView: View {
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss

    private let sections: [(String, [(String, String)])] = [
        (String(localized: "여러 손가락 직접 조작"), [
            (String(localized: "⇧ 클릭"), String(localized: "그 자리에 손가락 고정(최대 10개). 고정 손가락을 ⇧클릭하면 빼고, ⇧드래그하면 옮깁니다")),
            (String(localized: "드래그"), String(localized: "고정 손가락이 모두 함께 닿아 이동합니다. 클릭만 하면 N손가락 탭, 두 번 클릭하면 더블 탭")),
            (String(localized: "⌥ 드래그"), String(localized: "고정 손가락들의 중심을 기준으로 핀치·회전")),
            (String(localized: "⌘ 드래그"), String(localized: "고정 손가락은 누른 채, 커서 손가락 하나만 더해서 움직임")),
            ("Esc", String(localized: "고정 손가락 모두 지우기")),
        ]),
        (String(localized: "고정 손가락이 없을 때"), [
            (String(localized: "드래그"), String(localized: "왼쪽 팔레트에서 고른 손가락 수(⌘1~⌘5)만큼 나란히 터치")),
            (String(localized: "⌥ 누르고 있기"), String(localized: "닿을 손가락 위치가 미리 보입니다(옛 Simulator 방식)")),
            (String(localized: "⌥ 드래그"), String(localized: "화면 중심 기준 핀치·회전")),
            (String(localized: "⌥⇧ 드래그"), String(localized: "여러 손가락 평행 이동")),
            (String(localized: "가장자리에서 드래그"), String(localized: "홈 인디케이터·알림 센터 같은 시스템 제스처(⌃로 끄기)")),
        ]),
        (String(localized: "3D 폴더블 기기 (iPhone Duo)"), [
            (String(localized: "켜진 화면"), String(localized: "클릭·드래그로 실제 터치·홈 바 스와이프, 두 손가락 스크롤로 앱 내부 목록 스크롤, 3D 측면 물리 버튼 클릭")),
            (String(localized: "우클릭 드래그 · ⇧스크롤"), String(localized: "3D 기기 모델 위치 이동(하단 '위치 이동' 모드에서는 일반 드래그·스크롤로 바로 이동)")),
            (String(localized: "바깥 드래그 · 스크롤"), String(localized: "3D 시점 360° 회전, 트랙패드 핀치·⌘스크롤로 확대·축소, ⌥스크롤로 힌지 각도 조절")),
            ("⌥⌘0 · ⌘0", String(localized: "정면 시점 복귀(배경 더블클릭) · 힌지·방향·시점 전체 기본 상태 복귀(⌘0)")),
        ]),
        (String(localized: "그 밖에"), [
            (String(localized: "트랙패드"), String(localized: "핀치·회전은 2손가락으로, 스크롤은 한 손가락 드래그로 전달")),
            (String(localized: "우클릭"), String(localized: "여기에 손가락 고정, 탭·길게 누르기, 제스처 시작점 지정")),
            (String(localized: "프레임 측면 버튼"), String(localized: "클릭하면 볼륨·전원·동작 버튼, 누르고 있으면 길게 누르기")),
            (String(localized: "키보드"), String(localized: "화면을 클릭한 뒤 입력하면 기기로 전달(⌘ 조합은 앱 단축키)")),
            ("⌘↩ · ⌘. · ⇧⌘R", String(localized: "제스처 실행 · 멈추기 · 직접 조작 녹화")),
        ]),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                Image(systemName: "hand.raised.fingers.spread.fill")
                    .font(.system(size: 28))
                    .foregroundStyle(.white)
                    .frame(width: 56, height: 56)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(theme.accent.gradient))
                VStack(alignment: .leading, spacing: 3) {
                    Text("GestureHub 조작 방법").font(.title2.bold())
                    Text("마우스·트랙패드·키보드로 여러 손가락 제스처를 보냅니다.").foregroundStyle(.secondary)
                }
            }
            ForEach(sections, id: \.0) { title, rows in
                VStack(alignment: .leading, spacing: 8) {
                    Text(title).font(.headline)
                    Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 7) {
                        ForEach(rows, id: \.0) { key, text in
                            GridRow {
                                Text(key)
                                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(RoundedRectangle(cornerRadius: 6).fill(.quaternary))
                                    .gridColumnAlignment(.trailing)
                                Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
            }
            HStack {
                Spacer()
                Button("닫기") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(26)
        .frame(width: 640)
    }
}
