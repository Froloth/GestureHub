import SwiftUI
import AppKit
import GestureKit

public typealias GesturePreview = GesturePreviewThumbnail

/// 지금 설정한 제스처를 작은 화면 위에 그린다. 손가락 경로, 시작점(빈 원), 끝점(채운 원).
/// 포인터를 올리면 손가락이 실제 시간대로 움직이는 모습을 되풀이해 보여 준다.
public struct GesturePreviewThumbnail: View {
    public let sequence: TouchSequence
    /// 세로 / 가로 비율.
    public let aspect: Double
    public var edge: ScreenEdge?

    @Environment(\.colorScheme) private var colorScheme
    @State private var hovering = false

    public static let box = CGSize(width: 62, height: 118)

    public init(sequence: TouchSequence, aspect: Double, edge: ScreenEdge? = nil) {
        self.sequence = sequence
        self.aspect = aspect
        self.edge = edge
    }

    public var body: some View {
        let size = fittedSize
        let appearance = StageAppearance.current
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !hovering)) { context in
            Canvas { ctx, canvasSize in
                draw(in: &ctx, size: canvasSize, time: context.date.timeIntervalSinceReferenceDate)
            }
        }
        .frame(width: size.width, height: size.height)
        .background(screenShape.fill(Color(nsColor: appearance.canvasNSColor)))
        .overlay(screenShape.strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.18 : 0.12), lineWidth: 1))
        .clipShape(screenShape)
        .frame(width: Self.box.width, height: Self.box.height)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .help("포인터를 올리면 움직임을 재생합니다")
        .accessibilityElement()
        .accessibilityLabel(Text("제스처 미리보기"))
    }

    private var screenShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: min(fittedSize.width, fittedSize.height) * 0.16, style: .continuous)
    }

    /// 상자 안에 비율을 지켜 들어가는 화면 크기.
    public var fittedSize: CGSize {
        let a = max(0.3, aspect)
        let box = Self.box
        var w = box.width
        var h = w * a
        if h > box.height { h = box.height; w = h / a }
        return CGSize(width: w.rounded(), height: h.rounded())
    }

    private func draw(in ctx: inout GraphicsContext, size: CGSize, time: TimeInterval) {
        let appearance = StageAppearance.current
        let accent = Color(nsColor: appearance.accentNSColor)
        func map(_ p: NPoint) -> CGPoint { CGPoint(x: p.x * size.width, y: p.y * size.height) }

        // 가장자리 제스처는 시작 가장자리를 옅게 표시한다.
        if let edge {
            let t: CGFloat = 3
            let rect: CGRect
            switch edge {
            case .top: rect = CGRect(x: 0, y: 0, width: size.width, height: t)
            case .bottom: rect = CGRect(x: 0, y: size.height - t, width: size.width, height: t)
            case .left: rect = CGRect(x: 0, y: 0, width: t, height: size.height)
            case .right: rect = CGRect(x: size.width - t, y: 0, width: t, height: size.height)
            }
            ctx.fill(Path(rect), with: .color(accent.opacity(0.45)))
        }

        let strokes = sequence.strokes
        let dimmed = hovering
        for stroke in strokes {
            for finger in stroke where !finger.isEmpty {
                let points = finger.map(map)
                let moved = points.count > 1 && hypot(points.last!.x - points.first!.x, points.last!.y - points.first!.y) > 1.5
                    || pathLength(points) > 3
                if moved {
                    var path = Path()
                    path.addLines(points)
                    ctx.stroke(path, with: .color(accent.opacity(dimmed ? 0.35 : 0.85)),
                               style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
                    // 시작: 빈 원, 끝: 채운 원.
                    let s = points.first!, e = points.last!
                    ctx.stroke(Path(ellipseIn: CGRect(x: s.x - 3, y: s.y - 3, width: 6, height: 6)),
                               with: .color(accent.opacity(dimmed ? 0.4 : 1)), lineWidth: 1.2)
                    ctx.fill(Path(ellipseIn: CGRect(x: e.x - 2.5, y: e.y - 2.5, width: 5, height: 5)),
                             with: .color(accent.opacity(dimmed ? 0.4 : 1)))
                } else if let p = points.first {
                    // 제자리 터치(탭, 길게 누르기).
                    ctx.fill(Path(ellipseIn: CGRect(x: p.x - 5.5, y: p.y - 5.5, width: 11, height: 11)),
                             with: .color(accent.opacity(dimmed ? 0.18 : 0.28)))
                    ctx.stroke(Path(ellipseIn: CGRect(x: p.x - 5.5, y: p.y - 5.5, width: 11, height: 11)),
                               with: .color(accent.opacity(dimmed ? 0.45 : 0.9)), lineWidth: 1.2)
                }
            }
        }

        // 재생 중이면 지금 닿아 있는 손가락을 그린다.
        if hovering, sequence.duration >= 0 {
            let loop = sequence.duration + 0.7
            let t = time.truncatingRemainder(dividingBy: max(loop, 0.8))
            let touch = Color(nsColor: appearance.touchPreviewNSColor)
            for p in sequence.activePoints(at: t) {
                let c = map(p)
                ctx.fill(Path(ellipseIn: CGRect(x: c.x - 6, y: c.y - 6, width: 12, height: 12)), with: .color(touch.opacity(0.25)))
                ctx.fill(Path(ellipseIn: CGRect(x: c.x - 3.5, y: c.y - 3.5, width: 7, height: 7)), with: .color(touch))
            }
        }
    }

    private func pathLength(_ points: [CGPoint]) -> CGFloat {
        zip(points, points.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
    }
}
