import SwiftUI
import AppKit
import GestureKit
import SimBridge

@main
struct GestureHubApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel()
    @StateObject private var themes = ThemeStore.shared

    var body: some Scene {
        WindowGroup("GestureHub", id: "main") {
            ContentView()
                .environmentObject(model)
                .environmentObject(themes)
                .themed(themes.current, translucency: themes.translucency, windowBackground: true)
                .frame(minWidth: 980, minHeight: 720)
        }
        .defaultSize(width: 1280, height: 900)
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands { AppCommands(model: model, themes: themes) }

        Settings {
            SettingsView()
                .environmentObject(model)
                .environmentObject(themes)
                .themed(themes.current, translucency: themes.translucency)
        }
    }
}

extension View {
    /// 테마를 화면 트리에 건다: 색 토큰(\.theme), 강조색(tint), 창 뒤 비침.
    /// windowBackground가 true면 창 바탕을 반투명 재질로 바꿔 데스크톱이 비쳐 보이게 한다.
    func themed(_ theme: AppTheme, translucency: Double, windowBackground: Bool = false) -> some View {
        modifier(ThemedModifier(theme: theme, translucency: translucency, windowBackground: windowBackground))
    }
}

private struct ThemedModifier: ViewModifier {
    let theme: AppTheme
    let translucency: Double
    let windowBackground: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        // 손쉬운 사용의 "투명도 줄이기"가 켜져 있으면 늘 불투명하게 그린다.
        let amount = reduceTransparency ? 0 : translucency
        let themed = content
            .environment(\.theme, theme)
            .environment(\.themeTranslucency, amount)
            // 날짜·숫자 표기("12시간 전")를 화면 언어에 맞춘다.
            .environment(\.locale, AppLocale.current)
            .tint(theme.tint)
        if windowBackground {
            themed.containerBackground(for: .window) {
                WindowVibrancy(enabled: amount > 0)
            }
        } else {
            themed
        }
    }
}

/// 창 바탕 재질. 켜면 창 뒤 데스크톱이 흐리게 비친다.
/// 시뮬레이터를 비춰 두고 다른 앱에서 일하는 경우가 많아서, 창이 비활성일 때도 효과를 유지한다(state = .active).
private struct WindowVibrancy: NSViewRepresentable {
    let enabled: Bool

    func makeNSView(context: Context) -> VibrancyView {
        let view = VibrancyView()
        view.blendingMode = .behindWindow
        view.material = .underWindowBackground
        view.state = .active
        return view
    }

    func updateNSView(_ view: VibrancyView, context: Context) {
        view.enabled = enabled
    }

    final class VibrancyView: NSVisualEffectView {
        var enabled = false {
            didSet { if enabled != oldValue { apply() } }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            apply()
        }

        /// 끄면 재질을 숨기고 창을 다시 불투명하게 둔다.
        private func apply() {
            // 화면 확인용: GESTUREHUB_VIBRANCY_PREVIEW=clear면 재질 없이 창만 투명하게 둔다(창 캡처를 배경 위에 합성해 대비를 본다).
            let clearPreview = ProcessInfo.processInfo.environment["GESTUREHUB_VIBRANCY_PREVIEW"] == "clear"
            isHidden = !enabled || clearPreview
            guard let window else { return }
            window.isOpaque = !enabled
            window.backgroundColor = enabled ? .clear : .windowBackgroundColor
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        // 검사용: --validate-themes <폴더>로 테마 파일을 앱과 같은 규칙으로 검사하고 끝낸다.
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "--validate-themes"), i + 1 < args.count {
            exit(ThemeFile.validateFolder(URL(fileURLWithPath: args[i + 1])) ? 0 : 1)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // swift run 처럼 번들 없이 실행해도 일반 앱처럼 Dock·메뉴바에 나오게 한다.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        ThemeStore.shared.applyAppearance()
    }

