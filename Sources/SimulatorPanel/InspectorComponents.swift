import SwiftUI
import GestureKit

// 인스펙터 탭들이 함께 쓰는 작은 부품. 값 열 폭, 행 모양, 타일 버튼을 한곳에서 맞춘다.

enum InspectorMetrics {
    /// 슬라이더·스테퍼 옆 값 표시 폭. 모든 행의 값이 같은 세로줄에 서도록 한 값을 쓴다.
    static let valueWidth: CGFloat = 50
    /// 좌표 입력칸 폭.
    static let coordinateWidth: CGFloat = 50
    /// 타일 모서리.
    static let tileRadius: CGFloat = 8
}

// MARK: - 값 행

/// 오른쪽 값 열. 고정폭, 고정폭 숫자, 보조 색.
struct InspectorValue: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .frame(width: InspectorMetrics.valueWidth, alignment: .trailing)
    }
}

/// 슬라이더 값 표시 방식. 단위가 붙는 값은 숫자와 단위를 한 문장으로 번역한다.
struct SliderValueFormat {
    let text: (Double) -> String

    /// 단위 없는 소수. 예: 0.25
    static func decimal(_ digits: Int) -> SliderValueFormat {
        SliderValueFormat { $0.formatted(.number.precision(.fractionLength(digits))) }
    }

    /// 초 단위. 예: 0.25초
    static func seconds(_ digits: Int) -> SliderValueFormat {
        SliderValueFormat { String(localized: "\($0, format: .number.precision(.fractionLength(digits)))초") }
    }

    /// 각도. 예: 90°
    static let degrees = SliderValueFormat { "\($0.formatted(.number.precision(.fractionLength(0))))°" }
}

/// 스테퍼 값 단위. 숫자와 단위를 한 문장으로 번역한다.
enum StepperUnit {
    /// 개
    case items
    /// 번
    case times
    /// 칸
    case notches

    func text(_ value: Int) -> String {
        switch self {
        case .items: String(localized: "\(value)개")
        case .times: String(localized: "\(value)번")
        case .notches: String(localized: "\(value)칸")
        }
    }
}

/// 이름 · 슬라이더 · 값. 값은 오른쪽 값 열에 맞춘다.
struct SliderRow: View {
    let title: LocalizedStringKey
    @Binding var value: Double
    let range: ClosedRange<Double>
    let format: SliderValueFormat

    var body: some View {
        LabeledContent {
            HStack(spacing: 10) {
                Slider(value: $value, in: range) { Text(title) }
                    .labelsHidden()
                    .controlSize(.small)
                    .accessibilityValue(Text(format.text(value)))
                InspectorValue(format.text(value))
                    .accessibilityHidden(true)
            }
        } label: {
            Text(title)
        }
    }
}

/// 이름 · 스테퍼 · 값. 값은 슬라이더 행과 같은 값 열에 선다.
struct StepperRow: View {
    let title: LocalizedStringKey
    @Binding var value: Int
    let range: ClosedRange<Int>
    var step: Int = 1
    let unit: StepperUnit

    var body: some View {
        LabeledContent {
            // macOS 관례대로 값 오른쪽에 스테퍼를 둔다("1개 ⌃⌄").
            HStack(spacing: 6) {
                Text(unit.text(value))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Stepper(title, value: $value, in: range, step: step)
                    .labelsHidden()
                    .controlSize(.small)
                    .accessibilityValue(Text(unit.text(value)))
            }
        } label: {
            Text(title)
        }
    }
}

/// 정규화 좌표(0~1) 한 쌍을 X·Y 입력칸으로 고친다.
struct PointField: View {
    let title: String
    @Binding var point: NPoint

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 8) {
                axis("X", value: $point.x)
                axis("Y", value: $point.y)
            }
        }
    }

    private func axis(_ name: String, value: Binding<Double>) -> some View {
        HStack(spacing: 4) {
            Text(name)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            InspectorNumberField(label: "\(title) \(name)", value: value)
        }
    }
}

/// 숫자 입력칸.
struct InspectorNumberField: View {
    let label: String
    @Binding var value: Double
    var fractionDigits = 3
    var width: CGFloat = InspectorMetrics.coordinateWidth

    var body: some View {
        InspectorField {
            TextField(label, value: $value, format: .number.precision(.fractionLength(fractionDigits)))
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
        }
        .frame(width: width)
        .accessibilityLabel(Text(label))
    }
}

