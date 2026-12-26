import Foundation

public enum TouchPhase: String, Codable, Sendable {
    case began
    case moved
    case ended
}

public enum ScreenEdge: String, Codable, CaseIterable, Sendable, Identifiable {
    case top
    case bottom
    case left
    case right

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .top: return String(localized: "위")
        case .bottom: return String(localized: "아래")
        case .left: return String(localized: "왼쪽")
        case .right: return String(localized: "오른쪽")
        }
    }

    /// "위에서"처럼 어느 가장자리에서 시작하는지 나타내는 말.
    public var fromLabel: String {
        switch self {
        case .top: return String(localized: "위에서")
        case .bottom: return String(localized: "아래에서")
        case .left: return String(localized: "왼쪽에서")
        case .right: return String(localized: "오른쪽에서")
        }
    }
}

/// 특정 시각에 보낼 손가락 위치 묶음 하나.
public struct TouchSample: Codable, Hashable, Sendable {
    /// 시퀀스 시작부터의 시각(초).
    public var t: Double
    public var phase: TouchPhase
    public var points: [NPoint]
    public var edge: ScreenEdge?

    public init(t: Double, phase: TouchPhase, points: [NPoint], edge: ScreenEdge? = nil) {
        self.t = t
        self.phase = phase
        self.points = points
        self.edge = edge
    }
}

/// 시간 순서대로 정렬된 터치 샘플. 제스처 계획, 녹화, 재생의 공통 형식이다.
/// 규칙: 한 번의 접촉은 began → moved* → ended 이고, 그 사이 손가락 수는 바뀌지 않는다.
public struct TouchSequence: Codable, Hashable, Sendable {
    public var samples: [TouchSample]

    public init(samples: [TouchSample] = []) {
        self.samples = samples
    }

    public var duration: Double { samples.last?.t ?? 0 }
    public var isEmpty: Bool { samples.isEmpty }

    /// 접촉(stroke) 단위로 나눈 손가락 경로. 미리보기 그리기에 쓴다.
    public var strokes: [[[NPoint]]] {
        var result: [[[NPoint]]] = []
        var current: [[NPoint]] = []
        for sample in samples {
            switch sample.phase {
            case .began:
                current = sample.points.map { [$0] }
            case .moved, .ended:
                for (i, p) in sample.points.enumerated() where i < current.count {
                    current[i].append(p)
                }
                if sample.phase == .ended {
                    result.append(current)
                    current = []
                }
            }
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    /// 다른 시퀀스를 gap초 뒤에 이어 붙인다.
    public mutating func append(_ other: TouchSequence, gap: Double) {
        let offset = samples.isEmpty ? 0 : duration + gap
        samples.append(contentsOf: other.samples.map {
            TouchSample(t: $0.t + offset, phase: $0.phase, points: $0.points, edge: $0.edge)
        })
    }

    /// 시각 t에 화면에 닿아 있는 손가락 위치(미리보기 애니메이션용).
    public func activePoints(at t: Double) -> [NPoint] {
        var last: TouchSample?
        for sample in samples {
            if sample.t > t { break }
            last = sample
        }
        guard let last, last.phase != .ended else { return [] }
        return last.points
    }
}

/// 한 번의 접촉(모든 손가락이 함께 닿고 함께 떨어짐)을 샘플로 만드는 도우미.
public struct StrokeBuilder {
    public static let sampleInterval = 1.0 / 60.0

    /// - Parameters:
    ///   - start: 손가락별 시작 위치
    ///   - position: 진행률(0~1, easing 적용 전)에서 손가락별 위치
    ///   - holdBefore: 닿은 채 움직이지 않고 기다리는 시간(롱프레스, 드래그 앤 드롭 들어올리기)
    ///   - duration: 움직이는 시간
    ///   - holdAfter: 움직임이 끝난 뒤 떼기 전까지 머무는 시간(관성 스크롤 방지)
    public static func stroke(fingers: Int,
                              position: (Double, Int) -> NPoint,
                              holdBefore: Double = 0,
                              duration: Double = 0,
                              holdAfter: Double = 0,
                              easing: Easing = .linear,
                              edge: ScreenEdge? = nil) -> TouchSequence {
        let count = max(1, fingers)
        func points(_ progress: Double) -> [NPoint] {
            let eased = easing.apply(progress)
            return (0..<count).map { position(eased, $0).clamped }
        }
        var samples: [TouchSample] = [TouchSample(t: 0, phase: .began, points: points(0), edge: edge)]
        var t = 0.0
        if holdBefore > 0 {
            // 정지 상태에서도 주기적으로 같은 위치를 보내면 일부 인식기가 더 안정적으로 동작한다.
            let ticks = Int(holdBefore / 0.1)
            for i in 0..<ticks {
                samples.append(TouchSample(t: Double(i + 1) * 0.1, phase: .moved, points: points(0), edge: edge))
            }
            t = holdBefore
        }
        if duration > 0 {
            let steps = max(2, Int((duration / sampleInterval).rounded()))
            for i in 1...steps {
                let progress = Double(i) / Double(steps)
                samples.append(TouchSample(t: t + duration * progress, phase: .moved, points: points(progress), edge: edge))
            }
            t += duration
        }
        if holdAfter > 0 {
            samples.append(TouchSample(t: t + holdAfter / 2, phase: .moved, points: points(1), edge: edge))
            t += holdAfter
        }
        samples.append(TouchSample(t: max(t, 0.016), phase: .ended, points: points(1), edge: edge))
        return TouchSequence(samples: samples)
    }
}
