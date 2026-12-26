import SwiftUI
import GestureKit

// MARK: - 테스트 탭

struct TestPanel: View {
    var body: some View {
        Form {
            ScenarioTestSection()
            XCUITestSection()
            MonkeySection()
            GestureLabSection()
        }
        .formStyle(.grouped)
    }
}

/// 결과 한 줄 요약: 큰 상태 아이콘 + 제목 + 보조 글.
private struct ResultSummary: View {
    let symbol: String
    let tint: Color
    let title: String
    let detail: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 22, weight: .regular))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(tint)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }
}

private struct ScenarioTestSection: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.theme) private var theme

    var body: some View {
        Section {
            if let report = model.lastReport {
                ResultSummary(symbol: report.passed ? "checkmark.seal.fill" : "xmark.seal.fill",
                              tint: report.passed ? theme.success : theme.danger,
                              title: report.passed ? String(localized: "통과") : String(localized: "실패 \(report.failures)단계"),
                              detail: String(localized: "\(report.results.count)단계 · \(report.duration, format: .number.precision(.fractionLength(1)))초 · \(report.device)"))
                ForEach(report.results.filter { $0.status != .passed }) { result in
                    ResultRow(result: result)
                }
            } else if model.isRunning, let index = model.runningStepIndex {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("실행 중")
                        Spacer()
                        Text("\(index + 1) / \(model.scenario.steps.count)단계")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    ProgressView(value: Double(index + 1), total: Double(max(1, model.scenario.steps.count)))
                        .controlSize(.small)
                }
            } else {
                ResultSummary(symbol: "checkmark.seal", tint: .secondary, title: String(localized: "아직 결과가 없습니다"),
                              detail: String(localized: "시나리오를 테스트로 실행하면 화면 확인 단계를 기준 이미지와 비교해 결과를 여기에 보여 줍니다."))
            }
            Toggle(isOn: $model.updateBaselines) {
                Text("기준 이미지 다시 저장")
                Text("이번 실행 화면을 새 기준으로 삼습니다")
            }
            // 번역이 길어 한 줄에 다 들어가지 않으면 두 줄로 나눈다.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) { resultButtons; Spacer(minLength: 4); runTestButton }
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) { resultButtons }
                    HStack { Spacer(minLength: 0); runTestButton }
                }
            }
        } header: {
            SectionHeaderLabel(title: "시나리오 테스트", trailing: model.scenario.name)
        }
    }

    @ViewBuilder private var resultButtons: some View {
        Button("결과 폴더", systemImage: "folder") { model.revealResults() }
            .disabled(model.scenarioURL == nil)
        Button("JUnit", systemImage: "doc.text") { model.saveJUnitReport() }
            .disabled(model.lastReport == nil)
            .help("CI용 JUnit XML 리포트 저장")
    }

    private var runTestButton: some View {
        Button("테스트 실행", systemImage: "checkmark.seal") { model.runScenarioTest() }
            .buttonStyle(.borderedProminent)
            .disabled(model.controller == nil || model.isRunning || model.scenario.steps.isEmpty)
    }
}

private struct XCUITestSection: View {
    @EnvironmentObject var model: AppModel
    @State private var exportBundle = ""

    var body: some View {
        Section {
            TextField("앱 번들 ID", text: $exportBundle, prompt: Text("com.example.MyApp"))
            HStack {
                Spacer()
                Button("XCUITest 코드로 내보내기…", systemImage: "swift") { model.exportXCUITest(bundleID: exportBundle) }
                    .disabled(model.scenario.steps.isEmpty)
            }
        } header: {
            Text("XCUITest 내보내기")
        } footer: {
            Text("시나리오를 XCTest UI 테스트 코드로 바꿉니다. XCUITest가 지원하지 않는 3손가락 이상 동작은 주석으로 표시되니 gesturectl로 실행하세요.")
        }
    }
}

private struct ResultRow: View {
    let result: StepResult

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                StatusBadge(running: false, result: result)
                Text("\(result.index + 1). \(result.summary)")
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
            }
            if let message = result.message {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 24)
            }
            if !result.artifacts.isEmpty {
                HStack(spacing: 6) {
                    ForEach(result.artifacts, id: \.self) { url in
                        Button(label(for: url)) { NSWorkspace.shared.open(url) }
                            .controlSize(.small)
                    }
                }
                .padding(.leading, 24)
            }
        }
        .padding(.vertical, 2)
    }

    private func label(for url: URL) -> String {
        let name = url.deletingPathExtension().lastPathComponent
        if name.hasSuffix("-diff") { return String(localized: "차이") }
        if name.hasSuffix("-actual") { return String(localized: "실제") }
        if name.hasSuffix("-failure") { return String(localized: "실패 화면") }
        return url.path.contains(".baselines") ? String(localized: "기준") : String(localized: "보기")
    }
}

