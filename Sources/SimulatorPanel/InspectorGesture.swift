import SwiftUI
import GestureKit

extension GestureKind {
    var detail: String {
        switch self {
        case .tap: return String(localized: "손가락 여러 개로 한 번에, 여러 번 두드립니다.")
        case .longPress: return String(localized: "누른 채로 정해진 시간 동안 머뭅니다.")
        case .drag: return String(localized: "닿은 채로 시작점에서 끝점까지 끌고 갑니다.")
        case .swipe: return String(localized: "빠르게 쓸어 넘깁니다. 방향과 손가락 수를 고릅니다.")
        case .pinch: return String(localized: "원 위에 놓인 손가락들이 함께 벌어지거나 오므라듭니다.")
        case .rotate: return String(localized: "원 위에 놓인 손가락들이 중심을 기준으로 돕니다.")
        case .pinchRotate: return String(localized: "벌리거나 오므리면서 동시에 돌립니다.")
        case .edgeSwipe: return String(localized: "화면 가장자리에서 시작하는 시스템 제스처입니다.")
        case .dragAndDrop: return String(localized: "길게 눌러 집은 뒤 끌어서 놓습니다.")
        }
    }

    /// 타일에 들어가는 짧은 이름.
    var shortLabel: String {
        switch self {
        case .drag: return String(localized: "드래그")
        case .pinchRotate: return String(localized: "핀치·회전")
        case .edgeSwipe: return String(localized: "가장자리")
        case .dragAndDrop: return String(localized: "끌어 놓기")
        default: return label
        }
    }

    /// 동작 설정 섹션 머리글.
    var parametersTitle: String {
        switch self {
        case .tap: return String(localized: "탭")
        case .longPress: return String(localized: "누르기")
        case .drag: return String(localized: "움직임")
        case .swipe: return String(localized: "스와이프")
        case .pinch: return String(localized: "핀치")
        case .rotate: return String(localized: "회전")
        case .pinchRotate: return String(localized: "핀치·회전")
        case .edgeSwipe: return String(localized: "가장자리 스와이프")
        case .dragAndDrop: return String(localized: "드래그 앤 드롭")
        }
    }
}

// MARK: - 제스처 탭

struct GesturePanel: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    GestureKindPicker(selection: Binding(get: { model.spec.kind }, set: select))
                } header: {
                    Text("종류")
                }

                Section {
                    GestureSummaryRow()
                }

                GestureParameters(spec: $model.spec)
            }
            .formStyle(.grouped)

            GestureActionBar()
        }
        .onAppear {
            // 화면 확인용: --inspector-gesture pinch 처럼 처음 고를 제스처를 정한다.
            let args = ProcessInfo.processInfo.arguments
            if let i = args.firstIndex(of: "--inspector-gesture"), i + 1 < args.count,
               let kind = GestureKind(rawValue: args[i + 1]) {
                select(kind)
            }
        }
    }

    private func select(_ kind: GestureKind) {
        guard kind != model.spec.kind else { return }
        var next = GestureSpec(kind: kind)
        // 위치는 유지해서 다른 제스처를 같은 자리에서 시험하기 쉽게 한다.
        if kind != .edgeSwipe { next.center = model.spec.center }
        if kind.supportsFingerCount { next.fingers = max(kind.minimumFingers, model.spec.fingers) }
        model.spec = next
    }
}

/// 제스처 종류 3×3 타일.
struct GestureKindPicker: View {
    @Binding var selection: GestureKind

    var body: some View {
        InspectorTileGrid(columns: 3) {
            ForEach(GestureKind.allCases) { kind in
                let selected = selection == kind
                Button { selection = kind } label: {
                    InspectorTileLabel(title: kind.shortLabel, symbol: kind.symbol, emphasized: selected,
                                       iconName: selected ? kind.phosphorIcon + "-duotone" : kind.phosphorIcon, iconSet: .phosphor)
                }
                .buttonStyle(InspectorTileStyle(selected: selected, height: 46))
                .help("\(kind.label): \(kind.detail)")
                .accessibilityLabel(Text(kind.label))
                .accessibilityHint(Text(kind.detail))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("제스처 종류"))
    }
}

/// 미리보기 썸네일과 지금 제스처의 이름·설명·요약 수치.
private struct GestureSummaryRow: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            GesturePreviewThumbnail(sequence: model.preview, aspect: model.geometry.aspect,
                                    edge: model.spec.kind == .edgeSwipe ? model.spec.edge : nil)
            VStack(alignment: .leading, spacing: 4) {
                Text(model.spec.kind.label)
                    .font(.system(size: 15, weight: .semibold))
                Text(model.spec.kind.detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 10)
                HStack(alignment: .top, spacing: 0) {
                    stat(String(localized: "\(model.preview.duration, format: .number.precision(.fractionLength(2)))초"),
                         label: String(localized: "시간"))
                    stat(StepperUnit.items.text(fingerCount), label: String(localized: "손가락"))
                    stat(StepperUnit.items.text(model.preview.samples.count), label: String(localized: "샘플"))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(.vertical, 4)
    }

    private var fingerCount: Int {
        let spec = model.spec
        return max(spec.kind.supportsFingerCount ? spec.fingers : 1, spec.kind.minimumFingers)
    }

    private func stat(_ value: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value)
                .font(.system(size: 13, weight: .semibold))
                .monospacedDigit()
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(label) \(value)"))
    }
}

