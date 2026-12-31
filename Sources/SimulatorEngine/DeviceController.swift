import Foundation
import CoreGraphics
import GestureCore
import IOSurface
import os
import SimBridge

/// 시뮬레이터 목록과 세션을 여는 진입점.
public final class SimulatorHub: @unchecked Sendable {
    public let service: GHSimulatorService

    public init(developerDir: String? = nil) throws {
        self.service = try GHSimulatorService(developerDir: developerDir ?? DeveloperTools.current.simulators())
    }

    public var developerDir: String { service.developerDir }

    public func devices() -> [GHSimDeviceInfo] { service.devices() }

    public func bootedDevices() -> [GHSimDeviceInfo] { devices().filter(\.isBooted) }

    public func isBooted(udid: String) -> Bool { service.isDeviceBooted(udid) }

    public func controller(udid: String) throws -> DeviceController {
        let session = try service.session(forUDID: udid)
        return DeviceController(session: session, developerDir: service.developerDir, sink: nil)
    }
}

/// 부팅된 시뮬레이터 하나에 입력을 보내는 객체. HID 전송은 내부 직렬 큐에서 순서대로 처리한다.
public final class DeviceController: @unchecked Sendable {
    public let session: GHDeviceSession
    public let developerDir: String
    public var udid: String { session.udid }
    public var name: String { session.name }

    private let sink: (any InputSink)?
    /// 이벤트 하나를 보내는 동안 잡는다: 닫혔는지 확인, 싱크에 묻기, 전송, 눌린 것 기록이 한 묶음이다.
    private let inputLock = NSLock()
    /// 닫혔는지와 자식 프로세스 시작을 한 잠금으로 지킨다. inputLock을 기다리지 않는다.
    let gate: SpawnGate
    private typealias Delivery = (DeviceController, InputEvent) throws -> Void
    /// 이 컨트롤러가 지금 누르고 있는 것(누른 순서). inputLock으로 지킨다. 뗌을 보낸 뒤에만 지운다.
    @TaskLocal private static var request: UUID?
    /// The app worker has the parsed duration even for a hinge inside a scenario file.
    @TaskLocal package static var sendingHinge: (@Sendable (Double) throws -> Void)?
    @TaskLocal private static var commandTouch: CancellationFlag?
    private var held: [(hold: InputHold, lift: InputEvent, deliver: Delivery, request: UUID?)] = []

    /// Releases only holds created by this operation, including a failed key-up. A move inherits the previous down.
    package func withInputScope<T>(releaseAtEnd: Bool = false, _ work: () throws -> T) throws -> T {
        let id = UUID()
        return try Self.$request.withValue(id) {
            var release = true
            defer {
                if release {
                    inputLock.withLock {
                        for press in held.reversed() where press.request == id {
                            _ = try? send(press.lift, deliver: press.deliver)
                        }
                    }
                }
            }
            let result = try work()
            release = releaseAtEnd
            return result
        }
    }

    /// A one-shot CLI touch intentionally leaves a successful down for the next command.
    package func withCommandTouch(_ cancel: CancellationFlag, _ work: () throws -> Void) throws {
        try withInputScope { try Self.$commandTouch.withValue(cancel, operation: work) }
    }

    /// 부를 때 만든다. 도우미를 쓰지 않는 기기에서는 아무것도 만들지 않는다.
    var dispatcher: SimHIDDispatcher { SimHIDDispatcher(udid: udid, gate: gate) }
    private static let log = Logger(subsystem: "GestureHub", category: "input")
    /// 지금 닿아 있는 손가락을 도우미로 보내는 중이면 그 화면 UUID, Indigo로 보내는 중이면 "", 닿은 손가락이 없으면 nil.
    private var helperTouchRoute: String?
    /// 이 컨트롤러가 마지막으로 보낸 자세. 앱은 메인 스레드에서 읽고 엔진은 작업 스레드에서 쓴다.
    private struct Pose { var hinge: Double?; var orientation: DeviceOrientation? }
    private let pose = OSAllocatedUnfairLock(initialState: Pose())
    /// 접는 기기에서 마지막으로 보낸 힌지 위치(0~1). 모르면 nil.
    public internal(set) var hingePosition: Double? {
        get { pose.withLock { $0.hinge } }
        set { pose.withLock { $0.hinge = newValue } }
    }
    /// 마지막으로 보낸 방향. 보낸 적이 없으면 nil. 기기에 묻지 않는다.
    package internal(set) var sentOrientation: DeviceOrientation? {
        get { pose.withLock { $0.orientation } }
        set { pose.withLock { $0.orientation = newValue } }
    }

