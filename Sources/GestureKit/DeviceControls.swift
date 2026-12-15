import Foundation

/// 기기군마다 다른 조작(접는 기기 힌지, Apple Watch 디지털 크라운, Apple TV 리모컨, Vision Pro 시선·손 등).
/// 시나리오 단계로도 쓰이므로 Codable이다.
public enum DeviceControl: Codable, Hashable, Sendable {
    /// 접는 기기(iPhone Duo) 힌지를 position(0 닫힘 ~ 1 완전히 펼침, 180°)까지 duration초 동안 움직인다.
    case hinge(position: Double, duration: Double)
    /// 디지털 크라운 돌리기(Apple Watch 크라운, Vision Pro 다이얼). 칸 수(양수 = 위·시계 방향).
    case crown(steps: Double)
    /// 디지털 크라운 누르기(Watch: 홈, Vision: 홈·재배치).
    case crownPress(hold: Double)
    /// Apple Watch 사이드 버튼.
    case sideButton(hold: Double)
    /// 동작 버튼(iPhone 15 Pro 이후, Apple Watch Ultra).
    case actionButton(hold: Double)
    /// 카메라 제어 버튼(iPhone 16 이후·Duo).
    case cameraControl
    /// Apple Watch 손 제스처(더블 탭, 손목 플릭).
    case watchGesture(WatchHandGesture)
    /// Apple TV 리모컨 버튼.
    case remote(RemoteButton)

    public var summary: String {
        switch self {
        case .hinge(let position, _):
            return String(localized: "힌지 \(position * 180, format: .number.precision(.fractionLength(0)))° (\(HingePosture(position: position).label))")
        case .crown(let steps):
            let count = abs(steps).formatted(.number.precision(.fractionLength(0)))
            return steps >= 0 ? String(localized: "크라운 위로 \(count)칸") : String(localized: "크라운 아래로 \(count)칸")
        case .crownPress(let hold): return hold >= 0.5 ? String(localized: "크라운 길게 누르기") : String(localized: "크라운 누르기")
        case .sideButton(let hold): return hold >= 0.5 ? String(localized: "사이드 버튼 길게 누르기") : String(localized: "사이드 버튼")
        case .actionButton(let hold): return hold >= 0.5 ? String(localized: "동작 버튼 길게 누르기") : String(localized: "동작 버튼")
        case .cameraControl: return String(localized: "카메라 제어")
        case .watchGesture(let gesture): return gesture.label
        case .remote(let button): return String(localized: "리모컨: \(button.label)")
        }
    }

    public var symbol: String {
        switch self {
        case .hinge: return "book"
        case .crown: return "digitalcrown.arrow.clockwise"
        case .crownPress: return "digitalcrown.horizontal.press"
        case .sideButton: return "button.vertical.right.press"
        case .actionButton: return "button.horizontal.top.press"
        case .cameraControl: return "camera.shutter.button"
        case .watchGesture(let gesture): return gesture.symbol
        case .remote(let button): return button.symbol
        }
    }
}

public enum WatchHandGesture: String, Codable, CaseIterable, Sendable, Identifiable {
    case doubleTap = "doubletap"
    case wristFlick = "wristflick"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .doubleTap: return String(localized: "더블 탭")
        case .wristFlick: return String(localized: "손목 플릭")
        }
    }

    public var symbol: String {
        switch self {
        case .doubleTap: return "hand.pinch"
        case .wristFlick: return "hand.wave"
        }
    }
}

/// Apple TV 리모컨 버튼. 시뮬레이터의 외부 키보드로 보내는 키(DeviceHub와 같은 값)와 홈 버튼.
public enum RemoteButton: String, Codable, CaseIterable, Sendable, Identifiable {
    case up, down, left, right, select, back, playPause, home

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .up: return String(localized: "위쪽")
        case .down: return String(localized: "아래쪽")
        case .left: return String(localized: "왼쪽")
        case .right: return String(localized: "오른쪽")
        case .select: return String(localized: "선택")
        case .back: return String(localized: "뒤로(메뉴)")
        case .playPause: return String(localized: "재생/일시정지")
        case .home: return String(localized: "TV(홈)")
        }
    }

    public var symbol: String {
        switch self {
        case .up: return "chevron.up"
        case .down: return "chevron.down"
        case .left: return "chevron.left"
        case .right: return "chevron.right"
        case .select: return "circle.circle"
        case .back: return "chevron.backward.circle"
        case .playPause: return "playpause"
        case .home: return "tv"
        }
    }

    /// 키보드 usage(페이지 0x07). 홈은 nil(하드웨어 버튼으로 보낸다).
    var keyUsage: UInt32? {
        switch self {
        case .up: return 0x52
        case .down: return 0x51
        case .left: return 0x50
        case .right: return 0x4F
        case .select: return 0x28
        case .back: return 0x29
        case .playPause: return 0x2C
        case .home: return nil
        }
    }
}

