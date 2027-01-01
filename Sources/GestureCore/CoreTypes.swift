import Foundation
import simd

public struct GestureHubError: LocalizedError, Sendable {
    public var message: String
    /// The name of the error for programs (docs/INTEGRATION.md), when it has one.
    package var code: String?
    public init(_ message: String) { self.message = message }
    package init(_ message: String, code: String) { (self.message, self.code) = (message, code) }
    public var errorDescription: String? { message }
}

public typealias GestureKitError = GestureHubError

/// 실행 중단 신호. 여러 스레드에서 읽고 쓴다.
public final class CancellationFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private var complete = false
    private let expired: (@Sendable () -> Bool)?
    package let deadline: Date?

    public init() { expired = nil; deadline = nil }

    package init(parent: CancellationFlag?, until deadline: Date, now: @escaping @Sendable () -> Date = { Date() }) {
        self.deadline = deadline
        expired = { parent?.isCancelled == true || now() >= deadline }
    }

    /// Commit the result of a request with an intentional hold. Cancellation before this point needs a lift.
    package func finishDelivery() -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard !cancelled, expired?() != true else { return false }
        complete = true
        return true
    }

    public var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return cancelled || expired?() == true
    }

    public func cancel() {
        lock.lock(); defer { lock.unlock() }
        if !complete { cancelled = true }
    }
}

// MARK: - Hardware Buttons & Orientation

public enum HardwareButton: String, Codable, CaseIterable, Sendable, Identifiable {
    case home
    case lock
    case side
    case siri
    case volumeUp
    case volumeDown
    case applePay

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .home: return String(localized: "홈")
        case .lock: return String(localized: "잠금(전원)")
        case .side: return String(localized: "측면")
        case .siri: return "Siri"
        case .volumeUp: return String(localized: "볼륨 +")
        case .volumeDown: return String(localized: "볼륨 -")
        case .applePay: return "Apple Pay"
        }
    }

    /// backboardd가 받는 소비자 페이지(0x0C) usage. iPhone 17 Pro 시뮬레이터에서 Indigo 버튼이 바뀌는 값을 로그로 확인했다.
    public var consumerUsage: UInt32 {
        switch self {
        case .home: return 0x40      // Menu
        case .lock: return 0x30      // Power
        case .side: return 0x95
        case .siri: return 0xCF      // Voice Command
        case .volumeUp: return 0xE9
        case .volumeDown: return 0xEA
        case .applePay: return 0x1BA // DigitalWallet
        }
    }

    public var symbol: String {
        switch self {
        case .home: return "house"
        case .lock: return "lock"
        case .side: return "button.vertical.right.press"
        case .siri: return "waveform"
        case .volumeUp: return "speaker.plus"
        case .volumeDown: return "speaker.minus"
        case .applePay: return "creditcard"
        }
    }
}

public enum DeviceOrientation: String, Codable, CaseIterable, Sendable, Identifiable {
    case portrait
    case landscapeLeft
    case landscapeRight
    case portraitUpsideDown

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .portrait: return String(localized: "세로")
        case .landscapeLeft: return String(localized: "가로(왼쪽)")
        case .landscapeRight: return String(localized: "가로(오른쪽)")
        case .portraitUpsideDown: return String(localized: "세로(뒤집힘)")
        }
    }
}

// MARK: - Device Family

/// 기기군. 기기마다 쓸 수 있는 조작이 다르다.
public enum DeviceFamily: String, Codable, CaseIterable, Sendable {
    case phone, pad, watch, tv, vision, unknown

    /// productFamily·기기 종류 이름으로 짐작한다(카탈로그에 규칙이 없을 때 쓰는 기본 규칙).
    public init(productFamily: String, typeName: String = "") {
        let text = (productFamily + " " + typeName).lowercased()
        if text.contains("watch") { self = .watch }
        else if text.contains("tv") { self = .tv }
        else if text.contains("vision") || text.contains("reality") { self = .vision }
        else if text.contains("ipad") { self = .pad }
        else if text.contains("iphone") || text.contains("ipod") { self = .phone }
        else { self = .unknown }
    }