    /// Mac 하드웨어 키보드 입력을 시뮬레이터로 전달할 때 눌린 키·수정 키(Shift/Option/Control) 상태를 관리한다.
    public let macKeyboard = MacKeyboardForwarder()
    private enum KeyRoute { case helper, indigo }
    /// 키 전송(keyDown/keyUp/flagsChanged 및 코드 입력)을 순서대로 직렬화하고 down과 up이 항상 같은 경로로 가도록 고정한다.
    private let interactiveKeyQueue = DispatchQueue(label: "gesturehub.interactive-key", qos: .userInteractive)
    /// 누른 키가 간 길. inputLock으로 지킨다.
    private var activeKeyRoutes: [UInt32: KeyRoute] = [:]
    /// 도우미로 누른 버튼·usage와 그때의 sender(0이면 기본). inputLock으로 지킨다.
    private var helperHolds: [InputHold: UInt64] = [:]

    /// 하드웨어 버튼을 시뮬레이터 안 도우미로 backboardd에 직접 넣는 기기인지(iPhone·iPad). SimHIDDispatcher 참고.
    /// GESTUREHUB_INDIGO_BUTTONS=1이면 예전처럼 Indigo 메시지로 보낸다(비교·진단용).
    let buttonsViaHelper: Bool

    /// sink가 nil이면 모든 이벤트를 기기로 보낸다.
    package init(session: GHDeviceSession, developerDir: String, sink: (any InputSink)?) {
        self.sink = sink
        self.session = session
        self.developerDir = developerDir
        gate = SpawnGate(name: session.name)
        let family = DeviceCatalogStore.shared.resolve(DeviceDescriptor(session: session)).family
        buttonsViaHelper = (family == .phone || family == .pad)
            && ProcessInfo.processInfo.environment["GESTUREHUB_INDIGO_BUTTONS"] != "1"
    }

    /// 기기가 지금도 부팅돼 있는지. 재부팅·종료되면 이 컨트롤러는 더 쓸 수 없으니 새로 만들어야 한다.
    public var isConnected: Bool { session.isBooted }

    /// 기기와의 연결이 끊겨서 난 오류인지(재부팅·종료, 부팅 직후 준비 전).
    public static func isDisconnect(_ error: Error) -> Bool {
        GHIsDisconnectError(error as NSError)
    }

    public var pixelSize: CGSize { session.screenPixelSize }
    public var geometry: ScreenGeometry { ScreenGeometry(pixelSize: session.screenPixelSize) }

    /// 화면 크기(포인트). 배율을 모르면 픽셀 크기를 돌려준다.
    public var pointSize: CGSize {
        let scale = session.screenScale > 0 ? session.screenScale : 1
        return CGSize(width: session.screenPixelSize.width / scale, height: session.screenPixelSize.height / scale)
    }

    // MARK: Input gate

    /// closeInput()을 불렀는지. 부른 뒤로는 이벤트와 새 simctl 명령이 모두 오류로 끝난다.
    public var isInputClosed: Bool { gate.isClosed }

    /// 이 컨트롤러의 입력을 끝낸다. 아무 스레드에서나, 여러 번 불러도 된다.
    ///
    /// 보내는 중인 이벤트 하나만 기다리고, 이 컨트롤러가 누르고 있는 손가락·버튼·키·핀치를 모두 뗀 뒤 돌아온다.
    /// 다른 컨트롤러만 누른 키는 그대로 둔다. 두 컨트롤러가 같은 키를 누르고 있으면 먼저 뗀 쪽이 둘 다 뗀다(알려진 한계).
    /// 이미 실행 중인 simctl은 멈추지 않는다.
    ///
    /// 떼지 못한 것은 로그와 unliftedInput에 남는다. 다시 부르면 그것을 다시 떼어 본다.
    public func closeInput() {
        // 막힌 이벤트를 기다리는 동안에도 그 뒤의 이벤트와 명령은 모두 거절돼야 하므로 먼저 닫는다.
        gate.close()
        inputLock.lock()
        defer { inputLock.unlock() }
        for press in held.reversed() {
            do {
                try send(press.lift, deliver: press.deliver)
            } catch {
                Self.log.error("closeInput could not lift \(String(describing: press.hold)) on \(self.udid, privacy: .public): \(error.localizedDescription)")
            }
        }
    }

    /// 이 컨트롤러가 누르고 있는 것을 끝낼 이벤트(누른 순서). closeInput() 뒤에는 떼지 못한 것만 남는다.
    package var unliftedInput: [InputEvent] { inputLock.withLock { held.map(\.lift) } }

    /// 이 컨트롤러가 그것을 누르고 있는지.
    func isHolding(_ hold: InputHold) -> Bool { inputLock.withLock { held.contains { $0.hold == hold } } }

    /// 모든 입력 이벤트가 지나는 길. 기기로 보냈으면 true, 싱크가 막았으면 false.
    @discardableResult
    private func post(_ event: InputEvent, deliver: @escaping Delivery) throws -> Bool {
        try InputDeadline.lock(inputLock)
        defer { inputLock.unlock() }
        try gate.check()
        return try send(event, deliver: deliver)
    }