struct GestureParameters: View {
    @Binding var spec: GestureSpec

    var body: some View {
        Section {
            Group {
                PointField(title: spec.kind.usesEndPoint ? String(localized: "시작점") : String(localized: "위치"), point: $spec.center)
                if spec.kind.usesEndPoint {
                    PointField(title: String(localized: "끝점"), point: $spec.end)
                }
            }
            .help("화면 너비·높이 대비 비율(0~1). 아래 막대의 위치 지정 버튼으로 화면에서 바로 찍을 수 있습니다.")
            if spec.kind.supportsFingerCount {
                StepperRow(title: "손가락", value: $spec.fingers, range: spec.kind.minimumFingers...10, unit: .items)
                if [.tap, .longPress, .drag, .swipe].contains(spec.kind) && spec.fingers > 1 {
                    SliderRow(title: "손가락 간격", value: $spec.spacing, range: 0.04...0.3, format: .decimal(2))
                }
            }
        } header: {
            Text("터치")
        }

        Section {
            switch spec.kind {
            case .tap:
                StepperRow(title: "탭 횟수", value: $spec.taps, range: 1...5, unit: .times)
                SliderRow(title: "누르는 시간", value: $spec.pressDuration, range: 0.02...0.4, format: .seconds(2))
                if spec.taps > 1 {
                    SliderRow(title: "탭 간격", value: $spec.tapInterval, range: 0.05...0.5, format: .seconds(2))
                }
            case .longPress:
                SliderRow(title: "누르는 시간", value: $spec.pressDuration, range: 0.3...5, format: .seconds(1))
            case .drag, .dragAndDrop:
                SliderRow(title: "들기 전 누름", value: $spec.holdBefore, range: 0...2, format: .seconds(1))
                SliderRow(title: "이동 시간", value: $spec.duration, range: 0.05...3, format: .seconds(2))
                SliderRow(title: "끝에서 머묾", value: $spec.holdAfter, range: 0...1.5, format: .seconds(2))
            case .swipe:
                LabeledContent("방향") {
                    Picker("방향", selection: $spec.direction) {
                        ForEach(SwipeDirection.allCases) { d in
                            Image(systemName: directionSymbol(d))
                                .accessibilityLabel(Text(d.label))
                                .help(d.label)
                                .tag(d)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
                SliderRow(title: "거리", value: $spec.distance, range: 0.1...1.2, format: .decimal(2))
                SliderRow(title: "시간", value: $spec.duration, range: 0.05...1.5, format: .seconds(2))
            case .pinch:
                LabeledContent("방향") {
                    Picker("방향", selection: Binding(
                        get: { spec.endRadius >= spec.startRadius },
                        set: { open in
                            let lo = min(spec.startRadius, spec.endRadius), hi = max(spec.startRadius, spec.endRadius)
                            let small = lo == hi ? 0.08 : lo, large = lo == hi ? 0.3 : hi
                            spec.startRadius = open ? small : large
                            spec.endRadius = open ? large : small
                        })) {
                        Text("벌리기").tag(true)
                        Text("오므리기").tag(false)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
                SliderRow(title: "시작 반지름", value: $spec.startRadius, range: 0.02...0.6, format: .decimal(2))
                SliderRow(title: "끝 반지름", value: $spec.endRadius, range: 0.02...0.6, format: .decimal(2))
                SliderRow(title: "시간", value: $spec.duration, range: 0.1...3, format: .seconds(2))
            case .rotate:
                SliderRow(title: "반지름", value: Binding(get: { spec.startRadius }, set: { spec.startRadius = $0; spec.endRadius = $0 }),
                          range: 0.05...0.5, format: .decimal(2))
                SliderRow(title: "회전 각도", value: $spec.rotation, range: -360...360, format: .degrees)
                SliderRow(title: "시간", value: $spec.duration, range: 0.1...3, format: .seconds(2))
            case .pinchRotate:
                SliderRow(title: "시작 반지름", value: $spec.startRadius, range: 0.02...0.6, format: .decimal(2))
                SliderRow(title: "끝 반지름", value: $spec.endRadius, range: 0.02...0.6, format: .decimal(2))
                SliderRow(title: "회전 각도", value: $spec.rotation, range: -360...360, format: .degrees)
                SliderRow(title: "시간", value: $spec.duration, range: 0.1...3, format: .seconds(2))
            case .edgeSwipe:
                LabeledContent("가장자리") {
                    Picker("가장자리", selection: $spec.edge) {
                        ForEach(ScreenEdge.allCases) { Text($0.label).tag($0) }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
                SliderRow(title: "거리", value: $spec.distance, range: 0.05...1, format: .decimal(2))
                SliderRow(title: "시간", value: $spec.duration, range: 0.05...1.5, format: .seconds(2))
            }
            if spec.kind != .tap && spec.kind != .longPress {
                Picker("속도 곡선", selection: $spec.easing) {
                    ForEach(Easing.allCases) { Text($0.label).tag($0) }
                }
            }
        } header: {
            Text(spec.kind.parametersTitle)
        } footer: {
            VStack(alignment: .leading, spacing: 10) {
                if spec.kind == .edgeSwipe {
                    Text(edgeHint)
                }
                ShortcutHints()
            }
        }
    }

    private func directionSymbol(_ d: SwipeDirection) -> String {
        switch d {
        case .up: return "arrow.up"
        case .down: return "arrow.down"
        case .left: return "arrow.left"
        case .right: return "arrow.right"
        }
    }

    private var edgeHint: String {
        switch spec.edge {
        case .bottom: return String(localized: "아래 가장자리: 홈으로 가기·앱 전환(천천히 올리면 앱 전환기)")
        case .top: return String(localized: "위 가장자리: 왼쪽은 알림 센터, 오른쪽은 제어 센터")
        case .left: return String(localized: "왼쪽 가장자리: 뒤로 가기(내비게이션 스와이프)")
        case .right: return String(localized: "오른쪽 가장자리: 앱의 오른쪽 엣지 제스처")
        }
    }
}

/// 맨 아래 단축키 안내. 내용이 짧을 때 빈 자리를 정리해 주고, 단축키를 알려 준다.
private struct ShortcutHints: View {
    var body: some View {
        HStack(spacing: 14) {
            hint("⌘↩", "실행")
            hint("⌘D", "시나리오에 추가")
            hint("⌥⌘1~4", "탭 전환")
        }
        .font(.caption)
        .foregroundStyle(.tertiary)
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.top, 14)
        .accessibilityElement(children: .combine)
    }

    private func hint(_ keys: String, _ title: LocalizedStringKey) -> some View {
        HStack(spacing: 4) {
            Text(keys)
                .font(.caption.monospaced())
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(.quaternary, lineWidth: 1))
            Text(title)
        }
    }
}

/// 제스처 탭 아래 막대: 화면에서 위치 지정, 시나리오에 추가, 실행.
private struct GestureActionBar: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        InspectorActionBar {
            let picking = model.pointerMode == .pick
            Toggle(isOn: Binding(get: { picking }, set: { model.pointerMode = $0 ? .pick : .touch })) {
                Label { Text("위치 지정") } icon: { AppIcon(name: "crosshair-simple", fallback: "scope", size: 17) }
            }
            .toggleStyle(.button)
            .labelStyle(.iconOnly)
            .help("화면에서 시작점·끝점 지정 (클릭: 시작점, ⇧클릭·드래그: 끝점·방향)")
            .accessibilityLabel(Text("화면에서 위치 지정"))

            Button {
                model.addCurrentGestureToScenario()
            } label: {
                Label { Text("시나리오에 추가") } icon: { AppIcon(name: "list-plus", fallback: "text.badge.plus", size: 17) }
            }
            .labelStyle(.iconOnly)
            .help("시나리오에 추가 (⌘D)")

            Spacer(minLength: 4)

            if model.isRunning {
                ProgressView()
                    .controlSize(.small)
                    .padding(.trailing, 2)
            }
            Button {
                model.runGesture()
            } label: {
                Label { Text("실행") } icon: { AppIcon(name: "play-fill", fallback: "play.fill", size: 14) }
                    .padding(.horizontal, 6)
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.return, modifiers: [.command])
            .disabled(model.controller == nil || model.isRunning)
            .help("실행 (⌘↩)")
        }
        .controlSize(.large)
    }
}