/// 힌지 위치를 부르는 이름. SpringBoard의 구간(fullyClosed 0~0.03, closed ~0.47, partiallyOpen ~0.97, openFlat)을 따른다.
public enum HingePosture: String, CaseIterable, Sendable, Identifiable {
    case closed, book, open

    public var id: String { rawValue }

    public init(position: Double) {
        if position < 0.47 { self = .closed }
        else if position < 0.97 { self = .book }
        else { self = .open }
    }

    /// 대표 위치(0~1).
    public var position: Double {
        switch self {
        case .closed: return 0
        case .book: return 100.0 / 180.0
        case .open: return 1
        }
    }

    public var label: String {
        switch self {
        case .closed: return String(localized: "닫힘")
        case .book: return String(localized: "반쯤 펼침")
        case .open: return String(localized: "펼침")
        }
    }
}

extension DeviceController {
    /// 기기 카탈로그로 정한 이 기기의 프로필(기기군, 크라운, 버튼 HID usage, 리모컨, 힌지).
    public var profile: ResolvedDeviceProfile { DeviceCatalogStore.shared.resolve(DeviceDescriptor(session: session)) }

    /// 기기군별 조작을 실행한다.
    public var family: DeviceFamily { profile.family }

    /// 이 기기에서 쓸 수 있는 조작인지.
    public func supports(_ control: DeviceControl) -> Bool {
        let profile = self.profile
        switch control {
        case .hinge: return isFoldable
        case .crown, .crownPress: return profile.crown != nil
        case .sideButton: return profile.button("side") != nil
        case .actionButton: return profile.button("action") != nil
        case .cameraControl: return profile.button("camera") != nil
        case .watchGesture: return profile.family == .watch
        case .remote: return profile.remote
        }
    }

    public func apply(_ control: DeviceControl) throws {
        guard supports(control) else { throw GestureHubError(String(localized: "\(name)에서는 \(control.summary)을(를) 쓸 수 없습니다")) }
        let profile = self.profile
        switch control {
        case .hinge(let position, let duration):
            try setHinge(position: position, duration: duration)
        case .crown(let steps):
            // 한 번에 크게 보내면 한 칸만 움직이므로 칸마다 나눠 보낸다.
            let count = max(1, Int(abs(steps).rounded()))
            let sign: Double = steps >= 0 ? 1 : -1
            for _ in 0..<count {
                if profile.crown?.kind == .dial {
                    try session.sendDigitalDialDelta(sign)
                } else {
                    try session.sendDigitalCrownDelta(sign)
                }
                Thread.sleep(forTimeInterval: 0.03)
            }
        case .crownPress(let hold):
            if let press = profile.crown?.press {
                // Watch 크라운 누름은 소비자 페이지 Home(0x0C/0x40). DeviceKit 크롬 정의와 같다.
                try hid(page: press.page, usage: press.usage, hold: hold)
            } else {
                // Vision Pro 다이얼 누름은 전용 메시지로 보낸다.
                try session.sendDialPressDown(true)
                Thread.sleep(forTimeInterval: max(0.05, hold))
                try session.sendDialPressDown(false)
            }
        case .sideButton(let hold):
            try hid(profile.button("side"), hold: hold)
        case .actionButton(let hold):
            try hid(profile.button("action"), hold: hold)
        case .cameraControl:
            try hid(profile.button("camera"), hold: 0.1)
        case .watchGesture(let gesture):
            switch gesture {
            case .doubleTap:
                // watchOS primary hand gesture Darwin notification + Space/Select confirmation fallback
                try? session.postDarwinNotification("com.apple.Carousel.handGesture.doubleTap")
                try key(0x2C, down: true)
                Thread.sleep(forTimeInterval: 0.05)
                try key(0x2C, down: false)
            case .wristFlick:
                try? session.postDarwinNotification("com.apple.Carousel.handGesture.wristFlick")
                try key(0x29, down: true)
                Thread.sleep(forTimeInterval: 0.05)
                try key(0x29, down: false)
            }
        case .remote(let button):
            if let usage = button.keyUsage {
                try key(usage, down: true)
                Thread.sleep(forTimeInterval: 0.06)
                try key(usage, down: false)
            } else {
                try press(.home, hold: 0.1)
            }
        }
    }

    private func hid(_ usage: HIDUsage?, hold: Double) throws {
        guard let usage else { throw GestureHubError(String(localized: "\(name)의 기기 프로필에 이 버튼이 없습니다")) }
        try hid(page: usage.page, usage: usage.usage, hold: hold)
    }

    private func hid(page: UInt32, usage: UInt32, hold: Double) throws {
        try hidUsage(page: page, usage: usage, down: true)
        Thread.sleep(forTimeInterval: max(0.05, hold))
        try hidUsage(page: page, usage: usage, down: false)
    }
}
