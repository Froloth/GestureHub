import SwiftUI
import AppKit
import Combine
import GestureKit
import ViewInspector
#if canImport(SimBridge)
import SimBridge
#endif

/// `ScreenView`, `Foldable3DStageView`, `FoldControls`가 기기 연결·멀티터치·키보드·힌지·AX·Vision 입력을
/// 주고받기 위해 요구하는 호스트 계약.
///
/// - `GestureHub`에서는 `AppModel: SimulatorStageHost`로 채택해 기존 앱 상태·임대·시나리오와 100% 직결된다.
/// - 외부 서드파티 macOS 앱에서는 기본 제공되는 `StandaloneStageHost`를 그대로 쓰거나 직접 채택할 수 있다.
@MainActor
public protocol SimulatorStageHost: AnyObject, ObservableObject {
    // MARK: - 연결 및 기기 메타데이터
    var controller: DeviceController? { get }
    var selectedUDID: String? { get }
    var developerDir: String? { get }
    var family: DeviceFamily { get }
    var geometry: ScreenGeometry { get }
    var isRunning: Bool { get }
    var isCurrentDeviceFrozen: Bool { get }

    // MARK: - 실시간 상태 및 접근성(AX) 검사기
    var live: LiveState { get }
    var ax: AXInspectorModel { get }

    // MARK: - 포인터·오버레이·표시 설정
    var pointerMode: PointerMode { get set }
    var pins: [NPoint] { get set }
    var directFingers: Int { get set }
    var directSpacing: Double { get }
    var displayRotation: Int { get set }
    var showFrame: Bool { get set }
    var showTouches: Bool { get set }
    var showTrails: Bool { get set }
    var edgeGestures: Bool { get }
    /// Effective input mode shared with the host: "off", "seamless", or "focus".
    var trackpadModeRawValue: String { get }
    var screenHasKeyboardFocus: Bool { get set }

    // MARK: - 제스처 스펙 및 미리보기 경로
    var spec: GestureSpec { get set }
    var preview: TouchSequence { get }
    var previewFlash: Bool { get }

    // MARK: - 3D 폴더블 스테이지 상태
    var fold3DMode: Fold3DInteractionMode { get set }
    var fold3DLandscapeTilt: Bool { get set }
    var fold3DResetToken: UUID { get set }
    var is3DCameraDisplaced: Bool { get set }
    var hingePosition: Double? { get }
    var isMovingHinge: Bool { get }
    var litDisplayRole: String? { get }

    // MARK: - 터치·제스처·하드웨어 버튼·힌지·키보드 동작
    func trackpadInputDidAttach()
    func exitTrackpadFocus()
    @discardableResult func submitTrackpadTouch(_ sample: TouchSample) -> Bool
    func directTouch(_ sample: TouchSample)
    func releaseActiveTouch()
    func clearPins()
    func submit3DTouch(phase: TouchPhase, point: NPoint, edge: ScreenEdge?)
    func submit3DTouches(phase: TouchPhase, points: [NPoint], edge: ScreenEdge?)
    func runGesture(_ spec: GestureSpec?)
    func run(_ action: StepAction)
    func sendHID(page: UInt32, usage: UInt32, down: Bool)
    func crownStep(_ steps: Double)
    func setHinge(_ position: Double)
    func reset3DFoldView()
    func resetDeviceToDefaultState()
    @discardableResult func forwardMacKey(_ event: NSEvent) -> Bool
    func syncForwardedModifiers(_ flags: NSEvent.ModifierFlags)
    func releaseForwardedKeys()
    func showToast(_ text: String, error: Bool)

    // MARK: - Vision Pro 및 입력 권한 훅 (VisionModel.swift에서 기본 구현 제공)
    func claimStageInput() -> Bool
    func reportStageError(_ error: Error)
    func notifyStageObjectWillChange()
    func visionHover(_ point: NPoint)
    @discardableResult func visionPinch(_ phase: TouchPhase, at point: NPoint, twoHanded: Bool) -> Bool
    func visionTwoHand(_ change: VisionTwoHandChange)
    func visionBeginCameraDrag() -> VisionCamera?
    func visionCameraDrag(from start: VisionCamera, dx: Double, dy: Double, pan: Bool)
}

// MARK: - Sensible Protocol Defaults

