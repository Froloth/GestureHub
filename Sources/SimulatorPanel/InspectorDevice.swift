import SwiftUI
import GestureKit

// MARK: - 기기 탭

struct DevicePanel: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ScrollViewReader { proxy in
            Form {
                InspectorDiagnosticsSections()
                switch model.family {
                case .watch: WatchControlsSection()
                case .tv: TVRemoteSection()
                case .vision: VisionControlsSection().id("vision")
                default:
                    HardwareButtonsSection()
                    SystemGesturesSection()
                }
                if model.family == .phone || model.family == .pad || model.uiSupport != DeviceUISettings() {
                    EnvironmentSection()
                }
                KeyboardSection()
                    .id("keyboard")
                OpenURLSection()
                BudgetSection(budget: model.budget)
                ActivityLogSection()
            }
            .formStyle(.grouped)
            .disabled(model.controller == nil)
            .onAppear {
                // 화면 확인용: --inspector-section keyboard(또는 vision) 로 그 구역까지 스크롤해 연다.
                let args = ProcessInfo.processInfo.arguments
                if let i = args.firstIndex(of: "--inspector-section"), i + 1 < args.count {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { proxy.scrollTo(args[i + 1], anchor: .top) }
                }
            }
        }
    }
}

/// "길게 누르기 (1.5초)" 토글. 여러 섹션이 같은 모양으로 쓴다.
private struct LongPressToggle: View {
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            Text("길게 누르기")
            Text("버튼을 1.5초 동안 누릅니다")
        }
    }
}

private struct HardwareButtonsSection: View {
    @EnvironmentObject var model: AppModel
    @State private var longPress = false

    var body: some View {
        Section {
            InspectorTileGrid(columns: 3) {
                ForEach(HardwareButton.allCases) { button in
                    ActionTile(title: button.label, symbol: button.symbol, icon: button.lucideIcon) {
                        model.press(button, hold: longPress ? 1.5 : 0.1)
                    }
                }
                if model.family == .phone {
                    ActionTile(title: String(localized: "동작 버튼"), symbol: "button.horizontal.top.press", icon: "zap") { model.control(.actionButton(hold: longPress ? 1.5 : 0.1)) }
                    ActionTile(title: String(localized: "카메라 제어"), symbol: "camera.shutter.button", icon: "aperture") { model.control(.cameraControl) }
                }
            }
            LongPressToggle(isOn: $longPress)
        } header: {
            Text("하드웨어 버튼")
        } footer: {
            Text("길게 누르기를 켜면 Siri, 전원 메뉴처럼 오래 눌러야 하는 동작을 확인할 수 있습니다.")
        }
    }
}

private struct SystemGesturesSection: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Section("홈·시스템 제스처") {
            InspectorTileGrid(columns: 3) {
                ActionTile(title: String(localized: "홈으로"), symbol: "house", icon: "house") { edge(.bottom, distance: 0.6, duration: 0.25, at: 0.5) }
                ActionTile(title: String(localized: "앱 전환기"), symbol: "square.stack.3d.up", icon: "gallery-horizontal-end") { edge(.bottom, distance: 0.45, duration: 0.9, at: 0.5, holdAfter: 0.6) }
                ActionTile(title: String(localized: "알림 센터"), symbol: "bell", icon: "bell") { edge(.top, distance: 0.8, duration: 0.35, at: 0.3) }
                ActionTile(title: String(localized: "제어 센터"), symbol: "switch.2", icon: "sliders-horizontal") { edge(.top, distance: 0.8, duration: 0.35, at: 0.9) }
                ActionTile(title: String(localized: "뒤로 가기"), symbol: "chevron.backward", icon: "chevron-left") { edge(.left, distance: 0.7, duration: 0.3, at: 0.5) }
                ActionTile(title: "Spotlight", symbol: "magnifyingglass", icon: "search") {
                    var s = GestureSpec(kind: .swipe)
                    s.direction = .down
                    s.center = NPoint(0.5, 0.35)
                    s.distance = 0.5
                    s.duration = 0.3
                    s.easing = .linear
                    model.runGesture(s)
                }
            }
        }
    }

    private func edge(_ edge: ScreenEdge, distance: Double, duration: Double, at position: Double, holdAfter: Double = 0) {
        var s = GestureSpec(kind: .edgeSwipe)
        s.edge = edge
        s.distance = distance
        s.duration = duration
        s.holdAfter = holdAfter
        s.center = (edge == .top || edge == .bottom) ? NPoint(position, 0.5) : NPoint(0.5, position)
        model.runGesture(s)
    }
}

