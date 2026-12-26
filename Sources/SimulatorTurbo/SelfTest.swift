import Foundation
import GestureCore
import SimBridge
import SimulatorEngine

/// GestureLab 로그에서 찾을 이벤트 조건.
public struct LabExpectation: Codable, Hashable, Sendable, CustomStringConvertible {
    public var kind: String
    public var fingers: Int?
    public var taps: Int?
    public var direction: String?
    public var edge: String?
    public var maxTouches: Int?
    /// touchesEnded 이벤트의 동시 최대 손가락 수.
    public var simultaneous: Int?
    public var scaleAbove: Double?
    public var scaleBelow: Double?
    public var degreesAbove: Double?
    public var degreesBelow: Double?
    /// touchesEnded의 손가락 벌어짐 비율(끝/시작).
    public var spreadAbove: Double?
    public var spreadBelow: Double?

    public init(kind: String, fingers: Int? = nil, taps: Int? = nil, direction: String? = nil, edge: String? = nil,
                maxTouches: Int? = nil, simultaneous: Int? = nil, scaleAbove: Double? = nil, scaleBelow: Double? = nil,
                degreesAbove: Double? = nil, degreesBelow: Double? = nil,
                spreadAbove: Double? = nil, spreadBelow: Double? = nil) {
        self.spreadAbove = spreadAbove
        self.spreadBelow = spreadBelow
        self.kind = kind
        self.fingers = fingers
        self.taps = taps
        self.direction = direction
        self.edge = edge
        self.maxTouches = maxTouches
        self.simultaneous = simultaneous
        self.scaleAbove = scaleAbove
        self.scaleBelow = scaleBelow
        self.degreesAbove = degreesAbove
        self.degreesBelow = degreesBelow
    }

    public static func touches(_ n: Int) -> LabExpectation { LabExpectation(kind: "touchesEnded", simultaneous: n) }

    public func matches(_ event: [String: Any]) -> Bool {
        guard event["kind"] as? String == kind else { return false }
        func int(_ key: String) -> Int? { (event[key] as? NSNumber)?.intValue }
        func double(_ key: String) -> Double? { (event[key] as? NSNumber)?.doubleValue }
        if let fingers, int("fingers") != fingers { return false }
        if let taps, int("taps") != taps { return false }
        if let direction, event["direction"] as? String != direction { return false }
        if let edge, event["edge"] as? String != edge { return false }
        if let maxTouches, int("maxTouches") != maxTouches { return false }
        if let simultaneous, int("max") != simultaneous { return false }
        if let scaleAbove, (double("scale") ?? 0) <= scaleAbove { return false }
        if let scaleBelow, (double("scale") ?? .infinity) >= scaleBelow { return false }
        if let degreesAbove, (double("degrees") ?? -.infinity) <= degreesAbove { return false }
        if let degreesBelow, (double("degrees") ?? .infinity) >= degreesBelow { return false }
        if let spreadAbove, (double("spread") ?? 0) <= spreadAbove { return false }
        if let spreadBelow, (double("spread") ?? .infinity) >= spreadBelow { return false }
        return true
    }

    public var description: String {
        var parts = [kind]
        if let fingers { parts.append("fingers=\(fingers)") }
        if let taps { parts.append("taps=\(taps)") }
        if let direction { parts.append("direction=\(direction)") }
        if let edge { parts.append("edge=\(edge)") }
        if let maxTouches { parts.append("maxTouches=\(maxTouches)") }
        if let simultaneous { parts.append("동시=\(simultaneous)") }
        if let scaleAbove { parts.append("scale>\(scaleAbove)") }
        if let scaleBelow { parts.append("scale<\(scaleBelow)") }
        if let degreesAbove { parts.append("deg>\(degreesAbove)") }
        if let degreesBelow { parts.append("deg<\(degreesBelow)") }
        if let spreadAbove { parts.append("spread>\(spreadAbove)") }
        if let spreadBelow { parts.append("spread<\(spreadBelow)") }
        return parts.joined(separator: " ")
    }
}

public struct LabTestCase: Hashable, Sendable, Identifiable {
    public var id: String { name }
    public var name: String
    public var action: StepAction
    public var expectations: [LabExpectation]
    /// 실행 후 로그를 읽기 전까지 기다리는 시간(더블 탭 판정 대기 등).
    public var settle: Double

    public init(_ name: String, _ action: StepAction, expect: [LabExpectation], settle: Double = 0.9) {
        self.name = name
        self.action = action
        self.expectations = expect
        self.settle = settle
    }
}