    public init(name: String) {
        switch name.lowercased() {
        case "iphone", "phone", "폰": self = .phone
        case "ipad", "pad", "패드": self = .pad
        case "watch", "apple watch", "워치": self = .watch
        case "tv", "apple tv", "appletv", "티비": self = .tv
        case "vision", "apple vision", "vision pro", "비전": self = .vision
        default: self = DeviceFamily(productFamily: name)
        }
    }

    public var label: String {
        switch self {
        case .phone: return "iPhone"
        case .pad: return "iPad"
        case .watch: return "Apple Watch"
        case .tv: return "Apple TV"
        case .vision: return "Apple Vision Pro"
        case .unknown: return String(localized: "기타")
        }
    }
}

// MARK: - UI Content Size & Settings

/// 글자 크기(Dynamic Type) 단계. simctl ui content_size 값과 같다.
public enum ContentSize: String, Codable, CaseIterable, Sendable, Identifiable {
    case extraSmall = "extra-small"
    case small
    case medium
    case large
    case extraLarge = "extra-large"
    case extraExtraLarge = "extra-extra-large"
    case extraExtraExtraLarge = "extra-extra-extra-large"
    case accessibilityMedium = "accessibility-medium"
    case accessibilityLarge = "accessibility-large"
    case accessibilityExtraLarge = "accessibility-extra-large"
    case accessibilityExtraExtraLarge = "accessibility-extra-extra-large"
    case accessibilityExtraExtraExtraLarge = "accessibility-extra-extra-extra-large"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .extraSmall: return String(localized: "아주 작게 (XS)")
        case .small: return String(localized: "작게 (S)")
        case .medium: return String(localized: "조금 작게 (M)")
        case .large: return String(localized: "기본 (L)")
        case .extraLarge: return String(localized: "크게 (XL)")
        case .extraExtraLarge: return String(localized: "더 크게 (XXL)")
        case .extraExtraExtraLarge: return String(localized: "가장 크게 (XXXL)")
        case .accessibilityMedium: return String(localized: "손쉬운 사용 1 (AX1)")
        case .accessibilityLarge: return String(localized: "손쉬운 사용 2 (AX2)")
        case .accessibilityExtraLarge: return String(localized: "손쉬운 사용 3 (AX3)")
        case .accessibilityExtraExtraLarge: return String(localized: "손쉬운 사용 4 (AX4)")
        case .accessibilityExtraExtraExtraLarge: return String(localized: "손쉬운 사용 5 (AX5)")
        }
    }

    public var shortLabel: String {
        switch self {
        case .extraSmall: return "XS"
        case .small: return "S"
        case .medium: return "M"
        case .large: return "L"
        case .extraLarge: return "XL"
        case .extraExtraLarge: return "XXL"
        case .extraExtraExtraLarge: return "XXXL"
        case .accessibilityMedium: return "AX1"
        case .accessibilityLarge: return "AX2"
        case .accessibilityExtraLarge: return "AX3"
        case .accessibilityExtraExtraLarge: return "AX4"
        case .accessibilityExtraExtraExtraLarge: return "AX5"
        }
    }
}

/// 기기의 화면 표시 설정. 지원하지 않는 기기(예: 일부 watchOS·tvOS 런타임)는 nil.
public struct DeviceUISettings: Equatable, Sendable {
    public var dark: Bool?
    public var contentSize: ContentSize?
    public var increaseContrast: Bool?

    public init(dark: Bool? = nil, contentSize: ContentSize? = nil, increaseContrast: Bool? = nil) {
        self.dark = dark
        self.contentSize = contentSize
        self.increaseContrast = increaseContrast
    }
}