private struct MonkeySection: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.theme) private var theme

    var body: some View {
        Section {
            TextField("앱 번들 ID", text: $model.monkeyBundleID, prompt: Text("com.example.MyApp"))
            StepperRow(title: "제스처 수", value: $model.monkeyCount, range: 10...1000, step: 10, unit: .times)
            LabeledContent("시드") {
                HStack(spacing: 6) {
                    InspectorField {
                        TextField("시드", value: $model.monkeySeed, format: .number.grouping(.never))
                            .monospacedDigit()
                            .multilineTextAlignment(.trailing)
                    }
                    .frame(width: 96)
                    Button("새 시드", systemImage: "dice") { model.monkeySeed = UInt64.random(in: 1...999_999) }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .help("새 시드")
                }
            }
            if let progress = model.monkeyProgress {
                VStack(alignment: .leading, spacing: 4) {
                    ProgressView(value: Double(progress.0), total: Double(model.monkeyCount))
                        .controlSize(.small)
                    Text("\(progress.0)번째: \(progress.1)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            if let result = model.monkeyResult {
                let outcome = RunOutcome(result)
                ResultSummary(symbol: outcome == .failed ? "ant.circle.fill" : outcome.symbol,
                              tint: outcome.tint(theme),
                              title: RunOutcome.monkeyTitle(result),
                              detail: String(localized: "시드 \(String(result.seed))로 같은 순서를 다시 만들 수 있습니다"))
                HStack(spacing: 6) {
                    Spacer()
                    if let log = result.crashLog {
                        Button("크래시 로그", systemImage: "doc.text.magnifyingglass") { NSWorkspace.shared.open(log) }
                    }
                    Button("재현 시나리오", systemImage: "list.bullet.rectangle") { model.openMonkeyReproduction() }
                }
                .controlSize(.small)
            }
            HStack {
                Spacer()
                Button("몽키 테스트 시작", systemImage: "ant") { model.runMonkey() }
                    .disabled(model.controller == nil || model.isRunning || model.monkeyBundleID.isEmpty)
            }
        } header: {
            Text("몽키 테스트")
        } footer: {
            Text("탭·스와이프·여러 손가락 핀치 등을 무작위로 보내며 앱이 죽는지 지켜봅니다. 죽으면 그때까지의 제스처를 시나리오로 남깁니다.")
        }
    }
}

private struct GestureLabSection: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.theme) private var theme

    private var installLabButton: some View {
        Button("설치·실행", systemImage: "arrow.down.app") { model.installLab() }
    }

    private var verifyAllButton: some View {
        Button("전체 검증", systemImage: "checkmark.seal") { model.runLabSuite() }
            .disabled(model.isRunning || model.controller == nil)
    }

    var body: some View {
        Section {
            let passed = model.labResults.values.filter(\.passed).count
            let total = model.labResults.count
            let outcome = model.labWasCutShort ? .cutShort : RunOutcome(model.labResults.values, asked: total)
            LabeledContent("결과") {
                if total == 0, !model.labWasCutShort {
                    Text("아직 검증하지 않음").foregroundStyle(.secondary)
                } else {
                    HStack(spacing: 5) {
                        Image(systemName: outcome.symbol)
                        if model.labWasCutShort { Text("중단됨") }
                        Text("\(passed)/\(total) 통과").monospacedDigit()
                    }
                    .foregroundStyle(outcome == .passed ? theme.success : Color.orange)
                    .fontWeight(.medium)
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) { installLabButton; Spacer(minLength: 4); verifyAllButton }
                VStack(alignment: .leading, spacing: 6) {
                    installLabButton
                    HStack { Spacer(minLength: 0); verifyAllButton }
                }
            }
            DisclosureGroup("항목 \(model.labCases.count)개") {
                ForEach(model.labCases) { testCase in
                    LabCaseRow(testCase: testCase)
                }
            }
        } header: {
            Text("GestureLab 제스처 검증")
        } footer: {
            Text("검증 앱 GestureLab에 표준 제스처를 보내고, 앱의 UIKit 인식기가 기대대로 인식했는지 판정합니다.")
        }
    }
}

private struct LabCaseRow: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.theme) private var theme
    let testCase: LabTestCase

    var body: some View {
        HStack(spacing: 8) {
            Group {
                if model.labRunningCase == testCase.name {
                    ProgressView().controlSize(.small)
                } else if let result = model.labResults[testCase.name] {
                    let outcome = RunOutcome([result], asked: 1)
                    Image(systemName: outcome == .failed ? "xmark.circle.fill" : outcome.symbol)
                        .foregroundStyle(outcome.tint(theme))
                        .help(outcome == .passed ? String(localized: "통과") : outcome == .cutShort ? String(localized: "중단됨")
                                            : String(localized: "없음: \(result.missing.joined(separator: ", "))"))
                } else {
                    Image(systemName: "circle").foregroundStyle(.tertiary)
                }
            }
            .frame(width: 16)
            Text(testCase.name).font(.system(size: 12))
            Spacer()
            Button("실행", systemImage: "play.fill") { model.runLabSuite(only: [testCase]) }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .disabled(model.isRunning || model.controller == nil)
                .accessibilityLabel(Text("\(testCase.name) 실행"))
        }
    }
}
