import SwiftUI
import AppKit
import BrowserPanel
import GestureKit
import MacPanel
import SimulatorPanel

@main
struct GestureHubApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var coordinator = WorkspaceCoordinator.shared
    @StateObject private var themes = ThemeStore.shared
    private let launchKind = WindowKind.first(arguments: ProcessInfo.processInfo.arguments)
    private let restoresWindows = WindowKind.restores(arguments: ProcessInfo.processInfo.arguments)

    var body: some Scene {
        WindowGroup("GestureHub", id: WindowKind.simulator.sceneID, for: String.self) { $udid in
            SimulatorWindowRoot(initialUDID: udid, coordinator: coordinator, themes: themes)
                .themed(themes.current, translucency: themes.translucency, window: .paintsItself)
                .frame(minWidth: 460, minHeight: 520)
        } defaultValue: {
            ""
        }
        .defaultSize(width: 1280, height: 900)
        .defaultLaunchBehavior(launchKind == .simulator ? .presented : .suppressed)
        .restorationBehavior(restoresWindows ? .automatic : .disabled)
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands { AppCommands(coordinator: coordinator, themes: themes) }

        Window("Mac", id: WindowKind.mac.sceneID) {
            MacWindowRoot(coordinator: coordinator, themes: themes)
                .themed(themes.current, translucency: themes.translucency, window: .plain)
                .frame(minWidth: 420, minHeight: 420)
        }
        .defaultSize(width: 480, height: 680)
        .defaultLaunchBehavior(launchKind == .mac ? .presented : .suppressed)
        .restorationBehavior(restoresWindows ? .automatic : .disabled)

        WindowGroup("브라우저", id: WindowKind.browser.sceneID, for: String.self) { $place in
            BrowserWindowRoot(place: $place, coordinator: coordinator, themes: themes)
                .themed(themes.current, translucency: themes.translucency, window: .plain)
                .frame(minWidth: 620, minHeight: 420)
        } defaultValue: {
            ""
        }
        .defaultSize(width: 1080, height: 720)
        .defaultLaunchBehavior(launchKind == .browser ? .presented : .suppressed)
        .restorationBehavior(restoresWindows ? .automatic : .disabled)

        MenuBarExtra {
            GestureHubMenuBarMenu(coordinator: coordinator, mac: coordinator.mac, browser: coordinator.browser.panel,
                                  realDevices: coordinator.realDevices)
        } label: {
            GestureHubMenuBarLabel(coordinator: coordinator, mac: coordinator.mac, browser: coordinator.browser.panel,
                                   realDevices: coordinator.realDevices)
        }
        .menuBarExtraStyle(.menu)

        Settings {
            SettingsView()
                .environmentObject(coordinator)
                .environmentObject(themes)
                .themed(themes.current, translucency: themes.translucency)
        }
    }
}

private struct SimulatorWindowRoot: View {
    @ObservedObject var coordinator: WorkspaceCoordinator
    @ObservedObject var themes: ThemeStore
    @StateObject private var model: AppModel
    @State private var windowID = UUID()
    @Environment(\.openWindow) private var openWindow

    init(initialUDID: String, coordinator: WorkspaceCoordinator, themes: ThemeStore) {
        self.coordinator = coordinator
        self.themes = themes
        _model = StateObject(wrappedValue: AppModel(initialUDID: initialUDID, windows: coordinator))
    }

    var body: some View {
        ContentView { coordinator.selectedSettingsTab = $0 }
            .environmentObject(model)
            .environmentObject(themes)
            .focusedSceneObject(model)
            .background(WindowAccessor(
                kind: .simulator,
                windowID: windowID,
                title: model.windowTitle,
                coordinator: coordinator,
                model: model
            ))
            .onAppear { coordinator.use(openWindow) }
            .task { _ = LocalizationSnapshot.runIfRequested(model: model) }
    }
}