extension LabTestCase {
    /// 프레임버퍼에서 앱 UI로 가는 시계 방향 90° 단계 수. uiOrientation 1 세로, 2 거꾸로, 3·4 가로.
    static func quarterTurns(uiOrientation: Int) -> Int {
        switch uiOrientation {
        case 2: return 2
        case 3: return 1
        case 4: return 3
        default: return 0
        }
    }

    /// UI가 돌아간 화면에 맞게 고친 시험. 스와이프는 기대 방향을 돌리고, 가장자리 스와이프는 UI의 그 가장자리에 해당하는
    /// 프레임버퍼 가장자리에서 시작한다(UI 위쪽 가장자리는 시스템이 가져가므로 기대값은 UI 기준 그대로 둔다).
    func oriented(uiOrientation: Int) -> LabTestCase {
        let turns = Self.quarterTurns(uiOrientation: uiOrientation)
        guard turns != 0, case .gesture(var spec) = action else { return self }
        var copy = self
        switch spec.kind {
        case .swipe:
            copy.expectations = expectations.map { exp in
                var e = exp
                if let d = exp.direction, let dir = SwipeDirection(rawValue: d) { e.direction = Self.turn(dir, turns).rawValue }
                return e
            }
        case .edgeSwipe:
            spec.edge = Self.turn(spec.edge, (4 - turns) % 4)
            copy.action = .gesture(spec)
        default:
            return self
        }
        return copy
    }

    private static let clockwise: [String] = ["up", "right", "down", "left"]

    static func turn(_ direction: SwipeDirection, _ turns: Int) -> SwipeDirection {
        let i = clockwise.firstIndex(of: direction.rawValue)!
        return SwipeDirection(rawValue: clockwise[(i + turns) % 4])!
    }

    static func turn(_ edge: ScreenEdge, _ turns: Int) -> ScreenEdge {
        let names = ["top", "right", "bottom", "left"]
        let i = names.firstIndex(of: edge.rawValue)!
        return ScreenEdge(rawValue: names[(i + turns) % 4])!
    }
}

public struct LabTestResult: Hashable, Sendable, Identifiable {
    public var id: String { name }
    public var name: String
    public var passed: Bool
    public var missing: [String]
    public var observed: [String]
    /// 취소돼 검증이 여기서 끝났다. 이 뒤의 항목은 결과에 없다. 보고서에는 true일 때만 쓴다.
    public var cutShort = false
}

/// GestureLab 검증 앱으로 확인하는 표준 테스트 모음.
public enum LabSuite {
    public static let bundleID = "dev.gesturehub.GestureLab"