/// Apple Watch: 디지털 크라운, 사이드 버튼, 동작 버튼(Ultra).
private struct WatchControlsSection: View {
    @EnvironmentObject var model: AppModel
    @State private var steps = 3
    @State private var longPress = false

    var body: some View {
        Section {
            LabeledContent("크라운 돌리기") {
                ControlGroup {
                    Button("아래로", systemImage: "arrow.down") { model.control(.crown(steps: -Double(steps))) }
                    Button("위로", systemImage: "arrow.up") { model.control(.crown(steps: Double(steps))) }
                }
                .fixedSize()
            }
            StepperRow(title: "한 번에", value: $steps, range: 1...30, unit: .notches)
            InspectorTileGrid(columns: 3) {
                ActionTile(title: String(localized: "크라운 누르기"), symbol: "digitalcrown.horizontal.press", icon: "disc-3") { model.control(.crownPress(hold: longPress ? 1.5 : 0.1)) }
                ActionTile(title: String(localized: "사이드 버튼"), symbol: "button.vertical.right.press", icon: "power") { model.control(.sideButton(hold: longPress ? 1.5 : 0.1)) }
                ActionTile(title: String(localized: "동작 버튼"), symbol: "button.vertical.left.press", icon: "zap") { model.control(.actionButton(hold: longPress ? 1.5 : 0.1)) }
                ActionTile(title: String(localized: "더블 탭"), symbol: "hand.pinch") { model.control(.watchGesture(.doubleTap)) }
                ActionTile(title: String(localized: "손목 플릭"), symbol: "hand.wave") { model.control(.watchGesture(.wristFlick)) }
            }
            LongPressToggle(isOn: $longPress)
        } header: {
            Text("Apple Watch")
        } footer: {
            Text("화면 위에서 스크롤하면 크라운처럼 돌아갑니다. 동작 버튼은 Apple Watch Ultra에만 있습니다.")
        }
    }
}

