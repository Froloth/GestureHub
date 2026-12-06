import Foundation

public enum GestureKind: String, Codable, CaseIterable, Sendable, Identifiable {
    case tap
    case longPress
    case drag
    case swipe
    case pinch
    case rotate
    case pinchRotate
    case edgeSwipe
    case dragAndDrop

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .tap: return String(localized: "탭")
        case .longPress: return String(localized: "길게 누르기")
        case .drag: return String(localized: "드래그(팬)")
        case .swipe: return String(localized: "스와이프")
        case .pinch: return String(localized: "핀치")
        case .rotate: return String(localized: "회전")
        case .pinchRotate: return String(localized: "핀치 + 회전")
        case .edgeSwipe: return String(localized: "가장자리 스와이프")
        case .dragAndDrop: return String(localized: "드래그 앤 드롭")
        }
    }

    public var symbol: String {
        switch self {
        case .tap: return "hand.tap"
        case .longPress: return "hand.point.up.braille"
        case .drag: return "hand.draw"
        case .swipe: return "arrow.up.and.down.and.arrow.left.and.right"
        case .pinch: return "arrow.up.left.and.arrow.down.right"
        case .rotate: return "arrow.trianglehead.2.clockwise.rotate.90"
        case .pinchRotate: return "rotate.3d"
        case .edgeSwipe: return "rectangle.bottomthird.inset.filled"
        case .dragAndDrop: return "square.and.arrow.down.on.square"
        }
    }

    /// 손가락 수를 바꿀 수 있는 제스처인지.
    public var supportsFingerCount: Bool { self != .edgeSwipe && self != .dragAndDrop }
    public var minimumFingers: Int { (self == .pinch || self == .rotate || self == .pinchRotate) ? 2 : 1 }
    public var usesEndPoint: Bool { self == .drag || self == .dragAndDrop }
}

public enum SwipeDirection: String, Codable, CaseIterable, Sendable, Identifiable {
    case up
    case down
    case left
    case right

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .up: return String(localized: "위로")
        case .down: return String(localized: "아래로")
        case .left: return String(localized: "왼쪽으로")
        case .right: return String(localized: "오른쪽으로")
        }
    }

    var vector: NPoint {
        switch self {
        case .up: return NPoint(0, -1)
        case .down: return NPoint(0, 1)
        case .left: return NPoint(-1, 0)
        case .right: return NPoint(1, 0)
        }
    }
}

/// 제스처 하나의 설정값. 거리·간격은 화면 가로 길이 대비 비율이다.
public struct GestureSpec: Codable, Hashable, Sendable {
    public var kind: GestureKind
    public var center: NPoint = .center
    /// 드래그·드래그 앤 드롭의 도착점.
    public var end: NPoint = NPoint(0.5, 0.25)
    public var fingers: Int = 1
    /// 나란히 놓인 손가락 사이 간격(가로 대비).
    public var spacing: Double = 0.12
    public var taps: Int = 1
    /// 연속 탭 사이 간격(초).
    public var tapInterval: Double = 0.12
    /// 탭에서 닿아 있는 시간, 길게 누르기에서 누르는 시간(초).
    public var pressDuration: Double = 0.06
    /// 움직이기 전에 누르고 있는 시간(초).
    public var holdBefore: Double = 0
    /// 움직이는 시간(초).
    public var duration: Double = 0.4
    /// 움직임이 끝난 뒤 떼기 전 머무는 시간(초).
    public var holdAfter: Double = 0
    public var direction: SwipeDirection = .up
    /// 스와이프·가장자리 스와이프 이동 거리(가로 대비).
    public var distance: Double = 0.4
    /// 핀치·회전 시작 반지름(중심에서 손가락까지, 가로 대비).
    public var startRadius: Double = 0.08
    /// 핀치·회전 끝 반지름.
    public var endRadius: Double = 0.25
    /// 회전 각도(도, 양수는 시계 방향).
    public var rotation: Double = 90
    public var edge: ScreenEdge = .bottom
    public var easing: Easing = .easeInOut

    public init(kind: GestureKind) {
        self.kind = kind
        switch kind {
        case .tap:
            pressDuration = 0.06
        case .longPress:
            pressDuration = 1.0
        case .drag:
            center = NPoint(0.5, 0.65)
            end = NPoint(0.5, 0.35)
            duration = 0.6
            holdAfter = 0.15
        case .swipe:
            duration = 0.15
            distance = 0.5
            easing = .easeIn
        case .pinch:
            fingers = 2
            startRadius = 0.08
            endRadius = 0.28
            duration = 0.6
        case .rotate:
            fingers = 2
            startRadius = 0.18
            endRadius = 0.18
            rotation = 90
            duration = 0.7
        case .pinchRotate:
            fingers = 2
            startRadius = 0.1
            endRadius = 0.25
            rotation = 60
            duration = 0.8
        case .edgeSwipe:
            edge = .bottom
            center = NPoint(0.5, 0.5)
            distance = 0.45
            duration = 0.3
            // 시스템 엣지 제스처는 손을 뗄 때 속도가 있어야 완료된다(감속 곡선이면 취소로 판단해 되돌아간다).
            easing = .linear
        case .dragAndDrop:
            center = NPoint(0.3, 0.4)
            end = NPoint(0.7, 0.6)
            holdBefore = 0.8
            duration = 0.8
            holdAfter = 0.3
        }
    }