    public static func standard() -> [LabTestCase] {
        var cases: [LabTestCase] = []
        let c = NPoint(0.5, 0.55)

        func tap(_ fingers: Int, _ taps: Int) -> StepAction {
            var s = GestureSpec(kind: .tap)
            s.center = c
            s.fingers = fingers
            s.taps = taps
            return .gesture(s)
        }
        for (fingers, taps) in [(1, 1), (1, 2), (2, 1), (2, 2), (3, 1), (4, 1), (5, 1)] {
            cases.append(LabTestCase("탭 \(fingers)손가락 ×\(taps)", tap(fingers, taps),
                                     expect: [LabExpectation(kind: "tap", fingers: fingers, taps: taps), .touches(fingers)]))
        }
        cases.append(LabTestCase("탭 1손가락 ×3", tap(1, 3), expect: [LabExpectation(kind: "tap", fingers: 1, taps: 3)]))

        for fingers in 1...3 {
            var s = GestureSpec(kind: .longPress)
            s.center = c
            s.fingers = fingers
            cases.append(LabTestCase("길게 누르기 \(fingers)손가락", .gesture(s),
                                     expect: [LabExpectation(kind: "longPress", fingers: fingers), .touches(fingers)], settle: 0.5))
        }

        for (direction, fingers) in [(SwipeDirection.up, 1), (.down, 1), (.left, 1), (.right, 1), (.left, 2), (.up, 2), (.right, 3), (.down, 3)] {
            var s = GestureSpec(kind: .swipe)
            s.center = c
            s.direction = direction
            s.fingers = fingers
            cases.append(LabTestCase("스와이프 \(direction.label) \(fingers)손가락", .gesture(s),
                                     expect: [LabExpectation(kind: "swipe", fingers: fingers, direction: direction.rawValue), .touches(fingers)],
                                     settle: 0.5))
        }

        for fingers in 1...5 {
            var s = GestureSpec(kind: .drag)
            s.center = NPoint(0.5, 0.7)
            s.end = NPoint(0.5, 0.4)
            s.fingers = fingers
            s.spacing = 0.1
            cases.append(LabTestCase("드래그 \(fingers)손가락", .gesture(s),
                                     expect: [LabExpectation(kind: "pan", maxTouches: fingers), .touches(fingers)], settle: 0.5))
        }

        for fingers in 2...5 {
            var out = GestureSpec(kind: .pinch)
            out.center = c
            out.fingers = fingers
            out.startRadius = 0.08
            out.endRadius = 0.3
            // UIPinchGestureRecognizer는 2손가락만 다루므로 3손가락 이상은 실제 벌어진 비율로 판정한다.
            let expect: [LabExpectation] = fingers == 2
                ? [LabExpectation(kind: "pinch", scaleAbove: 1.3), .touches(2)]
                : [LabExpectation(kind: "touchesEnded", simultaneous: fingers, spreadAbove: 2.5)]
            cases.append(LabTestCase("핀치 벌리기 \(fingers)손가락", .gesture(out), expect: expect, settle: 0.5))
        }
        var pinchIn = GestureSpec(kind: .pinch)
        pinchIn.center = c
        pinchIn.startRadius = 0.3
        pinchIn.endRadius = 0.08
        cases.append(LabTestCase("핀치 오므리기 2손가락", .gesture(pinchIn),
                                 expect: [LabExpectation(kind: "pinch", scaleBelow: 0.7)], settle: 0.5))
        var pinchIn4 = pinchIn
        pinchIn4.fingers = 4
        cases.append(LabTestCase("핀치 오므리기 4손가락", .gesture(pinchIn4),
                                 expect: [LabExpectation(kind: "touchesEnded", simultaneous: 4, spreadBelow: 0.4)], settle: 0.5))

        for degrees in [90.0, -90.0] {
            var r = GestureSpec(kind: .rotate)
            r.center = c
            r.rotation = degrees
            cases.append(LabTestCase("회전 \(degrees > 0 ? "시계" : "반시계") 90°", .gesture(r),
                                     expect: [degrees > 0 ? LabExpectation(kind: "rotation", degreesAbove: 45)
                                                          : LabExpectation(kind: "rotation", degreesBelow: -45)], settle: 0.5))
        }
        var r3 = GestureSpec(kind: .rotate)
        r3.center = c
        r3.fingers = 3
        cases.append(LabTestCase("회전 3손가락 90°", .gesture(r3),
                                 expect: [.touches(3)], settle: 0.5))

        var pr = GestureSpec(kind: .pinchRotate)
        pr.center = c
        cases.append(LabTestCase("핀치 + 회전", .gesture(pr),
                                 expect: [LabExpectation(kind: "pinch", scaleAbove: 1.3), LabExpectation(kind: "rotation", degreesAbove: 30)],
                                 settle: 0.5))

        for edge in [ScreenEdge.left, .right] {
            var e = GestureSpec(kind: .edgeSwipe)
            e.edge = edge
            e.center = NPoint(0.5, 0.55)
            cases.append(LabTestCase("가장자리 스와이프 \(edge.label)", .gesture(e),
                                     expect: [LabExpectation(kind: "edgePan", edge: edge.rawValue)], settle: 0.5))
        }

        cases.append(LabTestCase("흔들기", .shake, expect: [LabExpectation(kind: "shake")], settle: 0.8))

        var dnd = GestureSpec(kind: .dragAndDrop)
        dnd.center = NPoint(0.3, 0.5)
        dnd.end = NPoint(0.7, 0.65)
        cases.append(LabTestCase("드래그 앤 드롭", .gesture(dnd),
                                 expect: [LabExpectation(kind: "longPress", fingers: 1), LabExpectation(kind: "pan", maxTouches: 1)],
                                 settle: 0.5))
        return cases
    }
}

/// 시뮬레이터 안 GestureLab의 로그 파일(Documents/gesturelab.jsonl)을 읽는다.
public final class GestureLabLog: @unchecked Sendable {
    public let url: URL
    private let simctl: BoundedSimctl

    public convenience init(udid: String) throws { try self.init(udid: udid, simctl: BoundedSimctl(cancel: nil)) }

    /// `simctl` has the flag that cancels the whole self-test.
    package init(udid: String, simctl: BoundedSimctl) throws {
        let container = try simctl.run(["get_app_container", udid, LabSuite.bundleID, "data"])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !container.isEmpty else { throw GestureHubError("GestureLab이 설치되어 있지 않습니다") }
        url = URL(fileURLWithPath: container).appendingPathComponent("Documents/gesturelab.jsonl")
        self.simctl = simctl
    }

    init(url: URL, simctl: BoundedSimctl = BoundedSimctl(cancel: nil)) {
        self.url = url
        self.simctl = simctl
    }

