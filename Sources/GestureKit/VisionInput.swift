import Foundation
import simd
import SimBridge

// Apple Vision Pro 시뮬레이터 입력: 시선(gaze) + 손(핀치), 머리(카메라) 자세.
//
// Xcode Simulator와 같은 방식으로 움직인다(DeviceKit VisionDeviceKitExtension 분석).
// - 화면의 한 점을 누르면: 머리 위치에서 그 점을 지나는 시선 광선을 보내고, 오른손으로 핀치한다(보고 집기).
//   시선 방향 = 카메라 회전 × normalize(ndcX, ndcY / 화면비, -1). 투영은 가로 시야 90°(Xcode 내장 투영 행렬과 같다).
// - 끌면: 핀치한 채 손을 움직인다. 시선은 누른 곳에 둔다. visionOS는 손 이동량으로 스크롤·창 이동을 한다.
// - 손 기본 위치(머리 기준): 오른손 (0.25, -0.2, -0.3), 왼손 (-0.25, -0.2, -0.3) 미터. Xcode 기본값과 같다.
// - 머리(카메라)를 옮기면 시선·손도 함께 옮겨 보낸다.
// 좌표계: x 오른쪽, y 위, -z 앞(미터). 각도는 도.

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
        c.pitch = min(max(pitch + dPitch, -85), 85)
        return c
    }

    /// 앞쪽 distance 미터 지점을 중심으로 돈다(궤도). 중심을 계속 바라본다.
    /// 양수 yaw = 오른쪽으로 돌아간다, 양수 pitch = 위로 올라가 내려다본다.
    public func orbited(yaw dYaw: Double = 0, pitch dPitch: Double = 0, distance: Double = 1.5) -> VisionCamera {
        let d = Float(max(0.1, distance))
        let pivot = position + forward * d
        var c = self
        c.yaw = Self.wrap(yaw + dYaw)
        c.pitch = min(max(pitch - dPitch, -85), 85)
        let p = pivot - c.forward * d
        c.x = Double(p.x)
        c.y = Double(p.y)
        c.z = Double(p.z)
        return c
    }

    /// 요약 문구에 쓰는 숫자 서식(미터는 소수 둘째 자리, 각도는 정수).
    static let meters = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(2))
    static let degrees = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0))

    public var summary: String {
        String(localized: "위치 (\(x, format: Self.meters), \(y, format: Self.meters), \(z, format: Self.meters)) m · 좌우 \(yaw, format: Self.degrees)° · 위아래 \(pitch, format: Self.degrees)°")
    }

    static func wrap(_ degrees: Double) -> Double {
        var d = degrees.truncatingRemainder(dividingBy: 360)
        if d > 180 { d -= 360 }
        if d < -180 { d += 360 }
        return d
    }
}

/// 기기별 머리 자세를 파일에 남겨 앱과 gesturectl이 같은 값을 쓴다.
/// (~/Library/Application Support/GestureHub/Vision/<UDID>.json)
public enum VisionCameraStore {
    static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("GestureHub/Vision", isDirectory: true)
    }

    public static func load(udid: String) -> VisionCamera {
        let url = directory.appendingPathComponent("\(udid).json")
        guard let data = try? Data(contentsOf: url),
              let camera = try? JSONDecoder().decode(VisionCamera.self, from: data) else { return .initial }
        return camera
    }

    public static func save(_ camera: VisionCamera, udid: String) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(camera) {
            try? data.write(to: directory.appendingPathComponent("\(udid).json"), options: .atomic)
        }
    }
}

/// Vision Pro 시선·손·머리 입력을 보낸다. 호출한 스레드를 막을 수 있으니(대기 포함) 백그라운드에서 부른다.
public final class VisionInput: @unchecked Sendable {
    public let controller: DeviceController

    /// 끌 때 손을 움직이는 방식.
    public var dragStyle: VisionDragStyle = .follow
    /// .scroll 방식의 손 이동 배율(미터 / 화면 탄젠트 1). 2.0이면 끈 거리만큼 목록이 대략 따라 움직인다.
    public var handGain: Double = 2.0
    /// 핀치하기 전에 시선을 머무르게 하는 시간(초). 너무 짧으면 visionOS가 시선 대상을 정하기 전에 핀치해 무시된다.
    public var dwell: TimeInterval = 0.3