// MARK: - Device Control Specs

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
    package var keyUsage: UInt32? {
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

// MARK: - Vision Specs

/// Vision Pro 머리(카메라) 자세.
public struct VisionCamera: Codable, Equatable, Hashable, Sendable {
    /// 위치(미터). 기본 (0, 0, 0).
    public var x: Double
    public var y: Double
    public var z: Double
    /// 좌우로 돈 각도(도). 양수 = 왼쪽으로 돈다.
    public var yaw: Double
    /// 위아래로 숙인 각도(도). 양수 = 위를 본다.
    public var pitch: Double

    public init(x: Double = 0, y: Double = 0, z: Double = 0, yaw: Double = 0, pitch: Double = 0) {
        self.x = x
        self.y = y
        self.z = z
        self.yaw = yaw
        self.pitch = pitch
    }

    /// 시뮬레이터가 처음 켜졌을 때의 자세.
    public static let initial = VisionCamera()

    public var position: SIMD3<Float> { SIMD3(Float(x), Float(y), Float(z)) }

    /// 회전(좌우 → 위아래 순서).
    public var rotation: simd_quatf {
        let yawQ = simd_quatf(angle: Float(yaw * .pi / 180), axis: SIMD3(0, 1, 0))
        let pitchQ = simd_quatf(angle: Float(pitch * .pi / 180), axis: SIMD3(1, 0, 0))
        return simd_normalize(yawQ * pitchQ)
    }

    /// 앞 방향(단위 벡터).
    public var forward: SIMD3<Float> { rotation.act(SIMD3(0, 0, -1)) }

    /// 머리 기준으로 옮긴다(오른쪽·위·앞, 미터). 앞뒤·좌우는 고개를 숙인 각도와 상관없이 바닥과 나란하게 움직인다.
    public func moved(right: Double = 0, up: Double = 0, forward: Double = 0) -> VisionCamera {
        let flat = simd_quatf(angle: Float(yaw * .pi / 180), axis: SIMD3(0, 1, 0))
        let delta = flat.act(SIMD3(Float(right), 0, Float(-forward))) + SIMD3(0, Float(up), 0)
        var c = self
        c.x += Double(delta.x)
        c.y += Double(delta.y)
        c.z += Double(delta.z)
        return c
    }

    /// 제자리에서 고개를 돌린다.
    public func rotated(yaw dYaw: Double = 0, pitch dPitch: Double = 0) -> VisionCamera {
        var c = self
        c.yaw = Self.wrap(yaw + dYaw)
        c.pitch = min(max(pitch + dPitch, -SimulatorDefault.cameraPitch), SimulatorDefault.cameraPitch)
        return c
    }

    /// 앞쪽 distance 미터 지점을 중심으로 돈다(궤도). 중심을 계속 바라본다.
    /// 양수 yaw = 오른쪽으로 돌아간다, 양수 pitch = 위로 올라가 내려다본다.
    public func orbited(yaw dYaw: Double = 0, pitch dPitch: Double = 0, distance: Double = 1.5) -> VisionCamera {
        let d = Float(max(SimulatorDefault.leastOrbitDistance, distance))
        let pivot = position + forward * d
        var c = self
        c.yaw = Self.wrap(yaw + dYaw)
        c.pitch = min(max(pitch - dPitch, -SimulatorDefault.cameraPitch), SimulatorDefault.cameraPitch)
        let p = pivot - c.forward * d
        c.x = Double(p.x)
        c.y = Double(p.y)
        c.z = Double(p.z)
        return c
    }

    /// 요약 문구에 쓰는 숫자 서식(미터는 소수 둘째 자리, 각도는 정수).
    package static let meters = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(2))
    package static let degrees = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0))

    public var summary: String {
        String(localized: "위치 (\(x, format: Self.meters), \(y, format: Self.meters), \(z, format: Self.meters)) m · 좌우 \(yaw, format: Self.degrees)° · 위아래 \(pitch, format: Self.degrees)°")
    }

    package static func wrap(_ degrees: Double) -> Double {
        var d = degrees.truncatingRemainder(dividingBy: 360)
        if d > 180 { d -= 360 }
        if d < -180 { d += 360 }
        return d
    }
}