private struct MacWindowRoot: View {
    let coordinator: WorkspaceCoordinator
    @ObservedObject var themes: ThemeStore
    @State private var windowID = UUID()
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        MacPanelView(model: coordinator.mac, permissions: coordinator.permissions,
                     style: MacPanelStyle(success: themes.current.success, danger: themes.current.danger),
                     openPermissions: coordinator.openPermissions)
            .background(WindowAccessor(kind: .mac, windowID: windowID, title: "Mac", coordinator: coordinator, model: nil))
            .onAppear {
                coordinator.use(openWindow)
                coordinator.use(openSettings)
            }
    }
}

private struct BrowserWindowRoot: View {
    /// `BrowserPlace`의 글자. 비어 있으면 아직 고르지 않았다.
    @Binding var place: String
    let coordinator: WorkspaceCoordinator
    @ObservedObject var themes: ThemeStore
    @State private var windowID = UUID()
    @Environment(\.openWindow) private var openWindow

    private var chosen: Binding<BrowserPlace?> {
        Binding(get: { BrowserPlace(place) }, set: { place = $0?.value ?? "" })
    }

    var body: some View {
        BrowserPanelView(windows: coordinator.browser, window: windowID, place: chosen,
                         style: BrowserPanelStyle(success: themes.current.success, danger: themes.current.danger))
            .background(WindowAccessor(kind: .browser, windowID: windowID,
                                       title: chosen.wrappedValue?.title ?? String(localized: "브라우저"),
                                       coordinator: coordinator, model: nil,
                                       onClose: { [browser = coordinator.browser, windowID] in browser.windowClosed(windowID) }))
            .onAppear { coordinator.use(openWindow) }
    }
}

private struct WindowAccessor: NSViewRepresentable {
    let kind: WindowKind
    let windowID: UUID
    let title: String
    let coordinator: WorkspaceCoordinator
    /// 시뮬레이터 창에만 있다.
    let model: AppModel?
    /// 창마다 값이 있는 종류에만 있다. 창이 닫히면 한 번 부른다.
    var onClose: (@MainActor () -> Void)?

    func makeCoordinator() -> Helper { Helper() }

    func makeNSView(context: Context) -> AccessorView {
        let view = AccessorView()
        connect(view, helper: context.coordinator)
        return view
    }

    private func connect(_ view: AccessorView, helper: Helper) {
        view.onWindowChange = { [weak coordinator, weak model] window in
            MainActor.assumeIsolated {
                guard let coordinator, kind != .simulator || model != nil else { return }
                helper.onClose = onClose
                helper.attach(window: window, title: title, kind: kind, windowID: windowID, coordinator: coordinator, model: model)
            }
        }
    }

    func updateNSView(_ nsView: AccessorView, context: Context) {
        connect(nsView, helper: context.coordinator)
        if let window = nsView.window, window.title != title {
            window.title = title
        }
    }

    final class AccessorView: NSView {
        var onWindowChange: ((NSWindow?) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onWindowChange?(window)
        }
    }

    @MainActor
    final class Helper {
        private weak var attachedWindow: NSWindow?
        var onClose: (@MainActor () -> Void)?
        private nonisolated(unsafe) var closeObserver: NSObjectProtocol?
        private nonisolated(unsafe) var unregisterClosure: (@MainActor () -> Void)?

