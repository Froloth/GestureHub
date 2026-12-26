import SwiftUI
import GestureKit

// MARK: - 접근성 탭
//
// 위: 읽기 도구(새로 읽기 · 화면에서 선택 · 번호 상자/격자 · 거르기). 기기를 조작하지 않는다.
// 가운데: AX 요소 목록(번호는 미러 위 번호 상자와 같다).
// 아래: 고른 요소의 속성과, 분리된 "기기에 보내기" 영역(선택한 위치 탭 · AX 동작 · 문자열 편집/복원).

struct AccessibilityPanel: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var ax: AXInspectorModel

    var body: some View {
        VStack(spacing: 0) {
            AXReadToolbar(ax: ax)
            Divider()
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .disabled(model.controller == nil)
        .background {
            // 화면에서 선택 중에는 인스펙터에 포커스가 있어도 Esc로 끝낸다(기기로 보내지 않는다).
            if ax.picking {
                Button("화면 선택 종료") { ax.picking = false }
                    .keyboardShortcut(.cancelAction)
                    .hidden()
                    .accessibilityHidden(true)
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch ax.state {
        case .idle:
            ContentUnavailableView {
                Label("화면 요소를 아직 읽지 않았습니다", systemImage: "accessibility")
            } description: {
                Text("앞에 있는 앱의 접근성 요소를 읽습니다. 읽기와 목록 선택은 기기를 조작하지 않습니다.")
            } actions: {
                Button("화면 요소 읽기") { ax.refresh(controller: model.controller) }
                    .disabled(model.controller == nil)
            }
        case .loading where ax.elements.isEmpty:
            VStack(spacing: 10) {
                ProgressView()
                Text("화면 요소를 읽는 중…").foregroundStyle(.secondary)
            }
        case .loading, .loaded:
            loaded
        case .failed(let message):
            ContentUnavailableView {
                Label("화면 요소를 읽지 못했습니다", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message).textSelection(.enabled)
            } actions: {
                Button("다시 읽기") { ax.refresh(controller: model.controller) }
            }
        }
    }

    @ViewBuilder
    private var loaded: some View {
        if ax.elements.isEmpty {
            ContentUnavailableView {
                Label("읽은 요소가 없습니다", systemImage: "rectangle.dashed")
            } description: {
                Text("앞 앱이 접근성 요소를 알리지 않습니다. 화면을 직접 조작할 수 있습니다.")
            } actions: {
                Button("다시 읽기") { ax.refresh(controller: model.controller) }
            }
        } else {
            VSplitView {
                AXElementList(ax: ax)
                    .frame(minHeight: 150, idealHeight: 260)
                AXDetailPane(ax: ax)
                    .frame(minHeight: 200)
            }
        }
    }
}

/// 읽기 도구 막대. 여기 있는 것은 모두 기기를 조작하지 않는다.
private struct AXReadToolbar: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var ax: AXInspectorModel
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Button {
                    ax.refresh(controller: model.controller)
                } label: {
                    Label("새로 읽기", systemImage: "arrow.clockwise")
                }
                .accessibilityLabel(Text("화면 요소 새로 읽기"))
                .disabled(model.controller == nil || ax.isLoading)
                .help("앞 앱의 접근성 트리를 다시 읽습니다. 기기를 조작하지 않습니다")
                Button {
                    model.runAXAudit()
                } label: {
                    Label("감사", systemImage: "checkmark.shield")
                }
                .disabled(model.controller == nil || ax.isLoading)
                .help("44×44pt 터치 영역·라벨 누락·잘림·중복 라벨 자동 감사")
                Button {
                    model.runVisionOCR()
                } label: {
                    Label("OCR", systemImage: "text.viewfinder")
                }
                .disabled(model.controller == nil || model.isRunningOCR)
                .help("Apple Silicon Vision으로 Metal/게임/캔버스 화면 텍스트 추출 및 탭")
                if ax.isLoading || model.isRunningOCR { ProgressView().controlSize(.small) }
                Spacer(minLength: 0)
                Toggle(isOn: $ax.picking) {
                    Label("선택", systemImage: "scope")
                }
                .accessibilityLabel(Text("화면에서 선택"))
                .toggleStyle(.button)
                .disabled(ax.inspection == nil)
                .help("미러를 클릭해 요소를 고릅니다. 터치는 보내지 않습니다. Esc로 끝냅니다")
            }
            .controlSize(.small)
            if let audit = model.axAuditReport {
                HStack(spacing: 8) {
                    Label("감사 점수 \(audit.score)/100", systemImage: audit.passed ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(audit.passed ? .green : .orange)
                    Text("· 문제 \(audit.issues.count)건")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let first = audit.issues.first {
                        Button("@\(first.elementIndex) 보기") {
                            ax.selectedIndex = first.elementIndex
                        }
                        .controlSize(.mini)
                    }
                    Button {
                        model.axAuditReport = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.05)))
            }
            if let ocr = model.ocrReport {
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Label("Vision OCR \(ocr.items.count)개 · \(String(format: "%.1f", ocr.elapsedMs))ms", systemImage: "text.viewfinder")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(theme.accent)
                        Spacer()
                        Button {
                            model.ocrReport = nil
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 9))
                        }
                        .buttonStyle(.plain)
                    }
                    if ocr.items.isEmpty {
                        Text("화면에 인식된 텍스트가 없습니다.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 3) {
                                ForEach(ocr.items) { item in
                                    HStack(spacing: 6) {
                                        Text(item.text)
                                            .font(.system(size: 11))
                                            .lineLimit(1)
                                            .textSelection(.enabled)
                                        Spacer()
                                        Button("탭") {
                                            model.tapOCRItem(item)
                                        }
                                        .controlSize(.mini)
                                    }
                                }
                            }
                        }
                        .frame(maxHeight: 105)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.05)))
            }
            if ax.picking {
                Label("화면을 클릭해 요소를 고르세요. 터치는 보내지 않습니다 · Esc: 선택 종료", systemImage: "scope")
                    .font(.caption)
                    .foregroundStyle(theme.accent)
            }
            HStack(spacing: 12) {
                Toggle("번호 상자", isOn: $ax.showGuides)
                    .help("미러 위에 요소 상자와 번호를 그립니다")
                Toggle("격자", isOn: $ax.showGrid)
                Picker("격자 간격", selection: $ax.gridStep) {
                    Text("25pt").tag(25.0)
                    Text("50pt").tag(50.0)
                    Text("100pt").tag(100.0)
                }
                .labelsHidden()
                .fixedSize()
                .disabled(!ax.showGrid)
                .accessibilityLabel(Text("격자 간격"))
            }
            .toggleStyle(.checkbox)
            .controlSize(.small)
            InspectorField {
                HStack(spacing: 4) {
                    Image(systemName: "line.3.horizontal.decrease")
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    TextField("요소 거르기(종류·이름·식별자·값)", text: $ax.filter)
                        .accessibilityLabel(Text("요소 거르기"))
                }
            }
            if let inspection = ax.inspection {
                summary(inspection)
            }
        }
        .padding(12)
    }

    private func summary(_ inspection: SimulatorAXInspection) -> some View {
        let snap = inspection.snapshot
        return HStack(spacing: 6) {
            Text("요소 \(snap.elements.count)개").monospacedDigit()
            if snap.redactedCount > 0 { Text("· 보호 값 \(snap.redactedCount)개 숨김").monospacedDigit() }
            if snap.truncated { Text("· 일부만 읽음") }
            Spacer(minLength: 4)
            if ax.stale {
                Label("화면이 바뀌었을 수 있음", systemImage: "clock.arrow.circlepath")
                    .help("읽은 뒤 화면을 조작했습니다. 새로 읽으면 지금 화면과 맞춥니다")
            } else {
                Text(inspection.capturedAt, format: .dateTime.hour().minute().second())
                    .monospacedDigit()
                    .help("읽은 시각")
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }
}

/// 요소 목록. 방향키로 고를 수 있는 기본 목록이다. 선택은 기기를 조작하지 않는다.
private struct AXElementList: View {
    @ObservedObject var ax: AXInspectorModel

    var body: some View {
        let rows = ax.filtered
        if rows.isEmpty {
            ContentUnavailableView.search(text: ax.filter)
        } else {
            List(rows, id: \.index, selection: $ax.selectedIndex) { element in
                AXElementRow(element: element, tags: ax.statusTags(for: element))
                    .tag(element.index)
            }
            .listStyle(.inset)
            .alternatingRowBackgrounds(.disabled)
        }
    }
}

private struct AXElementRow: View {
    let element: SimulatorAXElement
    let tags: [String]

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            AXIndexBadge(index: element.index)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(frameText)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .layoutPriority(1)
            Spacer(minLength: 4)
            if !tags.isEmpty {
                Text(tags.joined(separator: " · "))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.leading, CGFloat(min(element.depth, 8)) * 6)
        .accessibilityElement(children: .combine)
    }

    private var title: String {
        var parts = [element.role.isEmpty ? String(localized: "요소") : element.role]
        if !element.label.isEmpty { parts.append("\u{201C}\(element.label)\u{201D}") }
        if !element.identifier.isEmpty { parts.append("#\(element.identifier)") }
        return parts.joined(separator: " ")
    }

    private var frameText: String {
        let f = element.frame
        return "\(Int(f.minX.rounded())), \(Int(f.minY.rounded()))  \(Int(f.width.rounded()))×\(Int(f.height.rounded()))"
    }
}