    /// 오른손·왼손 기본 위치(머리 기준).
    public static let rightHandHome = SIMD3<Float>(0.25, -0.2, -0.3)
    public static let leftHandHome = SIMD3<Float>(-0.25, -0.2, -0.3)

    private let lock = NSRecursiveLock()
    private var camera: VisionCamera
    private var cameraSent = false
    private var lastHover: (point: NPoint, since: Date)?
    private var pinch: PinchState?

    private struct PinchState {
        var start: NPoint
        var origin: SIMD3<Float>
        var direction: SIMD3<Float>
        var rightLocal: SIMD3<Float>
        var leftLocal: SIMD3<Float>
        var leftPinching: Bool
    }

    public init(controller: DeviceController) throws {
        guard controller.session.isVisionDevice else {
            throw GestureHubError(String(localized: "Apple Vision Pro 시뮬레이터에서만 시선·손 입력을 쓸 수 있습니다"))
        }
        self.controller = controller
        self.camera = VisionCameraStore.load(udid: controller.udid)
    }

    /// 화면비(가로 / 세로). 4K 화면은 16:9.
    public var aspect: Double {
        let s = controller.pixelSize
        return s.height > 0 ? Double(s.width / s.height) : 16.0 / 9.0
    }

    // MARK: 머리(카메라)

    public var cameraState: VisionCamera {
        lock.lock(); defer { lock.unlock() }
        return camera
    }

    /// 머리 자세를 정하고 보낸다.
    public func setCamera(_ newValue: VisionCamera) throws {
        lock.lock(); defer { lock.unlock() }
        camera = newValue
        try sendCamera()
        VisionCameraStore.save(newValue, udid: controller.udid)
    }

    public func resetCamera() throws { try setCamera(.initial) }

    public func moveCamera(right: Double = 0, up: Double = 0, forward: Double = 0) throws {
        lock.lock(); defer { lock.unlock() }
        try setCamera(camera.moved(right: right, up: up, forward: forward))
    }

    public func rotateCamera(yaw: Double = 0, pitch: Double = 0) throws {
        lock.lock(); defer { lock.unlock() }
        try setCamera(camera.rotated(yaw: yaw, pitch: pitch))
    }

    public func orbitCamera(yaw: Double = 0, pitch: Double = 0, distance: Double = 1.5) throws {
        lock.lock(); defer { lock.unlock() }
        try setCamera(camera.orbited(yaw: yaw, pitch: pitch, distance: distance))
    }

    /// 지금 머리 자세를 기기에 다시 보낸다.
    public func sendCamera() throws {
        lock.lock(); defer { lock.unlock() }
        let q = camera.rotation
        try controller.session.sendVisionCameraPosition(Self.vector(camera.position), orientation: Self.quaternion(q))
        cameraSent = true
    }

    private func ensureCamera() throws {
        if cameraSent { return }
        try sendCamera()
        Thread.sleep(forTimeInterval: 0.05)
    }

    // MARK: 시선

    /// 화면의 한 점(0~1)을 지나는 시선 광선(월드 좌표).
    public func gaze(at point: NPoint) -> (origin: SIMD3<Float>, direction: SIMD3<Float>) {
        let c = cameraState
        let t = tangent(point)
        let local = simd_normalize(SIMD3<Float>(Float(t.x), Float(t.y), -1))
        return (c.position, simd_normalize(c.rotation.act(local)))
    }

    /// 화면 점 → 머리 기준 탄젠트 좌표(가로 시야 90°).
    private func tangent(_ p: NPoint) -> (x: Double, y: Double) {
        let ndcX = 2 * p.x - 1
        let ndcY = 1 - 2 * p.y
        return (ndcX, ndcY / max(0.1, aspect))
    }

    // MARK: 손

    private func hand(local: SIMD3<Float>, pinching: Bool) -> GHVisionHand {
        let c = camera
        let world = c.position + c.rotation.act(local)
        return GHVisionHand(pinching: ObjCBool(pinching), touching: false,
                            position: Self.vector(world), orientation: Self.quaternion(c.rotation))
    }

    private func send(origin: SIMD3<Float>, direction: SIMD3<Float>,
                      left: SIMD3<Float>, leftPinching: Bool, right: SIMD3<Float>, rightPinching: Bool) throws {
        try controller.session.sendVisionGazeOrigin(Self.vector(origin), direction: Self.vector(direction),
                                                    leftHand: hand(local: left, pinching: leftPinching),
                                                    rightHand: hand(local: right, pinching: rightPinching))
    }

