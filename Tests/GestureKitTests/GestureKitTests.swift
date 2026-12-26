import Testing
import Foundation
import CoreGraphics
@testable import GestureCore
@testable import SimulatorEngine
@testable import SimulatorTurbo
@testable import GestureKit

private let iPhone = ScreenGeometry(aspect: 2622.0 / 1206.0)

private func phases(_ seq: TouchSequence) -> [TouchPhase] { seq.samples.map(\.phase) }

@Test func tapProducesBeganAndEndedPerTap() {
    var spec = GestureSpec(kind: .tap)
    spec.taps = 3
    spec.fingers = 2
    let seq = spec.plan(geometry: iPhone)
    #expect(phases(seq).filter { $0 == .began }.count == 3)
    #expect(phases(seq).filter { $0 == .ended }.count == 3)
    #expect(seq.samples.allSatisfy { $0.points.count == 2 })
    // 시간은 단조 증가해야 한다.
    #expect(zip(seq.samples, seq.samples.dropFirst()).allSatisfy { $0.t <= $1.t })
}

@Test func fingerCountIsConstantWithinStroke() {
    for kind in GestureKind.allCases {
        var spec = GestureSpec(kind: kind)
        if kind.supportsFingerCount { spec.fingers = 4 }
        let seq = spec.plan(geometry: iPhone)
        for stroke in seq.strokes {
            let counts = Set(stroke.map(\.count))
            #expect(counts.count == 1, "\(kind) 경로 길이가 손가락마다 다릅니다")
        }
        #expect(seq.samples.first?.phase == .began, "\(kind)")
        #expect(seq.samples.last?.phase == .ended, "\(kind)")
    }
}

@Test func pinchOutSpreadsFingersOnCircle() {
    var spec = GestureSpec(kind: .pinch)
    spec.fingers = 3
    spec.startRadius = 0.1
    spec.endRadius = 0.3
    let seq = spec.plan(geometry: iPhone)
    func radius(_ p: NPoint) -> Double {
        let a = iPhone.toPhysical(p)
        let c = iPhone.toPhysical(spec.center)
        return hypot(a.x - c.x, a.y - c.y)
    }
    let first = seq.samples.first!.points
    let last = seq.samples.last!.points
    for p in first { #expect(abs(radius(p) - 0.1) < 0.001) }
    for p in last { #expect(abs(radius(p) - 0.3) < 0.001) }
}

@Test func rotateKeepsRadiusAndTurnsByAngle() {
    var spec = GestureSpec(kind: .rotate)
    spec.rotation = 90
    let seq = spec.plan(geometry: iPhone)
    let c = iPhone.toPhysical(spec.center)
    let p0 = iPhone.toPhysical(seq.samples.first!.points[0])
    let p1 = iPhone.toPhysical(seq.samples.last!.points[0])
    let a0 = atan2(p0.y - c.y, p0.x - c.x) * 180 / .pi
    let a1 = atan2(p1.y - c.y, p1.x - c.x) * 180 / .pi
    var delta = a1 - a0
    if delta < -180 { delta += 360 }
    #expect(abs(delta - 90) < 0.5)
}

@Test func swipeMovesInDirection() {
    for direction in SwipeDirection.allCases {
        var spec = GestureSpec(kind: .swipe)
        spec.direction = direction
        let seq = spec.plan(geometry: iPhone)
        let start = seq.samples.first!.points[0]
        let end = seq.samples.last!.points[0]
        switch direction {
        case .up: #expect(end.y < start.y)
        case .down: #expect(end.y > start.y)
        case .left: #expect(end.x < start.x)
        case .right: #expect(end.x > start.x)
        }
    }
}

@Test func edgeSwipeStartsAtEdgeWithFlag() {
    var spec = GestureSpec(kind: .edgeSwipe)
    spec.edge = .bottom
    let seq = spec.plan(geometry: iPhone)
    #expect(seq.samples.allSatisfy { $0.edge == .bottom })
    #expect(seq.samples.first!.points[0].y > 0.99)
}

@Test func pointsStayOnScreen() {
    var spec = GestureSpec(kind: .pinch)
    spec.center = NPoint(0.05, 0.05)
    spec.endRadius = 0.6
    let seq = spec.plan(geometry: iPhone)
    for sample in seq.samples {
        for p in sample.points {
            #expect(p.x > 0 && p.x < 1 && p.y > 0 && p.y < 1)
        }
    }
}

@Test func scenarioRoundTripsThroughJSON() throws {
    var spec = GestureSpec(kind: .pinchRotate)
    spec.fingers = 4
    let scenario = Scenario(name: "테스트", steps: [
        ScenarioStep(.gesture(spec)),
        ScenarioStep(.wait(1.5)),
        ScenarioStep(.button(.home, hold: 0.1)),
        ScenarioStep(.text("hello 안녕")),
        ScenarioStep(.touches(GestureSpec(kind: .tap).plan(geometry: iPhone))),
        ScenarioStep(.orientation(.landscapeLeft)),
        ScenarioStep(.shake),
    ])
    let data = try JSONEncoder().encode(scenario)
    let decoded = try JSONDecoder().decode(Scenario.self, from: data)
    #expect(decoded == scenario)
}

@Test func keyboardMapsUSCharacters() {
    #expect(Keyboard.canType("Hello, World! 123"))
    #expect(!Keyboard.canType("안녕"))
    let strokes = Keyboard.strokes(for: "aA1!")
    #expect(strokes == [
        Keyboard.Stroke(usage: 0x04, shift: false),
        Keyboard.Stroke(usage: 0x04, shift: true),
        Keyboard.Stroke(usage: 0x1E, shift: false),
        Keyboard.Stroke(usage: 0x1E, shift: true),
    ])
}