    /// inputLock을 잡고 부른다. deliver는 뗄 때 다시 쓰므로 넘겨받은 이벤트대로 보내야 한다.
    @discardableResult
    private func send(_ event: InputEvent, deliver: @escaping Delivery) throws -> Bool {
        let delivers = try sink?.willSend(event) ?? true
        if delivers {
            do { try deliver(self, event) }
            catch let error as SimHIDDispatcher.Unanswered {
                // The helper may already have delivered the down. Never repeat it or lift another request's move.
                if let hold = event.hold, let lift = event.lift, !held.contains(where: { $0.hold == hold }) {
                    held.append((hold, lift, deliver, Self.request))
                    try? withLiftDeadline { _ = try send(lift, deliver: deliver) }
                }
                throw error
            }
        }
        if case .hinge(let position, _) = event { hingePosition = position }
        if let hold = event.hold {
            var owner = Self.request
            if case .touch(let sample) = event, sample.phase == .moved, let previous = held.first(where: { $0.hold == hold }) {
                owner = previous.request
            }
            held.removeAll { $0.hold == hold }
            if let lift = event.lift { held.append((hold, lift, deliver, owner)) } else { helperHolds[hold] = nil }
        }
        return delivers
    }

    /// 이벤트는 아니지만 기기를 바꾸는 일(AX 동작, 가상 센서, 도우미 키보드 정리). 닫힌 뒤에는 하지 않는다.
    func whileInputOpen<T>(_ body: () throws -> T) throws -> T {
        inputLock.lock()
        defer { inputLock.unlock() }
        try gate.check()
        return try body()
    }

    /// 이 컨트롤러의 simctl·devicectl 명령. 닫힌 뒤에는 새로 시작하지 않는다.
    @discardableResult
    package func command(_ args: [String], tool: String = "/usr/bin/xcrun", input: Data? = nil) throws -> String {
        try gate.run(tool, args, input: input)
    }

    /// 닫혔으면 오류를 던진다. 오류를 무시하는 명령들 뒤에서 부른다.
    package func requireOpenInput() throws { try gate.check() }

    /// 부른 쪽이 만든 자식 프로세스를 시작한다. 닫힌 뒤에는 시작하지 않는다.
    package func start(_ task: Process) throws { try gate.start(task) }

    // MARK: Touch

    public func send(_ sample: TouchSample) throws {
        let command = Self.commandTouch
        try send(sample, cancel: command)
        if command?.finishDelivery() == false { throw GestureHubError("Cancelled after sending touch \(sample.phase.rawValue)", code: "unconfirmed") }
    }

    package func send(_ sample: TouchSample, cancel: CancellationFlag?) throws {
        if sample.phase == .ended {
            try withLiftDeadline { try postTouch(sample, cancel: nil) }
        } else {
            try cancel?.check()
            try InputDeadline.limited(10, cancel: cancel) { try postTouch(sample, cancel: cancel) }
        }
    }

    /// A lift may need to start a new helper even if the step that sent the down has ended.
    private func withLiftDeadline(_ lift: () throws -> Void) throws {
        try SpawnGate.$step.withValue(nil) {
            try InputDeadline.$active.withValue(InputDeadline(10, cancel: nil), operation: lift)
        }
    }

    private func postTouch(_ sample: TouchSample, cancel: CancellationFlag?) throws {
        try post(.touch(sample)) { controller, event in
            if case .touch(let sample) = event {
                // A cancellation must never suppress cleanup of a previously delivered down.
                try controller.deliverTouch(sample, cancel: sample.phase == .ended ? nil : cancel)
            }
        }
    }

    private func deliverTouch(_ sample: TouchSample, cancel: CancellationFlag?) throws {
        try routeTouch(sample, cancel: cancel)
        // 뗌을 보내지 못했으면 다시 뗄 때 같은 길로 가야 한다.
        if sample.phase == .ended { helperTouchRoute = nil }
    }

    private func routeTouch(_ sample: TouchSample, cancel: CancellationFlag?) throws {
        if try sendTouchViaHelperIfNeeded(sample, cancel: cancel) { return }
        try cancel?.check()
        let phase: GHTouchPhase
        switch sample.phase {
        case .began: phase = .began
        case .moved: phase = .moved
        case .ended: phase = .ended
        }
        let values = sample.points.map { NSValue(point: $0.clamped.cgPoint) }
        try session.sendTouches(values, phase: phase, edge: sample.edge.map(Self.bridgeEdge) ?? .none)
    }

