import Foundation
import CoreGraphics

/// 화면 기준 0~1 비율 좌표. (0,0)은 세로 화면의 좌상단, (1,1)은 우하단이다.
public struct NPoint: Codable, Hashable, Sendable, CustomStringConvertible {
    public var x: Double
    public var y: Double

    public init(_ x: Double, _ y: Double) {
        self.x = x
        self.y = y
    }

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public static let center = NPoint(0.5, 0.5)

    public var cgPoint: CGPoint { CGPoint(x: x, y: y) }

    public var clamped: NPoint {
        NPoint(min(max(x, 0.0005), 0.9995), min(max(y, 0.0005), 0.9995))
    }

    public var description: String { String(format: "(%.3f, %.3f)", x, y) }

    public static func + (a: NPoint, b: NPoint) -> NPoint { NPoint(a.x + b.x, a.y + b.y) }
    public static func - (a: NPoint, b: NPoint) -> NPoint { NPoint(a.x - b.x, a.y - b.y) }
    public static func * (a: NPoint, s: Double) -> NPoint { NPoint(a.x * s, a.y * s) }

    public func lerp(to other: NPoint, _ t: Double) -> NPoint {
        NPoint(x + (other.x - x) * t, y + (other.y - y) * t)
    }
}

/// 비율 좌표와 "물리" 좌표(가로 1 기준, 세로는 화면비만큼 늘어난 좌표)를 오간다.
/// 원형 배치(핀치·회전)는 화면비를 고려해야 실제로 둥글게 놓인다.
public struct ScreenGeometry: Sendable, Hashable {
    /// 세로 / 가로 비율. 예: 1206×2622 → 2.174
    public var aspect: Double

    public init(pixelSize: CGSize) {
        aspect = pixelSize.width > 0 ? Double(pixelSize.height / pixelSize.width) : 2.0
    }

    public init(aspect: Double) {
        self.aspect = aspect
    }

    public func toPhysical(_ p: NPoint) -> NPoint { NPoint(p.x, p.y * aspect) }
    public func toNormalized(_ p: NPoint) -> NPoint { NPoint(p.x, p.y / aspect) }

    /// 중심에서 각도(도, 0 = 오른쪽, 시계 방향)와 거리(가로 대비 비율)만큼 떨어진 점.
    public func point(around center: NPoint, radius: Double, degrees: Double) -> NPoint {
        let c = toPhysical(center)
        let r = degrees * .pi / 180
        return toNormalized(NPoint(c.x + cos(r) * radius, c.y + sin(r) * radius))
    }
}

public enum Easing: String, Codable, CaseIterable, Sendable, Identifiable {
    case linear
    case easeIn
    case easeOut
    case easeInOut

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .linear: return String(localized: "일정")
        case .easeIn: return String(localized: "점점 빠르게")
        case .easeOut: return String(localized: "점점 느리게")
        case .easeInOut: return String(localized: "부드럽게")
        }
    }

    public func apply(_ t: Double) -> Double {
        let t = min(max(t, 0), 1)
        switch self {
        case .linear: return t
        case .easeIn: return t * t
        case .easeOut: return 1 - (1 - t) * (1 - t)
        case .easeInOut: return t < 0.5 ? 2 * t * t : 1 - pow(-2 * t + 2, 2) / 2
        }
    }
}