@MainActor
public extension SimulatorStageHost {
    var selectedUDID: String? { controller?.udid }
    var developerDir: String? { controller?.developerDir }
    var family: DeviceFamily { controller?.family ?? .phone }
    var geometry: ScreenGeometry { controller?.geometry ?? ScreenGeometry(aspect: 2.17) }
    var isRunning: Bool { false }
    var isCurrentDeviceFrozen: Bool { false }
    var directSpacing: Double { 0.12 }
    var edgeGestures: Bool { true }
    var trackpadModeRawValue: String { "off" }

    func trackpadInputDidAttach() {}
    func exitTrackpadFocus() {}

    @discardableResult
    func submitTrackpadTouch(_ sample: TouchSample) -> Bool {
        guard controller != nil, sample.phase == .ended || (!isRunning && claimStageInput()) else { return false }
        directTouch(sample)
        return true
    }
    var preview: TouchSequence { spec.plan(geometry: geometry) }
    var previewFlash: Bool { false }
    var hingePosition: Double? { controller?.hingePosition }
    var isMovingHinge: Bool { false }
    var litDisplayRole: String? { controller?.currentDisplayRole }

    func clearPins() {
        if !pins.isEmpty { pins.removeAll() }
    }

    func submit3DTouch(phase: TouchPhase, point: NPoint, edge: ScreenEdge?) {
        submit3DTouches(phase: phase, points: [point.clamped], edge: edge)
    }

    func submit3DTouches(phase: TouchPhase, points: [NPoint], edge: ScreenEdge?) {
        // 스크롤하는 도중 실행이 시작돼도 떼는 신호는 보낸다. 안 보내면 기기에 손가락이 눌린 채 남는다.
        guard controller != nil, !isRunning || phase == .ended else { return }
        SimulatorFreezeManager.shared.thawIfNeeded(udid: selectedUDID ?? "")
        directTouch(TouchSample(t: 0, phase: phase, points: points.map(\.clamped), edge: edge))
    }

    func syncForwardedModifiers(_ flags: NSEvent.ModifierFlags) {
        controller?.syncMacModifiers(rawModifierFlags: flags.rawValue)
    }

    func releaseForwardedKeys() {
        controller?.releaseAllForwardedKeys()
    }

    func showToast(_ text: String, error: Bool) {}
    func claimStageInput() -> Bool { true }
    func reportStageError(_ error: Error) {}
    func notifyStageObjectWillChange() {}
}

@MainActor
public extension SimulatorStageHost where ObjectWillChangePublisher == ObservableObjectPublisher {
    func notifyStageObjectWillChange() {
        objectWillChange.send()
    }
}

// MARK: - StandaloneStageHost (외부 macOS 앱용 즉시 임베딩 호스트)

/// 외부 macOS 앱이 `AppModel` 없이 단 몇 줄의 SwiftUI 코드로 2D 시뮬레이터 미러(`ScreenView`),
/// 3D 폴더블 스테이지(`Foldable3DStageView`), 3D Metal 뷰 검사기(`ViewInspector`)를 임베딩할 수 있는 독립 호스트.
@MainActor
public final class StandaloneStageHost: SimulatorStageHost {
    @Published public private(set) var controller: DeviceController? {
        didSet {
            if oldValue !== controller { closeViewInspector() }
        }
    }
    @Published public private(set) var selectedUDID: String?
    @Published public var developerDir: String?
    @Published public private(set) var family: DeviceFamily = .phone
    @Published public private(set) var isFoldable = false
    @Published public private(set) var isRunning = false
    @Published public var isCurrentDeviceFrozen = false

    public let live = LiveState()
    public let ax = AXInspectorModel()

    @Published public var pointerMode: PointerMode = .touch
    @Published public var pins: [NPoint] = []
    @Published public var directFingers: Int = 1
    @Published public var directSpacing: Double = 0.12
    @Published public var displayRotation: Int = 0
    @Published public var showFrame: Bool = true
    @Published public var showTouches: Bool = true
    @Published public var showTrails: Bool = true
    @Published public var edgeGestures: Bool = true
    @Published public var forwardKeyboard: Bool = true {
        didSet {
            if !forwardKeyboard { releaseForwardedKeys() }
        }
    }
    @Published public var autoRotate: Bool = true
    public var screenHasKeyboardFocus: Bool = false