    // MARK: 동작

    /// 시선만 옮긴다(핀치 없음). 마우스를 올려 둔 곳의 강조 효과가 보인다.
    public func hover(at point: NPoint) throws {
        lock.lock(); defer { lock.unlock() }
        guard pinch == nil else { return }
        try ensureCamera()
        let g = gaze(at: point)
        try send(origin: g.origin, direction: g.direction,
                 left: Self.leftHandHome, leftPinching: false, right: Self.rightHandHome, rightPinching: false)
        if let last = lastHover, Self.distance(last.point, point) < 0.004 { return }
        lastHover = (point, Date())
    }

    /// 보고 집기 시작. twoHanded면 왼손도 함께 집는다(양손 확대·회전용).
    public func pinchBegan(at point: NPoint, twoHanded: Bool = false) throws {
        lock.lock(); defer { lock.unlock() }
        if pinch != nil { try pinchEnded() }
        try ensureCamera()
        // 시선이 그 자리에 dwell초 머물러야 visionOS가 대상을 잡는다.
        try hover(at: point)
        let rested = lastHover.map { Date().timeIntervalSince($0.since) } ?? 0
        if rested < dwell { Thread.sleep(forTimeInterval: dwell - rested) }
        let g = gaze(at: point)
        let state = PinchState(start: point, origin: g.origin, direction: g.direction,
                               rightLocal: Self.rightHandHome, leftLocal: Self.leftHandHome, leftPinching: twoHanded)
        pinch = state
        try send(origin: g.origin, direction: g.direction,
                 left: state.leftLocal, leftPinching: twoHanded, right: state.rightLocal, rightPinching: true)
    }

    /// 핀치한 채 손을 옮긴다. point는 처음 누른 곳에서 끈 화면 위치.
    public func pinchMoved(to point: NPoint) throws {
        lock.lock(); defer { lock.unlock() }
        guard var state = pinch else { return }
        state.rightLocal = handPosition(home: Self.rightHandHome, from: state.start, to: point)
        if state.leftPinching { state.leftLocal = handPosition(home: Self.leftHandHome, from: state.start, to: point) }
        pinch = state
        try send(origin: state.origin, direction: state.direction,
                 left: state.leftLocal, leftPinching: state.leftPinching, right: state.rightLocal, rightPinching: true)
    }

    /// 화면에서 from → to로 끈 만큼 옮긴 손 위치(머리 기준).
    private func handPosition(home: SIMD3<Float>, from: NPoint, to: NPoint) -> SIMD3<Float> {
        let t0 = tangent(from), t1 = tangent(to)
        switch dragStyle {
        case .follow:
            // 머리를 중심으로 손을 돌린다. 시선 광선이 돈 만큼 손도 돌아 창이 커서를 따라온다.
            let d0 = simd_normalize(SIMD3<Float>(Float(t0.x), Float(t0.y), -1))
            let d1 = simd_normalize(SIMD3<Float>(Float(t1.x), Float(t1.y), -1))
            return simd_quatf(from: d0, to: d1).act(home)
        case .scroll:
            return home + SIMD3<Float>(Float((t1.x - t0.x) * handGain), Float((t1.y - t0.y) * handGain), 0)
        }
    }

    /// 양손으로 집은 채 손 사이 거리(scale배)와 기울기(rotation도, 양수 = 시계 방향)를 바꾼다. center는 화면 이동.
    public func twoHandMoved(scale: Double, rotation: Double, offset: NPoint = NPoint(0, 0)) throws {
        lock.lock(); defer { lock.unlock() }
        guard var state = pinch, state.leftPinching else { return }
        let mid = (Self.rightHandHome + Self.leftHandHome) / 2
        let half = (Self.rightHandHome - Self.leftHandHome) / 2 * Float(max(0.05, scale))
        // 사용자가 보기에 시계 방향 = 앞(-z) 축 기준 음의 각.
        let roll = simd_quatf(angle: Float(-rotation * .pi / 180), axis: SIMD3(0, 0, -1))
        let r = roll.act(half)
        let move = SIMD3<Float>(Float(offset.x * handGain), Float(-offset.y * handGain / max(0.1, aspect)), 0)
        state.rightLocal = mid + r + move
        state.leftLocal = mid - r + move
        pinch = state
        try send(origin: state.origin, direction: state.direction,
                 left: state.leftLocal, leftPinching: true, right: state.rightLocal, rightPinching: true)
    }

