import SwiftUI
import GestureKit

// MARK: - 시나리오 탭

struct ScenarioPanel: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            ScenarioHeader()
            Divider()
            if model.scenario.steps.isEmpty {
                ScenarioEmptyState()
            } else {
                ScenarioStepList()
            }
            ScenarioActionBar()
        }
        .onAppear {
            // 화면 확인용: --inspector-sample-scenario 로 예제 단계를 채운 모습을 본다(저장하지 않음).
            if ProcessInfo.processInfo.arguments.contains("--inspector-sample-scenario"), model.scenario.steps.isEmpty {
                model.loadSampleScenario()
            }
        }
    }
}

private struct ScenarioHeader: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                TextField("시나리오 이름", text: $model.scenario.name)
                    .textFieldStyle(.plain)
                    .font(.system(size: 15, weight: .semibold))
                    .accessibilityLabel(Text("시나리오 이름"))
                HStack(spacing: 4) {
                    Image(systemName: model.scenarioURL == nil ? "doc" : "doc.fill")
                        .imageScale(.small)
                    Text(subtitle)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Menu {
                Button("새 시나리오", systemImage: "doc") { model.newScenario() }
                Button("열기…", systemImage: "folder") { model.openScenario() }
                Button("저장", systemImage: "square.and.arrow.down") { model.saveScenario() }
                Button("다른 이름으로 저장…") { model.saveScenario(as: true) }
                Divider()
                Button("기본 제스처 모음으로 채우기", systemImage: "wand.and.stars") { model.loadSampleScenario() }
                Divider()
                Button("모든 단계 지우기", systemImage: "trash", role: .destructive) { model.scenario.steps.removeAll() }
                    .disabled(model.scenario.steps.isEmpty)
            } label: {
                Label("시나리오 파일", systemImage: "ellipsis")
                    .labelStyle(.iconOnly)
            }
            .menuStyle(.button)
            .buttonStyle(.bordered)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("시나리오 파일")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var subtitle: String {
        let count = model.scenario.steps.filter(\.enabled).count
        let file = model.scenarioURL?.lastPathComponent ?? String(localized: "저장하지 않음")
        return String(localized: "\(count)단계 · \(file)")
    }
}

private struct ScenarioEmptyState: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ContentUnavailableView {
            Label("단계가 없습니다", systemImage: "list.bullet.rectangle.portrait")
        } description: {
            Text("화면을 직접 조작해 녹화하거나, 제스처 탭에서 만든 제스처를 추가하세요.")
        } actions: {
            HStack(spacing: 8) {
                Button("녹화 시작", systemImage: "record.circle") { model.toggleRecording() }
                Button("예제 채우기", systemImage: "wand.and.stars") { model.loadSampleScenario() }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct ScenarioStepList: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        List {
            ForEach(Array(model.scenario.steps.enumerated()), id: \.element.id) { index, step in
                StepRow(index: index, step: binding(for: step.id), running: model.runningStepIndex == index,
                        result: model.stepResults[index])
                    .contextMenu { StepMenu(index: index, step: step) }
            }
            .onMove { model.scenario.steps.move(fromOffsets: $0, toOffset: $1) }
            .onDelete { model.scenario.steps.remove(atOffsets: $0) }
        }
        .listStyle(.inset)
        .alternatingRowBackgrounds(.disabled)
        .scrollContentBackground(.hidden)
    }

    private func binding(for id: UUID) -> Binding<ScenarioStep> {
        Binding {
            model.scenario.steps.first { $0.id == id } ?? ScenarioStep(.wait(0))
        } set: { newValue in
            if let i = model.scenario.steps.firstIndex(where: { $0.id == id }) {
                model.scenario.steps[i] = newValue
            }
        }
    }
}

private struct StepMenu: View {
    @EnvironmentObject var model: AppModel
    let index: Int
    let step: ScenarioStep