        func attach(window: NSWindow?, title: String, kind: WindowKind, windowID: UUID,
                    coordinator: WorkspaceCoordinator, model: AppModel?) {
            guard window !== attachedWindow else { return }
            if let closeObserver {
                NotificationCenter.default.removeObserver(closeObserver)
                self.closeObserver = nil
            }
            if attachedWindow != nil, let closure = unregisterClosure {
                unregisterClosure = nil
                closure()
            }
            attachedWindow = window
            guard let window else { return }
            window.title = title
            coordinator.registerWindow(kind: kind, id: windowID, window: window, model: model)
            unregisterClosure = { [weak coordinator, weak model, onClose] in
                coordinator?.unregisterWindow(kind: kind, id: windowID)
                model?.close()
                onClose?()
            }
            // 하나뿐인 종류의 창은 닫은 뒤 같은 창으로 다시 열릴 수 있다. 조정자는 보이는지로 센다.
            guard model != nil || onClose != nil else { return }
            closeObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.handleClose()
                }
            }
        }

        private func handleClose() {
            if let closeObserver {
                NotificationCenter.default.removeObserver(closeObserver)
                self.closeObserver = nil
            }
            if let closure = unregisterClosure {
                unregisterClosure = nil
                closure()
            }
            attachedWindow = nil
        }

        deinit {
            if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) }
            if let closure = unregisterClosure {
                Task { @MainActor in closure() }
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var route = LaunchRoute()
    var openPermissions: @MainActor () -> Void = { WorkspaceCoordinator.shared.openPermissions() }
    var openLastUsed: @MainActor () -> Void = {
        WorkspaceCoordinator.shared.openWindow(WorkspaceCoordinator.shared.lastUsedKind)
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        // 검사용: --validate-themes <폴더>로 테마 파일을 앱과 같은 규칙으로 검사하고 끝낸다.
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "--validate-themes"), i + 1 < args.count {
            exit(ThemeFile.validateFolder(URL(fileURLWithPath: args[i + 1])) ? 0 : 1)
        }
        // "탭으로 열기: 항상"이어도 종류가 다른 창을 한 창에 묶지 않는다.
        NSWindow.allowsAutomaticWindowTabbing = false
        // SwiftUI AttributeGraph가 초기 창(@StateObject)을 그리기 전에 시뮬레이터 허브를 미리 초기화해
        // 그래프 갱신 도중의 RunLoop/퍼블리셔 재진입을 원천 차단한다.
        WorkspaceCoordinator.shared.start()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        HubLaunch.start()
        let start = route.launch(arguments: ProcessInfo.processInfo.arguments)
        if start == .menuBar {
            NSApp.setActivationPolicy(.accessory)
            // A client of an earlier version starts the app hidden, and no panel for the person would show.
            if NSApp.isHidden { NSApp.unhideWithoutActivation() }
        } else {
            // swift run 처럼 번들 없이 실행해도 일반 앱처럼 Dock·메뉴바에 나오게 한다.
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
        }
        ThemeStore.shared.applyAppearance()
        WorkspaceCoordinator.shared.start()
        switch start {
        case .menuBar: break
        case .permissions: openPermissions()
        case .windows:
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                if WorkspaceCoordinator.shared.openWindowCount == 0,
                   let kind = WindowKind.first(arguments: ProcessInfo.processInfo.arguments) {
                    WorkspaceCoordinator.shared.openWindow(kind)
                }
            }
        }
    }

    /// Finder에서 테마 파일(.ghtheme)을 열거나 `open -a GestureHub 파일`로 넘기면 가져온다.
    func application(_ application: NSApplication, open urls: [URL]) {
        let files = urls.filter { $0.isFileURL && ThemeFile.fileExtensions.contains($0.pathExtension.lowercased()) }
        guard !files.isEmpty else { return }
        RunLoop.main.perform { MainActor.assumeIsolated { ThemeStore.shared.importFiles(files) } }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        HubLaunch.shouldTerminate()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // 권한을 초기화한 도우미의 `open`이 이미 도는 앱에 닿으면 인수 없이 이리로 온다.
        if route.reopensPermissions() {
            openPermissions()
            return false
        }
        guard !flag else { return true }
        // true를 돌려주면 SwiftUI가 시뮬레이터 창을 하나 더 연다.
        openLastUsed()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        LeaseStore.shared.releaseAll(pid: getpid())
    }
}

// MARK: - Menus

struct AppCommands: Commands {
    @FocusedObject private var model: AppModel?
    @ObservedObject var coordinator: WorkspaceCoordinator
    @ObservedObject var themes: ThemeStore
    @Environment(\.openWindow) private var openWindow

