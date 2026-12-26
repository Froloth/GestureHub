import Foundation
import GestureCore
import os
import simd
import SimBridge

/// 기기별 머리 자세를 파일에 남겨 앱과 gesturectl이 같은 값을 쓴다.
/// (<stateDirectory>/Vision/<UDID>.json)
public enum VisionCameraStore {
    static var directory: URL {
        EngineEnvironment.shared.visionDirectory
    }

    public static func load(udid: String) -> VisionCamera { sent(udid: udid) ?? .initial }

    /// The last pose that was sent to this device. nil when none was.
    static func sent(udid: String) -> VisionCamera? {
        let url = directory.appendingPathComponent("\(udid).json")
        return (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(VisionCamera.self, from: $0) }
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
    public var dragStyle: VisionDragStyle {
        get { style.withLock { $0 } }
        set { style.withLock { $0 = newValue } }
    }
    /// 화면(메인 스레드)이 바꾸는 동안 끌기 스레드가 읽는다. 집는 동안 오래 잡히는 lock과 따로 둔다.
    private let style = OSAllocatedUnfairLock(initialState: VisionDragStyle.follow)
    /// .scroll 방식의 손 이동 배율(미터 / 화면 탄젠트 1). 2.0이면 끈 거리만큼 목록이 대략 따라 움직인다.
    public var handGain: Double = 2.0
    /// 핀치하기 전에 시선을 머무르게 하는 시간(초). 너무 짧으면 visionOS가 시선 대상을 정하기 전에 핀치해 무시된다.
    public var dwell: TimeInterval = SimulatorDefault.visionDwell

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

    /// Whether any session sent a pose to this device. Without one `cameraState` is only the starting pose.
    package var hasSentPose: Bool { VisionCameraStore.sent(udid: controller.udid) != nil }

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
        try controller.postVisionCamera(Self.vector(camera.position), orientation: Self.quaternion(q))
        cameraSent = true
    }

    private func ensureCamera(cancel: CancellationFlag?) throws {
        if cameraSent { return }
        try sendCamera()
        GestureRunner.sleep(for: 0.05, cancel: cancel)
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
        try controller.postVisionHands(origin: Self.vector(origin), direction: Self.vector(direction),
                                       left: hand(local: left, pinching: leftPinching),
                                       right: hand(local: right, pinching: rightPinching))
    }

    // MARK: 동작

    /// 시선만 옮긴다(핀치 없음). 마우스를 올려 둔 곳의 강조 효과가 보인다.
    public func hover(at point: NPoint, cancel: CancellationFlag? = nil) throws {
        lock.lock(); defer { lock.unlock() }
        guard pinch == nil, cancel?.isCancelled != true else { return }
        try ensureCamera(cancel: cancel)
        if cancel?.isCancelled == true { return }
        let g = gaze(at: point)
        try send(origin: g.origin, direction: g.direction,
                 left: Self.leftHandHome, leftPinching: false, right: Self.rightHandHome, rightPinching: false)
        if let last = lastHover, Self.distance(last.point, point) < 0.004 { return }
        lastHover = (point, Date())
    }

    /// 보고 집기 시작. twoHanded면 왼손도 함께 집는다(양손 확대·회전용).
    /// 집기 전에 취소되면 집지 않고 돌아온다(isPinching으로 구별한다).
    public func pinchBegan(at point: NPoint, twoHanded: Bool = false, cancel: CancellationFlag? = nil) throws {
        try beginPinch(at: point, twoHanded: twoHanded, cancel: cancel)
    }

    /// 집은 채 돌아오면 true. 취소돼 집지 않았거나 다시 놓았으면 false.
    @discardableResult
    private func beginPinch(at point: NPoint, twoHanded: Bool = false, cancel: CancellationFlag?) throws -> Bool {
        lock.lock(); defer { lock.unlock() }
        // 아무것도 보내기 전에 취소되면 앞서 집은 것도 그대로 둔다.
        if cancel?.isCancelled == true { return false }
        if pinch != nil { try pinchEnded() }
        // 시선이 그 자리에 dwell초 머물러야 visionOS가 대상을 잡는다.
        try hover(at: point, cancel: cancel)
        let rested = lastHover.map { Date().timeIntervalSince($0.since) } ?? 0
        if rested < dwell { GestureRunner.sleep(for: dwell - rested, cancel: cancel) }
        if cancel?.isCancelled == true { return false }
        let g = gaze(at: point)
        let state = PinchState(start: point, origin: g.origin, direction: g.direction,
                               rightLocal: Self.rightHandHome, leftLocal: Self.leftHandHome, leftPinching: twoHanded)
        try send(origin: g.origin, direction: g.direction,
                 left: state.leftLocal, leftPinching: twoHanded, right: state.rightLocal, rightPinching: true)
        pinch = state
        // 보내는 동안 취소됐을 수 있다.
        guard cancel?.isCancelled == true else { return true }
        try pinchEnded()
        return false
    }

    /// 핀치한 채 손을 옮긴다. point는 처음 누른 곳에서 끈 화면 위치.
    public func pinchMoved(to point: NPoint) throws {
        lock.lock(); defer { lock.unlock() }
        guard var state = pinch else { return }
        state.rightLocal = handPosition(home: Self.rightHandHome, from: state.start, to: point)
        if state.leftPinching { state.leftLocal = handPosition(home: Self.leftHandHome, from: state.start, to: point) }
        try send(origin: state.origin, direction: state.direction,
                 left: state.leftLocal, leftPinching: state.leftPinching, right: state.rightLocal, rightPinching: true)
        pinch = state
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
        let half = (Self.rightHandHome - Self.leftHandHome) / 2 * Float(max(SimulatorDefault.leastVisionScale, scale))
        // 사용자가 보기에 시계 방향 = 앞(-z) 축 기준 음의 각.
        let roll = simd_quatf(angle: Float(-rotation * .pi / 180), axis: SIMD3(0, 0, -1))
        let r = roll.act(half)
        let move = SIMD3<Float>(Float(offset.x * handGain), Float(-offset.y * handGain / max(0.1, aspect)), 0)
        state.rightLocal = mid + r + move
        state.leftLocal = mid - r + move
        try send(origin: state.origin, direction: state.direction,
                 left: state.leftLocal, leftPinching: true, right: state.rightLocal, rightPinching: true)
        pinch = state
    }