    @Published public var spec = GestureSpec(kind: .tap) {
        didSet {
            preview = spec.plan(geometry: geometry)
        }
    }
    @Published public private(set) var preview = TouchSequence()
    @Published public var previewFlash: Bool = false

    @Published public var fold3DMode: Fold3DInteractionMode = .touch
    @Published public var fold3DLandscapeTilt: Bool = false
    @Published public var fold3DResetToken = UUID()
    @Published public var is3DCameraDisplaced: Bool = false
    @Published public var hingePosition: Double?
    @Published public private(set) var isMovingHinge: Bool = false
    @Published public private(set) var litDisplayRole: String?
    @Published public var deviceOrientation: DeviceOrientation = .portrait

    @Published public private(set) var lastToast: (text: String, isError: Bool)?
    public var onToast: ((String, Bool) -> Void)?
    public var onError: ((Error) -> Void)?

    public private(set) var viewInspector: (host: SimulatorViewInspectorHost, controller: ViewInspectorController)?

    private var hub: SimulatorHub?
    private var runner: GestureRunner?
    private var sender: DirectTouchSender?
    private var activeTouch: TouchSample?
    private var pendingHinge: Double?
    private let workQueue = DispatchQueue(label: "gesturestagekit.standalone.runner", qos: .userInitiated)
    private let hingeQueue = DispatchQueue(label: "gesturestagekit.standalone.hinge")
    private let buttonQueue = DispatchQueue(label: "gesturestagekit.standalone.buttons", qos: .userInitiated)
    private let crownQueue = DispatchQueue(label: "gesturestagekit.standalone.crown")

    public init(
        controller: DeviceController? = nil,
        autoConnectFirstBooted: Bool = false,
        developerDir: String? = nil
    ) {
        self.developerDir = developerDir
        if let controller {
            attach(controller)
        } else if autoConnectFirstBooted {
            _ = try? connectToFirstBooted(developerDir: developerDir)
            preview = spec.plan(geometry: geometry)
        } else {
            preview = spec.plan(geometry: geometry)
        }
    }

    public convenience init(udid: String, developerDir: String? = nil) throws {
        self.init(controller: nil, autoConnectFirstBooted: false, developerDir: developerDir)
        try connect(udid: udid, developerDir: developerDir)
    }

    public var geometry: ScreenGeometry {
        controller?.geometry ?? ScreenGeometry(aspect: 2.17)
    }

    /// 부팅된 첫 번째 시뮬레이터에 자동으로 연결한다.
    @discardableResult
    public func connectToFirstBooted(developerDir: String? = nil) throws -> DeviceController {
        let activeHub = try ensureHub(developerDir: developerDir)
        guard let booted = activeHub.devices().first(where: \.isBooted) else {
            throw GestureHubError(String(localized: "부팅된 시뮬레이터가 없습니다."))
        }
        return try connect(udid: booted.udid, developerDir: developerDir)
    }

    /// 지정한 UDID의 부팅된 시뮬레이터에 연결한다.
    @discardableResult
    public func connect(udid: String, developerDir: String? = nil) throws -> DeviceController {
        let activeHub = try ensureHub(developerDir: developerDir)
        let ctrl = try activeHub.controller(udid: udid)
        attach(ctrl)
        return ctrl
    }

    /// 이미 생성된 `DeviceController`를 호스트에 연결한다.
    public func attach(_ nextController: DeviceController?) {
        releaseActiveTouch()
        releaseForwardedKeys()
        guard let nextController else {
            controller = nil
            selectedUDID = nil
            runner = nil
            sender = nil
            live.touches = []
            ax.reset()
            return
        }
        let nextRunner = GestureRunner(controller: nextController)
        nextRunner.onTouches = { [weak self] points in
            DispatchQueue.main.async { self?.live.touches = points }
        }
        let nextSender = DirectTouchSender(controller: nextController)
        nextSender.onError = { [weak self] error in
            DispatchQueue.main.async { self?.reportStageError(error) }
        }
        controller = nextController
        selectedUDID = nextController.udid
        if developerDir == nil { developerDir = nextController.developerDir }
        runner = nextRunner
        sender = nextSender
        family = nextController.family
        isFoldable = nextController.isFoldable
        displayRotation = (360 - Int(nextController.session.currentNativeRotation) % 360) % 360
        DispatchQueue.global(qos: .userInitiated).async { nextController.prepareHardwareButtons() }
        ax.reset()
        hingePosition = nextController.hingePosition
        if nextController.isFoldable {
            nextController.followLitDisplay()
            displayRotation = (360 - Int(nextController.session.currentNativeRotation) % 360) % 360
            litDisplayRole = nextController.currentDisplayRole
            readLiveHinge(nextController)
        } else {
            litDisplayRole = nil
        }
        preview = spec.plan(geometry: geometry)
    }