    /// 그 화면의 SimulatorHID 터치 서비스가 backboardd에서 빠졌으면(DeviceHub가 dtuhidd를 켠 뒤) 도우미의 가상 터치 서비스로 보낸다.
    /// 빠진 상태에서 Indigo 터치를 보내면 SimulatorHID가 서비스를 다시 붙였다가 곧바로 지워져 그 뒤로 터치가 닿지 않는다.
    private func sendTouchViaHelperIfNeeded(_ sample: TouchSample, cancel: CancellationFlag?) throws -> Bool {
        guard buttonsViaHelper else { return false }
        // 경로는 손가락이 닿을 때 정하고 뗄 때까지 유지한다(제스처 중간에 바뀌면 backboardd가 이어지는 이동을 버린다).
        var route = helperTouchRoute
        if route == nil || sample.phase == .began {
            // GESTUREHUB_HELPER_TOUCH=1: 내장 터치 서비스가 살아 있어도 도우미로 보낸다(이 경로를 시험할 때).
            let forced = ProcessInfo.processInfo.environment["GESTUREHUB_HELPER_TOUCH"] == "1"
            if let uuid = session.currentDisplayUniqueID(), !uuid.isEmpty,
               forced || dispatcher.isDigitizerMissing(displayUUID: uuid) {
                route = uuid
            } else {
                route = ""
            }
        }
        try cancel?.check()
        helperTouchRoute = route
        guard let uuid = route, !uuid.isEmpty else { return false }
        // Indigo 메시지(GHBuildTouchMessage)와 같은 이벤트 마스크: 누름·뗌 3, 이동 4, 엣지 플래그는 상위 비트.
        var mask: UInt32 = sample.phase == .moved ? 0x4 : 0x3
        switch sample.edge {
        case .top: mask |= 0x0204_0000
        case .left: mask |= 0x0804_0000
        case .bottom: mask |= 0x0104_0000
        case .right: mask |= 0x0404_0000
        case nil: break
        }
        let points = sample.points.map { $0.clamped.cgPoint }
        do {
            try dispatcher.touch(displayUUID: uuid, mask: mask, touching: sample.phase != .ended, points: points)
            return true
        } catch let error as SimHIDDispatcher.Unanswered {
            throw error
        } catch {
            if sample.phase == .ended { logFallback("touch", error) }
            return false
        }
    }

    /// 실행이 중간에 멈췄을 때 닿아 있던 손가락을 떼어 화면이 눌린 채로 남지 않게 한다.
    public func releaseIfNeeded(at points: [NPoint]) {
        let fingers = inputLock.withLock { held.first { $0.hold == .fingers }?.lift }
        guard case .touch(let sample) = fingers, !sample.points.isEmpty else { return }
        let active = sample.points.count
        let pts = points.count == active ? points : Array(repeating: NPoint.center, count: active)
        try? send(TouchSample(t: 0, phase: .ended, points: pts))
    }

    static func bridgeEdge(_ edge: ScreenEdge) -> GHTouchEdge {
        switch edge {
        case .top: return .top
        case .bottom: return .bottom
        case .left: return .left
        case .right: return .right
        }
    }

    // MARK: Buttons & keys

    public func press(_ button: HardwareButton, hold: Double = 0.1, cancel: CancellationFlag? = nil) throws {
        warmUpRoute(cancel: cancel)
        if cancel?.isCancelled == true { return }
        try buttonEvent(button, down: true)
        GestureRunner.sleep(for: max(SimulatorDefault.leastHold, hold), cancel: cancel)
        try buttonEvent(button, down: false)
    }

    /// Warm-up and down share one deadline. A later cancellation must not suppress the matching up.
    package func preparedDown(keyboard: Bool, cancel: CancellationFlag, press: () throws -> Void) throws {
        try InputDeadline.limited(10, cancel: cancel) {
            warmUpRoute(keyboard: keyboard, cancel: cancel)
            try cancel.check()
            try InputDeadline.active?.check()
            try press()
        }
    }

    public func buttonEvent(_ button: HardwareButton, down: Bool) throws {
        try post(.button(button, down: down)) { controller, event in
            if case .button(let button, let down) = event { try controller.deliverButton(button, down: down) }
        }
    }

    /// 싱크가 있으면 이벤트가 기기로 가지 않을 수 있으므로 도우미를 새로 띄우지 않는다.
    private var warmsUp: Bool { helperAnswers && (sink == nil || dispatcher.isRunning) }

    /// 버튼과 키가 갈 길을 이벤트 밖에서 미리 알아 둔다. 부른 뒤에 취소를 다시 본다. SimHIDDispatcher.warmUp 참고.
    func warmUpRoute(keyboard: Bool = false, cancel: CancellationFlag?) {
        guard warmsUp else { return }
        dispatcher.warmUp(service: keyboard ? SimHIDDispatcher.externalKeyboardID : nil, cancel: cancel)
    }

    /// 손가락이 갈 길. sendTouchViaHelperIfNeeded가 곧 물을 것과 같은 것을 묻는다.
    func warmUpTouchRoute(cancel: CancellationFlag?) {
        guard warmsUp, let uuid = session.currentDisplayUniqueID(), !uuid.isEmpty else { return }
        dispatcher.warmUp(digitizer: uuid, cancel: cancel)
    }