/// 미러의 번호 상자와 같은 색·글자색의 번호. 글자색은 바탕과 4.5:1 이상 대비가 나는 검정·흰색이다.
struct AXIndexBadge: View {
    let index: Int

    var body: some View {
        let swatch = SimulatorAXGuideRenderer.swatch(for: index)
        Text("\(index)")
            .font(.system(size: 10, weight: .bold).monospacedDigit())
            .foregroundStyle(swatch.label.color)
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .frame(minWidth: 22)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(swatch.fill.color))
            .accessibilityLabel(Text("번호 \(index)"))
    }
}

extension SimulatorAXGuideColor {
    var color: Color { Color(.sRGB, red: red, green: green, blue: blue, opacity: 1) }
    var nsColor: NSColor { NSColor(srgbRed: red, green: green, blue: blue, alpha: 1) }
}

/// 고른 요소의 속성과 동작.
private struct AXDetailPane: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var ax: AXInspectorModel
    @Environment(\.theme) private var theme

    var body: some View {
        Form {
            if let element = ax.selected {
                propertiesSection(element)
                actSection(element)
                if element.isTextEntry || element.isSecureField || ax.inspection?.isProtected(element) == true && element.role.contains("Text") {
                    editSection(element)
                }
            } else {
                Section {
                    Text("목록에서 요소를 고르거나 화면에서 선택을 켜고 미러를 클릭하세요.")
                        .foregroundStyle(.secondary)
                }
            }
            if let outcome = ax.outcome {
                Section {
                    Label(outcome.text, systemImage: outcome.isError ? "xmark.octagon.fill" : "checkmark.circle.fill")
                        .foregroundStyle(outcome.isError ? AnyShapeStyle(theme.danger) : AnyShapeStyle(.primary))
                        .textSelection(.enabled)
                } header: {
                    Text("마지막 결과")
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: 속성(읽기)

    private func propertiesSection(_ e: SimulatorAXElement) -> some View {
        Section {
            if ax.pickCandidates.count > 1 {
                Picker("겹친 후보", selection: $ax.selectedIndex) {
                    ForEach(ax.pickCandidates, id: \.self) { index in
                        if let candidate = ax.elements.first(where: { $0.index == index }) {
                            Text("[\(index)] \(candidate.role) \(candidate.label)").tag(Optional(index))
                        }
                    }
                }
                .help("화면에서 고른 지점을 덮는 요소입니다. 깊은 요소부터 나옵니다")
            }
            LabeledContent("종류", value: e.subrole.isEmpty ? e.role : "\(e.role) · \(e.subrole)")
            if !e.label.isEmpty { LabeledContent("이름") { Text(e.label).textSelection(.enabled) } }
            if !e.identifier.isEmpty { LabeledContent("식별자") { Text(e.identifier).textSelection(.enabled) } }
            LabeledContent("값") {
                if ax.inspection?.isProtected(e) == true {
                    Label("보호된 값 숨김", systemImage: "lock.fill").foregroundStyle(.secondary)
                } else {
                    Text(e.value.isEmpty ? String(localized: "없음") : e.value).textSelection(.enabled)
                }
            }
            LabeledContent("중심") {
                Text("\(Int(e.center.x.rounded())), \(Int(e.center.y.rounded())) pt").monospacedDigit()
            }
            LabeledContent("크기") {
                Text("\(Int(e.frame.width.rounded()))×\(Int(e.frame.height.rounded())) pt").monospacedDigit()
            }
            LabeledContent("상태", value: statusText(e))
            LabeledContent("접근성 동작") {
                Text(e.actions.isEmpty ? String(localized: "없음") : e.actions.joined(separator: ", "))
                    .foregroundStyle(.secondary)
            }
        } header: {
            HStack(spacing: 6) {
                Text("선택한 요소")
                AXIndexBadge(index: e.index)
            }
        }
    }

    private func statusText(_ e: SimulatorAXElement) -> String {
        var parts: [String] = []
        parts.append(e.offScreen ? String(localized: "화면 밖") : (e.inside ? String(localized: "화면 안") : String(localized: "일부만 보임")))
        parts.append(e.enabled == false ? String(localized: "꺼짐") : String(localized: "켜짐"))
        return parts.joined(separator: " · ")
    }

    // MARK: 기기에 보내기(동작)

    private var blocked: Bool { model.isRunning || ax.busy != nil || model.agentLease != nil }

    private func actSection(_ e: SimulatorAXElement) -> some View {
        Section {
            let refusal = ax.tapRefusal(for: e)
            Button {
                model.axTapSelected()
            } label: {
                Label("선택한 위치 탭", systemImage: "hand.tap.fill")
            }
            .disabled(blocked || refusal != nil)
            .help("요소의 보이는 가운데를 실제로 탭합니다")
            if let refusal {
                Text(refusal).font(.caption).foregroundStyle(.secondary)
            }
            let offered = SimulatorAXAction.allCases.filter { e.actions.contains($0.axName) }
            if offered.isEmpty {
                Text("이 요소가 알리는 접근성 동작이 없습니다").font(.caption).foregroundStyle(.secondary)
            } else {
                HStack(spacing: 8) {
                    ForEach(offered, id: \.self) { action in
                        Button {
                            model.axPerformSelected(action)
                        } label: {
                            Label(action.title, systemImage: action.symbol)
                        }
                        .disabled(blocked || e.enabled == false)
                        .help("\(action.axName)을(를) 터치 없이 보냅니다")
                    }
                }
            }
            if let busy = ax.busy {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("\(busy) 실행 중…").foregroundStyle(.secondary)
                }
            }
            if model.agentLease != nil {
                Label("에이전트가 이 기기를 쓰고 있어 보낼 수 없습니다", systemImage: "person.badge.key")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("기기에 보내기")
        } footer: {
            Text("실행 직전에 앞 앱과 요소의 속성·위치를 다시 확인하고, 달라졌으면 실행하지 않습니다.")
        }
    }

    // MARK: 문자열 편집

    private func editSection(_ e: SimulatorAXElement) -> some View {
        Section {
            if let refusal = ax.inspection?.editRefusal(for: e), ax.inspection?.isProtected(e) == true || e.isSecureField {
                Label("보호된 입력란이라 편집할 수 없습니다", systemImage: "lock.fill")
                    .foregroundStyle(.secondary)
                    .help(refusal)
            } else {
                InspectorField {
                    TextField("새 값", text: $ax.draft)
                        .onSubmit { if canApply(e) { model.axApplyDraft() } }
                        .accessibilityLabel(Text("새 값"))
                }
                HStack(spacing: 8) {
                    Button("적용") { model.axApplyDraft() }
                        .disabled(!canApply(e))
                        .help("입력란을 탭해 포커스를 준 뒤 글자를 바꿉니다")
                    Button("복원") { model.axRestoreLastEdit() }
                        .disabled(blocked || !ax.canRestore)
                        .help("현재 값이 마지막으로 적용한 값과 같을 때만 원래 값으로 되돌립니다")
                    Spacer(minLength: 0)
                }
                if let edit = ax.lastEdit, edit.target.isSameTarget(as: e) {
                    Text("마지막 적용: \u{201C}\(edit.before)\u{201D} → \u{201C}\(edit.after)\u{201D}")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    if !ax.canRestore {
                        Text(ax.stale ? String(localized: "새로 읽은 뒤 복원할 수 있습니다") : String(localized: "현재 값이 마지막 적용값과 달라 복원할 수 없습니다"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                if let refusal = ax.inspection?.editRefusal(for: e) {
                    Text(refusal).font(.caption).foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("문자열 편집")
        }
    }

    private func canApply(_ e: SimulatorAXElement) -> Bool {
        !blocked && !ax.stale && ax.inspection?.editRefusal(for: e) == nil && ax.draft != e.value
    }
}
