import Foundation
import Combine
import GestureKit

// Apple Vision Pro 입력을 스테이지 뷰와 호스트 모델에서 쓰기 위한 API.
// - 화면 클릭 = 그곳을 보고 집기, 드래그 = 집은 채 끌기, ⌥ 드래그 = 양손 핀치(확대·회전), ⌘ 드래그 = 시점 궤도 회전,
//   ⌘⌥ 드래그 = 시점 이동. 스크롤은 디지털 크라운.
// - 시점(머리 자세)은 기기별 파일에 남아 gesturectl과 함께 쓴다(VisionCameraStore).

/// 컨트롤러 하나의 Vision 입력을 순서대로 보내는 큐. 마우스 이동이 전송보다 빠르면 중간 이동은 합친다.
public final class VisionDriver: @unchecked Sendable {
    public let input: VisionInput
    private let queue = DispatchQueue(label: "gesturestagekit.vision", qos: .userInitiated)
    private let lock = NSLock()
    private var pendingHover: NPoint?
    private var pendingMove: (() throws -> Void)?
    private var draining = false
    public var onError: ((Error) -> Void)?
    /// 시점이 바뀌면 메인 스레드에서 부른다.
    public var onCameraChange: (() -> Void)?

    public init(input: VisionInput) {
        self.input = input
    }

    /// 시선만 옮긴다(합쳐서 보낸다).
    public func hover(_ point: NPoint) {
        lock.lock()
        pendingHover = point
        let schedule = !draining
        draining = true
        lock.unlock()
        if schedule { queue.async { self.drain() } }
    }

    /// 손 이동·양손 변형처럼 마지막 값만 의미 있는 연속 입력.
    public func move(_ work: @escaping () throws -> Void) {
        lock.lock()
        pendingMove = work
        let schedule = !draining
        draining = true
        lock.unlock()
        if schedule { queue.async { self.drain() } }
    }

    /// 순서가 중요한 입력(집기 시작·놓기, 시점 바꾸기).
    public func perform(cameraChanged: Bool = false, _ work: @escaping () throws -> Void) {
        queue.async {
            self.drain()
            self.run(work)
            if cameraChanged { DispatchQueue.main.async { self.onCameraChange?() } }
        }
    }

    private func drain() {
        lock.lock()
        let hover = pendingHover
        let move = pendingMove
        pendingHover = nil
        pendingMove = nil
        draining = false
        lock.unlock()
        if let move { run(move) }
        if let hover, !input.isPinching { run { try self.input.hover(at: hover) } }
    }

    private func run(_ work: () throws -> Void) {
        do { try work() } catch { onError?(error) }
    }
}

@MainActor
private enum VisionDrivers {
    static var byController: [ObjectIdentifier: VisionDriver] = [:]
    /// 사람이 마지막으로 기기를 잡은(임대한) 때. 시선 이동은 그 뒤 잠시만 보낸다.
    static var claimedAt: [ObjectIdentifier: Date] = [:]
}

/// 화면 드래그로 양손 핀치를 할 때의 변형.
public struct VisionTwoHandChange: Equatable, Sendable {
    public var scale: Double
    /// 도. 양수 = 시계 방향.
    public var rotation: Double

    public init(scale: Double, rotation: Double) {
        self.scale = scale
        self.rotation = rotation
    }
}

@MainActor
public extension SimulatorStageHost {
    /// 지금 기기가 Vision Pro이고 시선·손 입력을 보낼 수 있으면 그 드라이버.
    var visionDriver: VisionDriver? {
        guard family == .vision, let controller else { return nil }
        let key = ObjectIdentifier(controller)
        if let driver = VisionDrivers.byController[key] { return driver }
        guard let input = try? VisionInput(controller: controller) else { return nil }
        input.dragStyle = visionDragStyle
        let driver = VisionDriver(input: input)
        driver.onError = { [weak self] error in
            DispatchQueue.main.async { self?.reportStageError(error) }
        }
        driver.onCameraChange = { [weak self] in self?.notifyStageObjectWillChange() }
        VisionDrivers.byController = [key: driver]
        return driver
    }

    /// Vision Pro 시선·손 입력을 쓸 수 있는지.
    var supportsVisionInput: Bool { visionDriver != nil }

    /// 지금 시점(머리 자세). 바뀌면 objectWillChange가 나간다.
    var visionCamera: VisionCamera {
        visionDriver?.input.cameraState ?? controller.map { VisionCameraStore.load(udid: $0.udid) } ?? .initial
    }