    /// 핀치를 놓는다.
    public func pinchEnded() throws {
        lock.lock(); defer { lock.unlock() }
        guard let state = pinch else { return }
        try send(origin: state.origin, direction: state.direction,
                 left: state.leftLocal, leftPinching: false, right: state.rightLocal, rightPinching: false)
        // 놓지 못했으면 다시 놓을 수 있게 남겨 둔다.
        pinch = nil
        lastHover = nil
    }

    /// 놓는 중 오류가 나도 핀치가 남지 않게 한다.
    public func releaseIfNeeded() {
        try? pinchEnded()
    }

    /// 컨트롤러가 닫히면 false다(closeInput이 놓는다).
    public var isPinching: Bool {
        lock.lock(); defer { lock.unlock() }
        return pinch != nil && !controller.isInputClosed
    }

    /// 보고 집었다 놓기(탭). hold초 동안 집는다(0.5초 이상이면 길게 누르기).
    public func tap(at point: NPoint, hold: TimeInterval = 0.1, cancel: CancellationFlag? = nil) throws {
        try SimulatorDefault.checkInputDuration(hold)
        guard try beginPinch(at: point, cancel: cancel) else { return }
        defer { releaseIfNeeded() }
        GestureRunner.sleep(for: max(SimulatorDefault.leastVisionTap, hold), cancel: cancel)
        try pinchEnded()
    }

    /// 보고 집은 채 from에서 to까지 끈다(스크롤·창 이동).
    public func drag(from: NPoint, to: NPoint, duration: TimeInterval = 0.5, easing: Easing = .easeInOut,
                     holdBefore: TimeInterval = 0.25, holdAfter: TimeInterval = 0.15, cancel: CancellationFlag? = nil) throws {
        try SimulatorDefault.checkInputDuration(duration)
        guard try beginPinch(at: from, cancel: cancel) else { return }
        defer { releaseIfNeeded() }
        GestureRunner.sleep(for: holdBefore, cancel: cancel)
        let steps = max(2, Int(duration * 60))
        for i in 1...steps {
            if cancel?.isCancelled == true { return }
            let t = easing.apply(Double(i) / Double(steps))
            try pinchMoved(to: from.lerp(to: to, t))
            GestureRunner.sleep(for: duration / Double(steps), cancel: cancel)
        }
        GestureRunner.sleep(for: holdAfter, cancel: cancel)
        try pinchEnded()
    }

    /// 양손 핀치로 확대·축소(scale)와 회전(rotation도)을 한다.
    public func zoom(at point: NPoint, scale: Double, rotation: Double = 0, duration: TimeInterval = 0.6,
                     cancel: CancellationFlag? = nil) throws {
        try SimulatorDefault.checkInputDuration(duration)
        guard try beginPinch(at: point, twoHanded: true, cancel: cancel) else { return }
        defer { releaseIfNeeded() }
        GestureRunner.sleep(for: 0.05, cancel: cancel)
        let steps = max(2, Int(duration * 60))
        for i in 1...steps {
            if cancel?.isCancelled == true { return }
            let t = Easing.easeInOut.apply(Double(i) / Double(steps))
            try twoHandMoved(scale: 1 + (scale - 1) * t, rotation: rotation * t)
            GestureRunner.sleep(for: duration / Double(steps), cancel: cancel)
        }
        GestureRunner.sleep(for: 0.1, cancel: cancel)
        try pinchEnded()
    }

    // MARK: 도우미

    static func distance(_ a: NPoint, _ b: NPoint) -> Double { hypot(a.x - b.x, a.y - b.y) }

    static func vector(_ v: SIMD3<Float>) -> GHVisionVector { GHVisionVector(x: v.x, y: v.y, z: v.z) }

    static func quaternion(_ q: simd_quatf) -> GHVisionQuaternion {
        GHVisionQuaternion(x: q.imag.x, y: q.imag.y, z: q.imag.z, w: q.real)
    }
}

extension DeviceController {
    /// Vision Pro 동작을 실행한다. 머리 자세는 기기별 파일에 남아 다음 호출에 이어진다.
    public func apply(_ action: VisionAction, cancel: CancellationFlag? = nil) throws {
        if cancel?.isCancelled == true { return }
        let input = try VisionInput(controller: self)
        switch action {
        case .tap(let p, let hold): try input.tap(at: p, hold: hold, cancel: cancel)
        case .drag(let a, let b, let d, let style):
            input.dragStyle = style
            try input.drag(from: a, to: b, duration: d, cancel: cancel)
        case .zoom(let p, let s, let r, let d): try input.zoom(at: p, scale: s, rotation: r, duration: d, cancel: cancel)
        case .camera(let c): try input.setCamera(c)
        case .cameraMove(let r, let u, let f): try input.moveCamera(right: r, up: u, forward: f)
        case .cameraRotate(let y, let p): try input.rotateCamera(yaw: y, pitch: p)
        case .cameraOrbit(let y, let p, let d): try input.orbitCamera(yaw: y, pitch: p, distance: d)
        case .cameraReset: try input.resetCamera()
        }
    }
}