    /// 핀치를 놓는다.
    public func pinchEnded() throws {
        lock.lock(); defer { lock.unlock() }
        guard let state = pinch else { return }
        pinch = nil
        try send(origin: state.origin, direction: state.direction,
                 left: state.leftLocal, leftPinching: false, right: state.rightLocal, rightPinching: false)
        lastHover = nil
    }

    /// 놓는 중 오류가 나도 핀치가 남지 않게 한다.
    public func releaseIfNeeded() {
        try? pinchEnded()
    }

    public var isPinching: Bool {
        lock.lock(); defer { lock.unlock() }
        return pinch != nil
    }

    /// 보고 집었다 놓기(탭). hold초 동안 집는다(0.5초 이상이면 길게 누르기).
    public func tap(at point: NPoint, hold: TimeInterval = 0.1) throws {
        defer { releaseIfNeeded() }
        try pinchBegan(at: point)
        Thread.sleep(forTimeInterval: max(0.03, hold))
        try pinchEnded()
    }

    /// 보고 집은 채 from에서 to까지 끈다(스크롤·창 이동).
    public func drag(from: NPoint, to: NPoint, duration: TimeInterval = 0.5, easing: Easing = .easeInOut,
                     holdBefore: TimeInterval = 0.25, holdAfter: TimeInterval = 0.15) throws {
        defer { releaseIfNeeded() }
        try pinchBegan(at: from)
        Thread.sleep(forTimeInterval: holdBefore)
        let steps = max(2, Int(duration * 60))
        for i in 1...steps {
            let t = easing.apply(Double(i) / Double(steps))
            try pinchMoved(to: from.lerp(to: to, t))
            Thread.sleep(forTimeInterval: duration / Double(steps))
        }
        Thread.sleep(forTimeInterval: holdAfter)
        try pinchEnded()
    }

    /// 양손 핀치로 확대·축소(scale)와 회전(rotation도)을 한다.
    public func zoom(at point: NPoint, scale: Double, rotation: Double = 0, duration: TimeInterval = 0.6) throws {
        defer { releaseIfNeeded() }
        try pinchBegan(at: point, twoHanded: true)
        Thread.sleep(forTimeInterval: 0.05)
        let steps = max(2, Int(duration * 60))
        for i in 1...steps {
            let t = Easing.easeInOut.apply(Double(i) / Double(steps))
            try twoHandMoved(scale: 1 + (scale - 1) * t, rotation: rotation * t)
            Thread.sleep(forTimeInterval: duration / Double(steps))
        }
        Thread.sleep(forTimeInterval: 0.1)
        try pinchEnded()
    }

    // MARK: 도우미

    static func distance(_ a: NPoint, _ b: NPoint) -> Double { hypot(a.x - b.x, a.y - b.y) }

    static func vector(_ v: SIMD3<Float>) -> GHVisionVector { GHVisionVector(x: v.x, y: v.y, z: v.z) }

    static func quaternion(_ q: simd_quatf) -> GHVisionQuaternion {
        GHVisionQuaternion(x: q.imag.x, y: q.imag.y, z: q.imag.z, w: q.real)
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

extension DeviceController {
    /// Vision Pro 동작을 실행한다. 머리 자세는 기기별 파일에 남아 다음 호출에 이어진다.
    public func apply(_ action: VisionAction) throws {
        let input = try VisionInput(controller: self)
        switch action {
        case .tap(let p, let hold): try input.tap(at: p, hold: hold)
        case .drag(let a, let b, let d, let style):
            input.dragStyle = style
            try input.drag(from: a, to: b, duration: d)
        case .zoom(let p, let s, let r, let d): try input.zoom(at: p, scale: s, rotation: r, duration: d)
        case .camera(let c): try input.setCamera(c)
        case .cameraMove(let r, let u, let f): try input.moveCamera(right: r, up: u, forward: f)
        case .cameraRotate(let y, let p): try input.rotateCamera(yaw: y, pitch: p)
        case .cameraOrbit(let y, let p, let d): try input.orbitCamera(yaw: y, pitch: p, distance: d)
        case .cameraReset: try input.resetCamera()
        }
    }
}