    /// 끌기 방식(창 따라가기 / 스크롤). 앱 설정으로 남는다.
    var visionDragStyle: VisionDragStyle {
        get { UserDefaults.standard.string(forKey: "visionDragStyle").flatMap(VisionDragStyle.init(rawValue:)) ?? .follow }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: "visionDragStyle")
            visionDriver?.input.dragStyle = newValue
            notifyStageObjectWillChange()
        }
    }

    /// 마우스를 올린 곳으로 시선을 옮긴다. 사람이 최근에 이 기기를 조작했을 때만 보낸다(임대를 새로 잡지 않는다).
    func visionHover(_ point: NPoint) {
        guard !isRunning, let driver = visionDriver, let controller else { return }
        guard let claimed = VisionDrivers.claimedAt[ObjectIdentifier(controller)], Date().timeIntervalSince(claimed) < 50 else { return }
        driver.hover(point)
    }

    /// 보고 집기 시작(.began) · 끌기(.moved) · 놓기(.ended).
    @discardableResult
    func visionPinch(_ phase: TouchPhase, at point: NPoint, twoHanded: Bool = false) -> Bool {
        guard !isRunning, let driver = visionDriver, let controller else { return false }
        switch phase {
        case .began:
            guard claimStageInput() else { return false }
            VisionDrivers.claimedAt[ObjectIdentifier(controller)] = Date()
            driver.perform { try driver.input.pinchBegan(at: point, twoHanded: twoHanded) }
            live.touches = twoHanded ? [point, point] : [point]
        case .moved:
            guard driver.input.isPinching || !live.touches.isEmpty else { return false }
            driver.move { try driver.input.pinchMoved(to: point) }
            if !twoHanded { live.touches = [point] }
        case .ended:
            driver.perform { try driver.input.pinchEnded() }
            live.touches = []
        }
        return true
    }

    /// 양손으로 집은 채 확대·회전한다(visionPinch(.began, twoHanded: true) 뒤에).
    func visionTwoHand(_ change: VisionTwoHandChange) {
        guard let driver = visionDriver, !live.touches.isEmpty else { return }
        driver.move { try driver.input.twoHandMoved(scale: change.scale, rotation: change.rotation) }
    }

    /// 시점을 처음으로.
    func visionResetCamera() {
        visionCameraChange { try $0.resetCamera() }
    }

    /// 머리 기준으로 옮긴다(미터).
    func visionMoveCamera(right: Double = 0, up: Double = 0, forward: Double = 0) {
        visionCameraChange { try $0.moveCamera(right: right, up: up, forward: forward) }
    }

    /// 제자리에서 고개를 돌린다(도. 좌우 양수 = 왼쪽, 위아래 양수 = 위).
    func visionTurnCamera(yaw: Double = 0, pitch: Double = 0) {
        visionCameraChange { try $0.rotateCamera(yaw: yaw, pitch: pitch) }
    }

    /// 앞쪽 distance 미터 지점을 중심으로 돈다(도. 좌우 양수 = 오른쪽으로 돈다, 위아래 양수 = 위에서 내려다본다).
    func visionOrbitCamera(yaw: Double = 0, pitch: Double = 0, distance: Double = 1.5) {
        visionCameraChange { try $0.orbitCamera(yaw: yaw, pitch: pitch, distance: distance) }
    }

    /// 시점을 그대로 정한다.
    func visionSetCamera(_ camera: VisionCamera) {
        visionCameraChange { try $0.setCamera(camera) }
    }

    private func visionCameraChange(_ work: @escaping (VisionInput) throws -> Void) {
        guard !isRunning, let driver = visionDriver, let controller else { return }
        guard claimStageInput() else { return }
        VisionDrivers.claimedAt[ObjectIdentifier(controller)] = Date()
        driver.perform(cameraChanged: true) { try work(driver.input) }
    }

    /// 시점 드래그를 시작할 때 임대를 잡고 시작 시점을 돌려준다.
    func visionBeginCameraDrag() -> VisionCamera? {
        guard !isRunning, let driver = visionDriver, let controller else { return nil }
        guard claimStageInput() else { return nil }
        VisionDrivers.claimedAt[ObjectIdentifier(controller)] = Date()
        return driver.input.cameraState
    }

    /// 화면 드래그(시작점에서 포인트 단위로 끈 거리)로 시점을 바꾼다. pan이면 옮기고, 아니면 앞쪽 지점을 중심으로 돈다.
    func visionCameraDrag(from start: VisionCamera, dx: Double, dy: Double, pan: Bool) {
        guard let driver = visionDriver, !isRunning else { return }
        let target = pan ? start.moved(right: -dx * 0.004, up: dy * 0.004)
                         : start.orbited(yaw: -dx * 0.25, pitch: dy * 0.25)
        driver.move { try driver.input.setCamera(target) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            self?.notifyStageObjectWillChange()
        }
    }
}