    /// GestureLab을 새로 띄우고, 앱이 "launch" 기록을 남길 때까지(최대 6초) 기다린다.
    public func relaunchAndWait(udid: String) { try? launchForTest(udid: udid, timeout: 6) }

    package static let testLaunchTimeout = 20.0

    package func launchForTest(udid: String, timeout: Double = GestureLabLog.testLaunchTimeout) throws {
        // An app that does not run cannot be ended. That is no reason to stop, a cancel is.
        do { try simctl.run(["terminate", udid, LabSuite.bundleID]) } catch { if error is CancellationError { throw error } }
        let offset = size
        try simctl.run(["launch", udid, LabSuite.bundleID])
        try waitForLaunch(offset: offset, timeout: timeout, cancel: simctl.cancel)
    }

    func waitForLaunch(offset: Int, timeout: Double = GestureLabLog.testLaunchTimeout, cancel: CancellationFlag? = nil,
                       now: () -> Date = { Date() }, pause: ((Double) -> Void)? = nil) throws {
        let pause = pause ?? { GestureRunner.sleep(for: $0, cancel: cancel) }
        let deadline = now().addingTimeInterval(timeout)
        while now() < deadline {
            if cancel?.isCancelled == true { throw CancellationError() }
            if events(since: offset).contains(where: { $0["kind"] as? String == "launch" }) {
                pause(0.4)
                return
            }
            pause(0.1)
        }
        throw GestureHubError("GestureLab did not report a launch within \(timeout) seconds")
    }

    public var size: Int {
        ((try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? NSNumber)?.intValue ?? 0
    }

    public func events(since offset: Int) -> [[String: Any]] {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? handle.close() }
        let total = size
        let start = offset <= total ? offset : 0
        try? handle.seek(toOffset: UInt64(start))
        let data = handle.readDataToEndOfFile()
        return String(decoding: data, as: UTF8.self)
            .split(separator: "\n")
            .compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
    }

    public static func describe(_ event: [String: Any]) -> String {
        let kind = event["kind"] as? String ?? "?"
        let keys = ["fingers", "taps", "direction", "edge", "maxTouches", "max", "scale", "degrees", "spread"]
        let extras = keys.compactMap { key -> String? in
            guard let value = event[key] else { return nil }
            if let n = value as? NSNumber, CFNumberIsFloatType(n) { return String(format: "%@=%.2f", key, n.doubleValue) }
            return "\(key)=\(value)"
        }
        return ([kind] + extras).joined(separator: " ")
    }
}

public extension GestureRunner {
    /// 테스트 모음을 실행하고 GestureLab 로그로 판정한다.
    func runLabSuite(_ cases: [LabTestCase], log: GestureLabLog, cancel: CancellationFlag? = nil,
                     onResult: ((Int, LabTestResult) -> Void)? = nil) throws -> [LabTestResult] {
        try runLabSuite(cases, log: log, cancel: cancel, beforeGesture: { _ in }, onResult: onResult)
    }

    package func runLabSuite(_ cases: [LabTestCase], log: GestureLabLog, cancel: CancellationFlag?,
                              beforeGesture: (Int) throws -> Void, onResult: ((Int, LabTestResult) -> Void)? = nil) throws -> [LabTestResult] {
        var results: [LabTestResult] = []
        for (index, original) in cases.enumerated() {
            if cancel?.isCancelled == true {
                if !results.isEmpty { results[results.count - 1].cutShort = true }
                break
            }
            // 좌표는 프레임버퍼 기준이다. 앱 UI가 프레임버퍼보다 돌아가 있으면(Duo 안쪽 화면, 가로 화면) 방향 기대값을 맞춘다.
            try beforeGesture(index)
            let testCase = original.oriented(uiOrientation: controller.session.interfaceOrientation())
            let offset = log.size
            try run(testCase.action, cancel: cancel)
            GestureRunner.sleep(until: DispatchTime.now().uptimeNanoseconds + UInt64(testCase.settle * 1_000_000_000), cancel: cancel)
            let events = log.events(since: offset)
            let missing = testCase.expectations.filter { exp in !events.contains(where: exp.matches) }
            let observed = events.map(GestureLabLog.describe).filter { !$0.hasPrefix("touchesBegan") }
            let cut = cancel?.isCancelled == true
            let result = LabTestResult(name: testCase.name, passed: missing.isEmpty && !cut,
                                       missing: missing.map(\.description), observed: observed, cutShort: cut)
            results.append(result)
            onResult?(index, result)
            if cut { break }
        }
        return results
    }
}