    /// 도우미로 보냈으면 true, 도우미가 받지 못해 Indigo로 보내야 하면 false. 도우미로 누른 것은 누를 때의 sender로 뗀다.
    private func sendViaHelper(_ hold: InputHold, page: UInt32, usage: UInt32, down: Bool, sender: UInt64 = 0) throws -> Bool {
        let pressed = down ? nil : helperHolds[hold]
        let sender = pressed ?? sender
        do {
            try dispatcher.send(page: page, usage: usage, down: down, sender: sender == 0 ? nil : sender)
        } catch let error as SimHIDDispatcher.Unanswered where down {
            helperHolds[hold] = sender
            throw error
        } catch {
            if down { try InputDeadline.active?.check() }
            if pressed != nil { logFallback("\(hold)", error) }
            return false
        }
        if down { helperHolds[hold] = sender }
        return true
    }

    /// 도우미로 누른 것을 도우미가 떼지 못해 Indigo로 뗀다. 부른 쪽에는 Indigo가 받았는지만 알린다.
    private func logFallback(_ what: String, _ error: any Error) {
        Self.log.error("The helper could not lift \(what) on \(self.udid, privacy: .public), trying Indigo: \(error.localizedDescription)")
    }

    private func deliverButton(_ button: HardwareButton, down: Bool) throws {
        if buttonsViaHelper, try sendViaHelper(.button(button), page: 0x0C, usage: button.consumerUsage, down: down) { return }
        switch button {
        case .home: try session.send(.home, down: down)
        case .lock: try session.send(.lock, down: down)
        case .side: try session.send(.side, down: down)
        case .siri: try session.send(.siri, down: down)
        case .applePay: try session.send(.applePay, down: down)
        case .volumeUp: try session.sendHIDUsagePage(0x0C, usage: 0xE9, down: down)
        case .volumeDown: try session.sendHIDUsagePage(0x0C, usage: 0xEA, down: down)
        }
    }

    /// 도우미에 상태를 물어도 되는지. 묻는 일이 도우미(simctl)를 띄울 수 있으므로 닫힌 뒤에는 묻지 않는다.
    private var helperAnswers: Bool { buttonsViaHelper && !isInputClosed }

    /// 시뮬레이터의 하드웨어 키보드 서비스가 backboardd에서 빠졌는지(DeviceHub가 dtuhidd를 켠 뒤 생긴다).
    /// 빠졌으면 Indigo 키는 닿지 않으니 도우미로 넣어야 한다. SimHIDDispatcher 참고.
    public var keyboardNeedsHelper: Bool { helperAnswers && keyboardServiceIsMissing }

    /// 뗄 때도 묻는다: 닫으면서 떼는 키는 누를 때와 같은 경로로 가야 한다.
    private var keyboardServiceIsMissing: Bool {
        buttonsViaHelper && dispatcher.isServiceMissing(SimHIDDispatcher.externalKeyboardID)
    }

    /// keyboardNeedsHelper와 같지만 기다리지 않는다(앱 메인 스레드의 Mac 키 입력용. 지난 결과를 쓰고 뒤에서 새로 고친다).
    public var keyboardNeedsHelperNow: Bool {
        helperAnswers && dispatcher.isServiceMissing(SimHIDDispatcher.externalKeyboardID, wait: false)
    }

    /// 하드웨어 버튼 도우미를 미리 띄운다. 기기에 연결한 직후 백그라운드에서 부른다.
    public func prepareHardwareButtons() {
        if helperAnswers { dispatcher.prepare() }
    }

    /// 아직 키보드 서비스 고장을 모르는 동안 주기적으로 백그라운드 상태를 갱신한다(DeviceHub가 나중에 켜진 경우 감지).
    public func refreshKeyboardHelperStatusIfNeeded() {
        if helperAnswers { dispatcher.refreshServiceStatusIfNeeded() }
    }

    /// HID usage 하나를 누르거나 뗀다. iPhone·iPad는 도우미로 backboardd에 직접 넣고, 안 되면 Indigo로 보낸다.
    public func hidUsage(page: UInt32, usage: UInt32, down: Bool) throws {
        try post(.usage(page: page, usage: usage, down: down)) { controller, event in
            if case .usage(let page, let usage, let down) = event { try controller.deliverUsage(page: page, usage: usage, down: down) }
        }
    }

    private func deliverUsage(page: UInt32, usage: UInt32, down: Bool) throws {
        if buttonsViaHelper, try sendViaHelper(.usage(page: page, usage: usage), page: page, usage: usage, down: down) { return }
        try session.sendHIDUsagePage(page, usage: usage, down: down)
    }

    /// 키보드에 있는 키(Eject 등 소비자 페이지 포함)를 누르거나 뗀다. 키보드 키와 같은 경로로 간다:
    /// 하드웨어 키보드 서비스가 살아 있으면 Indigo로, 빠졌으면 도우미가 그 키보드에서 온 이벤트로 넣는다.
    /// (내장 버튼에서 온 것처럼 넣으면 그 뒤 Caps Lock 언어 전환이 자주 대문자 고정으로 받아들여졌다.)
    public func keyboardUsage(page: UInt32, usage: UInt32, down: Bool) throws {
        try post(.usage(page: page, usage: usage, down: down)) { controller, event in
            if case .usage(let page, let usage, let down) = event {
                try controller.deliverKeyboardUsage(page: page, usage: usage, down: down)
            }
        }
    }