    public func disconnect() {
        attach(nil)
    }

    private func ensureHub(developerDir: String?) throws -> SimulatorHub {
        let dir = developerDir ?? self.developerDir
        if let hub, dir == nil || hub.developerDir == dir {
            return hub
        }
        let created = try SimulatorHub(developerDir: dir)
        self.hub = created
        self.developerDir = created.developerDir
        return created
    }

    private func readLiveHinge(_ ctrl: DeviceController) {
        hingeQueue.async { [weak self] in
            let degrees = ctrl.liveHingeAngle()
            DispatchQueue.main.async {
                guard let self, self.controller === ctrl, !self.isMovingHinge, self.pendingHinge == nil,
                      let degrees, degrees.isFinite else { return }
                self.hingePosition = min(1, max(0, degrees / 180.0))
            }
        }
    }

    // MARK: - SimulatorStageHost Actions

    public func directTouch(_ sample: TouchSample) {
        guard let sender else { return }
        if isRunning && !(sample.phase == .ended && activeTouch != nil) { return }
        if sample.phase == .began {
            ax.markStale()
        }
        sender.submit(sample)
        activeTouch = sample.phase == .ended ? nil : sample
        live.touches = sample.phase == .ended ? [] : sample.points
    }

    public func releaseActiveTouch() {
        guard let touch = activeTouch, let sender else { activeTouch = nil; return }
        activeTouch = nil
        sender.submit(TouchSample(t: 0, phase: .ended, points: touch.points, edge: touch.edge))
        live.touches = []
    }

    public func runGesture(_ customSpec: GestureSpec? = nil) {
        guard let runner, !isRunning else { return }
        let resolved = customSpec ?? spec
        let sequence = resolved.plan(geometry: geometry)
        let flag = CancellationFlag()
        isRunning = true
        workQueue.async { [weak self] in
            var failure: Error?
            do { try runner.play(sequence, cancel: flag) } catch { failure = error }
            DispatchQueue.main.async {
                guard let self else { return }
                self.isRunning = false
                self.live.touches = []
                if let failure { self.reportStageError(failure) }
            }
        }
    }

    public func run(_ action: StepAction) {
        guard let runner, !isRunning else { return }
        let flag = CancellationFlag()
        isRunning = true
        workQueue.async { [weak self] in
            var failure: Error?
            do { try runner.run(action, cancel: flag) } catch { failure = error }
            DispatchQueue.main.async {
                guard let self else { return }
                self.isRunning = false
                self.live.touches = []
                self.ax.markStale()
                if case .orientation(let o) = action { self.deviceOrientation = o }
                if let failure { self.reportStageError(failure) }
            }
        }
    }

    public func sendHID(page: UInt32, usage: UInt32, down: Bool) {
        guard let controller else { return }
        buttonQueue.async { [weak self] in
            do {
                if page == 0x0C && usage == 0x40 {
                    try controller.buttonEvent(.home, down: down)
                } else {
                    try controller.hidUsage(page: page, usage: usage, down: down)
                }
            } catch {
                DispatchQueue.main.async { self?.reportStageError(error) }
            }
        }
    }

    public func crownStep(_ steps: Double) {
        guard let controller else { return }
        crownQueue.async { [weak self] in
            do { try controller.apply(.crown(steps: steps)) } catch {
                DispatchQueue.main.async { self?.reportStageError(error) }
            }
        }
    }

    public func setHinge(_ position: Double) {
        guard let controller, !isRunning else { return }
        let target = min(1, max(0, position))
        hingePosition = target
        if isMovingHinge {
            pendingHinge = target
            return
        }
        moveHinge(to: target, controller: controller)
    }