    /// Finder에서 테마 파일(.ghtheme)을 열거나 `open -a GestureHub 파일`로 넘기면 가져온다.
    func application(_ application: NSApplication, open urls: [URL]) {
        let files = urls.filter { $0.isFileURL && ThemeFile.fileExtensions.contains($0.pathExtension.lowercased()) }
        guard !files.isEmpty else { return }
        Task { @MainActor in ThemeStore.shared.importFiles(files) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

// MARK: - Menus

struct AppCommands: Commands {
    @ObservedObject var model: AppModel
    @ObservedObject var themes: ThemeStore

    var body: some Commands {
        // 기기 하나를 다루는 단일 창 앱이다.
        CommandGroup(replacing: .newItem) {}
        CommandGroup(replacing: .help) {
            Button("GestureHub 조작 방법") { model.showHelp = true }
                .keyboardShortcut("/", modifiers: [.command])
        }
        CommandGroup(after: .sidebar) {
            Button(model.inspectorShown ? "인스펙터 가리기" : "인스펙터 보기") { model.inspectorShown.toggle() }
                .keyboardShortcut("i", modifiers: [.command, .option])
            Divider()
            Toggle("기기 프레임 보기", isOn: $model.showFrame)
                .keyboardShortcut("f", modifiers: [.command, .shift])
            Toggle("손가락 위치 표시", isOn: $model.showTouches)
                .keyboardShortcut("t", modifiers: [.command, .shift])
            Toggle("앱 방향에 맞춰 미러 자동 회전", isOn: $model.autoRotate)
            Divider()
            Menu("테마") {
                Picker("테마", selection: Binding(get: { themes.selectedID }, set: { themes.select($0) })) {
                    ForEach(themes.all) { theme in
                        Text(theme.name).tag(theme.id)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
                Divider()
                Button("테마 가져오기…") { themes.openImportPanel() }
                ThemeSettingsMenuButton()
            }
            Divider()
        }
        CommandMenu("조작") {
            Picker("도구", selection: $model.pointerMode) {
                ForEach(PointerMode.allCases) { mode in
                    Text(mode.label).tag(mode)
                }
            }
            .pickerStyle(.inline)
            Divider()
            Picker("드래그할 때 손가락 수", selection: $model.directFingers) {
                ForEach(1...5, id: \.self) { n in
                    Text("\(n)개").tag(n).keyboardShortcut(KeyEquivalent(Character("\(n)")), modifiers: [.command])
                }
            }
            Divider()
            Button("고정 손가락 모두 지우기") { model.clearPins() }
                .keyboardShortcut(.delete, modifiers: [.command])
                .disabled(model.pins.isEmpty)
            Divider()
            Button(model.isRecording ? "녹화 멈추기" : "직접 조작 녹화") { model.toggleRecording() }
                .keyboardShortcut("r", modifiers: [.command, .shift])
        }
        CommandMenu("제스처") {
            Button("선택한 제스처 실행") { model.runGesture() }
                .keyboardShortcut(.return, modifiers: [.command])
                .disabled(model.controller == nil || model.isRunning)
            Button("멈추기") { model.stop() }
                .keyboardShortcut(".", modifiers: [.command])
                .disabled(!model.isRunning)
            Divider()
            Button("시나리오에 추가") { model.addCurrentGestureToScenario() }
                .keyboardShortcut("d", modifiers: [.command])
        }
        CommandMenu("기기") {
            Button("홈") { model.press(.home) }
                .keyboardShortcut("h", modifiers: [.command, .shift])
            Button("잠금") { model.press(.lock) }
                .keyboardShortcut("l", modifiers: [.command])
            Button("볼륨 높이기") { model.press(.volumeUp) }
                .keyboardShortcut(.upArrow, modifiers: [.command, .shift])
            Button("볼륨 낮추기") { model.press(.volumeDown) }
                .keyboardShortcut(.downArrow, modifiers: [.command, .shift])
            Button("흔들기") { model.run(.shake) }
                .keyboardShortcut("z", modifiers: [.command, .control])
            Divider()
            Button("화면 키보드 보이기·숨기기") { model.toggleSoftwareKeyboard() }
                .keyboardShortcut("k", modifiers: [.command])
            Button(model.hardwareKeyboard ? "화면 키보드로 입력" : "Mac 키보드로 입력") { model.setHardwareKeyboard(!model.hardwareKeyboard) }
                .keyboardShortcut("k", modifiers: [.command, .shift])
            Menu("입력 언어") {
                ForEach(model.deviceKeyboards.filter { !$0.isEmoji }) { k in
                    Button(k.label) { model.setInputLanguage(k) }
                }
            }
            Divider()
            Button("왼쪽으로 돌리기") { model.rotateDevice(clockwise: false) }
                .keyboardShortcut(.leftArrow, modifiers: [.command])
            Button("오른쪽으로 돌리기") { model.rotateDevice(clockwise: true) }
                .keyboardShortcut(.rightArrow, modifiers: [.command])
            if model.isFoldable {
                Menu("접기") {
                    ForEach(HingePosture.allCases) { posture in
                        Button(posture.label) { model.setHinge(posture.position) }
                            .keyboardShortcut(posture.shortcut, modifiers: [.command, .control])
                    }
                }
            }
            Divider()
            Button("스크린샷 저장") { model.saveScreenshot() }
                .keyboardShortcut("s", modifiers: [.command])
            Button("스크린샷 다른 이름으로 저장…") { model.saveScreenshotAs() }
                .keyboardShortcut("s", modifiers: [.command, .shift])
            Button("스크린샷 복사") { model.copyScreenshot() }
                .keyboardShortcut("c", modifiers: [.command, .shift])
            Divider()
            // 창만 연다. 캡처·편집·복원은 검사 창의 버튼으로만 시작한다(디버그 서명된 앱 한정).
            Button("3D 뷰 검사…") { model.openViewInspector() }
                .keyboardShortcut("i", modifiers: [.command, .option, .shift])
                .disabled(!model.canOpenViewInspector)
            Divider()
            Button("GestureLab 설치·실행") { model.installLab() }
            Button("기기 추가…") { DeviceLibraryWindow.show() }
                .keyboardShortcut("n", modifiers: [.command, .shift])
            Button("기기 목록 새로고침") { model.reloadDevices() }
                .keyboardShortcut("r", modifiers: [.command])
        }
    }
}

// MARK: - Main window

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var themes: ThemeStore
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        ScreenArea()
            .inspector(isPresented: $model.inspectorShown) {
                Inspector()
                    .inspectorColumnWidth(min: 340, ideal: 380, max: 480)
            }
            .toolbar { MainToolbar() }
            .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
            .navigationTitle(model.selectedDevice?.name ?? "GestureHub")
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
                // --open-settings [general|theme|advanced]로 설정 창을 연다.
                let args = ProcessInfo.processInfo.arguments
                if let i = args.firstIndex(of: "--open-settings") {
                    let next = i + 1 < args.count ? args[i + 1] : ""
                    let tab = SettingsTab(rawValue: next) ?? .theme
                    UserDefaults.standard.set(tab.rawValue, forKey: SettingsTab.storageKey)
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

    var body: some ToolbarContent {
        // 앞쪽: 조작할 기기(Xcode의 실행 대상 선택과 같은 자리)
        ToolbarItem(placement: .navigation) {
            DevicePicker()
        }

        ToolbarSpacer(.flexible)

        // 뒤쪽 첫 그룹: 실행 제어
        ToolbarItemGroup {
            if model.isRunning {
                Button("멈추기", systemImage: "stop.fill", role: .destructive) { model.stop() }
                    .help("실행 중인 제스처·시나리오 멈추기 (⌘.)")
            }
            Button(model.isRecording ? "녹화 멈추기" : "녹화",
                   systemImage: model.isRecording ? "stop.circle.fill" : "record.circle") {
                model.toggleRecording()
            }
            .symbolRenderingMode(model.isRecording ? .multicolor : .monochrome)
            .help("직접 조작을 녹화해 시나리오로 저장 (⇧⌘R)")
            .disabled(model.controller == nil)
        }

        ToolbarSpacer(.fixed)

        // 뒤쪽 둘째 그룹: 보기
        ToolbarItemGroup {
            Toggle("기기 프레임", systemImage: "iphone.gen3", isOn: $model.showFrame)
                .help("기기 프레임 보기 (⇧⌘F)")
            Toggle("손가락 표시", systemImage: "hand.point.up.braille", isOn: $model.showTouches)
                .help("손가락 위치와 궤적 표시 (⇧⌘T)")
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
            if !model.leasesByDevice.isEmpty {
                Section("에이전트 사용 현황") {
                    ForEach(model.leasesByDevice.values.sorted { $0.acquiredAt < $1.acquiredAt }) { lease in
                        let name = model.devices.first { $0.udid == lease.udid }?.name ?? lease.udid
                        Menu("\(name)  ·  \(lease.owner)") {
                            if let purpose = lease.purpose { Text(purpose) }
                            Text("남은 시간 \(Int(max(0, lease.remaining)) / 60)분")
                            Button("임대 강제로 풀기", role: .destructive) { model.forceRelease(lease.udid) }
                        }
                    }
                }
            }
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
                Image(systemName: deviceSymbol(model.selectedDevice?.productFamily ?? "iPhone"))
                    .foregroundStyle(theme.accent)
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
                ScreenView(model: model)
                if model.family != .tv && model.family != .vision {
                    HStack {
                        ToolPalette()
                        Spacer()
                    }
                    .padding(.leading, 16)
                }
                VStack(spacing: 10) {
                    ZStack(alignment: .topTrailing) {
                        HStack {
                            Spacer()
                            if let lease = model.agentLease {
                                AgentLeaseBanner(lease: lease)
                                    .transition(.opacity)
                            } else if let notice = model.incomingHandoff {
                                IncomingHandoffBanner(notice: notice)
                                    .id(notice.id)
                                    .transition(.opacity)
                            } else if model.family != .tv && model.family != .vision {
                                HintPill(live: model.live)
                            }
                            Spacer()
                        }
                        HStack(spacing: 8) {
                            if model.isRecording { RecordingBadge() }
                            CoordinateChip(live: model.live)
                        }
                    }
                    Spacer()
                    DeviceControlBar()
                }
                .padding(16)
                .animation(reduceMotion ? nil : .snappy, value: model.agentLease?.token)
                .animation(reduceMotion ? nil : .snappy, value: model.incomingHandoff?.id)
            } else {
                EmptyDeviceView()
            }
            VStack {
                if let toast = model.toast {
                    ToastView(toast: toast)
                        .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                        .padding(.top, 64)
                }
                Spacer()
            }
            .allowsHitTesting(false)
        }
    }
}

struct CanvasBackground: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.theme) private var theme
    @Environment(\.themeTranslucency) private var translucency

    var body: some View {
        ZStack {
            // 창 뒤 비침이 켜져 있으면 캔버스 색을 덜 칠해 뒤 재질이 보이게 한다. 색은 남겨 테마 느낌과 글자 대비를 지킨다.
            theme.canvas.opacity(1 - 0.62 * translucency)
            // 점 격자: 화면 밖이 작업 공간처럼 보이게 한다.
            Canvas { context, size in
                let spacing: CGFloat = 22
                let dot = Path(ellipseIn: CGRect(x: 0, y: 0, width: 1.6, height: 1.6))
                var y: CGFloat = 11
                while y < size.height {
                    var x: CGFloat = 11
                    while x < size.width {
                        context.fill(dot.offsetBy(dx: x, dy: y), with: .color(.primary.opacity(scheme == .dark ? 0.10 : 0.09)))
                        x += spacing
                    }
                    y += spacing
                }
            }
            // 가운데 은은한 빛. 내장 테마는 macOS 강조색으로 낸다.
            RadialGradient(colors: [glow, glow.opacity(0)], center: .center, startRadius: 60, endRadius: 620)
        }
        .ignoresSafeArea()
    }

    private var glow: Color {
        theme.followsSystemAccent ? theme.accent.opacity(scheme == .dark ? 0.14 : 0.08) : theme.canvasGlow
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
            HStack(spacing: 8) {
                Image(systemName: live.touches.isEmpty ? model.pointerMode.symbol : "hand.tap.fill")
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

struct DeviceControlBar: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(spacing: 2) {
            switch model.family {
            case .watch:
                barButton("digitalcrown.horizontal.press.fill", String(localized: "크라운 누르기"), "⇧⌘H") { model.control(.crownPress(hold: 0.1)) }
                barButton("arrow.up", String(localized: "크라운 위로"), String(localized: "스크롤")) { model.control(.crown(steps: 3)) }
                barButton("arrow.down", String(localized: "크라운 아래로"), String(localized: "스크롤")) { model.control(.crown(steps: -3)) }
                barButton("button.vertical.right.press.fill", String(localized: "사이드 버튼"), "") { model.control(.sideButton(hold: 0.1)) }
            case .tv:
                barButton("tv", String(localized: "TV(홈)"), "⇧⌘H") { model.control(.remote(.home)) }
                barButton("chevron.backward.circle", String(localized: "뒤로(메뉴)"), "Esc") { model.control(.remote(.back)) }
                barButton("playpause.fill", String(localized: "재생/일시정지"), "Space") { model.control(.remote(.playPause)) }
            case .vision:
                barButton("digitalcrown.horizontal.press.fill", String(localized: "크라운 누르기(홈)"), "⇧⌘H") { model.control(.crownPress(hold: 0.1)) }
                barButton("minus.circle", String(localized: "몰입 줄이기"), String(localized: "스크롤")) { model.control(.crown(steps: -3)) }
                barButton("plus.circle", String(localized: "몰입 늘리기"), String(localized: "스크롤")) { model.control(.crown(steps: 3)) }
            default:
                if model.isFoldable {
                    // 접는 기기: 접힘 상태와 힌지 각도를 같은 조작 바 맨 앞에 둔다.
                    FoldControls()
                    divider
                }
                barButton("house.fill", String(localized: "홈"), "⇧⌘H") { model.press(.home) }
                barButton("lock.fill", String(localized: "잠금"), "⌘L") { model.press(.lock) }
                barButton("speaker.minus.fill", String(localized: "볼륨 낮추기"), "⇧⌘↓") { model.press(.volumeDown) }
                barButton("speaker.plus.fill", String(localized: "볼륨 높이기"), "⇧⌘↑") { model.press(.volumeUp) }
                divider
                barButton("rotate.left", String(localized: "왼쪽으로 돌리기"), "⌘←") { model.rotateDevice(clockwise: false) }
                barButton("rotate.right", String(localized: "오른쪽으로 돌리기"), "⌘→") { model.rotateDevice(clockwise: true) }
                barButton("iphone.radiowaves.left.and.right", String(localized: "흔들기"), "⌃⌘Z") { model.run(.shake) }
                divider
                barButton("keyboard", String(localized: "화면 키보드 보이기·숨기기"), "⌘K") { model.toggleSoftwareKeyboard() }
            }
            divider
            barButton("camera", String(localized: "스크린샷 저장(데스크톱)"), "⌘S") { model.saveScreenshot() }
        }
        .font(.system(size: 14, weight: .medium))
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .glassPanel()
        .disabled(model.isRunning)
    }

    private var divider: some View {
        Divider().frame(height: 18).padding(.horizontal, 5)
    }

    private func barButton(_ symbol: String, _ title: String, _ shortcut: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .frame(width: 32, height: 28)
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

// MARK: - Settings

/// 앱 화면 언어 고르기. macOS의 앱별 언어 설정(AppleLanguages)을 이 앱 도메인에만 쓴다.
struct AppLanguageSection: View {
    static let languages: [(code: String, name: String)] = [
        ("en", "English"), ("ko", "한국어"), ("ja", "日本語"), ("zh-Hans", "简体中文"), ("zh-Hant", "繁體中文"),
        ("ar", "العربية"), ("de", "Deutsch"), ("fr", "Français"), ("es", "Español"), ("it", "Italiano"),
        ("pt", "Português"), ("nl", "Nederlands"), ("pl", "Polski"), ("ru", "Русский"), ("uk", "Українська"),
        ("sv", "Svenska"),
    ]
    private static func saved() -> String {
        let domain = UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "") ?? [:]
        return (domain["AppleLanguages"] as? [String])?.first ?? ""
    }
    private static let atLaunch = saved()
    @State private var selection = AppLanguageSection.saved()

    var body: some View {
        Section("언어") {
            Picker("앱 언어", selection: $selection) {
                Text("시스템 설정 따르기").tag("")
                Divider()
                ForEach(Self.languages, id: \.code) { Text(verbatim: $0.name).tag($0.code) }
            }
            .onChange(of: selection) { _, code in
                if code.isEmpty {
                    UserDefaults.standard.removeObject(forKey: "AppleLanguages")
                } else {
                    UserDefaults.standard.set([code], forKey: "AppleLanguages")
                }
            }
            if selection != Self.atLaunch {
                LabeledContent {
                    Button("지금 다시 열기") { Self.relaunch() }
                } label: {
                    Text("GestureHub를 다시 열면 바뀐 언어가 적용됩니다.")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    static func relaunch() {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", Bundle.main.bundlePath]
        try? task.run()
        NSApp.terminate(nil)
    }
}

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @AppStorage(SettingsTab.storageKey) private var tab = SettingsTab.general.rawValue

    var body: some View {
        TabView(selection: $tab) {
            Tab("일반", systemImage: "gearshape", value: SettingsTab.general.rawValue) {
            Form {
                AppLanguageSection()
                Section("화면") {
                    Toggle("기기 프레임 보기", isOn: $model.showFrame)
                    Toggle("닿은 손가락 표시", isOn: $model.showTouches)
                    Toggle("손가락 뒤에 짧은 꼬리 표시", isOn: $model.showTrails)
                        .disabled(!model.showTouches)
                    Toggle("앱 방향에 맞춰 미러 자동 회전", isOn: $model.autoRotate)
                }
                Section("직접 조작") {
                    LabeledContent("여러 손가락 간격") {
                        HStack {
                            Slider(value: $model.directSpacing, in: 0.04...0.3)
                            Text(String(format: "%.2f", model.directSpacing)).monospacedDigit().frame(width: 40)
                        }
                    }
                    Toggle("가장자리에서 시작하면 시스템 제스처로 보내기", isOn: $model.edgeGestures)
                    Text("홈 인디케이터 스와이프, 알림 센터처럼 가장자리에서 시작하는 시스템 제스처가 동작합니다. 드래그할 때 ⌃를 누르면 이번만 끕니다.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Toggle("화면을 클릭한 뒤 맥 키보드 입력을 기기로 보내기", isOn: $model.forwardKeyboard)
                }
            }
            .formStyle(.grouped)
            .frame(width: 560, height: 520)
            }

            Tab("테마", systemImage: "paintpalette", value: SettingsTab.theme.rawValue) {
                ThemeSettingsPane()
                    .frame(width: 660, height: 640)
            }

            Tab("고급", systemImage: "wrench.and.screwdriver", value: SettingsTab.advanced.rawValue) {
            Form {
                Section("Xcode") {
                    LabeledContent("Developer 디렉터리", value: model.developerDir)
                    LabeledContent("기기 프레임 위치", value: "/Library/Developer/DeviceKit/Chrome")
                }
                Section("명령줄 도구") {
                    Text("앱 번들 안의 gesturectl로 같은 제스처를 스크립트에서 보낼 수 있습니다.")
                    Text("GestureHub.app/Contents/MacOS/gesturectl --help")
                        .font(.body.monospaced())
                        .textSelection(.enabled)
                }
            }
            .formStyle(.grouped)
            .frame(width: 560, height: 520)
            }
        }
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