    private func binding<T>(_ keyPath: ReferenceWritableKeyPath<AppModel, T>, fallback: T) -> Binding<T> {
        Binding(
            get: { model?[keyPath: keyPath] ?? fallback },
            set: { model?[keyPath: keyPath] = $0 }
        )
    }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("새 시뮬레이터 창") {
                coordinator.use(openWindow)
                coordinator.openSimulatorWindow(udid: nil, activate: true)
            }
            .keyboardShortcut("n", modifiers: [.command])

            Button("부팅된 기기 모두 열기") {
                coordinator.use(openWindow)
                coordinator.openAllBootedWindows()
            }
            .keyboardShortcut("n", modifiers: [.command, .option])
        }
        CommandGroup(before: .windowList) {
            WindowKindCommands(kind: coordinator.lastUsedKind, coordinator: coordinator, tileShortcut: true)
            Divider()
        }
        CommandGroup(replacing: .help) {
            Button("GestureHub 조작 방법") { model?.showHelp = true }
                .keyboardShortcut("/", modifiers: [.command])
                .disabled(model == nil)
        }
        CommandGroup(after: .sidebar) {
            Button(model?.sidebarShown == true ? "사이드바 가리기" : "사이드바 보기") { model?.sidebarShown.toggle() }
                .keyboardShortcut("s", modifiers: [.command, .control])
                .disabled(model == nil)
            Button(model?.inspectorShown == true ? "인스펙터 가리기" : "인스펙터 보기") { model?.inspectorShown.toggle() }
                .keyboardShortcut("i", modifiers: [.command, .option])
                .disabled(model == nil)
            Divider()
            Toggle("기기 프레임 보기", isOn: binding(\.showFrame, fallback: true))
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .disabled(model == nil)
            Toggle("손가락 위치 표시", isOn: binding(\.showTouches, fallback: true))
                .keyboardShortcut("t", modifiers: [.command, .shift])
                .disabled(model == nil)
            Toggle("앱 방향에 맞춰 미러 자동 회전", isOn: binding(\.autoRotate, fallback: true))
                .disabled(model == nil)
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
                ThemeSettingsMenuButton { coordinator.selectedSettingsTab = $0 }
            }
            Menu("투명도") {
                Picker("사이드바 · 창 뒤 비침", selection: $themes.translucencyChoice) {
                    ForEach(ThemeStore.TranslucencyChoice.allCases) { choice in
                        Text(choice.label).tag(choice)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
            Divider()
        }
        CommandMenu("조작") {
            Picker("도구", selection: binding(\.pointerMode, fallback: .touch)) {
                ForEach(PointerMode.allCases) { mode in
                    Text(mode.label).tag(mode)
                }
            }
            .pickerStyle(.inline)
            .disabled(model == nil)
            Divider()
            if let model, model.hasTrackpadModes {
                Menu("트랙패드") { TrackpadModePicker(model: model) }
                Button(model.trackpadMode == .focus ? "트랙패드 포커스 끄기" : "트랙패드 포커스 켜기") {
                    if model.trackpadMode == .focus { model.exitTrackpadFocus() }
                    else { model.setTrackpadMode(.focus) }
                }
                .keyboardShortcut("t", modifiers: [.command, .option, .shift])
                .disabled(model.agentLease != nil || model.isRunning)
                Divider()
            }
            Picker("드래그할 때 손가락 수", selection: binding(\.directFingers, fallback: 1)) {
                ForEach(1...5, id: \.self) { n in
                    Text("\(n)개").tag(n).keyboardShortcut(KeyEquivalent(Character("\(n)")), modifiers: [.command])
                }
            }
            .disabled(model == nil)
            Divider()
            Button("고정 손가락 모두 지우기") { model?.clearPins() }
                .keyboardShortcut(.delete, modifiers: [.command])
                .disabled(model?.pins.isEmpty ?? true)
            Divider()
            Button(model?.isRecording == true ? "녹화 멈추기" : "직접 조작 녹화") { model?.toggleRecording() }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(model == nil)
        }
        CommandMenu("제스처") {
            Button("선택한 제스처 실행") { model?.runGesture() }
                .keyboardShortcut(.return, modifiers: [.command])
                .disabled(model?.controller == nil || model?.isRunning == true)
            Button("멈추기") { model?.stop() }
                .keyboardShortcut(".", modifiers: [.command])
                .disabled(model?.isRunning != true)
            Divider()
            Button("시나리오에 추가") { model?.addCurrentGestureToScenario() }
                .keyboardShortcut("d", modifiers: [.command])
                .disabled(model == nil)
        }
        CommandMenu("기기") {
            Button("홈") { model?.press(.home) }
                .keyboardShortcut("h", modifiers: [.command, .shift])
                .disabled(model == nil)
            Button("잠금") { model?.press(.lock) }
                .keyboardShortcut("l", modifiers: [.command])
                .disabled(model == nil)
            Button("볼륨 높이기") { model?.press(.volumeUp) }
                .keyboardShortcut(.upArrow, modifiers: [.command, .shift])
                .disabled(model == nil)
            Button("볼륨 낮추기") { model?.press(.volumeDown) }
                .keyboardShortcut(.downArrow, modifiers: [.command, .shift])
                .disabled(model == nil)
            Button("흔들기") { model?.run(.shake) }
                .keyboardShortcut("z", modifiers: [.command, .control])
                .disabled(model == nil)
            Divider()
            Button("화면 키보드 보이기·숨기기") { model?.toggleSoftwareKeyboard() }
                .keyboardShortcut("k", modifiers: [.command])
                .disabled(model == nil)
            Button(model?.hardwareKeyboard == true ? "화면 키보드로 입력" : "Mac 키보드로 입력") {
                if let model { model.setHardwareKeyboard(!model.hardwareKeyboard) }
            }
            .keyboardShortcut("k", modifiers: [.command, .shift])
            .disabled(model == nil)
            Menu("입력 언어") {
                ForEach((model?.deviceKeyboards ?? []).filter { !$0.isEmoji }) { k in
                    Button(k.label) { model?.setInputLanguage(k) }
                }
            }
            .disabled(model == nil)
            Divider()
            Button("왼쪽으로 돌리기") { model?.rotateDevice(clockwise: false) }
                .keyboardShortcut(.leftArrow, modifiers: [.command])
                .disabled(model == nil)
            Button("오른쪽으로 돌리기") { model?.rotateDevice(clockwise: true) }
                .keyboardShortcut(.rightArrow, modifiers: [.command])
                .disabled(model == nil)
            if model?.isFoldable == true {
                Menu("접기") {
                    ForEach(HingePosture.allCases) { posture in
                        Button(posture.label) { model?.setHinge(posture.position) }
                            .keyboardShortcut(posture.shortcut, modifiers: [.command, .control])
                    }
                }
                Button("3D 정면 복귀") { model?.reset3DFoldView() }
                    .keyboardShortcut("0", modifiers: [.command, .option])
                    .disabled(model?.fold3DEnabled != true)
            }
            Button("기본 상태로 되돌리기") { model?.resetDeviceToDefaultState() }
                .keyboardShortcut("0", modifiers: [.command])
                .disabled(model?.controller == nil)
            Divider()
            Button("스크린샷 저장") { model?.saveScreenshot() }
                .keyboardShortcut("s", modifiers: [.command])
                .disabled(model == nil)
            Button("스크린샷 다른 이름으로 저장…") { model?.saveScreenshotAs() }
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .disabled(model == nil)
            Button("스크린샷 복사") { model?.copyScreenshot() }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(model == nil)
            Divider()
            // 창만 연다. 캡처·편집·복원은 검사 창의 버튼으로만 시작한다(디버그 서명된 앱 한정).
            Button("3D 뷰 검사…") { model?.openViewInspector() }
                .keyboardShortcut("i", modifiers: [.command, .option, .shift])
                .disabled(model?.canOpenViewInspector != true)
            Divider()
            Button("GestureLab 설치·실행") { model?.installLab() }
                .disabled(model == nil)
            Button("기기 추가…") { DeviceLibraryWindow.show() }
                .keyboardShortcut("n", modifiers: [.command, .shift])
            Button("기기 목록 새로고침") {
                model?.reloadDevices()
                coordinator.handleDeviceLibraryChange()
            }
            .keyboardShortcut("r", modifiers: [.command])
        }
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
        let reopen = #"""
        n=0
        while kill -0 "$1" 2>/dev/null && [ "$n" -lt 100 ]; do
            sleep 0.1
            n=$((n+1))
        done
        /usr/bin/open "$0"
        """#
        task.arguments = ["-c", reopen, Bundle.main.bundlePath, String(getpid())]
        try? task.run()
        RunLoop.main.perform { MainActor.assumeIsolated { NSApp.terminate(nil) } }
    }
}

struct SettingsView: View {
    @EnvironmentObject var coordinator: WorkspaceCoordinator
    @EnvironmentObject private var themes: ThemeStore
    @AppStorage("showFrame") private var showFrame = true
    @AppStorage("showTouches") private var showTouches = true
    @AppStorage("showTrails") private var showTrails = true
    @AppStorage("autoRotate") private var autoRotate = true
    @AppStorage("directSpacing") private var directSpacing = 0.12
    @AppStorage("edgeGestures") private var edgeGestures = true
    @AppStorage("forwardKeyboard") private var forwardKeyboard = true

    var body: some View {
        TabView(selection: $coordinator.selectedSettingsTab) {
            Tab("일반", systemImage: "gearshape", value: SettingsTab.general) {
            Form {
                AppLanguageSection()
                Section("에이전트 협조") {
                    Toggle("에이전트 임대 시 시뮬레이터 창 자동 열기", isOn: $coordinator.autoOpenOnAgentLease)
                    Text("꺼 두면 에이전트가 작업할 때 메뉴바 아이콘으로만 상주하며, 필요할 때 메뉴바에서 창을 열 수 있습니다.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Section("화면") {
                    Toggle("기기 프레임 보기", isOn: $showFrame)
                    Toggle("닿은 손가락 표시", isOn: $showTouches)
                    Toggle("손가락 뒤에 짧은 꼬리 표시", isOn: $showTrails)
                        .disabled(!showTouches)
                    Toggle("앱 방향에 맞춰 미러 자동 회전", isOn: $autoRotate)
                }
                Section("직접 조작") {
                    LabeledContent("여러 손가락 간격") {
                        HStack {
                            Slider(value: $directSpacing, in: 0.04...0.3)
                            Text(String(format: "%.2f", directSpacing)).monospacedDigit().frame(width: 40)
                        }
                    }
                    Toggle("가장자리에서 시작하면 시스템 제스처로 보내기", isOn: $edgeGestures)
                    Text("홈 인디케이터 스와이프, 알림 센터처럼 가장자리에서 시작하는 시스템 제스처가 동작합니다. 드래그할 때 ⌃를 누르면 이번만 끕니다.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Toggle("화면을 클릭한 뒤 맥 키보드 입력을 기기로 보내기", isOn: $forwardKeyboard)
                }
            }
            .formStyle(.grouped)
            .frame(width: 560, height: 560)
            }

            Tab(PermissionsText.title, systemImage: "hand.raised", value: SettingsTab.permissions) {
                PermissionsView(model: coordinator.permissions,
                                style: MacPanelStyle(success: themes.current.success, danger: themes.current.danger))
                    .frame(width: 600, height: 680)
            }

            Tab("테마", systemImage: "paintpalette", value: SettingsTab.theme) {
                ThemeSettingsPane()
                    .frame(width: 660, height: 640)
            }

            Tab("고급", systemImage: "wrench.and.screwdriver", value: SettingsTab.advanced) {
            Form {
                Section("Xcode") {
                    LabeledContent("Developer 디렉터리", value: coordinator.developerDir)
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
