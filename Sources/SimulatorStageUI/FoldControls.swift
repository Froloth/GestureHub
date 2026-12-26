import SwiftUI
import AppKit
import GestureKit

public typealias FoldBar<Host: SimulatorStageHost> = FoldControls<Host>

/// 접는 기기(iPhone Duo) 조작: 접힘 상태 세 가지와 힌지 각도. 기기 아래 조작 바 안에 다른 버튼과 같은 규격으로 들어간다.
public struct FoldControls<Host: SimulatorStageHost>: View {
    @ObservedObject public var model: Host
    @State private var angle: Double = 180
    @State private var editing = false
    @State private var showAngle = false

    public init(model: Host) {
        self.model = model
    }

    private var current: HingePosture? { model.hingePosition.map { HingePosture(position: $0) } }

    public var body: some View {
        Group {
            ForEach(HingePosture.allCases) { posture in
                postureButton(posture)
            }
            Button {
                showAngle.toggle()
            } label: {
                // 기기 각도를 아직 읽지 못했으면 지어낸 값(180°) 대신 —°로 둔다.
                Text(model.hingePosition == nil ? "—°" : "\(Int(angle))°")
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .frame(width: 40, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help("힌지 각도")
            .accessibilityLabel(model.hingePosition == nil ? Text("힌지 각도 모름") : Text("힌지 각도 \(Int(angle))도"))
            .popover(isPresented: $showAngle, arrowEdge: .top) {
                HingeAnglePanel(model: model, angle: $angle, editing: $editing)
            }
        }
        .onAppear { if let value = model.hingePosition { angle = value * 180 } }
        .onChange(of: model.hingePosition) { _, value in
            if !editing, let value { angle = value * 180 }
        }
    }

    private func postureButton(_ posture: HingePosture) -> some View {
        let selected = current == posture
        let accent = Color(nsColor: StageAppearance.current.accentNSColor)
        return Button {
            angle = posture.position * 180
            model.setHinge(posture.position)
        } label: {
            FoldPostureIcon(posture: posture)
                .stroke(style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                .frame(width: 17, height: 13)
                .frame(width: 32, height: 28)
                .background {
                    if selected {
                        RoundedRectangle(cornerRadius: 7, style: .continuous).fill(accent.opacity(0.14))
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .foregroundStyle(selected ? AnyShapeStyle(accent) : AnyShapeStyle(.secondary))
        .help(posture.help)
        .accessibilityLabel(Text(posture.label))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// 힌지 각도 팝오버 내용: 각도 슬라이더, 켜진 화면, 설명.
public struct HingeAnglePanel<Host: SimulatorStageHost>: View {
    @ObservedObject public var model: Host
    @Binding public var angle: Double
    @Binding public var editing: Bool

    public init(model: Host, angle: Binding<Double>, editing: Binding<Bool>) {
        self.model = model
        self._angle = angle
        self._editing = editing
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("힌지 각도").font(.headline)
                Spacer()
                Text(model.hingePosition == nil ? "—°" : "\(Int(angle))°").monospacedDigit().foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                Text("0°").font(.caption).foregroundStyle(.secondary)
                Slider(value: Binding(get: { angle }, set: { angle = ($0 / 5).rounded() * 5 }), in: 0...180) { isEditing in
                    editing = isEditing
                    if !isEditing { model.setHinge(angle / 180) }
                }
                .accessibilityLabel(Text("힌지 각도"))
                Text("180°").font(.caption).foregroundStyle(.secondary)
            }
            if let role = model.litDisplayRole {
                HStack {
                    Text("켜진 화면")
                    Spacer()
                    Text(model.isMovingHinge ? String(localized: "바뀌는 중…") : role).foregroundStyle(.secondary)
                }
                .font(.callout)
            }
            Text("놓으면 그 각도로 움직입니다. 켜지는 화면은 실제 기기처럼 iOS가 정합니다. 펼친 채로 조금씩 접으면 안쪽 화면이 유지되고, 한 번에 접으면 바깥 화면으로 바뀝니다.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(width: 260)
    }
}

public extension HingePosture {
    var help: String {
        switch self {
        case .closed: return String(localized: "닫힘: 바깥 화면 (⌃⌘1)")
        case .book: return String(localized: "반쯤 펼침: 100° (⌃⌘2)")
        case .open: return String(localized: "펼침: 안쪽 화면 (⌃⌘3)")
        }
    }

    var shortcut: KeyEquivalent {
        switch self {
        case .closed: return "1"
        case .book: return "2"
        case .open: return "3"
        }
    }
}

/// 접힘 상태 아이콘. 닫힘은 한 장, 반쯤 펼침은 가운데 접힌 두 장을 앞에서 본 모습, 펼침은 접는 선이 있는 넓은 한 장.
public struct FoldPostureIcon: Shape {
    public let posture: HingePosture

    public init(posture: HingePosture) {
        self.posture = posture
    }

    public func path(in rect: CGRect) -> Path {
        let h = rect.height, mid = rect.midX
        var p = Path()
        switch posture {
        case .closed:
            let w = h * 0.72
            let r = CGRect(x: mid - w / 2, y: rect.minY, width: w, height: h)
            p.addRoundedRect(in: r, cornerSize: CGSize(width: 2.6, height: 2.6), style: .continuous)
            p.move(to: CGPoint(x: mid - w * 0.18, y: r.maxY - 2.6))
            p.addLine(to: CGPoint(x: mid + w * 0.18, y: r.maxY - 2.6))
        case .book:
            let half = rect.width * 0.42, inset = h * 0.16
            let left = mid - half, right = mid + half
            p.move(to: CGPoint(x: mid, y: rect.minY))
            p.addLine(to: CGPoint(x: left, y: rect.minY + inset))
            p.addLine(to: CGPoint(x: left, y: rect.maxY - inset))
            p.addLine(to: CGPoint(x: mid, y: rect.maxY))
            p.addLine(to: CGPoint(x: right, y: rect.maxY - inset))
            p.addLine(to: CGPoint(x: right, y: rect.minY + inset))
            p.closeSubpath()
            p.move(to: CGPoint(x: mid, y: rect.minY))
            p.addLine(to: CGPoint(x: mid, y: rect.maxY))
        case .open:
            let w = rect.width
            let r = CGRect(x: mid - w / 2, y: rect.minY + h * 0.06, width: w, height: h * 0.88)
            p.addRoundedRect(in: r, cornerSize: CGSize(width: 2.6, height: 2.6), style: .continuous)
            for y in stride(from: r.minY + 2.4, to: r.maxY - 2, by: 3.4) {
                p.move(to: CGPoint(x: mid, y: y))
                p.addLine(to: CGPoint(x: mid, y: min(y + 1.4, r.maxY - 2)))
            }
        }
        return p
    }
}