/// 끌 때 손을 움직이는 방식. visionOS는 창 이동에는 손의 방향(머리 기준 각도)을, 스크롤에는 손의 이동 거리를 쓴다.
public enum VisionDragStyle: String, Codable, CaseIterable, Sendable {
    /// 손을 머리 둘레로 돌린다. 창·물체가 커서를 그대로 따라온다(Xcode Simulator와 비슷). 스크롤은 느리다.
    case follow
    /// 손을 나란히 옮긴다(handGain배). 목록 스크롤이 커서를 따라온다. 창 이동은 커서보다 많이 움직인다.
    case scroll

    public var label: String {
        switch self {
        case .follow: return String(localized: "창 따라가기")
        case .scroll: return String(localized: "스크롤")
        }
    }
}

/// 시나리오·gesturectl에서 쓰는 Vision Pro 동작.
public enum VisionAction: Codable, Hashable, Sendable {
    /// 보고 집기(탭). hold 0.5초 이상이면 길게 누르기.
    case tap(at: NPoint, hold: Double)
    /// 보고 집은 채 끌기. style: 창 따라가기(.follow) 또는 스크롤(.scroll).
    case drag(from: NPoint, to: NPoint, duration: Double, style: VisionDragStyle)
    /// 양손 핀치 확대·회전.
    case zoom(at: NPoint, scale: Double, rotation: Double, duration: Double)
    /// 머리 자세를 정한다.
    case camera(VisionCamera)
    /// 머리를 옮긴다(머리 기준, 미터).
    case cameraMove(right: Double, up: Double, forward: Double)
    /// 고개를 돌린다(도).
    case cameraRotate(yaw: Double, pitch: Double)
    /// 앞쪽 distance 미터 지점을 중심으로 돈다.
    case cameraOrbit(yaw: Double, pitch: Double, distance: Double)
    /// 머리 자세를 처음으로.
    case cameraReset

    public var summary: String {
        switch self {
        case .tap(let p, let hold):
            return hold >= 0.5 ? String(localized: "보고 길게 집기 \(p.description)") : String(localized: "보고 집기 \(p.description)")
        case .drag(let a, let b, let d, let style):
            return String(localized: "집어서 끌기(\(style.label)) \(a.description) → \(b.description) · \(d, format: .number.precision(.fractionLength(1)))초")
        case .zoom(let p, let s, let r, _):
            let scale = s.formatted(.number.precision(.fractionLength(2)))
            if r == 0 { return String(localized: "양손 핀치 \(scale)배 \(p.description)") }
            return String(localized: "양손 핀치 \(scale)배 · \(r, format: .number.precision(.fractionLength(0)))° \(p.description)")
        case .camera(let c): return String(localized: "시점: \(c.summary)")
        case .cameraMove(let r, let u, let f): return String(localized: "시점 이동: 오른쪽 \(r, format: VisionCamera.meters) · 위 \(u, format: VisionCamera.meters) · 앞 \(f, format: VisionCamera.meters) m")
        case .cameraRotate(let y, let p): return String(localized: "고개 돌리기: 좌우 \(y, format: VisionCamera.degrees)° · 위아래 \(p, format: VisionCamera.degrees)°")
        case .cameraOrbit(let y, let p, let d): return String(localized: "궤도 회전: \(y, format: VisionCamera.degrees)° · \(p, format: VisionCamera.degrees)° (\(d, format: .number.precision(.fractionLength(1))) m)")
        case .cameraReset: return String(localized: "시점 처음으로")
        }
    }

    public var symbol: String {
        switch self {
        case .tap: return "hand.pinch"
        case .drag: return "hand.draw"
        case .zoom: return "arrow.up.left.and.arrow.down.right"
        case .camera, .cameraReset: return "camera.viewfinder"
        case .cameraMove: return "move.3d"
        case .cameraRotate: return "rotate.3d"
        case .cameraOrbit: return "arrow.triangle.2.circlepath"
        }
    }
}