/// 입력칸 겉모양. 회색 카드 위에서도 또렷하도록 밝은 면과 얇은 테두리를 쓰고, 포커스가 오면 강조색 테두리를 두른다.
struct InspectorField<Content: View>: View {
    @ViewBuilder var content: Content
    @FocusState private var focused: Bool
    @Environment(\.theme) private var theme
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        content
            .labelsHidden()
            .textFieldStyle(.plain)
            .focused($focused)
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(shape.fill(theme.elevated.opacity(isEnabled ? 1 : 0.5)))
            .overlay(shape.strokeBorder(focused ? theme.accent : theme.separator, lineWidth: focused ? 1.5 : 1))
            .animation(.easeOut(duration: 0.12), value: focused)
    }
}

// MARK: - 타일

/// 아이콘 위, 이름 아래의 작은 타일. 고르는 타일(제스처 종류)과 누르는 타일(기기 버튼)에 함께 쓴다.
/// 선택은 강조색을 옅게 깔고 테두리만 강조색으로 둔다. 진한 채움은 쓰지 않는다.
struct InspectorTileStyle: ButtonStyle {
    var selected = false
    var height: CGFloat = 50

    func makeBody(configuration: Configuration) -> some View {
        InspectorTile(configuration: configuration, selected: selected, height: height)
    }
}

private struct InspectorTile: View {
    let configuration: ButtonStyleConfiguration
    let selected: Bool
    let height: CGFloat
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.theme) private var theme
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: InspectorMetrics.tileRadius, style: .continuous)
        configuration.label
            .foregroundStyle(selected ? AnyShapeStyle(theme.accent) : AnyShapeStyle(.primary))
            .frame(maxWidth: .infinity, minHeight: height)
            .background(shape.fill(fill))
            .overlay(shape.strokeBorder(stroke, lineWidth: 1))
            .contentShape(shape)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(isEnabled ? 1 : 0.45)
            .animation(.snappy(duration: 0.15), value: configuration.isPressed)
            .animation(.easeOut(duration: 0.12), value: hovering)
            .animation(.snappy(duration: 0.2), value: selected)
            .onHover { hovering = $0 && isEnabled }
    }

    private var fill: Color {
        let dark = colorScheme == .dark
        if selected { return theme.accent.opacity(dark ? 0.24 : 0.14) }
        if configuration.isPressed { return Color.primary.opacity(dark ? 0.16 : 0.10) }
        if hovering { return Color.primary.opacity(dark ? 0.11 : 0.07) }
        return Color.primary.opacity(dark ? 0.06 : 0.04)
    }

    private var stroke: Color {
        selected ? theme.accent.opacity(0.6) : .clear
    }
}

/// 타일 안 내용: 아이콘과 짧은 이름.
struct InspectorTileLabel: View {
    let title: String
    let symbol: String
    var emphasized = false
    /// 외부 아이콘 세트의 SVG 이름. 있으면 symbol 대신 쓰고, 파일이 없으면 symbol로 돌아간다.
    var iconName: String? = nil
    var iconSet: IconSet = .phosphor

    var body: some View {
        VStack(spacing: 4) {
            Group {
                if let iconName {
                    AppIcon(name: iconName, set: iconSet, fallback: symbol, size: iconSet == .phosphor ? 19 : 17)
                } else {
                    Image(systemName: symbol)
                        .font(.system(size: 15, weight: .regular))
                        .symbolRenderingMode(.hierarchical)
                }
            }
            .frame(height: 19)
            Text(title)
                .font(.system(size: 11, weight: emphasized ? .semibold : .regular))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 6)
    }
}

/// 버튼 타일 격자. 칸 수를 정해 행마다 폭을 맞춘다.
struct InspectorTileGrid<Content: View>: View {
    var columns = 3
    @ViewBuilder var content: Content

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: columns), spacing: 6) {
            content
        }
        .padding(.vertical, 2)
    }
}

/// 누르면 바로 동작하는 타일 하나.
struct ActionTile: View {
    let title: String
    let symbol: String
    /// Lucide 아이콘 이름. 파일이 없으면 symbol(SF Symbol)을 쓴다.
    var icon: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            InspectorTileLabel(title: title, symbol: symbol, iconName: icon, iconSet: .lucide)
        }
        .buttonStyle(InspectorTileStyle(height: 48))
        .help(title)
        .accessibilityLabel(Text(title))
    }
}

// MARK: - 아래 막대

/// 탭 맨 아래 주 동작 막대. 같은 높이와 여백을 쓰도록 모든 탭이 이것을 쓴다.
struct InspectorActionBar<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 8) { content }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(minHeight: 48)
        }
        // 따로 재질을 깔지 않는다. 깔면 테마 바탕과 다른 흰색·회색 띠가 생긴다.
    }
}

/// 섹션 머리글 옆에 붙는 작은 보조 글.
struct SectionHeaderLabel: View {
    let title: LocalizedStringKey
    var trailing: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
            Spacer(minLength: 8)
            if let trailing {
                Text(trailing)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textCase(nil)
            }
        }
    }
}
