import SwiftUI
import AppKit
@_exported import GestureKit
@_exported import GestureStageKit
import UniformTypeIdentifiers
import Carbon

package enum InspectorTab: String, CaseIterable, Identifiable {
    case gesture
    case scenario
    case test
    case device
    case accessibility

    package var id: String { rawValue }

    var label: String {
        switch self {
        case .gesture: return String(localized: "제스처")
        case .scenario: return String(localized: "시나리오")
        case .test: return String(localized: "테스트")
        case .device: return String(localized: "기기")
        case .accessibility: return String(localized: "접근성")
        }
    }

    var symbol: String {
        switch self {
        case .gesture: return "hand.draw"
        case .scenario: return "list.bullet.rectangle"
        case .test: return "checkmark.seal"
        case .device: return "iphone"
        case .accessibility: return "accessibility"
        }
    }
}

struct Toast: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let isError: Bool
}

struct LogLine: Identifiable, Hashable {
    let id = UUID()
    let time = Date()
    let text: String
    let isError: Bool
}

@MainActor
package final class AppModel: ObservableObject, SimulatorStageHost {
    // 기기 (사이드바·피커가 매 상태 변경마다 배열 필터링·그룹핑을 다시 하지 않도록 파생 목록을 메모이제이션한다)
    @Published var devices: [GHSimDeviceInfo] = [] {
        didSet { rebuildDeviceCaches() }
    }
    private(set) var bootedDevicesCache: [GHSimDeviceInfo] = []
    private(set) var shutdownByFamilyCache: [(String, [GHSimDeviceInfo])] = []
    private var lastTelemetryPoll = Date.distantPast
    private static let sidebarFamilyOrder = ["iPhone", "iPad", "Apple Watch", "Apple TV", "Apple Vision"]

    private func rebuildDeviceCaches() {
        bootedDevicesCache = devices.filter(\.isBooted)
        let off = devices.filter { !$0.isBooted }
        let grouped = Dictionary(grouping: off, by: \.productFamily)
        shutdownByFamilyCache = Self.sidebarFamilyOrder.compactMap { fam in
            guard let list = grouped[fam], !list.isEmpty else { return nil }
            return (fam, list)
        }
    }

    private static func sameDeviceSnapshot(_ lhs: [GHSimDeviceInfo], _ rhs: [GHSimDeviceInfo]) -> Bool {
        guard lhs.count == rhs.count else { return false }
        for (a, b) in zip(lhs, rhs) {
            if a.udid != b.udid || a.isBooted != b.isBooted || a.name != b.name || a.runtimeName != b.runtimeName {
                return false
            }
        }
        return true
    }
    @Published package var selectedUDID: String? {
        didSet {
            guard oldValue != selectedUDID else { return }
            if let selectedUDID { UserDefaults.standard.set(selectedUDID, forKey: "lastUDID") }
            connect()
            windows?.modelSelectionChanged()
        }
    }
    @Published package private(set) var controller: DeviceController? {
        // 기기 연결이 바뀌거나 끊기면 3D 뷰 검사 창을 닫는다(검사 권한도 함께 놓는다).
        didSet { if oldValue !== controller { closeViewInspector() } }
    }
    /// 열려 있는 3D 뷰 검사(Packages/ViewInspector). 창을 닫으면 nil이 된다.
    var viewInspector: (host: SimulatorViewInspectorHost, controller: ViewInspectorController)?
    @Published var connectionError: String?
    /// 연결해 둔 기기가 재부팅·종료돼 끊긴 뒤, 다시 켜지기를 기다리는 기기 이름. nil이면 기다리는 기기가 없다.
    @Published private(set) var reconnectingName: String?
    private var reconnectUDID: String?
    private var reconnectAttempts = 0
    private var reconnectInFlight = false
    private var lastConnectionCheck = Date.distantPast
    /// GestureHub에서 직접 종료한 기기. 이 기기가 꺼지는 것은 끊김으로 보지 않는다.
    private var intentionalShutdownUDID: String?

    // 에이전트와 함께 쓰기(기기 임대)
    @Published package private(set) var agentLease: DeviceLease? {
        didSet {
            if (oldValue != nil) != (agentLease != nil) {
                trackpadSelection.setLeaseBlocked(agentLease != nil)
            }
            if agentLease != nil { trackpadOwnershipLost() }
        }
    }
    @Published private(set) var leasesByDevice: [String: DeviceLease] = [:]
    @Published private(set) var queueWaiters: [LeaseQueueEntry] = []
    @Published private(set) var protectedDevices: Set<String> = []
    @Published var confirmTakeOver = false
    private let leaseStore = LeaseStore.shared
    private let leaseHold = HumanLeaseHold.shared
    /// 사람이 조작하는 동안 잡는 임대. 조작이 멈추면 잠시 뒤 풀어 에이전트가 쓸 수 있게 한다.
    private(set) var humanLease: DeviceLease?
    var humanLeaseToken: String? { humanLease?.token }
    private var humanLeaseRenewedAt = Date.distantPast
    private var lastHumanInput = Date.distantPast
    private var lastLeaseRefresh = Date.distantPast
    private var lastBlockedNotice = Date.distantPast
    private var suppressTouch = false
    /// 기기로 보낸 뒤 아직 떼지 않은 손가락(마지막 위치). 떼는 신호를 잃으면 다음 탭이 그 손가락의 이동으로 먹힌다.
    private var activeTouch: TouchSample?
    static let humanOwner = DeviceLease.person
    /// 넘김 요청·거절·넘김에 쓰는 사람 쪽 신원. 임대 owner와 같은 이름이라 예전 임대 기록과도 맞는다.
    package static let humanIdentity = AgentIdentity(agentName: humanOwner, provider: "local", project: "",
                                             sessionID: "gesturehub-\(ProcessInfo.processInfo.processIdentifier)")

    // 협력 넘김(HandoffStore)
    private let handoffStore = HandoffStore.shared
    /// 사람이 쥔 기기를 달라는 다른 에이전트의 대기 중 요청(고른 기기만).
    @Published private(set) var incomingHandoff: HandoffNotice?
    /// 사람이 에이전트에게 보낸 양보 요청(응답을 기다리는 중).
    @Published private(set) var outgoingHandoff: HandoffRequest?
    /// 보낸 요청의 응답(거절).
    @Published private(set) var handoffReply: HandoffNotice?
    /// 양보한 직후 잠깐 사람 임대를 다시 잡지 않는다(요청한 에이전트가 먼저 빌리도록).
    private var yieldGraceUntil: [String: Date] = [:]
    private var lastHandoffRefresh = Date.distantPast

    // 접근성 검사와 부팅 예산
    package let ax = AXInspectorModel()
    let budget: SimulatorBudgetMonitor
    private(set) weak var windows: (any SimulatorWindows)?
    private let requestedInitialUDID: String?
    /// 부팅 한도에 걸려 부팅하지 않은 기기와 그 이유.
    @Published var bootBlock: BootBudgetBlock?
    /// 부팅 전 한도를 확인하는 중인 기기.
    @Published private(set) var bootCheckingUDID: String?

    // 화면 위 조작
    @Published package var pointerMode: PointerMode = .touch
    /// ⇧클릭으로 화면에 고정해 둔 손가락(프레임버퍼 좌표). 드래그하면 모두 함께 닿는다.
    @Published package var pins: [NPoint] = []
    @Published package var directFingers = 1
    /// 화면 미러를 시계 방향으로 돌리는 각도(0, 90, 180, 270). 시뮬레이터 프레임버퍼는 항상 세로 기준이다.
    @Published package var displayRotation = 0
    package let live = LiveState()
    @Published private var trackpadSelection: TrackpadSelection
    @Published private var trackpadStageAttached = false
    private var trackpadSender: LeaseCheckedTrackpadSender?
    private var trackpadTouch: (sample: TouchSample, token: String)?

    // 설정(UserDefaults에 저장)
    @Published package var showFrame: Bool { didSet { guard !syncingDefaults else { return }; defaults.set(showFrame, forKey: "showFrame") } }
    @Published package var showTouches: Bool { didSet { guard !syncingDefaults else { return }; defaults.set(showTouches, forKey: "showTouches") } }
    /// 손가락 뒤를 짧게 따라오는 꼬리 표시.
    @Published package var showTrails: Bool { didSet { guard !syncingDefaults else { return }; defaults.set(showTrails, forKey: "showTrails") } }
    /// 화면을 클릭해 포커스가 있을 때 맥 키보드 입력을 기기로 보낼지.
    @Published var forwardKeyboard: Bool {
        didSet {
            if !forwardKeyboard { releaseForwardedKeys() }
            guard !syncingDefaults else { return }
            defaults.set(forwardKeyboard, forKey: "forwardKeyboard")
        }
    }
    @Published package var directSpacing: Double { didSet { guard !syncingDefaults else { return }; defaults.set(directSpacing, forKey: "directSpacing") } }
    /// 앱 화면이 가로로 돌면 미러도 따라 돌린다.
    @Published package var autoRotate: Bool { didSet { guard !syncingDefaults else { return }; defaults.set(autoRotate, forKey: "autoRotate") } }
    /// 화면 가장자리에서 시작한 직접 조작을 시스템 엣지 제스처로 보낸다.
    @Published package var edgeGestures: Bool { didSet { guard !syncingDefaults else { return }; defaults.set(edgeGestures, forKey: "edgeGestures") } }
    @Published package var inspectorShown = true
    @Published package var sidebarShown: Bool = UserDefaults.standard.object(forKey: "sidebarShown") as? Bool ?? true {
        didSet { defaults.set(sidebarShown, forKey: "sidebarShown") }
    }
    @Published package var fold3DEnabled: Bool = UserDefaults.standard.object(forKey: "fold3DEnabled") as? Bool ?? true {
        didSet { defaults.set(fold3DEnabled, forKey: "fold3DEnabled") }
    }
    @Published package var fold3DMode: Fold3DInteractionMode = .touch
    @Published package var is3DCameraDisplaced = false
    @Published package var fold3DLandscapeTilt = false
    @Published package var fold3DResetToken = UUID()
    @Published var fleetSummary = SimulatorFleetSummary()
    @Published var frozenUDIDs: Set<String> = []
    @Published var isVideoRecording = false
    let videoRecorder = SimulatorVideoRecorder()
    @Published var devicePairs: [SimDevicePairInfo] = []
    @Published var lastBenchmark: SimulatorBenchmarkReport?
    @Published var isBenchmarking = false
    @Published var axAuditReport: SimulatorAXAuditReport?
    @Published var ocrReport: SimulatorOCRReport?
    @Published var isRunningOCR = false
    @Published var simProcesses: [SimulatorProcessEntry] = []
    @Published var isProfilingCPU = false
    @Published var lastProfileReport: SimulatorProfileReport?
    @Published var netMocks: [SimulatorNetworkMockRule] = []
    @Published var netEvents: [SimulatorNetworkEvent] = []
    @Published var capturedNetBundles: Set<String> = []
    @Published var savedStates: [SimulatorSavedState] = []
    /// 저장하려는 이름에 이미 있는 저장본. 바꿀지 묻는 동안에만 있다.
    @Published var savedCopyToReplace: String?
    @Published var currentFidelity: String = "high"
    @Published var webTargets: [WebInspectorTarget] = []
    @Published var webEvalOutput: String = ""
    @Published var liveAppLogs: [String] = []
    @Published var isFetchingAppLogs = false
    @Published var webHubStatus: GestureWebHub.Status = GestureWebHub.shared.status
    @Published var toast: Toast?
    @Published package var showHelp = false
    private let defaults = UserDefaults.standard
    private var syncingDefaults = false
    private var defaultsObserver: NSObjectProtocol?
    private var orientationTimer: Timer?

    // 제스처 팔레트
    @Published package var spec = GestureSpec(kind: .tap) {
        didSet {
            refreshPreview()
            flashPreview()
        }
    }
    /// 제스처 설정을 바꾼 직후 잠깐 화면에 미리보기 경로를 보여 줄지.
    @Published package var previewFlash = false
    private var previewFlashToken = UUID()

    private func flashPreview() {
        previewFlash = true
        let token = UUID()
        previewFlashToken = token
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, self.previewFlashToken == token else { return }
            self.previewFlash = false
        }
    }
    @Published package private(set) var preview = TouchSequence()
    @Published var showPreview = true

    // 시나리오
    @Published var scenario = Scenario(name: String(localized: "새 시나리오"))
    @Published var runningStepIndex: Int?
    @Published package var isRecording = false
    private var recording = TouchSequence()
    private var recordingStart: Date?

    // 실행 상태
    @Published package private(set) var isRunning = false
    @Published private var actionsBeside = 0
    /// 앱 동작이 도는 중이면 기기를 넘기지 않는다.
    var isActing: Bool { isRunning || actionsBeside > 0 }
    @Published var log: [LogLine] = []
    private var cancelFlag: CancellationFlag?
    private let workQueue = DispatchQueue(label: "gesturehub.runner", qos: .userInitiated)

    // 검증
    @Published var labCases: [LabTestCase] = LabSuite.standard()
    @Published var labResults: [String: LabTestResult] = [:]
    /// 마지막 검증이 남은 항목을 두고 멈췄다.
    @Published var labWasCutShort = false
    @Published var labRunningCase: String?

    @Published package var inspectorTab: InspectorTab = .gesture

    private var hub: SimulatorHub?
    private(set) var runner: GestureRunner?
    private var sender: DirectTouchSender?

    package init(initialUDID: String? = nil, windows: any SimulatorWindows) {
        self.windows = windows
        self.budget = windows.budget
        self.requestedInitialUDID = (initialUDID?.isEmpty == false) ? initialUDID : nil
        defaults.register(defaults: ["showFrame": true, "showTouches": true, "forwardKeyboard": true,
                                     "directSpacing": 0.12, "autoRotate": true, "edgeGestures": true, "showTrails": true])
        showFrame = defaults.bool(forKey: "showFrame")
        showTouches = defaults.bool(forKey: "showTouches")
        showTrails = defaults.bool(forKey: "showTrails")
        forwardKeyboard = defaults.bool(forKey: "forwardKeyboard")
        syncInputSource = defaults.object(forKey: "syncInputSource") as? Bool ?? true
        directSpacing = defaults.double(forKey: "directSpacing")
        autoRotate = defaults.bool(forKey: "autoRotate")
        edgeGestures = defaults.bool(forKey: "edgeGestures")
        trackpadSelection = TrackpadSelection(savedMode: defaults.string(forKey: TrackpadSelection.defaultsKey))
        do {
            hub = try windows.hub ?? SimulatorHub()
        } catch {
            connectionError = SimulatorConnection.problem(error)
        }
        // 화면 확인용: --inspector-tab device 처럼 처음 열 탭을 정한다.
        let launchArgs = ProcessInfo.processInfo.arguments
        if let i = launchArgs.firstIndex(of: "--inspector-tab"), i + 1 < launchArgs.count,
           let tab = InspectorTab(rawValue: launchArgs[i + 1]) {
            inspectorTab = tab
        }
        observeMacInputSource()
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: defaults, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.syncSettingsFromDefaults() }
        }
        windows.start()
        reloadDevices()
        refreshPreview()
        pollTelemetryAndOrientationInBackground()
        refreshPairs()
        let timer = Timer(timeInterval: 1.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.checkConnection()
                self.refreshLeases()
                guard self.isWindowCurrentlyVisible else { return }
                self.refreshCurrentKeyboardIfNeeded()
                self.refreshKeyboardHelperIfNeeded()
                self.followLitDisplayIfNeeded()
                self.pollTelemetryIfDue()
            }
        }
        timer.tolerance = 0.35
        RunLoop.main.add(timer, forMode: .common)
        orientationTimer = timer
    }

    deinit {
        orientationTimer?.invalidate()
        if let inputSourceObserver { DistributedNotificationCenter.default().removeObserver(inputSourceObserver) }
        if let defaultsObserver { NotificationCenter.default.removeObserver(defaultsObserver) }
        cancelFlag?.cancel()
    }

    package var reconnectTargetUDID: String? { reconnectUDID }

    package var windowTitle: String {
        guard let device = selectedDevice else { return "GestureHub" }
        return "\(device.name) · \(device.runtimeName)"
    }

    private func syncSettingsFromDefaults() {
        syncingDefaults = true
        defer { syncingDefaults = false }
        let newShowFrame = defaults.object(forKey: "showFrame") as? Bool ?? true
        if showFrame != newShowFrame { showFrame = newShowFrame }
        let newShowTouches = defaults.object(forKey: "showTouches") as? Bool ?? true
        if showTouches != newShowTouches { showTouches = newShowTouches }
        let newShowTrails = defaults.object(forKey: "showTrails") as? Bool ?? true
        if showTrails != newShowTrails { showTrails = newShowTrails }
        let newForwardKeyboard = defaults.object(forKey: "forwardKeyboard") as? Bool ?? true
        if forwardKeyboard != newForwardKeyboard { forwardKeyboard = newForwardKeyboard }
        let newSyncInput = defaults.object(forKey: "syncInputSource") as? Bool ?? true
        if syncInputSource != newSyncInput { syncInputSource = newSyncInput }
        let newSpacing = defaults.object(forKey: "directSpacing") as? Double ?? 0.12
        if directSpacing != newSpacing { directSpacing = newSpacing }
        let newAutoRotate = defaults.object(forKey: "autoRotate") as? Bool ?? true
        if autoRotate != newAutoRotate { autoRotate = newAutoRotate }
        let newEdgeGestures = defaults.object(forKey: "edgeGestures") as? Bool ?? true
        if edgeGestures != newEdgeGestures { edgeGestures = newEdgeGestures }
        let saved = TrackpadSelection(savedMode: defaults.string(forKey: TrackpadSelection.defaultsKey)).savedMode
        if trackpadSelection.savedMode != saved { setTrackpadMode(saved) }
    }

    package func close() {
        orientationTimer?.invalidate()
        orientationTimer = nil
        if let inputSourceObserver {
            DistributedNotificationCenter.default().removeObserver(inputSourceObserver)
            self.inputSourceObserver = nil
        }
        if let defaultsObserver {
            NotificationCenter.default.removeObserver(defaultsObserver)
            self.defaultsObserver = nil
        }
        cancelFlag?.cancel()
        if isVideoRecording { _ = videoRecorder.stop(); isVideoRecording = false }
        exitTrackpadFocus()
        releaseActiveTouch()
        releaseForwardedKeys()
        releaseHumanLease()
        closeViewInspector()
        controller = nil
        runner = nil
        sender = nil
        trackpadSender = nil
    }

    /// 앞에 있는 앱의 UI 방향에 맞춰 미러를 돌린다(자동 회전이 켜져 있을 때).
    private func followInterfaceOrientation() {
        guard autoRotate else { return }
        syncRotationToDisplay()
    }

    /// 지금 미러링하는 화면의 기본 회전과 앱 UI 방향으로 미러 회전을 맞춘다.
    private func syncRotationToDisplay() {
        guard let session = controller?.session else { return }
        let rotation: Int
        switch session.interfaceOrientation() {
        case 2: rotation = 180
        case 3: rotation = 90
        case 4: rotation = 270
        case 1: rotation = 0
        default: return
        }
        // uiOrientation은 화면마다 그 화면의 프레임버퍼 기준이다(Duo 안쪽 화면도 3 = 90°).
        // 기본 회전(nativeRotation)을 더하면 두 번 돌아가므로 더하지 않는다.
        if rotation != displayRotation { displayRotation = rotation }
    }

    /// UI 방향을 아직 모를 때 쓰는 화면 기본 회전. capabilities의 nativeRotation은 반시계 방향이라 미러 회전(시계 방향)으로 바꾼다.
    private func nativeDisplayRotation(_ session: GHDeviceSession) -> Int {
        (360 - Int(session.currentNativeRotation) % 360) % 360
    }

    package var geometry: ScreenGeometry { controller?.geometry ?? ScreenGeometry(aspect: 2.17) }

    var selectedDevice: GHSimDeviceInfo? { devices.first { $0.udid == selectedUDID } }

    /// Xcode came after this window opened.
    private func adoptHub() {
        guard let ready = windows?.hub else { return }
        hub = ready
        connectionError = nil
        reloadDevices()
        refreshPairs()
    }

    package func reloadDevices() {
        guard let hub else { return }
        let fetched = hub.devices()
        if !Self.sameDeviceSnapshot(devices, fetched) {
            devices = fetched
        }
        // 재부팅을 기다리는 중이면 다른 기기로 넘어가지 않는다.
        if let reconnectUDID, reconnectUDID == selectedUDID { return }
        if selectedUDID == nil || !(devices.contains { $0.udid == selectedUDID && $0.isBooted }) {
            let preferred = windows?.preferredInitialUDID(requested: selectedUDID == nil ? requestedInitialUDID : nil)
            if let preferred, devices.contains(where: { $0.udid == preferred && $0.isBooted }) {
                selectedUDID = preferred
            } else {
                // 환경 변수 → 마지막으로 쓴 기기 → 첫 번째 부팅된 기기 순서로 고른다.
                let fallback = [ProcessInfo.processInfo.environment["GESTUREHUB_UDID"],
                                UserDefaults.standard.string(forKey: "lastUDID")]
                    .compactMap { $0 }
                    .first { udid in devices.contains { $0.udid == udid && $0.isBooted } }
                selectedUDID = fallback ?? devices.first(where: \.isBooted)?.udid
            }
        }
    }

    /// 기기 세트가 바뀔 때(추가·삭제·이름·부팅 상태) 목록만 곧바로 고친다. 연결한 기기나 다시 켜지기를
    /// 기다리는 기기는 바꾸지 않는다(재부팅 중 다른 기기로 넘어가지 않게). 고른 기기가 없으면 새로 고른다.
    package func refreshDeviceListLive() {
        guard let hub else { return }
        let fetched = hub.devices()
        if !Self.sameDeviceSnapshot(devices, fetched) {
            devices = fetched
        }
        if selectedUDID == nil, reconnectUDID == nil { reloadDevices() }
    }

    func connect() {
        cancelReconnect()
        exitTrackpadFocus()
        releaseActiveTouch()
        releaseForwardedKeys()
        releaseHumanLease()
        guard let udid = selectedUDID else {
            controller = nil
            runner = nil
            sender = nil
            trackpadSender = nil
            connectionError = nil
            live.touches = []
            ax.reset()
            return
        }
        do {
            let controller = try openController(udid: udid)
            append(String(localized: "\(controller.name)에 연결했습니다 (\(Int(controller.pixelSize.width))×\(Int(controller.pixelSize.height)))"))
        } catch {
            connectionError = error.localizedDescription
            append(error.localizedDescription, error: true)
        }
    }

    /// 기기 목록이나 빈 화면에서 기기를 열 때. 이미 고른 기기라도 연결이 없으면 다시 연결한다.
    func open(_ device: GHSimDeviceInfo) {
        if selectedUDID == device.udid {
            if controller == nil { connect() }
        } else {
            selectedUDID = device.udid
        }
    }

    /// 세션을 새로 열어 입력·화면을 이 기기에 붙인다. 실패하면 이전 연결은 비운 채로 오류를 던진다.
    @discardableResult
    private func openController(udid: String) throws -> DeviceController {
        exitTrackpadFocus()
        releaseActiveTouch()
        trackpadSender?.flush()
        releaseForwardedKeys()
        controller = nil
        runner = nil
        sender = nil
        trackpadSender = nil
        connectionError = nil
        live.touches = []
        guard let hub else { throw GestureHubError(String(localized: "CoreSimulator에 연결되어 있지 않습니다")) }
        let controller = try hub.controller(udid: udid)
        install(controller)
        return controller
    }

    private func install(_ controller: DeviceController) {
        connectionError = nil
        live.touches = []
        let runner = GestureRunner(controller: controller)
        runner.onTouches = { [weak self] points in
            DispatchQueue.main.async { self?.live.touches = points }
        }
        let sender = DirectTouchSender(controller: controller)
        sender.onError = { [weak self] error in
            DispatchQueue.main.async { self?.report(error) }
        }
        self.controller = controller
        self.runner = runner
        releaseActiveTouch()
        self.sender = sender
        trackpadSender = LeaseCheckedTrackpadSender(store: leaseStore, udid: controller.udid, send: { sample in
            try controller.send(sample)
        }, leaseLost: { [weak self] token in
            DispatchQueue.main.async {
                guard let self, self.humanLease?.token == token else { return }
                self.humanLease = nil
                self.trackpadOwnershipLost()
                self.refreshLeasesNow()
            }
        }, onError: { [weak self] error in
            DispatchQueue.main.async { self?.report(error) }
        })
        displayRotation = nativeDisplayRotation(controller.session)
        isFoldable = controller.isFoldable
        family = controller.family
        // 하드웨어 버튼 도우미를 미리 띄워, 처음 누를 때 1초 넘게 기다리지 않게 한다.
        DispatchQueue.global(qos: .userInitiated).async { controller.prepareHardwareButtons() }
        ax.reset()
        hingePosition = nil
        if isFoldable {
            controller.followLitDisplay()
            displayRotation = nativeDisplayRotation(controller.session)
            updateLitDisplay()
            // 마지막으로 보낸 값이 아니라 기기의 실제 힌지 각도로 슬라이더·자세 버튼을 맞춘다.
            readLiveHinge(controller)
            syncFoldableOrientation(controller)
        } else {
            litDisplayName = nil
            litDisplayRole = nil
        }
        refreshPreview()
        refreshUISettings()
        hardwareKeyboard = defaults.object(forKey: "hardwareKeyboard.\(controller.udid)") as? Bool ?? true
        deviceKeyboards = []
        currentKeyboard = nil
        refreshKeyboards()
    }

    // MARK: Agents (기기 임대)

    var isWindowCurrentlyVisible: Bool {
        windows?.isWindowVisible(for: self) ?? true
    }

    func pollTelemetryIfDue() {
        let p = ProcessInfo.processInfo
        let lowPower = p.isLowPowerModeEnabled
            || p.thermalState == .serious
            || p.thermalState == .critical
            || p.physicalMemory <= 8 * 1024 * 1024 * 1024
        let interval: TimeInterval = lowPower ? 5.5 : 2.5
        guard Date().timeIntervalSince(lastTelemetryPoll) >= interval else { return }
        lastTelemetryPoll = Date()
        pollTelemetryAndOrientationInBackground()
    }

    /// WorkspaceCoordinator가 백그라운드 큐에서 읽은 임대·보호·대기열 스냅샷을 메인 스레드 디스크 I/O 없이 반영한다.
    package func applyCoordinationSnapshot(byDevice: [String: DeviceLease], protected: Set<String>, queues: [String: [LeaseQueueEntry]]) {
        if byDevice != leasesByDevice { leasesByDevice = byDevice }
        if protected != protectedDevices { protectedDevices = protected }
        let waiters = selectedUDID.flatMap { queues[$0] } ?? []
        if waiters != queueWaiters { queueWaiters = waiters }
        reconcileHumanAndAgentLease()
    }

    private func reconcileHumanAndAgentLease() {
        // 동작이 도는 기기로 돌아왔으면 미뤄 둔 임대를 다시 쥔다.
        if humanLease == nil, let own = selectedUDID.flatMap({ leasesByDevice[$0] }), leaseHold.isRunning(own.token) {
            leaseHold.keep(own.token)
            humanLease = own
        }
        if let human = humanLease {
            if leasesByDevice[human.udid]?.token != human.token {
                humanLease = nil
                if trackpadTouch?.token == human.token { trackpadOwnershipLost() }
            } else if isRunning || leaseHold.isRunning(human.token) || Date().timeIntervalSince(lastHumanInput) < 20 {
                if Date().timeIntervalSince(humanLeaseRenewedAt) > 15 {
                    humanLease = try? leaseStore.renew(token: human.token, ttl: 60)
                    humanLeaseRenewedAt = Date()
                }
            } else {
                releaseHumanLease()
            }
        }
        let current = selectedUDID.flatMap { leasesByDevice[$0] }
        let other = current.flatMap { $0.token == humanLease?.token ? nil : $0 }
        if other != agentLease { agentLease = other }
        if humanLease != nil || outgoingHandoff != nil || incomingHandoff != nil {
            refreshHandoffs()
        }
    }

    /// 사람 임대의 수명주기만 메모리에서 확인한다(디스크 스캔은 WorkspaceCoordinator 백그라운드 큐가 맡는다).
    private func refreshLeases() {
        guard Date().timeIntervalSince(lastLeaseRefresh) >= 1.5 else { return }
        lastLeaseRefresh = Date()
        if windows == nil {
            let leases = leaseStore.leases()
            let byDevice = Dictionary(uniqueKeysWithValues: leases.map { ($0.udid, $0) })
            if byDevice != leasesByDevice { leasesByDevice = byDevice }
            let protected = Set(leaseStore.protections().map(\.udid))
            if protected != protectedDevices { protectedDevices = protected }
            let waiters = selectedUDID.map { leaseStore.queue(for: $0) } ?? []
            if waiters != queueWaiters { queueWaiters = waiters }
        }
        reconcileHumanAndAgentLease()
    }

    /// 2초마다: 사람이 쥔 기기에 온 넘김 요청과, 사람이 보낸 양보 요청의 응답을 읽는다.
    private func refreshHandoffs(force: Bool = false) {
        guard force || Date().timeIntervalSince(lastHandoffRefresh) >= 2 else { return }
        lastHandoffRefresh = Date()
        var incoming: HandoffNotice?
        if let human = humanLease, human.udid == selectedUDID {
            incoming = handoffStore.pendingNotices(forOwner: Self.humanOwner)
                .last { $0.kind == .requested && $0.udid == human.udid }
        }
        if incoming != incomingHandoff { incomingHandoff = incoming }

        guard let outgoing = outgoingHandoff else { return }
        let replies = handoffStore.pendingNotices(forOwner: Self.humanIdentity.sessionID).filter { $0.requestID == outgoing.id }
        if let declined = replies.first(where: { $0.kind == .declined }) {
            outgoingHandoff = nil
            handoffReply = declined
            append(String(localized: "양보 요청이 거절됐습니다\(declined.message.isEmpty ? "" : ": " + declined.message)"))
        } else if replies.contains(where: { $0.kind == .released }) || outgoing.udid != selectedUDID
                    || leasesByDevice[outgoing.udid] == nil {
            // 풀렸거나(넘김·만료) 다른 기기로 옮겼다.
            outgoingHandoff = nil
            handoffReply = nil
            if outgoing.udid == selectedUDID {
                showToast(String(localized: "에이전트가 기기를 풀었습니다. 이제 조작할 수 있습니다"))
            }
        }
    }

    /// 다른 에이전트가 달라는 기기를 지금 넘긴다(사람 임대를 풀고 요청자에게 알린다).
    package func yieldHandoff() {
        guard let notice = incomingHandoff, let human = humanLease, human.udid == notice.udid else { return }
        guard !isActing else {
            showToast(String(localized: "실행 중인 동작이 끝난 뒤에 양보하세요"), error: true)
            return
        }
        exitTrackpadFocus()
        releaseActiveTouch()
        trackpadSender?.flush()
        do {
            _ = try handoffStore.releaseTo(token: human.token, recipientOwner: notice.counterpart?.sessionID ?? "")
            humanLease = nil
            yieldGraceUntil[notice.udid] = Date().addingTimeInterval(15)
            incomingHandoff = nil
            let who = notice.counterpart?.label ?? String(localized: "에이전트")
            append(String(localized: "\(who)에게 기기를 넘겼습니다"))
            showToast(String(localized: "\(who)에게 기기를 넘겼습니다"))
            refreshLeasesNow()
        } catch {
            append(String(localized: "넘기지 못했습니다: \(error.localizedDescription)"), error: true)
        }
    }

    /// 넘김 요청을 사유와 함께 거절한다. 기기는 계속 사람이 쓴다.
    func declineHandoff(reason: String) {
        guard let notice = incomingHandoff else { return }
        let note = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try handoffStore.declineHandoff(requestID: notice.requestID, by: Self.humanIdentity, note: note.isEmpty ? nil : note)
            incomingHandoff = nil
            append(String(localized: "\(notice.counterpart?.label ?? String(localized: "에이전트"))의 요청을 거절했습니다"))
        } catch {
            append(String(localized: "거절하지 못했습니다: \(error.localizedDescription)"), error: true)
        }
    }

    /// 에이전트가 쓰는 기기를 협력적으로 달라고 요청한다(강제로 빼앗지 않는다).
    func requestHandoff(reason: String) {
        guard let udid = selectedUDID, agentLease != nil else { return }
        let note = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            outgoingHandoff = try handoffStore.requestHandoff(udid: udid, from: Self.humanIdentity, reason: note.isEmpty ? nil : note)
            handoffReply = nil
            showToast(String(localized: "양보를 요청했습니다. 에이전트가 풀어 주면 알려 드립니다"))
        } catch {
            append(String(localized: "요청하지 못했습니다: \(error.localizedDescription)"), error: true)
        }
    }

    func dismissHandoffReply() { handoffReply = nil }

    package func refreshLeasesNow() {
        lastLeaseRefresh = .distantPast
        if let windows {
            windows.refreshCoordination(allowAutoOpen: false)
        } else {
            refreshLeases()
        }
    }

    /// 사람이 기기를 조작하기 직전에 부른다. 에이전트가 쓰고 있으면 false(조작하지 않음).
    @discardableResult
    func claimInput(requireLease: Bool = false) -> Bool {
        guard let udid = selectedUDID else { return false }
        lastHumanInput = Date()
        if !requireLease, let human = humanLease, human.udid == udid, human.expiresAt > Date().addingTimeInterval(20) { return true }
        // 방금 양보한 기기는 요청한 에이전트가 빌릴 때까지 잠깐 다시 잡지 않는다.
        if let until = yieldGraceUntil[udid] {
            if until > Date(), leaseStore.lease(for: udid) == nil {
                if Date().timeIntervalSince(lastBlockedNotice) > 3 {
                    lastBlockedNotice = Date()
                    showToast(String(localized: "에이전트에게 넘기는 중이라 조작하지 않았습니다"), error: true)
                }
                return false
            }
            yieldGraceUntil[udid] = nil
        }
        do {
            humanLease = try leaseStore.acquire(.init(udid: udid, owner: Self.humanOwner, purpose: String(localized: "GestureHub에서 직접 조작"),
                                                      kind: .human, ttl: 60, pid: getpid(), wait: 0, ignoreProtection: true,
                                                      identity: Self.humanIdentity))
            humanLeaseRenewedAt = Date()
            if let humanLease { leaseHold.keep(humanLease.token) }
            agentLease = nil
            return true
        } catch LeaseError.busy(let lease) {
            agentLease = lease
            if Date().timeIntervalSince(lastBlockedNotice) > 3 {
                lastBlockedNotice = Date()
                showToast(String(localized: "\(lease.owner)이(가) 이 기기를 쓰고 있어 조작하지 않았습니다"), error: true)
            }
            return false
        } catch {
            // 트랙패드는 임대를 확인하지 못하면 입력을 시작하지 않는다.
            return !requireLease
        }
    }

    /// 에이전트가 쓰던 기기를 사람이 가져온다(확인을 거친 뒤).
    func takeOver() {
        guard let udid = selectedUDID else { return }
        let previous = agentLease
        do {
            humanLease = try leaseStore.acquire(.init(udid: udid, owner: Self.humanOwner, purpose: String(localized: "GestureHub에서 가져옴"),
                                                      kind: .human, ttl: 60, pid: getpid(), force: true, ignoreProtection: true,
                                                      identity: Self.humanIdentity))
            outgoingHandoff = nil
            handoffReply = nil
            humanLeaseRenewedAt = Date()
            lastHumanInput = Date()
            agentLease = nil
            let who = previous?.owner ?? String(localized: "에이전트")
            append(String(localized: "\(who)에게서 기기를 가져왔습니다. 그 에이전트의 다음 조작은 거절됩니다"))
        } catch {
            append(String(localized: "가져오지 못했습니다: \(error.localizedDescription)"), error: true)
        }
    }

    private func releaseHumanLease() {
        endTrackpadTouch()
        trackpadSender?.flush()
        if let human = humanLease { leaseHold.release(human.token) }
        humanLease = nil
    }

    func isProtected(_ udid: String) -> Bool { protectedDevices.contains(udid) }

    func setProtected(_ udid: String, _ on: Bool) {
        do {
            if on {
                try leaseStore.protect(udid: udid, note: String(localized: "GestureHub에서 지정"))
            } else {
                try leaseStore.unprotect(udid: udid)
            }
            lastLeaseRefresh = .distantPast
            refreshLeases()
            showToast(on ? String(localized: "에이전트가 이 기기를 쓸 수 없게 했습니다") : String(localized: "에이전트가 이 기기를 쓸 수 있게 했습니다"))
        } catch {
            append(error.localizedDescription, error: true)
        }
    }

    func forceRelease(_ udid: String) {
        if let lease = leaseStore.lease(for: udid), leaseHold.isRunning(lease.token) { return }
        _ = try? leaseStore.forceRelease(udid: udid)
        lastLeaseRefresh = .distantPast
        refreshLeases()
    }

    // MARK: Connection watch

    /// 입력을 보내다 난 오류를 알린다. 기기와 연결이 끊긴 오류면 오류를 쌓지 않고 재연결로 넘긴다.
    func report(_ error: Error, title: String? = nil) {
        if DeviceController.isDisconnect(error) {
            handleDisconnect()
            return
        }
        append(title.map { String(localized: "\($0) 실패: \(error.localizedDescription)") } ?? error.localizedDescription, error: true)
    }

    /// 0.5초마다 불린다. 연결한 기기가 꺼졌는지, 기다리던 기기가 다시 켜졌는지 본다.
    private func checkConnection() {
        if hub == nil { adoptHub() }
        if let controller {
            // 상태 읽기는 가볍지만 1초 간격이면 충분하다(재부팅은 수 초가 걸린다).
            guard Date().timeIntervalSince(lastConnectionCheck) >= 1 else { return }
            lastConnectionCheck = Date()
            if !controller.isConnected { handleDisconnect() }
        } else if let udid = reconnectUDID, !reconnectInFlight, hub?.isBooted(udid: udid) == true {
            beginReconnect(udid: udid)
        }
    }

    /// 연결을 끊고, 같은 기기가 다시 켜지면 자동으로 붙도록 기다린다.
    private func handleDisconnect() {
        guard let controller else { return }
        let udid = controller.udid
        let name = controller.name
        trackpadOwnershipLost()
        releaseForwardedKeys()
        cancelFlag?.cancel()
        self.controller = nil
        runner = nil
        sender = nil
        trackpadSender = nil
        live.touches = []
        pins = []
        ax.reset()
        if intentionalShutdownUDID == udid { return }
        reconnectUDID = udid
        reconnectAttempts = 0
        reconnectingName = name
        connectionError = nil
        append(String(localized: "\(name) 연결이 끊겼습니다. 시뮬레이터가 다시 켜지면 자동으로 연결합니다"), error: true)
        // 포트만 끊기고 기기는 계속 켜져 있는 경우(CoreSimulator 재시작 등)는 바로 다시 붙여 본다.
        if hub?.isBooted(udid: udid) == true { beginReconnect(udid: udid) }
    }

    /// 부팅이 끝날 때까지(홈 화면까지) 기다린 뒤 세션을 새로 연다.
    private func beginReconnect(udid: String) {
        reconnectInFlight = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            // bootstatus는 부팅이 끝나면 바로 돌아온다. 이미 부팅돼 있으면 곧바로 끝난다.
            _ = try? Shell.run("/usr/bin/xcrun", ["simctl", "bootstatus", udid])
            DispatchQueue.main.async { self?.finishReconnect(udid: udid) }
        }
    }

    private func finishReconnect(udid: String) {
        reconnectInFlight = false
        guard reconnectUDID == udid, selectedUDID == udid, controller == nil else { return }
        guard hub?.isBooted(udid: udid) == true else { return } // 다시 꺼졌으면 켜질 때까지 계속 기다린다
        do {
            guard let hub else { throw GestureHubError(String(localized: "CoreSimulator에 연결되어 있지 않습니다")) }
            let controller = try hub.controller(udid: udid)
            // 부팅 직후엔 화면 버퍼가 아직 없을 수 있다. 화면이 잡힐 때까지 다시 시도한다.
            guard controller.copySurface() != nil else { throw GestureHubError(String(localized: "화면이 아직 준비되지 않았습니다")) }
            install(controller)
            cancelReconnect()
            showToast(String(localized: "\(controller.name)에 다시 연결했습니다"))
            append(String(localized: "\(controller.name)에 다시 연결했습니다"))
        } catch {
            reconnectAttempts += 1
            if reconnectAttempts >= 30 {
                let name = reconnectingName ?? String(localized: "시뮬레이터")
                cancelReconnect()
                connectionError = String(localized: "\(name)에 다시 연결하지 못했습니다: \(error.localizedDescription)")
                append(connectionError!, error: true)
                return
            }
            reconnectInFlight = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                self?.reconnectInFlight = false
            }
        }
    }

    private func cancelReconnect() {
        reconnectUDID = nil
        reconnectingName = nil
        reconnectAttempts = 0
    }

    /// 부팅한다. simctl boot 전에 호스트 부팅 한도를 확인하고, 넘으면 부팅하지 않고 누가 기기를 쓰는지 보여 준다.
    func boot(_ device: GHSimDeviceInfo) {
        guard !isRunning, bootCheckingUDID == nil else { return }
        let all = (hub?.devices() ?? devices).map(SimulatorBudgetDevice.init)
        let target = SimulatorBudgetDevice(device)
        let udid = device.udid
        bootCheckingUDID = udid
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let verdict = BootBudgetGate.evaluate(device: target, devices: all)
            DispatchQueue.main.async {
                guard let self else { return }
                self.bootCheckingUDID = nil
                switch verdict {
                case .allowed:
                    self.bootBlock = nil
                    if let device = (self.hub?.devices() ?? self.devices).first(where: { $0.udid == udid }) { self.performBoot(device) }
                case .blocked(let block):
                    self.bootBlock = block
                    self.append(String(localized: "부팅 한도(\(block.booted)/\(block.limit)대)에 걸려 \(block.deviceName)을(를) 켜지 않았습니다"), error: true)
                }
            }
        }
    }

    /// 부팅 한도 안내에서 쓰는 곳이 없는 기기를 끈다.
    func shutdownForBudget(udid: String) {
        guard let device = devices.first(where: { $0.udid == udid }) else { return }
        if selectedUDID == udid {
            shutdown(device)
            return
        }
        perform(String(localized: "종료"), claim: false) {
            try Shell.run("/usr/bin/xcrun", ["simctl", "shutdown", udid])
        } completion: { [weak self] in
            self?.append(String(localized: "\(device.name)을(를) 종료했습니다"))
            self?.refreshDeviceListLive()
        }
    }

    private func performBoot(_ device: GHSimDeviceInfo) {
        append(String(localized: "\(device.name) 부팅 중…"))
        perform(String(localized: "부팅"), claim: false) {
            try Shell.run("/usr/bin/xcrun", ["simctl", "boot", device.udid])
            try Shell.run("/usr/bin/xcrun", ["simctl", "bootstatus", device.udid, "-b"])
        } completion: { [weak self] in
            self?.reloadDevices()
            self?.selectedUDID = device.udid
            self?.connect()
        }
    }

    func refreshPreview() {
        preview = spec.plan(geometry: geometry)
    }

    func append(_ text: String, error: Bool = false) {
        log.insert(LogLine(text: text, isError: error), at: 0)
        if error { showToast(text, error: true) }
        if log.count > 200 { log.removeLast(log.count - 200) }
    }

    package func showToast(_ text: String, error: Bool = false) {
        let toast = Toast(text: text, isError: error)
        // 동작 줄이기가 켜져 있으면 움직이지 않고 바로 바꾼다.
        let animation: Animation? = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : .snappy
        withAnimation(animation) { self.toast = toast }
        DispatchQueue.main.asyncAfter(deadline: .now() + (error ? 5 : 2.5)) { [weak self] in
            guard self?.toast == toast else { return }
            withAnimation(animation) { self?.toast = nil }
        }
    }

    // MARK: Direct touch

    package func directTouch(_ sample: TouchSample) {
        guard let sender, trackpadTouch == nil else { return }
        // 누르는 도중 실행이 시작돼도 떼는 신호는 보낸다. 안 보내면 기기에 손가락이 눌린 채 남는다.
        if isRunning && !(sample.phase == .ended && activeTouch != nil) { return }
        // 누르기 시작할 때만 확인한다. 이미 누른 손가락은 끝까지 보내 화면에 눌린 채 남지 않게 한다.
        if sample.phase == .began {
            suppressTouch = false
            if !claimInput() {
                suppressTouch = true
            }
            ax.markStale()
        }
        // 막힌 터치는 떼는 순간까지 통째로 보내지 않는다.
        if suppressTouch { return }
        sender.submit(sample)
        activeTouch = sample.phase == .ended ? nil : sample
        observeDirectTouch(sample)
    }

    private func observeDirectTouch(_ sample: TouchSample) {
        lastHumanInput = Date()
        live.touches = sample.phase == .ended ? [] : sample.points
        if isRecording {
            let start = recordingStart ?? Date()
            if recordingStart == nil { recordingStart = start }
            var s = sample
            s.t = Date().timeIntervalSince(start)
            recording.samples.append(s)
        }
    }

    /// 누른 채 남은 손가락이 있으면 마지막 위치에서 뗀다(기기를 바꾸거나 창이 입력을 잃을 때).
    package func releaseActiveTouch() {
        endTrackpadTouch()
        guard let touch = activeTouch, let sender else { activeTouch = nil; return }
        activeTouch = nil
        sender.submit(TouchSample(t: 0, phase: .ended, points: touch.points, edge: touch.edge))
        live.touches = []
    }

    // MARK: Trackpad input

    package var hasTrackpadModes: Bool {
        trackpadStageAttached && controller != nil && (family == .phone || family == .pad || family == .watch)
    }

    package var trackpadMode: TrackpadMode {
        trackpadSelection.mode(available: hasTrackpadModes && !isRunning)
    }

    package var trackpadModeRawValue: String { trackpadMode.rawValue }

    package func trackpadInputDidAttach() {
        // Stage updates its AppKit view during the SwiftUI update pass.
        guard !trackpadStageAttached else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.trackpadStageAttached else { return }
            self.trackpadStageAttached = true
        }
    }

    package func setTrackpadMode(_ mode: TrackpadMode) {
        if mode == .focus {
            guard hasTrackpadModes, !isRunning, agentLease == nil, NSApp?.isActive == true,
                  windows?.isKeyWindow(for: self) == true else { return }
            guard claimInput(requireLease: true) else { return }
            pointerMode = .touch
            fold3DMode = .touch
            ax.picking = false
        }
        var selection = trackpadSelection
        selection.select(mode, available: hasTrackpadModes)
        guard selection != trackpadSelection else { return }
        endTrackpadTouch()
        trackpadSelection = selection
        if mode != .focus, !syncingDefaults {
            defaults.set(selection.savedMode.rawValue, forKey: TrackpadSelection.defaultsKey)
        }
    }

    package func exitTrackpadFocus() {
        guard trackpadSelection.isFocused else { return }
        endTrackpadTouch()
        trackpadSelection.exitFocus()
    }

    @discardableResult
    package func submitTrackpadTouch(_ sample: TouchSample) -> Bool {
        guard hasTrackpadModes, !isRunning, agentLease == nil, let trackpadSender else { return false }
        let token: String
        if sample.phase == .began {
            guard activeTouch == nil, trackpadTouch == nil else { return false }
            guard claimInput(requireLease: true), let humanLease else {
                exitTrackpadFocus()
                return false
            }
            token = humanLease.token
            ax.markStale()
        } else {
            guard let trackpadTouch, trackpadTouch.token == humanLease?.token else { return false }
            token = trackpadTouch.token
        }
        trackpadTouch = sample.phase == .ended ? nil : (sample, token)
        trackpadSender.submit(sample, token: token)
        observeDirectTouch(sample)
        return true
    }

    private func endTrackpadTouch() {
        guard let touch = trackpadTouch else { return }
        trackpadTouch = nil
        let sample = TouchSample(t: 0, phase: .ended, points: touch.sample.points, edge: touch.sample.edge)
        trackpadSender?.submit(sample, token: touch.token)
        observeDirectTouch(sample)
    }

    private func trackpadOwnershipLost() {
        if trackpadTouch != nil {
            trackpadTouch = nil
            live.touches = []
        }
        exitTrackpadFocus()
    }

    package func clearPins() {
        guard !pins.isEmpty else { return }
        pins.removeAll()
    }

    /// 고정 손가락을 기본 배치로 채운다(가로 일렬, 화면 가운데).
    func placePins(count: Int) {
        let spacing = directSpacing
        pins = (0..<count).map { i in
            NPoint(0.5 + (Double(i) - Double(count - 1) / 2) * spacing, 0.55).clamped
        }
    }

    package func toggleRecording() {
        if isRecording {
            isRecording = false
            if !recording.isEmpty {
                // 녹화 시작 전 대기 시간을 없애 첫 터치를 0초로 맞춘다.
                let offset = recording.samples.first?.t ?? 0
                recording.samples = recording.samples.map { TouchSample(t: $0.t - offset, phase: $0.phase, points: $0.points, edge: $0.edge) }
                scenario.steps.append(ScenarioStep(.touches(recording)))
                append(String(localized: "녹화한 터치를 시나리오에 추가했습니다 (\(recording.samples.count)개 샘플)"))
            } else {
                append(String(localized: "녹화된 터치가 없습니다"))
            }
            recording = TouchSequence()
            recordingStart = nil
        } else {
            recording = TouchSequence()
            recordingStart = nil
            isRecording = true
            pointerMode = .touch
            append(String(localized: "녹화를 시작했습니다. 화면을 직접 조작하세요."))
        }
    }

    // MARK: Running

    /// 백그라운드에서 작업을 실행한다. 실행 중에는 직접 조작을 막는다.
    func perform(_ title: String, claim: Bool = true, _ work: @escaping @Sendable () throws -> Void, completion: (() -> Void)? = nil) {
        guard !isRunning else { return }
        if claim, !claimInput() { return }
        exitTrackpadFocus()
        endTrackpadTouch()
        trackpadSender?.flush()
        isRunning = true
        let hingeQueue = hingeQueue
        let hold = leaseHold, token = humanLease?.token
        hold.begin(token)
        workQueue.async { [weak self] in
            // 힌지가 움직이는 중이면 화면 전환이 끝난 뒤에 시작한다(1초 안팎).
            hingeQueue.sync {}
            var failure: Error?
            do { try work() } catch { failure = error }
            DispatchQueue.main.async {
                hold.end(token)
                guard let self else { return }
                self.isRunning = false
                self.runningStepIndex = nil
                self.labRunningCase = nil
                self.live.touches = []
                if let failure {
                    self.report(failure, title: title)
                }
                completion?()
            }
        }
    }

    /// perform 밖에서 도는 동작. 끝날 때까지 사람 임대를 쥐고, 결과는 main에서 반영한다.
    func performBeside<Result>(_ work: @escaping @Sendable () -> Result, completion: @escaping (Result) -> Void) {
        guard claimInput() else { return }
        let hold = leaseHold, token = humanLease?.token
        hold.begin(token)
        actionsBeside += 1
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = work()
            DispatchQueue.main.async {
                hold.end(token)
                self?.actionsBeside -= 1
                completion(result)
            }
        }
    }

    package func stop() {
        cancelFlag?.cancel()
    }

    package func runGesture(_ spec: GestureSpec? = nil) {
        guard let runner else { return }
        let spec = spec ?? self.spec
        let flag = CancellationFlag()
        cancelFlag = flag
        let sequence = spec.plan(geometry: geometry)
        append(String(localized: "실행: \(spec.summary)"))
        perform(spec.summary) {
            try runner.play(sequence, cancel: flag)
        }
    }

    package func run(_ action: StepAction) {
        guard let runner else { return }
        let flag = CancellationFlag()
        cancelFlag = flag
        append(String(localized: "실행: \(action.summary)"))
        perform(action.summary) {
            try runner.run(action, cancel: flag)
        } completion: { [weak self] in
            guard let self else { return }
            self.ax.markStale()
            if case .orientation(let o) = action { self.didRotate(to: o) }
        }
    }

    func runScenario() {
        guard let runner, !scenario.steps.isEmpty else { return }
        let flag = CancellationFlag()
        cancelFlag = flag
        let scenario = self.scenario
        append(String(localized: "시나리오 실행: \(scenario.name) (\(scenario.steps.count)단계)"))
        perform(String(localized: "시나리오")) { [weak self] in
            try runner.run(scenario, cancel: flag) { index in
                DispatchQueue.main.async { self?.runningStepIndex = index }
            }
        } completion: { [weak self] in
            self?.append(flag.isCancelled ? String(localized: "시나리오를 멈췄습니다") : String(localized: "시나리오를 마쳤습니다"))
        }
    }

    package func addCurrentGestureToScenario() {
        scenario.steps.append(ScenarioStep(.gesture(spec)))
        append(String(localized: "시나리오에 추가: \(spec.summary)"))
    }

    func adjustRotation(for orientation: DeviceOrientation) {
        let base: Int
        switch orientation {
        case .portrait: base = 0
        case .landscapeLeft: base = 270
        case .landscapeRight: base = 90
        case .portraitUpsideDown: base = 180
        }
        // 접는 기기의 안쪽 화면은 프레임버퍼가 기기에 대해 한 번 돌아 붙어 있다. 켜진 화면의 기본 회전을 더해 미러가 실제 자세와 맞게 한다.
        if isFoldable, let session = controller?.session {
            displayRotation = (base + nativeDisplayRotation(session)) % 360
        } else {
            displayRotation = base
        }
    }

    package var developerDir: String? { hub?.developerDir }

    package func claimStageInput() -> Bool { claimInput() }
    package func reportStageError(_ error: Error) { report(error) }

    /// 지금 기기 방향(이 앱에서 바꾼 값 기준).
    @Published var deviceOrientation: DeviceOrientation = .portrait

    /// 기기를 시계/반시계 방향으로 90° 돌린다. 시계 방향: 세로 → 가로(오른쪽) → 뒤집힘 → 가로(왼쪽).
    package func rotateDevice(clockwise: Bool) {
        let order: [DeviceOrientation] = [.portrait, .landscapeRight, .portraitUpsideDown, .landscapeLeft]
        if isFoldable, let controller {
            // 접는 기기: 다른 도구(MCP·CLI)가 돌렸을 수 있으니 기기가 알려 주는 지금 방향(devicectl)에서 이어 돌리고,
            // DeviceController의 vendor orientation-picker-control 경로(setOrientation)로 보낸다.
            let fallback = deviceOrientation
            append(String(localized: "실행: \(clockwise ? String(localized: "오른쪽으로 돌리기") : String(localized: "왼쪽으로 돌리기"))"))
            perform(String(localized: "기기 회전")) { [weak self] in
                var state = SimulatorRotationState.current(udid: controller.udid)
                state.observe(controller.rotationObservation())
                let current = state.reference ?? fallback
                let next = order[((order.firstIndex(of: current) ?? 0) + (clockwise ? 1 : 3)) % 4]
                try controller.setOrientation(next)
                DispatchQueue.main.async { self?.deviceOrientation = next }
            } completion: { [weak self] in
                guard let self else { return }
                self.ax.markStale()
                self.didRotate(to: self.deviceOrientation)
            }
            return
        }
        let index = order.firstIndex(of: deviceOrientation) ?? 0
        let next = order[(index + (clockwise ? 1 : 3)) % 4]
        deviceOrientation = next
        run(.orientation(next))
    }

    /// 기기 방향을 기본 세로(.portrait)로 되돌린다.
    func restorePortraitIfNeeded() {
        guard let controller, !isRunning else { return }
        if isFoldable {
            perform(String(localized: "기기 회전")) { [weak self] in
                try controller.setOrientation(.portrait)
                DispatchQueue.main.async { self?.deviceOrientation = .portrait }
            } completion: { [weak self] in
                guard let self else { return }
                self.ax.markStale()
                self.didRotate(to: .portrait)
            }
            return
        }
        if deviceOrientation != .portrait {
            deviceOrientation = .portrait
            run(.orientation(.portrait))
        } else {
            didRotate(to: .portrait)
        }
    }

    /// 방향을 바꾼 뒤 미러 방향을 맞춘다. 접는 기기는 켜진 화면과 그 화면의 기본 회전을 다시 읽는다.
    private func didRotate(to orientation: DeviceOrientation) {
        deviceOrientation = orientation
        viewInspectorPresentationChanged()
        if isFoldable, let controller {
            controller.followLitDisplay()
            updateLitDisplay()
        }
        if autoRotate { syncRotationToDisplay() } else { adjustRotation(for: orientation) }
    }

    /// 접는 기기에 연결할 때 기기가 알려 주는 지금 방향으로 회전 기준을 맞춘다(devicectl이라 백그라운드에서).
    private func syncFoldableOrientation(_ controller: DeviceController) {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            var state = SimulatorRotationState.current(udid: controller.udid)
            state.observe(controller.rotationObservation())
            let observed = state.reference
            DispatchQueue.main.async {
                guard let self, self.controller === controller, !self.isRunning else { return }
                self.deviceOrientation = observed ?? .portrait
                if !self.autoRotate { self.adjustRotation(for: self.deviceOrientation) }
            }
        }
    }

    func rotateDisplay(clockwise: Bool) {
        displayRotation = (displayRotation + (clockwise ? 90 : 270)) % 360
    }

    // MARK: Device actions

    package func press(_ button: HardwareButton, hold: Double = 0.1) {
        run(.button(button, hold: hold))
    }

    /// 기기군별 조작(크라운, 리모컨, 동작 버튼 등).
    func control(_ control: DeviceControl) {
        run(.control(control))
    }

    @Published package private(set) var family: DeviceFamily = .phone
    private let crownQueue = DispatchQueue(label: "gesturehub.crown")
    private let buttonQueue = DispatchQueue(label: "gesturehub.buttons", qos: .userInitiated)

    /// 스크롤로 크라운을 돌린다. 연속 입력이라 실행 큐(perform)를 거치지 않고 바로 보낸다.
    package func crownStep(_ steps: Double) {
        guard let controller, claimInput() else { return }
        crownQueue.async { [weak self] in
            do { try controller.apply(.crown(steps: steps)) } catch {
                DispatchQueue.main.async { self?.report(error) }
            }
        }
    }

    /// 프레임의 측면 버튼처럼 HID usage를 그대로 누르고 뗀다.
    package func sendHID(page: UInt32, usage: UInt32, down: Bool) {
        guard let controller else { return }
        if down, !claimInput() { return }
        // 누름과 뗌이 바뀌지 않게 한 줄로 보낸다.
        buttonQueue.async { [weak self] in
            do {
                if page == 0x0C && usage == 0x40 {
                    try controller.buttonEvent(.home, down: down)
                } else {
                    try controller.hidUsage(page: page, usage: usage, down: down)
                }
            } catch {
                DispatchQueue.main.async { self?.report(error) }
            }
        }
    }

    @Published var isDarkAppearance = false
    @Published var contentSize: ContentSize = .large
    @Published var increaseContrast = false
    /// 이 기기가 지원하는 화면 설정(읽지 못한 항목은 nil이라 숨긴다).
    @Published private(set) var uiSupport = DeviceUISettings()

    func setAppearance(dark: Bool) {
        isDarkAppearance = dark
        run(.appearance(dark: dark))
    }

    func setContentSize(_ size: ContentSize) {
        contentSize = size
        run(.contentSize(size))
    }

    func setIncreaseContrast(_ on: Bool) {
        increaseContrast = on
        run(.increaseContrast(on))
    }

    /// 기기의 지금 화면 모드·글자 크기·대비를 읽어 표시를 맞춘다.
    func refreshUISettings() {
        guard let controller else { return }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let settings = controller.uiSettings()
            DispatchQueue.main.async {
                guard let self, self.controller === controller else { return }
                self.uiSupport = settings
                if let dark = settings.dark { self.isDarkAppearance = dark }
                if let size = settings.contentSize { self.contentSize = size }
                if let contrast = settings.increaseContrast { self.increaseContrast = contrast }
            }
        }
    }

    // MARK: Foldable (iPhone Duo)

    @Published package private(set) var isFoldable = false
    /// 마지막으로 보낸 힌지 위치(0~1). 모르면 nil.
    @Published package var hingePosition: Double?
    @Published private(set) var litDisplayName: String?
    /// 켜진 화면이 바깥 화면인지 안쪽 화면인지(표시용).
    @Published package private(set) var litDisplayRole: String?
    private var lastLitCheck = Date.distantPast
    private var lastHingeRead = Date.distantPast

    /// 힌지가 움직이는 중인지(조작 바를 끄지 않고, 그동안 들어온 조작은 마지막 값만 이어서 보낸다).
    @Published package private(set) var isMovingHinge = false
    private var pendingHinge: Double?
    private let hingeQueue = DispatchQueue(label: "GestureHub.hinge")

    package func setHinge(_ position: Double) {
        guard let controller, !isRunning else { return }
        let target = min(1, max(0, position))
        guard claimInput() else { return }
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
                if let failure { self.report(failure, title: String(localized: "힌지 \(Int(target * 180))°")) }
                if let next = self.pendingHinge, self.controller === controller, !self.isRunning {
                    self.pendingHinge = nil
                    self.moveHinge(to: next, controller: controller)
                    return
                }
                self.pendingHinge = nil
                self.isMovingHinge = false
                if self.controller === controller { self.updateLitDisplay() }
            }
        }
    }

    private func updateLitDisplay() {
        guard let controller else { return }
        let displays = controller.displays
        let current = displays.first(where: \.isCurrent)
        // 켜진 화면이 바뀌면 그 화면의 기본 회전으로 미러를 다시 맞춘다(자동 회전이 꺼져 있어도).
        if current?.name != litDisplayName, litDisplayName != nil {
            displayRotation = nativeDisplayRotation(controller.session)
            syncRotationToDisplay()
            viewInspector?.controller.invalidate(reason: String(localized: "켜진 화면이 바뀌었습니다. 새로 캡처하세요."))
        }
        litDisplayName = current?.name
        litDisplayRole = controller.currentDisplayRole
        // 실시간 각도(readLiveHinge)를 마지막으로 보낸 값으로 덮어쓰지 않는다. 아무 값도 모를 때만 채운다.
        if hingePosition == nil, let pos = controller.hingePosition {
            hingePosition = pos
        } else if hingePosition == nil, let current,
                  let largest = displays.max(by: { $0.pixelSize.width * $0.pixelSize.height < $1.pixelSize.width * $1.pixelSize.height }) {
            // 힌지 값을 모르면 켜진 화면으로 짐작한다(바깥 화면 = 닫힘, 안쪽 화면 = 펼침).
            hingePosition = current.screenID == largest.screenID ? 1 : 0
        }
    }

    /// 다른 쪽(에이전트 등)이 힌지를 바꿨을 수 있으니 2초마다 켜진 화면을 확인한다.
    private func followLitDisplayIfNeeded() {
        guard isFoldable, !isRunning, !isMovingHinge, !isCurrentDeviceFrozen,
              let controller, Date().timeIntervalSince(lastLitCheck) >= 3 else { return }
        lastLitCheck = Date()
        DispatchQueue.global(qos: .utility).async { [weak self] in
            controller.followLitDisplay()
            DispatchQueue.main.async { self?.updateLitDisplay() }
        }
        if Date().timeIntervalSince(lastHingeRead) >= 8 { readLiveHinge(controller) }
    }

    /// 기기의 실시간 힌지 각도(SimulatorXPC)를 읽어 hingePosition에 반영한다. 힌지를 움직이는 큐에서 읽어 이동과 겹치지 않는다.
    private func readLiveHinge(_ controller: DeviceController) {
        lastHingeRead = Date()
        hingeQueue.async { [weak self] in
            let degrees = controller.liveHingeAngle()
            DispatchQueue.main.async {
                guard let self, self.controller === controller, !self.isMovingHinge, self.pendingHinge == nil,
                      let degrees, degrees.isFinite else { return }
                let position = min(1, max(0, degrees / 180))
                if self.hingePosition.map({ abs($0 - position) > 0.001 }) ?? true { self.hingePosition = position }
            }
        }
    }

    // MARK: Keyboard (입력 방식·입력 언어)

    /// Mac 키보드를 하드웨어 키보드로 연결(화면 키보드 숨김). false면 화면 키보드로 입력.
    @Published package private(set) var hardwareKeyboard = true
    @Published package private(set) var deviceKeyboards: [InputKeyboard] = []
    @Published private(set) var currentKeyboard: InputKeyboard?
    /// Mac에서 입력 소스(한/영)를 바꾸면 기기 입력 언어도 맞춘다.
    @Published var syncInputSource: Bool { didSet { guard !syncingDefaults else { return }; defaults.set(syncInputSource, forKey: "syncInputSource") } }
    @Published private(set) var keyboardBusy = false
    private let keyboardQueue = DispatchQueue(label: "gesturehub.keyboard")
    private var inputSourceObserver: NSObjectProtocol?

    func refreshKeyboards() {
        guard let controller else { return }
        keyboardQueue.async { [weak self] in
            let list = controller.keyboards()
            let current = controller.currentKeyboard()
            DispatchQueue.main.async {
                guard let self, self.controller === controller else { return }
                self.deviceKeyboards = list
                self.currentKeyboard = current
            }
        }
    }

    package func setHardwareKeyboard(_ connected: Bool) {
        guard let controller, claimInput() else { return }
        hardwareKeyboard = connected
        defaults.set(connected, forKey: "hardwareKeyboard.\(controller.udid)")
        keyboardQueue.async { [weak self] in
            do { try controller.setHardwareKeyboard(connected: connected) } catch {
                DispatchQueue.main.async { self?.report(error) }
            }
        }
        showToast(connected ? String(localized: "Mac 키보드로 입력합니다(화면 키보드 숨김)") : String(localized: "화면 키보드로 입력합니다"))
    }

    package func toggleSoftwareKeyboard() {
        guard let controller, claimInput() else { return }
        keyboardQueue.async { [weak self] in
            do { try controller.toggleSoftwareKeyboard() } catch {
                DispatchQueue.main.async { self?.report(error) }
            }
        }
    }

    /// 입력 언어를 바꾼다(CoreSimulator가 바로 바꾸므로 입력창 포커스가 없어도 된다).
    package func setInputLanguage(_ keyboard: InputKeyboard) {
        guard let controller, claimInput() else { return }
        keyboardBusy = true
        keyboardQueue.async { [weak self] in
            var failure: Error?
            do { try controller.setInputLanguage(keyboard.identifier) } catch { failure = error }
            let current = controller.currentKeyboard()
            DispatchQueue.main.async {
                guard let self else { return }
                self.keyboardBusy = false
                self.currentKeyboard = current
                if let failure { self.report(failure) }
            }
        }
    }

    func addKeyboard(_ identifier: String) {
        guard let controller else { return }
        keyboardQueue.async { [weak self] in
            do { try controller.addKeyboard(identifier) } catch {
                DispatchQueue.main.async { self?.report(error) }
            }
            DispatchQueue.main.async {
                self?.showToast(String(localized: "\(InputKeyboard(identifier).label) 키보드를 추가했습니다"))
                self?.refreshKeyboards()
            }
        }
    }

    func removeKeyboard(_ keyboard: InputKeyboard) {
        guard let controller else { return }
        keyboardQueue.async { [weak self] in
            do { try controller.removeKeyboard(keyboard.identifier) } catch {
                DispatchQueue.main.async { self?.report(error) }
            }
            DispatchQueue.main.async { self?.refreshKeyboards() }
        }
    }

    /// Mac 입력 소스가 바뀌면(한/영 키, ⌃Space 등) 화면에 키보드 포커스가 있을 때 기기 입력 언어를 맞춘다.
    private func observeMacInputSource() {
        let name = Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String)
        inputSourceObserver = DistributedNotificationCenter.default().addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.macInputSourceChanged() }
        }
    }

    private var lastKeyboardRefresh = Date.distantPast
    private var lastKeyboardHelperCheck = Date.distantPast

    /// GestureHub 실행 중에 DeviceHub(dtuhidd)가 켜지면 SimulatorHID 키보드·버튼 서비스가 빠지므로,
    /// 아직 정상으로 알고 있는 동안 2초마다 백그라운드에서 확인해 Mac 키 입력이 깨지지 않게 한다.
    private func refreshKeyboardHelperIfNeeded() {
        guard let controller, !isCurrentDeviceFrozen, Date().timeIntervalSince(lastKeyboardHelperCheck) >= 4 else { return }
        lastKeyboardHelperCheck = Date()
        controller.refreshKeyboardHelperStatusIfNeeded()
    }

    /// 기기에서 직접(지구본 키 등) 언어를 바꿀 수도 있으니, 화면에 포커스가 있거나 기기 탭을 보는 동안 4초마다 읽는다(일시정지 기기는 생략).
    private func refreshCurrentKeyboardIfNeeded() {
        guard let controller, !keyboardBusy, !isCurrentDeviceFrozen,
              screenHasKeyboardFocus || inspectorTab == .device,
              Date().timeIntervalSince(lastKeyboardRefresh) >= 4 else { return }
        lastKeyboardRefresh = Date()
        keyboardQueue.async { [weak self] in
            let current = controller.currentKeyboard()
            DispatchQueue.main.async {
                guard let self, self.controller === controller, !self.keyboardBusy else { return }
                if current != self.currentKeyboard { self.currentKeyboard = current }
            }
        }
    }

    /// 화면 뷰가 키보드 포커스를 가졌는지(ScreenView가 알려 준다).
    package var screenHasKeyboardFocus = false

    private var lastMacLanguage = AppModel.macInputLanguage()

    private func macInputSourceChanged() {
        // 앱이 활성화될 때도 알림이 오므로, Mac 입력 언어가 실제로 바뀐 때만 맞춘다.
        guard let language = Self.macInputLanguage(), language != lastMacLanguage else { return }
        lastMacLanguage = language
        guard syncInputSource, screenHasKeyboardFocus, forwardKeyboard, hardwareKeyboard, controller != nil, NSApp.isActive,
              !deviceKeyboards.isEmpty else { return }
        let target: InputKeyboard?
        if language == "en" || !["ko", "ja", "zh"].contains(language) {
            target = deviceKeyboards.first { $0.isLatinLike && !$0.isEmoji }
        } else {
            target = deviceKeyboards.first { $0.language == language }
        }
        guard let target else {
            let languageName = AppLocale.current.localizedString(forLanguageCode: language) ?? language
        showToast(String(localized: "기기에 \(languageName) 키보드가 없습니다. 키보드를 추가하세요"), error: true)
            return
        }
        if currentKeyboard?.identifier == target.identifier { return }
        setInputLanguage(target)
    }

    /// 지금 Mac 입력 소스의 언어 코드(ko, en, ja 등).
    static func macInputLanguage() -> String? {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyInputSourceLanguages) else { return nil }
        let languages = Unmanaged<CFArray>.fromOpaque(raw).takeUnretainedValue() as? [String]
        return languages?.first.map { String($0.prefix(2)) }
    }

    func tapKey(_ usage: UInt32) {
        guard let controller else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            try? controller.key(usage, down: true)
            try? controller.key(usage, down: false)
        }
    }

    /// Mac 키보드 이벤트(keyDown/keyUp/flagsChanged)를 수정 키 상태 추적과 함께 연결된 시뮬레이터로 전달한다.
    @discardableResult
    package func forwardMacKey(_ event: NSEvent) -> Bool {
        if event.type == .keyDown, event.keyCode == 53, trackpadSelection.isFocused {
            exitTrackpadFocus()
            return true
        }
        guard let controller, forwardKeyboard else { return false }
        let kind: MacKeyEvent.Kind
        switch event.type {
        case .keyDown: kind = .keyDown
        case .keyUp: kind = .keyUp
        case .flagsChanged: kind = .flagsChanged
        default: return false
        }
        let isCapsLock = event.keyCode == 57
        let macEvent = MacKeyEvent(
            kind: kind,
            keyCode: event.keyCode,
            rawModifierFlags: event.modifierFlags.rawValue,
            isARepeat: event.isARepeat
        )
        let handled = controller.forwardMacKeyEvent(
            macEvent,
            ignoreCapsLock: syncInputSource,
            claimOnKeyDown: { [weak self] in self?.claimInput() ?? false }
        )
        if isCapsLock && !syncInputSource {
            KeyboardStateCache.shared.forget(udid: controller.udid)
        }
        return handled
    }

    /// 마우스 이벤트나 비포커스 flagsChanged에서 더 이상 눌려 있지 않은 수정 키(Shift 등)를 해제한다.
    package func syncForwardedModifiers(_ flags: NSEvent.ModifierFlags) {
        controller?.syncMacModifiers(rawModifierFlags: flags.rawValue)
    }

    /// 스테이지 포커스 이탈·창 전환·호스트 조작 전환 시 시뮬레이터에 눌린 채 남아 있던 모든 키·수정 키를 뗀다.
    package func releaseForwardedKeys() {
        controller?.releaseAllForwardedKeys()
    }

    func shutdown(_ device: GHSimDeviceInfo) {
        intentionalShutdownUDID = device.udid
        if reconnectUDID == device.udid { cancelReconnect() }
        perform(String(localized: "종료")) {
            try Shell.run("/usr/bin/xcrun", ["simctl", "shutdown", device.udid])
        } completion: { [weak self] in
            guard let self else { return }
            self.handleDisconnect()
            self.intentionalShutdownUDID = nil
            self.append(String(localized: "\(device.name)을(를) 종료했습니다"))
            self.reloadDevices()
        }
    }

    package func copyScreenshot() {
        guard let controller else { return }
        do {
            let data = try controller.screenshotPNG()
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setData(data, forType: .png)
            showToast(String(localized: "스크린샷을 클립보드에 복사했습니다"))
        } catch {
            append(error.localizedDescription, error: true)
        }
    }

    /// 스크린샷을 묻지 않고 바로 저장한다. 위치는 macOS 스크린샷 설정(⇧⌘5의 저장 위치)을 따르고, 없으면 데스크톱.
    package func saveScreenshot() {
        guard let controller else { return }
        do {
            let data = try controller.screenshotPNG()
            let url = Self.uniqueURL(in: Self.screenshotFolder(), base: Self.screenshotBaseName(device: controller.name))
            try data.write(to: url)
            append(String(localized: "스크린샷 저장: \(url.path)"))
            showToast(String(localized: "\(Self.folderLabel(url.deletingLastPathComponent()))에 저장했습니다 · \(url.lastPathComponent)"))
        } catch {
            append(error.localizedDescription, error: true)
        }
    }

    /// 위치와 이름을 골라 저장한다.
    package func saveScreenshotAs() {
        guard let controller else { return }
        do {
            let data = try controller.screenshotPNG()
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.png]
            panel.directoryURL = Self.screenshotFolder()
            panel.nameFieldStringValue = Self.screenshotBaseName(device: controller.name) + ".png"
            if panel.runModal() == .OK, let url = panel.url {
                try data.write(to: url)
                append(String(localized: "스크린샷 저장: \(url.path)"))
                showToast(String(localized: "스크린샷을 저장했습니다"))
            }
        } catch {
            append(error.localizedDescription, error: true)
        }
    }

    /// macOS 스크린샷 저장 위치(`com.apple.screencapture` location). 없거나 폴더가 아니면 데스크톱.
    static func screenshotFolder() -> URL {
        let fm = FileManager.default
        if let custom = ProcessInfo.processInfo.environment["GESTUREHUB_SCREENSHOT_DIR"], !custom.isEmpty {
            return URL(fileURLWithPath: custom, isDirectory: true)
        }
        if let path = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location") {
            let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue { return url }
        }
        return fm.urls(for: .desktopDirectory, in: .userDomainMask).first ?? fm.homeDirectoryForCurrentUser
    }

    /// macOS 스크린샷처럼 날짜·시각을 붙인 이름. 예: "iPhone 18 Pro 2026-12-05 20.41.12"
    static func screenshotBaseName(device: String, date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let name = device.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        return "\(name) \(formatter.string(from: date))"
    }

    /// 같은 이름이 있으면 " 2", " 3"을 붙인다(1초 안에 여러 번 찍어도 덮어쓰지 않는다).
    static func uniqueURL(in folder: URL, base: String) -> URL {
        var url = folder.appendingPathComponent(base + ".png")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(base) \(n).png")
            n += 1
        }
        return url
    }

    private static func folderLabel(_ folder: URL) -> String {
        let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
        return folder.standardizedFileURL == desktop?.standardizedFileURL ? String(localized: "데스크톱") : FileManager.default.displayName(atPath: folder.path)
    }

    // MARK: Scenario files

    /// 지금 시나리오가 저장된 파일. 기준 이미지·결과 폴더가 이 옆에 생긴다.
    @Published var scenarioURL: URL?

    func saveScenario(as: Bool = false) {
        if let url = scenarioURL, !`as` {
            do {
                try scenario.save(to: url)
                showToast(String(localized: "시나리오를 저장했습니다"))
            } catch {
                append(error.localizedDescription, error: true)
            }
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "\(scenario.name).json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try scenario.save(to: url)
            scenarioURL = url
            append(String(localized: "시나리오 저장: \(url.lastPathComponent)"))
        } catch {
            append(error.localizedDescription, error: true)
        }
    }

    func newScenario() {
        scenario = Scenario(name: String(localized: "새 시나리오"))
        scenarioURL = nil
        stepResults = [:]
        lastReport = nil
    }

    // MARK: Scenario tests

    @Published var stepResults: [Int: StepResult] = [:]
    @Published var lastReport: ScenarioReport?
    @Published var updateBaselines = false

    /// 저장하지 않은 시나리오는 앱 지원 폴더에 자동 저장해 기준 이미지 위치를 만든다.
    private func ensureScenarioFile() throws -> URL {
        if let url = scenarioURL {
            try scenario.save(to: url)
            return url
        }
        let dir = EngineEnvironment.shared.stateDirectory
            .appendingPathComponent("Scenarios", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("\(XCUITestExporter.identifier(scenario.name))-\(UUID().uuidString.prefix(6)).json")
        try scenario.save(to: url)
        scenarioURL = url
        return url
    }

    func runScenarioTest() {
        guard let runner, !scenario.steps.isEmpty else { return }
        let url: URL
        do { url = try ensureScenarioFile() } catch { append(error.localizedDescription, error: true); return }
        var context = ScenarioRunContext.beside(scenarioFile: url)
        context.updateBaselines = updateBaselines
        let flag = CancellationFlag()
        cancelFlag = flag
        let scenario = self.scenario
        let runContext = context
        stepResults = [:]
        lastReport = nil
        inspectorTab = .test
        append(String(localized: "테스트 실행: \(scenario.name)"))
        perform(String(localized: "테스트")) { [weak self] in
            let report = runner.test(scenario, context: runContext, cancel: flag, onStep: { index in
                DispatchQueue.main.async { self?.runningStepIndex = index }
            }, onResult: { result in
                DispatchQueue.main.async { self?.stepResults[result.index] = result }
            })
            DispatchQueue.main.async {
                self?.lastReport = report
                self?.updateBaselines = false
                self?.showToast(report.passed ? String(localized: "테스트 통과 (\(report.results.count)단계)") : String(localized: "테스트 실패 \(report.failures)단계"),
                                error: !report.passed)
            }
        }
    }

    /// 화면 확인 단계를 추가한다. 기준 이미지는 다음 테스트 실행 때 지금 화면으로 저장된다.
    func addScreenCheck() {
        let count = scenario.steps.filter(\.action.isAssertion).count + 1
        scenario.steps.append(ScenarioStep(.expectScreen(name: String(localized: "화면-\(count)"), tolerance: 0.01), pauseAfter: 0))
        showToast(String(localized: "화면 확인 단계를 추가했습니다. 처음 실행할 때 기준 이미지가 저장됩니다"))
    }

    func saveJUnitReport() {
        guard let report = lastReport else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.xml]
        panel.nameFieldStringValue = "\(XCUITestExporter.identifier(report.scenario))-junit.xml"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try JUnitReport.xml([report]).write(to: url, atomically: true, encoding: .utf8)
            showToast(String(localized: "JUnit 리포트를 저장했습니다"))
        } catch {
            append(error.localizedDescription, error: true)
        }
    }

    func exportXCUITest(bundleID: String?) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.swiftSource]
        panel.nameFieldStringValue = "\(XCUITestExporter.identifier(scenario.name))UITests.swift"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try XCUITestExporter.swift(scenario, bundleID: bundleID?.isEmpty == false ? bundleID : nil)
                .write(to: url, atomically: true, encoding: .utf8)
            showToast(String(localized: "XCUITest 코드를 저장했습니다"))
        } catch {
            append(error.localizedDescription, error: true)
        }
    }

    func revealResults() {
        guard let url = scenarioURL else { return }
        let context = ScenarioRunContext.beside(scenarioFile: url)
        let target = [context.artifactDirectory, context.baselineDirectory].compactMap { $0 }
            .first { FileManager.default.fileExists(atPath: $0.path) }
        NSWorkspace.shared.activateFileViewerSelecting([target ?? url])
    }

    // MARK: Monkey

    @Published var monkeyBundleID = LabSuite.bundleID
    @Published var monkeyCount = 50
    @Published var monkeySeed: UInt64 = 1
    @Published var monkeyProgress: (Int, String)?
    @Published var monkeyResult: MonkeyReport?

    func runMonkey() {
        guard let runner, !monkeyBundleID.isEmpty else { return }
        let flag = CancellationFlag()
        cancelFlag = flag
        var config = MonkeyConfig(bundleID: monkeyBundleID, seed: monkeySeed, count: monkeyCount)
        config.maxFingers = 4
        let monkeyConfig = config
        monkeyResult = nil
        append(String(localized: "몽키 테스트: \(monkeyBundleID) · \(monkeyCount)번 · 시드 \(monkeySeed)"))
        perform(String(localized: "몽키 테스트")) { [weak self] in
            let report = try Monkey.run(runner: runner, config: monkeyConfig, cancel: flag) { i, spec in
                DispatchQueue.main.async { self?.monkeyProgress = (i + 1, spec.summary) }
            }
            DispatchQueue.main.async {
                self?.monkeyProgress = nil
                self?.monkeyResult = report
                switch RunOutcome(report) {
                case .passed: self?.showToast(String(localized: "몽키 테스트 통과 (\(report.executed)번)"))
                case .failed: self?.showToast(String(localized: "\(report.executed)번째 제스처 뒤 앱이 종료됐습니다"), error: true)
                case .cutShort: self?.showToast(String(localized: "몽키 테스트를 \(report.executed)번 뒤에 중단했습니다"))
                }
            }
        }
    }

    func openMonkeyReproduction() {
        guard let report = monkeyResult else { return }
        scenario = report.reproduction
        scenarioURL = nil
        stepResults = [:]
        inspectorTab = .scenario
    }

    func openScenario() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            scenario = try Scenario.load(from: url)
            scenarioURL = url
            stepResults = [:]
            lastReport = nil
            append(String(localized: "시나리오 열기: \(scenario.name) (\(scenario.steps.count)단계)"))
        } catch {
            append(String(localized: "시나리오를 읽지 못했습니다: \(error.localizedDescription)"), error: true)
        }
    }

    func loadSampleScenario() {
        scenario = Scenario(name: String(localized: "기본 제스처 둘러보기"), steps: LabSuite.standard()
            .filter { if case .gesture = $0.action { return true } else { return false } }
            .map { ScenarioStep($0.action, pauseAfter: 0.8) })
        append(String(localized: "기본 제스처 \(scenario.steps.count)개로 시나리오를 채웠습니다"))
    }

    // MARK: Verification (GestureLab)

    var bundledLabApp: URL? {
        if let url = Bundle.main.url(forResource: "GestureLab", withExtension: "app") { return url }
        // swift run 으로 실행할 때는 GestureKit 저장소(로컬 형제 폴더, GESTUREKIT_PATH, SwiftPM checkout) 안의 빌드 결과를 쓴다.
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        var candidates: [URL] = []
        if let envPath = ProcessInfo.processInfo.environment["GESTUREKIT_PATH"], !envPath.isEmpty {
            candidates.append(URL(fileURLWithPath: envPath).appendingPathComponent("GestureLab/build/GestureLab.app"))
        }
        candidates.append(repo.appendingPathComponent("GestureLab/build/GestureLab.app"))
        candidates.append(repo.deletingLastPathComponent().appendingPathComponent("GestureKit/GestureLab/build/GestureLab.app"))
        candidates.append(repo.appendingPathComponent(".build/checkouts/GestureKit/GestureLab/build/GestureLab.app"))
        return candidates.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    package func installLab(on target: String? = nil) {
        guard let udid = target ?? selectedUDID else { return }
        guard let app = bundledLabApp else {
            append(String(localized: "GestureLab.app을 찾지 못했습니다. GestureLab/build.sh로 먼저 빌드하세요."), error: true)
            return
        }
        perform(String(localized: "GestureLab 설치")) {
            try Shell.run("/usr/bin/xcrun", ["simctl", "install", udid, app.path])
            try Shell.run("/usr/bin/xcrun", ["simctl", "launch", udid, LabSuite.bundleID])
        } completion: { [weak self] in
            self?.append(String(localized: "GestureLab을 설치하고 실행했습니다"))
        }
    }

    func runLabSuite(only cases: [LabTestCase]? = nil) {
        guard let runner, let udid = selectedUDID else { return }
        let selected = cases ?? labCases
        let flag = CancellationFlag()
        cancelFlag = flag
        for c in selected { labResults[c.name] = nil }
        labWasCutShort = false
        append(String(localized: "검증 시작: \(selected.count)개"))
        perform(String(localized: "검증")) { [weak self] in
            let log = try GestureLabLog(udid: udid)
            log.relaunchAndWait(udid: udid)
            let results = try runner.runLabSuite(selected, log: log, cancel: flag) { index, result in
                DispatchQueue.main.async {
                    self?.labResults[result.name] = result
                    self?.labRunningCase = index + 1 < selected.count ? selected[index + 1].name : nil
                }
            }
            let passed = results.filter(\.passed).count
            let outcome = RunOutcome(results, asked: selected.count)
            DispatchQueue.main.async {
                self?.labWasCutShort = results.count < selected.count || results.contains(where: \.cutShort)
                self?.append(outcome == .cutShort ? String(localized: "검증 중단: \(selected.count)개 가운데 \(passed)개 통과")
                                                  : String(localized: "검증 결과: \(passed)/\(results.count) 통과"),
                             error: outcome == .failed)
            }
        }
        labRunningCase = selected.first?.name
    }
}
