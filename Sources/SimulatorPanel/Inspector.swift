import SwiftUI
import GestureKit

// 오른쪽 인스펙터. 위에 탭 전환 막대, 아래에 탭 내용.
// 탭마다 내용은 Inspector*.swift 파일에 나눠 둔다:
// - InspectorGesture.swift: 제스처
// - InspectorScenario.swift: 시나리오
// - InspectorTest.swift: 테스트
// - InspectorDevice.swift: 기기
// - InspectorAccessibility.swift: 접근성(AX 트리·화면 선택·안전한 탭/동작·문자열 편집)
// - InspectorComponents.swift: 함께 쓰는 행·타일·아래 막대

package struct Inspector: View {
    @EnvironmentObject var model: AppModel

    package init() {}

    package var body: some View {
        VStack(spacing: 0) {
            InspectorTelemetryHeader()
            InspectorContextualHingeCard()
            if model.controller != nil {
                Divider()
            }
            InspectorTabBar(selection: $model.inspectorTab)
            Divider()
            Group {
                switch model.inspectorTab {
                case .gesture: GesturePanel()
                case .scenario: ScenarioPanel()
                case .test: TestPanel()
                case .device: DevicePanel()
                case .accessibility: AccessibilityPanel(ax: model.ax)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }
}

/// 탭 전환. macOS 기본 분할 컨트롤에 ⌥⌘1~4 단축키를 붙인다(Xcode 인스펙터와 같은 자리).
struct InspectorTabBar: View {
    @Binding var selection: InspectorTab

    var body: some View {
        Picker("인스펙터", selection: $selection) {
            ForEach(InspectorTab.allCases) { tab in
                Text(tab.label)
                    .help("\(tab.label) (⌥⌘\(tab.shortcutNumber))")
                    .tag(tab)
            }
        }
        .labelsHidden()
        .pickerStyle(.segmented)
        .controlSize(.large)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 10)
        .background {
            // 보이지 않는 단축키 버튼.
            ForEach(InspectorTab.allCases) { tab in
                Button(tab.label) { selection = tab }
                    .keyboardShortcut(KeyEquivalent(Character("\(tab.shortcutNumber)")), modifiers: [.command, .option])
                    .hidden()
                    .accessibilityHidden(true)
            }
        }
    }
}

extension InspectorTab {
    var shortcutNumber: Int { (Self.allCases.firstIndex(of: self) ?? 0) + 1 }
}