    private func deliverKeyboardUsage(page: UInt32, usage: UInt32, down: Bool) throws {
        let hold = InputHold.usage(page: page, usage: usage)
        if (!down && helperHolds[hold] != nil) || keyboardServiceIsMissing,
           try sendViaHelper(hold, page: page, usage: usage, down: down, sender: SimHIDDispatcher.externalKeyboardID) {
            return
        }
        // 키보드는 살아 있어도 내장 버튼 서비스가 빠졌으면 Indigo로 보낸 소비자 페이지 키(Eject 등)는 닿지 않는다(버튼 서비스로 간다).
        if page != 0x07, buttonsViaHelper, dispatcher.isServiceMissing(SimHIDDispatcher.mainScreenButtonsID),
           try sendViaHelper(hold, page: page, usage: usage, down: down) {
            return
        }
        try session.sendHIDUsagePage(page, usage: usage, down: down)
    }

    public func key(_ usage: UInt32, down: Bool) throws {
        let deadline = InputDeadline.active
        try interactiveKeyQueue.sync {
            try InputDeadline.$active.withValue(deadline) { try self.postKeyOnQueue(usage, down: down) }
        }
    }

    private func postKeyOnQueue(_ usage: UInt32, down: Bool) throws {
        try post(.key(usage, down: down)) { controller, event in
            if case .key(let usage, let down) = event { try controller.deliverKey(usage, down: down) }
        }
    }

    private func deliverKey(_ usage: UInt32, down: Bool) throws {
        if down {
            if keyboardServiceIsMissing {
                do {
                    try dispatcher.send(page: 0x07, usage: usage, down: true, sender: SimHIDDispatcher.externalKeyboardID)
                    activeKeyRoutes[usage] = .helper
                    return
                } catch let error as SimHIDDispatcher.Unanswered {
                    activeKeyRoutes[usage] = .helper
                    throw error
                } catch {
                    // The helper did not accept the key. Indigo can still deliver it.
                }
            }
            try InputDeadline.active?.check()
            try session.sendKeyUsage(usage, down: true)
            activeKeyRoutes[usage] = .indigo
        } else {
            switch activeKeyRoutes[usage] {
            case .helper:
                do {
                    try dispatcher.send(page: 0x07, usage: usage, down: false, sender: SimHIDDispatcher.externalKeyboardID)
                } catch {
                    logFallback("a key", error)
                    try session.sendKeyUsage(usage, down: false)
                }
            case .indigo:
                try session.sendKeyUsage(usage, down: false)
            case nil:
                if keyboardServiceIsMissing,
                   (try? dispatcher.send(page: 0x07, usage: usage, down: false, sender: SimHIDDispatcher.externalKeyboardID)) != nil {
                    return
                }
                try session.sendKeyUsage(usage, down: false)
            }
            activeKeyRoutes[usage] = nil
        }
    }

    /// 키를 누른 채 body를 실행하고, body가 오류로 끝나도 뗀다.
    func holding(_ usage: UInt32, _ body: () throws -> Void = {}) throws {
        try key(usage, down: true)
        do {
            try body()
        } catch {
            try? key(usage, down: false)
            throw error
        }
        try key(usage, down: false)
    }

    /// 닫힌 뒤에는 false: MacKeyboardForwarder가 눌린 키로 기록하지 않는다.
    private func enqueueInteractiveKey(_ usage: UInt32, down: Bool) -> Bool {
        if isInputClosed { return false }
        interactiveKeyQueue.async { [weak self] in
            _ = try? self?.postKeyOnQueue(usage, down: down)
        }
        return true
    }

    /// Mac 키 이벤트(keyDown/keyUp/flagsChanged)를 수정 키 상태 추적·동기화와 함께 시뮬레이터로 전달한다.
    @discardableResult
    public func forwardMacKeyEvent(
        _ event: MacKeyEvent,
        ignoreCapsLock: Bool = false,
        claimOnKeyDown: () -> Bool = { true }
    ) -> Bool {
        macKeyboard.handle(event, ignoreCapsLock: ignoreCapsLock, claimOnKeyDown: claimOnKeyDown) { [weak self] usage, down in
            self?.enqueueInteractiveKey(usage, down: down) ?? false
        }
    }

    /// 마우스 이벤트나 비포커스 flagsChanged에서 더 이상 눌려 있지 않은 수정 키(Shift 등)만 즉시 해제한다.
    public func syncMacModifiers(rawModifierFlags: UInt) {
        macKeyboard.releaseStaleModifiers(rawModifierFlags: rawModifierFlags) { [weak self] usage, down in
            self?.enqueueInteractiveKey(usage, down: down) ?? false
        }
    }