    public var summary: String {
        var parts: [String] = [kind.label]
        if kind.supportsFingerCount { parts.append(String(localized: "\(fingers)손가락")) }
        switch kind {
        case .tap:
            if taps > 1 { parts.append(String(localized: "\(taps)번")) }
        case .longPress:
            parts.append(String(localized: "\(pressDuration, format: .number.precision(.fractionLength(1)))초"))
        case .swipe:
            parts.append(direction.label)
        case .pinch:
            parts.append(endRadius >= startRadius ? String(localized: "벌리기") : String(localized: "오므리기"))
        case .rotate, .pinchRotate:
            parts.append(String(format: "%.0f°", rotation))
        case .edgeSwipe:
            parts.append(edge.fromLabel)
        default:
            break
        }
        return parts.joined(separator: " · ")
    }
}

public extension GestureSpec {
    /// 손가락을 가로로 나란히 놓았을 때 i번째 손가락의 위치.
    func lineOffset(_ i: Int, count: Int, geometry: ScreenGeometry) -> NPoint {
        let offset = (Double(i) - Double(count - 1) / 2) * spacing
        return NPoint(offset, 0)
    }

    /// 실제로 보낼 터치 샘플로 바꾼다.
    func plan(geometry: ScreenGeometry) -> TouchSequence {
        let n = max(kind.supportsFingerCount ? fingers : 1, kind.minimumFingers)
        func line(_ base: NPoint, _ i: Int) -> NPoint {
            base + lineOffset(i, count: n, geometry: geometry)
        }

        switch kind {
        case .tap:
            var seq = TouchSequence()
            for _ in 0..<max(1, taps) {
                let stroke = StrokeBuilder.stroke(fingers: n, position: { _, i in line(center, i) },
                                                  holdBefore: 0, duration: 0, holdAfter: pressDuration)
                seq.append(stroke, gap: tapInterval)
            }
            return seq

        case .longPress:
            return StrokeBuilder.stroke(fingers: n, position: { _, i in line(center, i) },
                                        holdBefore: pressDuration, duration: 0, holdAfter: 0.05)

        case .drag, .dragAndDrop:
            let delta = end - center
            return StrokeBuilder.stroke(fingers: n, position: { t, i in line(center, i) + delta * t },
                                        holdBefore: holdBefore, duration: duration, holdAfter: holdAfter,
                                        easing: easing)

        case .swipe:
            let v = direction.vector
            // 세로 이동 거리는 화면비를 반영해 실제 거리가 가로 기준 distance가 되도록 맞춘다.
            let travel = NPoint(v.x * distance, v.y * distance / geometry.aspect)
            let start = center - travel * 0.5
            return StrokeBuilder.stroke(fingers: n, position: { t, i in line(start, i) + travel * t },
                                        holdBefore: holdBefore, duration: duration, holdAfter: holdAfter,
                                        easing: easing)

        case .pinch, .rotate, .pinchRotate:
            let baseAngle = n == 2 ? -45.0 : -90.0
            let r0 = startRadius
            let r1 = kind == .rotate ? startRadius : endRadius
            let sweep = kind == .pinch ? 0 : rotation
            return StrokeBuilder.stroke(fingers: n, position: { t, i in
                let radius = r0 + (r1 - r0) * t
                let angle = baseAngle + 360.0 / Double(n) * Double(i) + sweep * t
                return geometry.point(around: center, radius: radius, degrees: angle)
            }, holdBefore: holdBefore, duration: duration, holdAfter: holdAfter, easing: easing)

        case .edgeSwipe:
            let travelX = distance
            let travelY = distance / geometry.aspect
            let start: NPoint
            let travel: NPoint
            switch edge {
            case .top:
                start = NPoint(center.x, 0.001)
                travel = NPoint(0, travelY)
            case .bottom:
                start = NPoint(center.x, 0.999)
                travel = NPoint(0, -travelY)
            case .left:
                start = NPoint(0.001, center.y)
                travel = NPoint(travelX, 0)
            case .right:
                start = NPoint(0.999, center.y)
                travel = NPoint(-travelX, 0)
            }
            return StrokeBuilder.stroke(fingers: 1, position: { t, _ in start + travel * t },
                                        holdBefore: holdBefore, duration: duration, holdAfter: holdAfter,
                                        easing: easing, edge: edge)
        }
    }
}