    private func moveHinge(to target: Double, controller: DeviceController) {
        isMovingHinge = true
        hingeQueue.async { [weak self] in
            var failure: Error?
            do { try controller.setHinge(position: target, duration: 0.35, waitForSensor: false) } catch { failure = error }
            DispatchQueue.main.async {
                guard let self else { return }
                if let failure { self.reportStageError(failure) }
                if let next = self.pendingHinge, self.controller === controller, !self.isRunning {
                    self.pendingHinge = nil
                    self.moveHinge(to: next, controller: controller)
                    return
                }
                self.pendingHinge = nil
                self.isMovingHinge = false
                if self.controller === controller {
                    controller.followLitDisplay()
                    self.litDisplayRole = controller.currentDisplayRole
                    self.viewInspector?.controller.invalidate(reason: String(localized: "켜진 화면이 바뀌었습니다. 새로 캡처하세요."))
                }
            }
        }
    }

    public func reset3DFoldView() {
        fold3DLandscapeTilt = false
        fold3DMode = .touch
        is3DCameraDisplaced = false
        fold3DResetToken = UUID()
    }

    public func resetDeviceToDefaultState() {
        if let udid = selectedUDID, isCurrentDeviceFrozen {
            SimulatorFreezeManager.shared.thawIfNeeded(udid: udid)
            isCurrentDeviceFrozen = false
        }
        clearPins()
        directFingers = 1
        pointerMode = .touch
        ax.picking = false
        ax.showGuides = false
        ax.showGrid = false
        showFrame = true
        showTouches = true
        reset3DFoldView()
        if deviceOrientation != .portrait {
            run(.orientation(.portrait))
        }
    }

    @discardableResult
    public func forwardMacKey(_ event: NSEvent) -> Bool {
        guard let controller, forwardKeyboard else { return false }
        let kind: MacKeyEvent.Kind
        switch event.type {
        case .keyDown: kind = .keyDown
        case .keyUp: kind = .keyUp
        case .flagsChanged: kind = .flagsChanged
        default: return false
        }
        let macEvent = MacKeyEvent(
            kind: kind,
            keyCode: event.keyCode,
            rawModifierFlags: event.modifierFlags.rawValue,
            isARepeat: event.isARepeat
        )
        return controller.forwardMacKeyEvent(macEvent, ignoreCapsLock: false, claimOnKeyDown: { true })
    }

    public func showToast(_ text: String, error: Bool = false) {
        lastToast = (text, error)
        onToast?(text, error)
    }

    public func reportStageError(_ error: Error) {
        onError?(error)
        showToast(error.localizedDescription, error: true)
    }

    // MARK: - 3D ViewInspector Convenience

    public var canOpenViewInspector: Bool {
        guard controller != nil else { return false }
        return family == .phone || family == .pad
    }

    public func openViewInspector(runtimeIdentifier: String? = nil) {
        guard canOpenViewInspector, let controller else { return }
        if let open = viewInspector, open.host.udid == controller.udid, open.controller.isOpen {
            open.controller.open()
            return
        }
        closeViewInspector()
        let resolvedRuntime: String = {
            if let runtimeIdentifier, !runtimeIdentifier.isEmpty { return runtimeIdentifier }
            let activeHub = try? ensureHub(developerDir: developerDir)
            return activeHub?.devices().first(where: { $0.udid == controller.udid })?.runtimeIdentifier ?? ""
        }()
        let host = SimulatorViewInspectorHost(
            controller: controller,
            runtimeIdentifier: resolvedRuntime,
            presentation: deviceOrientation.rawValue
        )
        let session = ViewCaptureSession(resources: { try ViewInspectorResidentCache.resources() })
        let inspector = ViewInspectorIntegration.controller(host: host, backend: ViewInspectorBackend(session: session))
        host.onClose = { [weak self, weak inspector] in
            guard let self, let current = self.viewInspector, current.controller === inspector else { return }
            self.viewInspector = nil
        }
        host.onReport = { [weak self] message in
            self?.showToast(message, error: true)
        }
        viewInspector = (host, inspector)
        inspector.open()
    }

    public func closeViewInspector() {
        guard let open = viewInspector else { return }
        viewInspector = nil
        open.controller.close()
    }
}