    /// 포커스 이탈·창 전환·연결 종료 시 시뮬레이터에 눌린 채 전달돼 있던 모든 일반 키·수정 키를 즉시 해제한다.
    public func releaseAllForwardedKeys() {
        macKeyboard.releaseAll { [weak self] usage, down in
            self?.enqueueInteractiveKey(usage, down: down) ?? false
        }
        if buttonsViaHelper {
            // 연결을 끊으면서 부른 뒤 컨트롤러가 바로 사라져도 떼야 하므로 self를 붙잡아 둔다.
            interactiveKeyQueue.async { try? self.whileInputOpen { self.dispatcher.resetKeyboardKeys() } }
        }
    }

    /// 텍스트 입력. US 키보드로 칠 수 있는 글자는 키 이벤트로, 그 밖(한글 등)은 붙여넣기로 보낸다.
    /// 글자 입력. 입력 언어를 글자에 맞춰 바꾸고(영문·한글), 그 밖의 문자는 붙여넣는다. DeviceKeyboard.swift 참고.
    public func type(_ text: String, interval: Double = 0.02, mode: TextInputMode = .auto, cancel: CancellationFlag? = nil) throws {
        try typeText(text, interval: interval, mode: mode, cancel: cancel)
    }

    public func paste(_ text: String, cancel: CancellationFlag? = nil) throws {
        if cancel?.isCancelled == true { return }
        try command(["simctl", "pbcopy", udid], input: Data(text.utf8))
        GestureRunner.sleep(for: 0.2, cancel: cancel)
        warmUpRoute(keyboard: true, cancel: cancel)
        if cancel?.isCancelled == true { return }
        try holding(Keyboard.leftCommand) { try holding(0x19) } // V
    }

    /// 하드웨어 키보드를 뗀 뒤 화면 키보드가 바로 뜨게 하는 Shift. 평소 키와 달리 경로를 부르는 쪽이 정한다(setHardwareKeyboard).
    func softwareKeyboardShift(down: Bool, viaHelper: Bool) throws {
        try post(.key(Keyboard.leftShift, down: down)) { controller, event in
            guard case .key(let usage, let down) = event else { return }
            if viaHelper {
                do {
                    try controller.dispatcher.send(page: 0x07, usage: usage, down: down, sender: SimHIDDispatcher.externalKeyboardID)
                    return
                } catch {
                    if down { throw error }
                    controller.logFallback("Shift", error)
                }
            }
            try controller.session.sendKeyUsage(usage, down: down)
        }
    }

    // MARK: Crown, hinge, Vision, notifications, keyboard settings

    func turnCrown(_ delta: Double, dial: Bool) throws {
        try post(dial ? .dial(delta) : .crown(delta)) { controller, _ in
            if dial {
                try controller.session.sendDigitalDialDelta(delta)
            } else {
                try controller.session.sendDigitalCrownDelta(delta)
            }
        }
    }

    func dialPress(down: Bool) throws {
        try post(.dialPress(down: down)) { controller, event in
            if case .dialPress(let down) = event { try controller.session.sendDialPressDown(down) }
        }
    }

    /// 기기로 보냈으면 true. SpringBoard가 움직임을 마쳤다고 답할 때까지 기다린다.
    func postHinge(position: Double, duration: Double) throws -> Bool {
        try post(.hinge(position: position, duration: duration)) { controller, _ in
            try Self.sendingHinge?(duration)
            do {
                // 띄워 둔 도우미로 보낸다(새로 띄우면 1초 넘게 더 걸린다).
                try controller.dispatcher.hinge(position: position, duration: duration)
            } catch is CancellationError {
                throw CancellationError()
            } catch let rejected as SimHIDDispatcher.Rejected {
                throw GestureHubError(String(localized: "힌지를 움직이지 못했습니다: \(rejected.message)"))
            } catch let unanswered as SimHIDDispatcher.Unanswered {
                throw unanswered
            } catch {
                // 도우미를 띄우지 못했다. 입력 잠금을 잡고 있으므로 이 명령도 시한을 둔다.
                try InputDeadline.active?.check()
                try SimHelper.run(udid: controller.udid, ["hinge", String(format: "%.4f", position), String(format: "%.3f", duration)],
                                  gate: controller.gate, timeout: duration + 10)
            }
        }
    }

    func postVisionCamera(_ position: GHVisionVector, orientation: GHVisionQuaternion) throws {
        try post(.visionCamera) { controller, _ in
            try controller.session.sendVisionCameraPosition(position, orientation: orientation)
        }
    }