    var body: some View {
        Button("이 단계만 실행", systemImage: "play") { model.run(step.action) }
        if case .gesture(let spec) = step.action {
            Button("제스처 탭에서 편집", systemImage: "slider.horizontal.3") {
                model.spec = spec
                model.inspectorTab = .gesture
            }
        }
        Button("복제", systemImage: "plus.square.on.square") {
            var copy = step
            copy.id = UUID()
            model.scenario.steps.insert(copy, at: index + 1)
        }
        Divider()
        Button("삭제", systemImage: "trash", role: .destructive) { model.scenario.steps.remove(at: index) }
    }
}

struct StepRow: View {
    let index: Int
    @Binding var step: ScenarioStep
    let running: Bool
    let result: StepResult?
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 8) {
            Text("\(index + 1)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.tertiary)
                .frame(width: 18, alignment: .trailing)
                .accessibilityHidden(true)
            Toggle("이 단계 실행", isOn: $step.enabled)
                .toggleStyle(.checkbox)
                .labelsHidden()
                .help("이 단계 실행")
            stepIcon
                .foregroundStyle(tint)
                .frame(width: 26, height: 26)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(tint.opacity(0.13)))
                .opacity(step.enabled ? 1 : 0.5)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(step.action.summary)
                    .font(.system(size: 12.5, weight: .medium))
                    .lineLimit(1)
                    .foregroundStyle(step.enabled ? .primary : .secondary)
                if let meta {
                    Text(meta)
                        .font(.caption)
                        .foregroundStyle(result?.status == .failed ? AnyShapeStyle(theme.danger) : AnyShapeStyle(.secondary))
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            StatusBadge(running: running, result: result)
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("\(index + 1)단계, \(step.action.summary)"))
    }

    @ViewBuilder private var stepIcon: some View {
        if case .gesture(let spec) = step.action {
            AppIcon(name: spec.kind.phosphorIcon, set: .phosphor, fallback: step.action.symbol, size: 15)
        } else {
            Image(systemName: step.action.symbol)
                .font(.system(size: 12, weight: .medium))
        }
    }

    private var tint: Color { step.action.isAssertion ? theme.success : theme.accent }

    private var meta: String? {
        var parts: [String] = []
        if step.pauseAfter > 0 { parts.append(String(localized: "다음까지 \(step.pauseAfter, format: .number.precision(.fractionLength(1)))초")) }
        if let message = result?.message { parts.append(message) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

struct StatusBadge: View {
    let running: Bool
    let result: StepResult?
    @Environment(\.theme) private var theme

    var body: some View {
        if running {
            ProgressView().controlSize(.small)
        } else if let result {
            switch result.status {
            case .passed:
                Image(systemName: "checkmark.circle.fill").foregroundStyle(theme.success).help("통과")
                    .accessibilityLabel(Text("통과"))
            case .failed:
                Image(systemName: "xmark.circle.fill").foregroundStyle(theme.danger).help(result.message ?? String(localized: "실패"))
                    .accessibilityLabel(Text("실패"))
            case .recorded:
                Image(systemName: "camera.circle.fill").foregroundStyle(theme.accent).help("기준 이미지 저장")
                    .accessibilityLabel(Text("기준 이미지 저장"))
            case .skipped:
                Image(systemName: "minus.circle").foregroundStyle(.tertiary).help("건너뜀")
                    .accessibilityLabel(Text("건너뜀"))
            }
        }
    }
}

private struct ScenarioActionBar: View {
    @EnvironmentObject var model: AppModel
    @State private var showingText = false
    @State private var text = ""

    var body: some View {
        InspectorActionBar {
            Menu {
                Section("조작") {
                    Button("지금 설정한 제스처", systemImage: model.spec.kind.symbol) { model.addCurrentGestureToScenario() }
                    Button("기다리기 1초", systemImage: "hourglass") { add(.wait(1), pause: 0) }
                    Menu("하드웨어 버튼") {
                        ForEach(HardwareButton.allCases) { b in
                            Button(b.label, systemImage: b.symbol) { add(.button(b, hold: 0.1)) }
                        }
                    }
                    Button("텍스트 입력…", systemImage: "keyboard") { showingText = true }
                    Menu("방향") {
                        ForEach(DeviceOrientation.allCases) { o in Button(o.label) { add(.orientation(o), pause: 1) } }
                    }
                    Button("흔들기", systemImage: "iphone.radiowaves.left.and.right") { add(.shake) }
                }
                Section("검사") {
                    Button("화면 확인(기준 이미지와 비교)", systemImage: "checkmark.rectangle") { model.addScreenCheck() }
                    Button("스크린샷 남기기", systemImage: "camera") {
                        add(.captureScreenshot(name: String(localized: "스크린샷-\(model.scenario.steps.count + 1)")), pause: 0)
                    }
                }
                Section("환경") {
                    Button("상태바 고정(9:41)", systemImage: "clock") { add(.statusBarOverride(true), pause: 0.3) }
                    Button("상태바 원래대로", systemImage: "clock.arrow.circlepath") { add(.statusBarOverride(false), pause: 0) }
                    Button("GestureLab 다시 실행", systemImage: "arrow.clockwise") {
                        add(.terminateApp(LabSuite.bundleID), pause: 0.5)
                        add(.launchApp(LabSuite.bundleID), pause: 1.5)
                    }
                    Button("위치: 판교", systemImage: "location") { add(.location(latitude: 37.3948, longitude: 127.1112)) }
                    Menu("화면 모드") {
                        Button("라이트", systemImage: "sun.max") { add(.appearance(dark: false), pause: 1) }
                        Button("다크", systemImage: "moon") { add(.appearance(dark: true), pause: 1) }
                    }
                    Menu("글자 크기") {
                        ForEach(ContentSize.allCases) { size in Button(size.label) { add(.contentSize(size), pause: 1) } }
                    }
                    Menu("대비 높이기") {
                        Button("켜기") { add(.increaseContrast(true), pause: 1) }
                        Button("끄기") { add(.increaseContrast(false), pause: 1) }
                    }
                    if model.isFoldable {
                        Menu("힌지") {
                            ForEach(HingePosture.allCases) { p in
                                Button(p.label) { add(.control(.hinge(position: p.position, duration: 0.4)), pause: 1) }
                            }
                        }
                    }
                }
            } label: {
                Label("단계 추가", systemImage: "plus")
            }
            .menuStyle(.button)
            .fixedSize()

            Spacer(minLength: 4)

            if model.isRunning {
                Button("멈추기", systemImage: "stop.fill", role: .destructive) { model.stop() }
            } else {
                // 번역이 길면(독일어 등) 실행 버튼을 아이콘만 남겨 글자가 잘리지 않게 한다.
                ViewThatFits(in: .horizontal) {
                    HStack { runButtons(compact: false) }
                    HStack { runButtons(compact: true) }
                }
            }
        }
        .controlSize(.large)
        .alert("입력할 텍스트", isPresented: $showingText) {
            TextField("텍스트", text: $text)
            Button("추가") {
                if !text.isEmpty { add(.text(text)) }
                text = ""
            }
            Button("취소", role: .cancel) { text = "" }
        }
    }

    @ViewBuilder
    private func runButtons(compact: Bool) -> some View {
        let disabled = model.controller == nil || model.scenario.steps.isEmpty
        let run = Button("실행", systemImage: "play") { model.runScenario() }
            .disabled(disabled)
            .help("단계를 차례로 실행합니다")
        if compact {
            run.labelStyle(.iconOnly)
        } else {
            run.fixedSize()
        }
        Button("테스트", systemImage: "checkmark.seal") { model.runScenarioTest() }
            .buttonStyle(.borderedProminent)
            .fixedSize()
            .disabled(disabled)
            .help("실행하면서 화면 확인 단계를 판정하고 결과를 남깁니다")
    }

    private func add(_ action: StepAction, pause: Double = 0.6) {
        model.scenario.steps.append(ScenarioStep(action, pauseAfter: pause))
    }
}
