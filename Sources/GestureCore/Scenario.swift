import Foundation

/// 시나리오 한 단계에서 하는 일.
public enum StepAction: Codable, Hashable, Sendable {
    case gesture(GestureSpec)
    case touches(TouchSequence)
    case wait(Double)
    case button(HardwareButton, hold: Double)
    case text(String)
    case orientation(DeviceOrientation)
    case shake
    case appearance(dark: Bool)
    case openURL(String)
    case launchApp(String)
    // 테스트용 단계
    /// 지금 화면을 기준 이미지와 비교한다(tolerance: 달라도 되는 픽셀 비율, 0.005 = 0.5%).
    /// region을 주면 그 영역(화면 대비 비율)만 비교한다. 시계·로그처럼 매번 바뀌는 곳을 뺄 때 쓴다.
    case expectScreen(name: String, tolerance: Double, region: ScreenRegion? = nil)
    /// 스크린샷을 결과 폴더에 남긴다.
    case captureScreenshot(name: String)
    case terminateApp(String)
    case location(latitude: Double, longitude: Double)
    case push(bundleID: String, payload: String)
    case privacy(grant: Bool, service: String, bundleID: String)
    /// 상태바를 9:41·배터리 가득 등으로 고정(true)하거나 원래대로(false) 되돌린다.
    case statusBarOverride(Bool)
    /// 글자 크기(Dynamic Type).
    case contentSize(ContentSize)
    /// 대비 높이기.
    case increaseContrast(Bool)
    /// 기기군별 조작(힌지, 크라운, 리모컨 등).
    case control(DeviceControl)
    /// Apple Vision Pro 시선·손·머리 동작(VisionInput.swift).
    case vision(VisionAction)

    public var isAssertion: Bool {
        if case .expectScreen = self { return true }
        return false
    }

    public var summary: String {
        switch self {
        case .gesture(let spec): return spec.summary
        case .touches(let seq):
            let fingers = seq.samples.map(\.points.count).max() ?? 0
            return String(localized: "녹화한 터치 · \(fingers)손가락 · \(seq.duration, format: .number.precision(.fractionLength(1)))초")
        case .wait(let s): return String(localized: "\(s, format: .number.precision(.fractionLength(1)))초 기다리기")
        case .button(let b, let hold): return hold >= 0.5
            ? String(localized: "\(b.label) 버튼 \(hold, format: .number.precision(.fractionLength(1)))초 누르기")
            : String(localized: "\(b.label) 버튼")
        case .text(let t): return String(localized: "텍스트 입력: \(t)")
        case .orientation(let o): return String(localized: "화면 방향: \(o.label)")
        case .shake: return String(localized: "흔들기")
        case .appearance(let dark): return dark ? String(localized: "다크 모드") : String(localized: "라이트 모드")
        case .openURL(let url): return String(localized: "URL 열기: \(url)")
        case .launchApp(let id): return String(localized: "앱 실행: \(id)")
        case .expectScreen(let name, let tolerance, let region):
            let percent = (tolerance * 100).formatted(.number.precision(.fractionLength(1)))
            return region == nil
                ? String(localized: "화면 확인: \(name) (허용 \(percent)%)")
                : String(localized: "화면 확인: \(name) (허용 \(percent)% · 영역)")
        case .captureScreenshot(let name): return String(localized: "스크린샷 남기기: \(name)")
        case .terminateApp(let id): return String(localized: "앱 종료: \(id)")
        case .location(let lat, let lon): return String(localized: "위치: \(lat, format: .number.precision(.fractionLength(4))), \(lon, format: .number.precision(.fractionLength(4)))")
        case .push(let id, _): return String(localized: "푸시 알림 보내기: \(id)")
        case .privacy(let grant, let service, let id): return grant ? String(localized: "권한 허용: \(service) · \(id)") : String(localized: "권한 취소: \(service) · \(id)")
        case .statusBarOverride(let on): return on ? String(localized: "상태바 고정(9:41)") : String(localized: "상태바 원래대로")
        case .contentSize(let size): return String(localized: "글자 크기: \(size.label)")
        case .increaseContrast(let on): return on ? String(localized: "대비 높이기 켬") : String(localized: "대비 높이기 끔")
        case .control(let control): return control.summary
        case .vision(let action): return action.summary
        }
    }

    public var symbol: String {
        switch self {
        case .gesture(let spec): return spec.kind.symbol
        case .touches: return "record.circle"
        case .wait: return "hourglass"
        case .button(let b, _): return b.symbol
        case .text: return "keyboard"
        case .orientation: return "rotate.right"
        case .shake: return "iphone.radiowaves.left.and.right"
        case .appearance: return "circle.lefthalf.filled"
        case .openURL: return "link"
        case .launchApp: return "app"
        case .expectScreen: return "checkmark.rectangle"
        case .captureScreenshot: return "camera"
        case .terminateApp: return "xmark.app"
        case .location: return "location"
        case .push: return "bell.badge"
        case .privacy: return "hand.raised"
        case .statusBarOverride: return "clock"
        case .contentSize: return "textformat.size"
        case .increaseContrast: return "circle.righthalf.filled.inverse"
        case .control(let control): return control.symbol
        case .vision(let action): return action.symbol
        }
    }
}

/// 화면 대비 비율로 나타낸 사각형(세로 화면 기준, 왼쪽 위 원점).
public struct ScreenRegion: Codable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

public struct ScenarioStep: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var action: StepAction
    public var enabled = true
    /// 이 단계가 끝난 뒤 쉬는 시간(초).
    public var pauseAfter: Double = 0.6

    public init(_ action: StepAction, pauseAfter: Double = 0.6) {
        self.action = action
        self.pauseAfter = pauseAfter
    }
}

public struct Scenario: Codable, Hashable, Sendable {
    public var name: String
    public var steps: [ScenarioStep]

    public init(name: String, steps: [ScenarioStep] = []) {
        self.name = name
        self.steps = steps
    }

    public static func load(from url: URL) throws -> Scenario {
        try JSONDecoder().decode(Scenario.self, from: Data(contentsOf: url))
    }

    public func save(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: url, options: .atomic)
    }
}