@Test func labExpectationMatching() {
    let event: [String: Any] = ["kind": "pinch", "scale": 1.8]
    #expect(LabExpectation(kind: "pinch", scaleAbove: 1.3).matches(event))
    #expect(!LabExpectation(kind: "pinch", scaleBelow: 0.7).matches(event))
    let ended: [String: Any] = ["kind": "touchesEnded", "max": 4, "spread": 0.3]
    #expect(LabExpectation(kind: "touchesEnded", simultaneous: 4, spreadBelow: 0.4).matches(ended))
    #expect(!LabExpectation.touches(3).matches(ended))
}

// MARK: - 테스트 엔진

private func solidImage(_ w: Int, _ h: Int, gray: UInt8, box: CGRect? = nil) -> CGImage {
    var data = [UInt8](repeating: gray, count: w * h * 4)
    for i in stride(from: 3, to: data.count, by: 4) { data[i] = 255 }
    if let box {
        for y in Int(box.minY)..<Int(box.maxY) {
            for x in Int(box.minX)..<Int(box.maxX) {
                let i = (y * w + x) * 4
                data[i] = 255; data[i + 1] = 0; data[i + 2] = 0
            }
        }
    }
    return data.withUnsafeMutableBytes { buf in
        CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
    }
}

@Test func screenComparatorDetectsChanges() {
    let a = solidImage(300, 600, gray: 200)
    let b = solidImage(300, 600, gray: 200)
    #expect(ScreenComparator.compare(a, b).differenceRatio == 0)
    // 화면의 10%(아래쪽)를 바꾸면 그만큼 다르다고 나와야 한다.
    let c = solidImage(300, 600, gray: 200, box: CGRect(x: 0, y: 0, width: 300, height: 60))
    let ratio = ScreenComparator.compare(a, c, ignoreTopFraction: 0).differenceRatio
    #expect(ratio > 0.08 && ratio < 0.12)
}

@Test func monkeyIsReproducibleWithSeed() {
    let config = MonkeyConfig(bundleID: "x", seed: 42, count: 10)
    var r1 = SeededGenerator(seed: 42), r2 = SeededGenerator(seed: 42)
    let a = (0..<20).map { _ in Monkey.randomGesture(&r1, config: config) }
    let b = (0..<20).map { _ in Monkey.randomGesture(&r2, config: config) }
    #expect(a == b)
}

@Test func junitReportEscapesAndCountsFailures() {
    let report = ScenarioReport(scenario: "A&B", device: "iPhone", results: [
        StepResult(index: 0, summary: "탭 <1>", status: .passed, message: nil, duration: 0.1),
        StepResult(index: 1, summary: "화면", status: .failed, message: "다름 \"1%\"", duration: 0.2),
    ], duration: 0.3)
    let xml = JUnitReport.xml([report])
    #expect(xml.contains("failures=\"1\""))
    #expect(xml.contains("A&amp;B"))
    #expect(xml.contains("&lt;1&gt;"))
    #expect(xml.contains("&quot;1%&quot;"))
}

@Test func xcuitestExportMapsSupportedGestures() {
    var pinch = GestureSpec(kind: .pinch)
    pinch.startRadius = 0.1
    pinch.endRadius = 0.2
    var three = GestureSpec(kind: .drag)
    three.fingers = 3
    let scenario = Scenario(name: "로그인 flow", steps: [
        ScenarioStep(.gesture(GestureSpec(kind: .tap))),
        ScenarioStep(.gesture(pinch)),
        ScenarioStep(.gesture(three)),
        ScenarioStep(.button(.home, hold: 0.1)),
    ])
    let code = XCUITestExporter.swift(scenario, bundleID: "com.example.App")
    #expect(code.contains(".tap()"))
    #expect(code.contains("app.pinch(withScale: 2.00"))
    #expect(code.contains("XCUIDevice.shared.press(.home)"))
    #expect(code.contains("지원하지 않습니다"))
    #expect(code.contains("XCUIApplication(bundleIdentifier: \"com.example.App\")"))
}

@Test func testStepsRoundTripThroughJSON() throws {
    let scenario = Scenario(name: "t", steps: [
        ScenarioStep(.expectScreen(name: "홈", tolerance: 0.01)),
        ScenarioStep(.statusBarOverride(true)),
        ScenarioStep(.location(latitude: 37.39, longitude: 127.11)),
        ScenarioStep(.push(bundleID: "a", payload: "{\"aps\":{}}")),
        ScenarioStep(.privacy(grant: true, service: "photos", bundleID: "a")),
        ScenarioStep(.terminateApp("a")),
        ScenarioStep(.captureScreenshot(name: "x")),
    ])
    let decoded = try JSONDecoder().decode(Scenario.self, from: JSONEncoder().encode(scenario))
    #expect(decoded == scenario)
}
