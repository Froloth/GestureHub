import SwiftUI
import simd

/// Number formatting for the metrics strip. Fixed fraction digits keep columns from shifting.
public enum ViewInspectorMetricsFormat {
    public static func points(_ value: Float) -> String { String(format: "%.1f", Double(value)) }
    public static func unit(_ value: Double) -> String { String(format: "%.2f", value) }
    public static func degrees(_ radians: Float) -> String { String(format: "%.0f°", Double(radians) * 180 / .pi) }
    /// Bounding box of a node's fixed-space corners as `x, y` and `width × height`, or `nil` without geometry.
    public static func bounds(corners: [SIMD2<Float>]) -> (origin: String, size: String)? {
        guard let first = corners.first else { return nil }
        let lo = corners.reduce(first, simd_min), hi = corners.reduce(first, simd_max)
        return ("\(points(lo.x)), \(points(lo.y))", "\(points(hi.x - lo.x)) × \(points(hi.y - lo.y))")
    }
}

/// Observable values shown in the metrics strip. The window controller writes them on the main thread.
final class ViewInspectorMetrics: ObservableObject {
    struct Selection: Equatable {
        var title: String, origin, size: String?, depth: Int?, alpha: Double?, hidden: Bool?
    }
    @Published var phase: ViewInspectorPhase = .idle
    /// A previous capture is still shown, read-only.
    @Published var retainsCapture = false
    @Published var viewCount = 0
    @Published var selection: Selection?
    @Published var camera = ViewInspectorCamera()
}

/// Phase, counts, the selected view's frame and depth, and the camera pose.
/// Every number uses monospaced digits so the strip does not jitter while the camera moves.
struct ViewInspectorMetricsView: View {
    @ObservedObject var metrics: ViewInspectorMetrics

    private var phase: (title: String, symbol: String) {
        switch metrics.phase {
        case .idle: (metrics.retainsCapture ? "이전 캡처 · 읽기 전용" : "캡처 전", metrics.retainsCapture ? "clock.arrow.circlepath" : "circle.dashed")
        case .capturing: ("캡처 중", "hourglass")
        case .ready: ("캡처 준비됨", "checkmark.circle")
        case .failed: ("캡처 실패", "exclamationmark.triangle")
        }
    }
    private func metric(_ name: String, _ value: String) -> some View {
        HStack(spacing: 4) {
            Text(name).foregroundStyle(.secondary)
            Text(value).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 12) {
                // The state is carried by the symbol and the words, not by color alone.
                Label(phase.title, systemImage: phase.symbol)
                metric("뷰", "\(metrics.viewCount)")
                metric("깊이 간격", "\(ViewInspectorMetricsFormat.points(metrics.camera.explosion)) pt")
                metric("회전", "\(ViewInspectorMetricsFormat.degrees(metrics.camera.yaw)) / \(ViewInspectorMetricsFormat.degrees(metrics.camera.pitch))")
                metric("확대", "\(ViewInspectorMetricsFormat.unit(Double(metrics.camera.zoom)))×")
            }
            if case .failed(let reason) = metrics.phase {
                Text(reason).foregroundStyle(.secondary).lineLimit(3).textSelection(.enabled)
            }
            if let selection = metrics.selection {
                HStack(spacing: 12) {
                    Text(selection.title).lineLimit(1).truncationMode(.middle)
                    metric("원점", selection.origin ?? "확인 불가")
                    metric("크기", selection.size ?? "확인 불가")
                    metric("깊이", selection.depth.map { "\($0)" } ?? "—")
                    metric("alpha", selection.alpha.map(ViewInspectorMetricsFormat.unit) ?? "—")
                    metric("hidden", selection.hidden.map { $0 ? "예" : "아니요" } ?? "—")
                }
            }
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