    /// 시선과 두 손을 보낸다. 닫을 때는 같은 자리에서 핀치만 놓는다.
    func postVisionHands(origin: GHVisionVector, direction: GHVisionVector, left: GHVisionHand, right: GHVisionHand) throws {
        try post(.visionHands(pinching: left.pinching.boolValue || right.pinching.boolValue)) { controller, event in
            var left = left, right = right
            if event == .visionHands(pinching: false) {
                left.pinching = false
                right.pinching = false
            }
            try controller.session.sendVisionGazeOrigin(origin, direction: direction, leftHand: left, rightHand: right)
        }
    }

    /// 기기 안에 다윈 알림을 보낸다.
    package func postNotification(_ name: String) throws {
        try post(.notification(name)) { controller, _ in try controller.session.postDarwinNotification(name) }
    }

    /// 키보드 연결·입력 언어를 바꾼다. 기기로 보냈으면 true.
    @discardableResult
    func postKeyboardSetting(_ change: @escaping (GHDeviceSession) throws -> Void) throws -> Bool {
        try post(.keyboardSetting) { controller, _ in try change(controller.session) }
    }

    // MARK: Device actions (simctl / devicectl)

    /// 기기 방향을 바꾼다. 접는 기기는 vendor 방향 컨트롤로, 그 밖은 devicectl로 보낸다(setDeviceOrientation).
    public func setOrientation(_ orientation: DeviceOrientation, cancel: CancellationFlag? = nil) throws {
        try setDeviceOrientation(orientation, cancel: cancel)
    }

    /// `devicectl device orientation set`을 그대로 부른다. 접는 기기에서는 무시되므로 setOrientation을 쓴다.
    public func setDevicectlOrientation(_ orientation: DeviceOrientation) throws {
        try command(["devicectl", "device", "orientation", "set", "--device", udid, orientation.rawValue, "--quiet"])
    }

    public func shake() throws {
        try command(["simctl", "notify_post", udid, "com.apple.UIKit.SimulatorShake"])
    }

    public func setAppearance(dark: Bool) throws {
        try command(["simctl", "ui", udid, "appearance", dark ? "dark" : "light"])
    }

    public func openURL(_ url: String) throws {
        try command(["simctl", "openurl", udid, url])
    }

    public func launch(bundleID: String) throws {
        try command(["simctl", "launch", udid, bundleID])
    }

    /// path: 시뮬레이터용 .app 또는 .ipa.
    public func install(appPath path: String) throws {
        try command(["simctl", "install", udid, path])
    }

    public func terminate(bundleID: String) throws {
        try command(["simctl", "terminate", udid, bundleID])
    }

    public func setLocation(latitude: Double, longitude: Double) throws {
        try command(["simctl", "location", udid, "set", String(format: "%.6f,%.6f", latitude, longitude)])
    }

    /// payload: APNs JSON(예: {"aps":{"alert":"안녕"}}).
    public func push(bundleID: String, payload: String) throws {
        try command(["simctl", "push", udid, bundleID, "-"], input: Data(payload.utf8))
    }

    /// service: photos, camera, microphone, location, contacts, calendar 등(simctl privacy 값).
    public func privacy(grant: Bool, service: String, bundleID: String) throws {
        try command(["simctl", "privacy", udid, grant ? "grant" : "revoke", service, bundleID])
    }

    /// 스크린샷 비교가 시계·배터리 때문에 흔들리지 않게 상태바를 고정한다.
    public func overrideStatusBar(_ on: Bool) throws {
        if on {
            try command(["simctl", "status_bar", udid, "override", "--time", "9:41",
                                              "--batteryState", "charged", "--batteryLevel", "100",
                                              "--cellularMode", "active", "--cellularBars", "4", "--wifiBars", "3"])
        } else {
            try command(["simctl", "status_bar", udid, "clear"])
        }
    }

    // MARK: Screen

    public func copySurface() -> IOSurfaceRef? {
        session.copyFramebufferSurface()
    }

    public func screenshotPNG() throws -> Data {
        guard let surface = copySurface() else { throw GestureHubError(String(localized: "화면 프레임버퍼를 읽지 못했습니다")) }
        guard let image = SurfaceImage.cgImage(from: surface) else { throw GestureHubError(String(localized: "이미지로 바꾸지 못했습니다")) }
        return try SurfaceImage.png(image)
    }

    /// 화면을 JPEG로. maxSide가 nil이면 1배(포인트 크기)로 줄이고, 주면 긴 변을 그 픽셀 이하로 줄인다.
    public func screenshotJPEG(quality: Double = 0.72, maxSide: Int? = nil) throws -> (data: Data, width: Int, height: Int) {
        guard let surface = copySurface() else { throw GestureHubError(String(localized: "화면 프레임버퍼를 읽지 못했습니다")) }
        guard let full = SurfaceImage.cgImage(from: surface) else { throw GestureHubError(String(localized: "이미지로 바꾸지 못했습니다")) }
        let side = maxSide ?? Int(max(pointSize.width, pointSize.height).rounded())
        let image = SurfaceImage.resized(full, maxSide: side)
        return (try SurfaceImage.jpeg(image, quality: quality), image.width, image.height)
    }
}