/// Apple TV: Siri Remote. 방향 패드 모양으로 배치한다.
private struct TVRemoteSection: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.theme) private var theme

    var body: some View {
        Section {
            ZStack {
                Circle()
                    .fill(Color.primary.opacity(0.05))
                    .overlay(Circle().strokeBorder(theme.separator, lineWidth: 1))
                    .frame(width: 148, height: 148)
                VStack(spacing: 2) {
                    remote(.up)
                    HStack(spacing: 2) {
                        remote(.left)
                        Button { model.control(.remote(.select)) } label: {
                            Text("선택")
                                .font(.system(size: 12, weight: .semibold))
                                .frame(width: 52, height: 52)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.white)
                        .background(Circle().fill(theme.accent))
                        .contentShape(Circle())
                        .accessibilityLabel(Text("선택"))
                        remote(.right)
                    }
                    remote(.down)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            InspectorTileGrid(columns: 3) {
                ActionTile(title: String(localized: "뒤로"), symbol: RemoteButton.back.symbol, icon: RemoteButton.back.lucideIcon) { model.control(.remote(.back)) }
                ActionTile(title: String(localized: "재생/일시정지"), symbol: RemoteButton.playPause.symbol, icon: RemoteButton.playPause.lucideIcon) { model.control(.remote(.playPause)) }
                ActionTile(title: String(localized: "TV(홈)"), symbol: RemoteButton.home.symbol, icon: RemoteButton.home.lucideIcon) { model.control(.remote(.home)) }
            }
        } header: {
            Text("Siri Remote")
        } footer: {
            Text("화면을 클릭해 둔 상태에서는 Mac 키보드의 방향키·Return·Esc·Space도 리모컨처럼 동작합니다.")
        }
    }

    private func remote(_ button: RemoteButton) -> some View {
        Button { model.control(.remote(button)) } label: {
            AppIcon(name: button.lucideIcon, set: .lucide, fallback: button.symbol, size: 16)
                .frame(width: 40, height: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(button.label)
        .accessibilityLabel(Text(button.label))
    }
}

/// Apple Vision Pro: 디지털 크라운. 시선·핀치 입력이 생기면 이 섹션에 이어 붙인다.
struct VisionControlsSection: View {
    @EnvironmentObject var model: AppModel
    @State private var dragStyle: VisionDragStyle = .follow

    var body: some View {
        Section {
            InspectorTileGrid(columns: 3) {
                ActionTile(title: String(localized: "크라운 누르기"), symbol: "digitalcrown.horizontal.press", icon: "disc-3") { model.control(.crownPress(hold: 0.1)) }
                ActionTile(title: String(localized: "몰입 줄이기"), symbol: "minus.circle", icon: "circle-minus") { model.control(.crown(steps: -3)) }
                ActionTile(title: String(localized: "몰입 늘리기"), symbol: "plus.circle", icon: "circle-plus") { model.control(.crown(steps: 3)) }
            }
            if model.supportsVisionInput {
                LabeledContent("끌기 방식") {
                    Picker("끌기 방식", selection: $dragStyle) {
                        ForEach(VisionDragStyle.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
                .onChange(of: dragStyle) { _, style in model.visionDragStyle = style }
            }
        } header: {
            Text("Apple Vision Pro")
        } footer: {
            Text("클릭은 보고 집기, 드래그는 집어서 끌기, ⌥ 드래그는 양손 핀치(확대·회전), 스크롤은 디지털 크라운입니다. 창은 끌기 방식이 '창 따라가기'일 때, 목록은 '스크롤'일 때 커서를 잘 따라옵니다.")
        }
        .onAppear { dragStyle = model.visionDragStyle }

        if model.supportsVisionInput {
            Section {
                InspectorTileGrid(columns: 3) {
                    ActionTile(title: String(localized: "왼쪽 보기"), symbol: "arrow.turn.up.left") { model.visionTurnCamera(yaw: 15) }
                    ActionTile(title: String(localized: "앞으로"), symbol: "arrow.up") { model.visionMoveCamera(forward: 0.25) }
                    ActionTile(title: String(localized: "오른쪽 보기"), symbol: "arrow.turn.up.right") { model.visionTurnCamera(yaw: -15) }
                    ActionTile(title: String(localized: "왼쪽으로"), symbol: "arrow.left") { model.visionMoveCamera(right: -0.25) }
                    ActionTile(title: String(localized: "뒤쪽으로"), symbol: "arrow.down") { model.visionMoveCamera(forward: -0.25) }
                    ActionTile(title: String(localized: "오른쪽으로"), symbol: "arrow.right") { model.visionMoveCamera(right: 0.25) }
                    ActionTile(title: String(localized: "궤도 왼쪽"), symbol: "arrow.counterclockwise") { model.visionOrbitCamera(yaw: -15) }
                    ActionTile(title: String(localized: "처음으로"), symbol: "scope") { model.visionResetCamera() }
                    ActionTile(title: String(localized: "궤도 오른쪽"), symbol: "arrow.clockwise") { model.visionOrbitCamera(yaw: 15) }
                }
                LabeledContent("지금 시점") {
                    Text(model.visionCamera.summary)
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            } header: {
                Text("시점(머리)")
            } footer: {
                Text("⌘ 드래그로 앞쪽을 중심으로 돌아보고, ⌘⌥ 드래그로 시점을 옮깁니다. 이동은 25cm, 회전은 15°씩입니다.")
            }
        }
    }
}

/// 접는 기기(iPhone Duo) 힌지. 닫힘·반쯤 펼침·펼침과 각도.
private struct FoldSection: View {
    @EnvironmentObject var model: AppModel
    @State private var angle: Double = 180
    @State private var editing = false

    var body: some View {
        Section {
            LabeledContent("상태") {
                Picker("상태", selection: Binding(
                    get: { model.hingePosition.map { HingePosture(position: $0) } },
                    set: { if let p = $0 { model.setHinge(p.position); angle = p.position * 180 } })) {
                    ForEach(HingePosture.allCases) { Text($0.label).tag(Optional($0)) }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .fixedSize()
            }
            LabeledContent("각도") {
                HStack(spacing: 10) {
                    Slider(value: Binding(get: { angle }, set: { angle = ($0 / 5).rounded() * 5 }), in: 0...180) { isEditing in
                        editing = isEditing
                        if !isEditing { model.setHinge(angle / 180) }
                    }
                    .controlSize(.small)
                    .accessibilityLabel(Text("힌지 각도"))
                    InspectorValue(model.hingePosition == nil ? "—°" : "\(Int(angle))°")
                }
            }
            if let role = model.litDisplayRole {
                LabeledContent("켜진 화면", value: model.isMovingHinge ? String(localized: "바뀌는 중…") : role)
            }
        } header: {
            Text("접기")
        } footer: {
            Text("켜진 화면을 그대로 조작합니다. 켜지는 화면은 실제 기기처럼 iOS가 지금 자세에 따라 정합니다. 펼친 채로 조금씩 접으면 안쪽 화면이 유지되고, 한 번에 접으면 바깥 화면으로 바뀝니다.")
        }
        .disabled(model.isRunning || model.agentLease != nil)
        .onAppear {
            if let value = model.hingePosition { angle = value * 180 }
        }
        .onChange(of: model.hingePosition) { _, value in
            if !editing, let value { angle = value * 180 }
        }
    }
}

private struct EnvironmentSection: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Section("화면·환경") {
            if model.family == .phone || model.family == .pad {
                Picker("방향", selection: Binding(get: { model.deviceOrientation }, set: { model.run(.orientation($0)) })) {
                    ForEach(DeviceOrientation.allCases) { Text($0.label).tag($0) }
                }
            }
            if model.uiSupport.dark != nil {
                LabeledContent("화면 모드") {
                    Picker("화면 모드", selection: Binding(get: { model.isDarkAppearance }, set: { model.setAppearance(dark: $0) })) {
                        Label("라이트", systemImage: "sun.max").tag(false)
                        Label("다크", systemImage: "moon").tag(true)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
            }
            if model.uiSupport.contentSize != nil {
                Picker("글자 크기", selection: Binding(get: { model.contentSize }, set: { model.setContentSize($0) })) {
                    Section("기본") {
                        ForEach(ContentSize.allCases.prefix(7)) { Text($0.label).tag($0) }
                    }
                    Section("손쉬운 사용") {
                        ForEach(ContentSize.allCases.dropFirst(7)) { Text($0.label).tag($0) }
                    }
                }
            }
            if model.uiSupport.increaseContrast != nil {
                Toggle("대비 높이기", isOn: Binding(get: { model.increaseContrast }, set: { model.setIncreaseContrast($0) }))
            }
            if model.family == .phone || model.family == .pad {
                LabeledContent("흔들기") {
                    Button("보내기", systemImage: "iphone.radiowaves.left.and.right") { model.run(.shake) }
                        .controlSize(.small)
                }
            }
        }
    }
}

private struct KeyboardSection: View {
    @EnvironmentObject var model: AppModel
    @State private var text = ""

    var body: some View {
        Section {
            LabeledContent("입력 방식") {
                Picker("입력 방식", selection: Binding(get: { model.hardwareKeyboard }, set: { model.setHardwareKeyboard($0) })) {
                    Text("Mac 키보드").tag(true)
                    Text("화면 키보드").tag(false)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .fixedSize()
            }
            LabeledContent("화면 키보드") {
                Button("보이기·숨기기", systemImage: "keyboard.chevron.compact.down") { model.toggleSoftwareKeyboard() }
                    .controlSize(.small)
            }
            if !model.deviceKeyboards.filter({ !$0.isEmoji }).isEmpty {
                LabeledContent("입력 언어") {
                    HStack(spacing: 6) {
                        if model.keyboardBusy { ProgressView().controlSize(.small) }
                        Menu {
                            ForEach(model.deviceKeyboards.filter { !$0.isEmoji }) { k in
                                Button {
                                    model.setInputLanguage(k)
                                } label: {
                                    if k.identifier == model.currentKeyboard?.identifier {
                                        Label(k.label, systemImage: "checkmark")
                                    } else {
                                        Text(k.label)
                                    }
                                }
                            }
                            Divider()
                            Menu("키보드 추가") {
                                ForEach(KeyboardCatalog.all.filter { e in !model.deviceKeyboards.contains { $0.identifier == e.identifier } }) { e in
                                    Button(e.label) { model.addKeyboard(e.identifier) }
                                }
                            }
                            Menu("키보드 삭제") {
                                ForEach(model.deviceKeyboards) { k in
                                    Button(k.label, role: .destructive) { model.removeKeyboard(k) }
                                }
                            }
                        } label: {
                            Text(model.currentKeyboard?.label ?? String(localized: "알 수 없음"))
                        }
                        .controlSize(.small)
                        .fixedSize()
                    }
                }
                Toggle("Mac 입력 소스(한/영)에 맞추기", isOn: $model.syncInputSource)
            }
            Toggle("화면을 클릭하면 Mac 키보드 입력 전달", isOn: $model.forwardKeyboard)
            HStack(spacing: 6) {
                InspectorField {
                    TextField("보낼 텍스트", text: $text, prompt: Text("영문·한글은 키로, 그 밖은 붙여넣기"))
                        .onSubmit(send)
                }
                Button("입력", action: send)
                    .disabled(text.isEmpty)
            }
            LabeledContent("특수 키") {
                ControlGroup {
                    key("Return", Keyboard.returnKey, symbol: "return")
                    key("Delete", Keyboard.backspace, symbol: "delete.left")
                    key("Tab", Keyboard.tab, symbol: "arrow.right.to.line")
                    key("Esc", Keyboard.escape, symbol: "escape")
                }
                .controlSize(.small)
                .fixedSize()
            }
        } header: {
            Text("키보드")
        } footer: {
            Text(footer)
        }
    }

    private var footer: String {
        if model.hardwareKeyboard {
            return String(localized: "Mac 키보드 입력은 기기의 하드웨어 키보드로 들어갑니다. 입력 언어는 메뉴에서 고르면 바로 바뀝니다. 기기 안에서는 Caps Lock이 영문↔한글 전환 키입니다.")
        }
        return String(localized: "화면 키보드를 띄워 두고 클릭으로 입력합니다. Mac 키보드로 치면 다시 하드웨어 키보드로 인식될 수 있습니다.")
    }

    private func send() {
        guard !text.isEmpty else { return }
        model.run(.text(text))
        text = ""
    }

    private func key(_ title: String, _ usage: UInt32, symbol: String) -> some View {
        Button(title, systemImage: symbol) { model.tapKey(usage) }
            .labelStyle(.iconOnly)
            .help(title)
            .accessibilityLabel(Text(title))
    }
}

private struct OpenURLSection: View {
    @EnvironmentObject var model: AppModel
    @State private var url = ""

    var body: some View {
        Section("URL·딥링크") {
            HStack(spacing: 6) {
                InspectorField {
                    TextField("URL", text: $url, prompt: Text("https://… 또는 myapp://…"))
                        .onSubmit(open)
                }
                Button("열기", action: open)
                    .disabled(url.isEmpty)
            }
        }
    }

    private func open() {
        guard !url.isEmpty else { return }
        model.run(.openURL(url))
    }
}

private struct ActivityLogSection: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.theme) private var theme

    var body: some View {
        Section {
            if model.log.isEmpty {
                Text("아직 기록이 없습니다").foregroundStyle(.secondary)
            }
            ForEach(model.log.prefix(30)) { line in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(line.time, format: .dateTime.hour().minute().second())
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.tertiary)
                    Text(line.text)
                        .font(.caption)
                        .foregroundStyle(line.isError ? AnyShapeStyle(theme.danger) : AnyShapeStyle(.secondary))
                        .textSelection(.enabled)
                }
            }
        } header: {
            Text("기록")
        }
    }
}
