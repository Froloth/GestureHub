import Foundation
import CoreGraphics
import IOSurface
import SimBridge

public struct GestureHubError: LocalizedError, Sendable {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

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

/// 시뮬레이터 목록과 세션을 여는 진입점.
public final class SimulatorHub: @unchecked Sendable {
    public let service: GHSimulatorService

    public init(developerDir: String? = nil) throws {
        self.service = try GHSimulatorService(developerDir: developerDir)
    }

    public var developerDir: String { service.developerDir }

    public func devices() -> [GHSimDeviceInfo] { service.devices() }

    public func bootedDevices() -> [GHSimDeviceInfo] { devices().filter(\.isBooted) }

    public func isBooted(udid: String) -> Bool { service.isDeviceBooted(udid) }

    public func controller(udid: String) throws -> DeviceController {
        let session = try service.session(forUDID: udid)
        return DeviceController(session: session, developerDir: service.developerDir)
    }
}

/// 부팅된 시뮬레이터 하나에 입력을 보내는 객체. HID 전송은 내부 직렬 큐에서 순서대로 처리한다.
public final class DeviceController: @unchecked Sendable {
    public let session: GHDeviceSession
    public let developerDir: String
    public var udid: String { session.udid }
    public var name: String { session.name }

    private let lock = NSLock()
    private var activeFingers = 0
    /// 지금 닿아 있는 손가락을 도우미로 보내는 중이면 그 화면 UUID, Indigo로 보내는 중이면 "", 닿은 손가락이 없으면 nil.
    private var helperTouchRoute: String?
    /// 접는 기기에서 마지막으로 보낸 힌지 위치(0~1). 모르면 nil.
    public internal(set) var hingePosition: Double?

    /// Mac 하드웨어 키보드 입력을 시뮬레이터로 전달할 때 눌린 키·수정 키(Shift/Option/Control) 상태를 관리한다.
    public let macKeyboard = MacKeyboardForwarder()
    private enum KeyRoute { case helper, indigo }
    /// 키 전송(keyDown/keyUp/flagsChanged 및 코드 입력)을 순서대로 직렬화하고 down과 up이 항상 같은 경로로 가도록 고정한다.
    private let interactiveKeyQueue = DispatchQueue(label: "gesturehub.interactive-key", qos: .userInteractive)
    private var activeKeyRoutes: [UInt32: KeyRoute] = [:]

    /// 하드웨어 버튼을 시뮬레이터 안 도우미로 backboardd에 직접 넣는 기기인지(iPhone·iPad). SimHIDDispatcher 참고.
    /// GESTUREHUB_INDIGO_BUTTONS=1이면 예전처럼 Indigo 메시지로 보낸다(비교·진단용).
    let buttonsViaHelper: Bool

    init(session: GHDeviceSession, developerDir: String) {
        self.session = session
        self.developerDir = developerDir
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

    // MARK: Touch

    public func send(_ sample: TouchSample) throws {
        let phase: GHTouchPhase
        switch sample.phase {
        case .began: phase = .began
        case .moved: phase = .moved
        case .ended: phase = .ended
        }
        if try sendTouchViaHelperIfNeeded(sample) {
            lock.lock()
            activeFingers = sample.phase == .ended ? 0 : sample.points.count
            lock.unlock()
            return
        }
        let values = sample.points.map { NSValue(point: $0.clamped.cgPoint) }
        try session.sendTouches(values, phase: phase, edge: sample.edge.map(Self.bridgeEdge) ?? .none)
        lock.lock()
        activeFingers = sample.phase == .ended ? 0 : sample.points.count
        lock.unlock()
    }

    /// 그 화면의 SimulatorHID 터치 서비스가 backboardd에서 빠졌으면(DeviceHub가 dtuhidd를 켠 뒤) 도우미의 가상 터치 서비스로 보낸다.
    /// 빠진 상태에서 Indigo 터치를 보내면 SimulatorHID가 서비스를 다시 붙였다가 곧바로 지워져 그 뒤로 터치가 닿지 않는다.
    private func sendTouchViaHelperIfNeeded(_ sample: TouchSample) throws -> Bool {
        guard buttonsViaHelper else { return false }
        // 경로는 손가락이 닿을 때 정하고 뗄 때까지 유지한다(제스처 중간에 바뀌면 backboardd가 이어지는 이동을 버린다).
        lock.lock()
        var route = helperTouchRoute
        lock.unlock()
        if route == nil || sample.phase == .began {
            // GESTUREHUB_HELPER_TOUCH=1: 내장 터치 서비스가 살아 있어도 도우미로 보낸다(이 경로를 시험할 때).
            let forced = ProcessInfo.processInfo.environment["GESTUREHUB_HELPER_TOUCH"] == "1"
            if let uuid = session.currentDisplayUniqueID(), !uuid.isEmpty,
               forced || SimHIDDispatcher.shared(udid: udid).isDigitizerMissing(displayUUID: uuid) {
                route = uuid
            } else {
                route = ""
            }
        }
        lock.lock()
        helperTouchRoute = sample.phase == .ended ? nil : route
        lock.unlock()
        guard let uuid = route, !uuid.isEmpty else { return false }
        let dispatcher = SimHIDDispatcher.shared(udid: udid)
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
        } catch {
            return false
        }
    }

    /// 실행이 중간에 멈췄을 때 닿아 있던 손가락을 떼어 화면이 눌린 채로 남지 않게 한다.
    public func releaseIfNeeded(at points: [NPoint]) {
        lock.lock()
        let active = activeFingers
        lock.unlock()
        guard active > 0 else { return }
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

    public func press(_ button: HardwareButton, hold: Double = 0.1) throws {
        try buttonEvent(button, down: true)
        Thread.sleep(forTimeInterval: max(0.05, hold))
        try buttonEvent(button, down: false)
    }

    public func buttonEvent(_ button: HardwareButton, down: Bool) throws {
        if buttonsViaHelper {
            let usage = button.consumerUsage
            if (try? SimHIDDispatcher.shared(udid: udid).send(page: 0x0C, usage: usage, down: down)) != nil { return }
        }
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

    /// 시뮬레이터의 하드웨어 키보드 서비스가 backboardd에서 빠졌는지(DeviceHub가 dtuhidd를 켠 뒤 생긴다).
    /// 빠졌으면 Indigo 키는 닿지 않으니 도우미로 넣어야 한다. SimHIDDispatcher 참고.
    public var keyboardNeedsHelper: Bool {
        buttonsViaHelper && SimHIDDispatcher.shared(udid: udid).isServiceMissing(SimHIDDispatcher.externalKeyboardID)
    }

    /// keyboardNeedsHelper와 같지만 기다리지 않는다(앱 메인 스레드의 Mac 키 입력용. 지난 결과를 쓰고 뒤에서 새로 고친다).
    public var keyboardNeedsHelperNow: Bool {
        buttonsViaHelper && SimHIDDispatcher.shared(udid: udid).isServiceMissing(SimHIDDispatcher.externalKeyboardID, wait: false)
    }

    /// 하드웨어 버튼 도우미를 미리 띄운다. 기기에 연결한 직후 백그라운드에서 부른다.
    public func prepareHardwareButtons() {
        if buttonsViaHelper { SimHIDDispatcher.shared(udid: udid).prepare() }
    }

    /// 아직 키보드 서비스 고장을 모르는 동안 주기적으로 백그라운드 상태를 갱신한다(DeviceHub가 나중에 켜진 경우 감지).
    public func refreshKeyboardHelperStatusIfNeeded() {
        if buttonsViaHelper { SimHIDDispatcher.shared(udid: udid).refreshServiceStatusIfNeeded() }
    }

    /// HID usage 하나를 누르거나 뗀다. iPhone·iPad는 도우미로 backboardd에 직접 넣고, 안 되면 Indigo로 보낸다.
    public func hidUsage(page: UInt32, usage: UInt32, down: Bool) throws {
        if buttonsViaHelper, (try? SimHIDDispatcher.shared(udid: udid).send(page: page, usage: usage, down: down)) != nil { return }
        try session.sendHIDUsagePage(page, usage: usage, down: down)
    }

    /// 키보드에 있는 키(Eject 등 소비자 페이지 포함)를 누르거나 뗀다. 키보드 키와 같은 경로로 간다:
    /// 하드웨어 키보드 서비스가 살아 있으면 Indigo로, 빠졌으면 도우미가 그 키보드에서 온 이벤트로 넣는다.
    /// (내장 버튼에서 온 것처럼 넣으면 그 뒤 Caps Lock 언어 전환이 자주 대문자 고정으로 받아들여졌다.)
    public func keyboardUsage(page: UInt32, usage: UInt32, down: Bool) throws {
        if keyboardNeedsHelper,
           (try? SimHIDDispatcher.shared(udid: udid).send(page: page, usage: usage, down: down, sender: SimHIDDispatcher.externalKeyboardID)) != nil {
            return
        }
        // 키보드는 살아 있어도 내장 버튼 서비스가 빠졌으면 Indigo로 보낸 소비자 페이지 키(Eject 등)는 닿지 않는다(버튼 서비스로 간다).
        if page != 0x07, buttonsViaHelper,
           SimHIDDispatcher.shared(udid: udid).isServiceMissing(SimHIDDispatcher.mainScreenButtonsID),
           (try? SimHIDDispatcher.shared(udid: udid).send(page: page, usage: usage, down: down)) != nil {
            return
        }
        try session.sendHIDUsagePage(page, usage: usage, down: down)
    }

    public func key(_ usage: UInt32, down: Bool) throws {
        try interactiveKeyQueue.sync {
            try self.deliverKeyOnQueue(usage, down: down)
        }
    }

    private func deliverKeyOnQueue(_ usage: UInt32, down: Bool) throws {
        if down {
            if keyboardNeedsHelper,
               (try? SimHIDDispatcher.shared(udid: udid).send(page: 0x07, usage: usage, down: true, sender: SimHIDDispatcher.externalKeyboardID)) != nil {
                activeKeyRoutes[usage] = .helper
                return
            }
            try session.sendKeyUsage(usage, down: true)
            activeKeyRoutes[usage] = .indigo
        } else {
            switch activeKeyRoutes.removeValue(forKey: usage) {
            case .helper:
                try SimHIDDispatcher.shared(udid: udid).send(page: 0x07, usage: usage, down: false, sender: SimHIDDispatcher.externalKeyboardID)
            case .indigo:
                try session.sendKeyUsage(usage, down: false)
            case nil:
                if keyboardNeedsHelper,
                   (try? SimHIDDispatcher.shared(udid: udid).send(page: 0x07, usage: usage, down: false, sender: SimHIDDispatcher.externalKeyboardID)) != nil {
                    return
                }
                try session.sendKeyUsage(usage, down: false)
            }
        }
    }

    private func enqueueInteractiveKey(_ usage: UInt32, down: Bool) -> Bool {
        interactiveKeyQueue.async { [weak self] in
            _ = try? self?.deliverKeyOnQueue(usage, down: down)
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
            let udid = self.udid
            interactiveKeyQueue.async {
                SimHIDDispatcher.shared(udid: udid).resetKeyboardKeys()
            }
        }
    }

    /// 텍스트 입력. US 키보드로 칠 수 있는 글자는 키 이벤트로, 그 밖(한글 등)은 붙여넣기로 보낸다.
    /// 글자 입력. 입력 언어를 글자에 맞춰 바꾸고(영문·한글), 그 밖의 문자는 붙여넣는다. DeviceKeyboard.swift 참고.
    public func type(_ text: String, interval: Double = 0.02, mode: TextInputMode = .auto) throws {
        try typeText(text, interval: interval, mode: mode)
    }

    public func paste(_ text: String) throws {
        try Shell.run("/usr/bin/xcrun", ["simctl", "pbcopy", udid], input: Data(text.utf8))
        Thread.sleep(forTimeInterval: 0.2)
        try key(Keyboard.leftCommand, down: true)
        try key(0x19, down: true) // V
        try key(0x19, down: false)
        try key(Keyboard.leftCommand, down: false)
    }

    // MARK: Device actions (simctl / devicectl)

    /// 기기 방향을 바꾼다. 접는 기기는 vendor 방향 컨트롤로, 그 밖은 devicectl로 보낸다(setDeviceOrientation).
    public func setOrientation(_ orientation: DeviceOrientation) throws {
        try setDeviceOrientation(orientation)
    }

    /// `devicectl device orientation set`을 그대로 부른다. 접는 기기에서는 무시되므로 setOrientation을 쓴다.
    public func setDevicectlOrientation(_ orientation: DeviceOrientation) throws {
        try Shell.run("/usr/bin/xcrun", ["devicectl", "device", "orientation", "set", "--device", udid, orientation.rawValue, "--quiet"])
    }

    public func shake() throws {
        try Shell.run("/usr/bin/xcrun", ["simctl", "notify_post", udid, "com.apple.UIKit.SimulatorShake"])
    }

    public func setAppearance(dark: Bool) throws {
        try Shell.run("/usr/bin/xcrun", ["simctl", "ui", udid, "appearance", dark ? "dark" : "light"])
    }

    public func openURL(_ url: String) throws {
        try Shell.run("/usr/bin/xcrun", ["simctl", "openurl", udid, url])
    }

    public func launch(bundleID: String) throws {
        try Shell.run("/usr/bin/xcrun", ["simctl", "launch", udid, bundleID])
    }

    public func terminate(bundleID: String) throws {
        try Shell.run("/usr/bin/xcrun", ["simctl", "terminate", udid, bundleID])
    }

    public func setLocation(latitude: Double, longitude: Double) throws {
        try Shell.run("/usr/bin/xcrun", ["simctl", "location", udid, "set", String(format: "%.6f,%.6f", latitude, longitude)])
    }

    /// payload: APNs JSON(예: {"aps":{"alert":"안녕"}}).
    public func push(bundleID: String, payload: String) throws {
        try Shell.run("/usr/bin/xcrun", ["simctl", "push", udid, bundleID, "-"], input: Data(payload.utf8))
    }

    /// service: photos, camera, microphone, location, contacts, calendar 등(simctl privacy 값).
    public func privacy(grant: Bool, service: String, bundleID: String) throws {
        try Shell.run("/usr/bin/xcrun", ["simctl", "privacy", udid, grant ? "grant" : "revoke", service, bundleID])
    }

    /// 스크린샷 비교가 시계·배터리 때문에 흔들리지 않게 상태바를 고정한다.
    public func overrideStatusBar(_ on: Bool) throws {
        if on {
            try Shell.run("/usr/bin/xcrun", ["simctl", "status_bar", udid, "override", "--time", "9:41",
                                              "--batteryState", "charged", "--batteryLevel", "100",
                                              "--cellularMode", "active", "--cellularBars", "4", "--wifiBars", "3"])
        } else {
            try Shell.run("/usr/bin/xcrun", ["simctl", "status_bar", udid, "clear"])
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

/// 외부 명령 실행 도우미.
public enum Shell {
    /// simctl 실행 파일 경로. xcrun을 거치지 않으면 호출마다 조금 빨라진다.
    public static let simctl: String = {
        let resolved = (try? run("/usr/bin/xcrun", ["-f", "simctl"]))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return FileManager.default.isExecutableFile(atPath: resolved) ? resolved : "/Applications/Xcode.app/Contents/Developer/usr/bin/simctl"
    }()

    /// `timeout`(초)이 지나도 끝나지 않으면 SIGTERM, 2초 뒤 SIGKILL로 끝내고 `ShellTimeout`을 던진다.
    @discardableResult
    public static func run(_ path: String, _ args: [String], input: Data? = nil, timeout: Double? = nil) throws -> String {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: path)
        task.arguments = args
        // simctl pbcopy·pbpaste 등은 로캘이 없으면 글자를 Mac Roman으로 읽어 한글·이모지가 깨진다.
        var env = ProcessInfo.processInfo.environment
        env["LANG"] = "en_US.UTF-8"
        env["LC_ALL"] = "en_US.UTF-8"
        task.environment = env
        let out = Pipe()
        let err = Pipe()
        task.standardOutput = out
        task.standardError = err
        let inPipe = input.map { _ in Pipe() }
        if let inPipe { task.standardInput = inPipe }
        try task.run()
        if let input, let inPipe {
            inPipe.fileHandleForWriting.write(input)
            try? inPipe.fileHandleForWriting.close()
        }
        // 두 파이프를 따로 읽는다. 한쪽 버퍼가 차서 자식이 멈추는 일을 막는다.
        let outBox = ShellBox(), errBox = ShellBox(), reads = DispatchGroup()
        for (pipe, box) in [(out, outBox), (err, errBox)] {
            DispatchQueue.global(qos: .userInitiated).async(group: reads) { box.data = pipe.fileHandleForReading.readDataToEndOfFile() }
        }
        if let timeout, reads.wait(timeout: .now() + max(0, timeout)) == .timedOut {
            // 손자 프로세스가 파이프를 쥐고 있을 수 있으므로 읽기 완료는 기다리지 않는다.
            terminate(task, grace: 2)
            throw ShellTimeout(command: ([path] + args).joined(separator: " "), seconds: timeout)
        }
        reads.wait()
        task.waitUntilExit()
        let outData = outBox.data, errData = errBox.data
        let output = String(decoding: outData, as: UTF8.self)
        guard task.terminationStatus == 0 else {
            let message = String(decoding: errData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw GestureHubError(String(localized: "\(([path] + args).joined(separator: " ")) 실패: \(message.isEmpty ? output : message)"))
        }
        return output
    }

    /// SIGTERM을 보내고 `grace`초 안에 끝나지 않으면 SIGKILL을 보낸다. 끝없이 기다리지 않는다.
    public static func terminate(_ process: Process, grace: Double) {
        guard process.isRunning else { return }
        process.terminate()
        let end = Date().addingTimeInterval(grace)
        while process.isRunning && Date() < end { Thread.sleep(forTimeInterval: 0.05) }
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        let killed = Date().addingTimeInterval(1)
        while process.isRunning && Date() < killed { Thread.sleep(forTimeInterval: 0.02) }
    }
}

/// `Shell.run`이 시한 안에 끝나지 않았다.
public struct ShellTimeout: LocalizedError, Equatable, Sendable {
    public let command: String
    public let seconds: Double
    public var errorDescription: String? { "\(command.prefix(200)) did not finish within \(Int(seconds.rounded())) seconds and was stopped." }
}

private final class ShellBox: @unchecked Sendable { var data = Data() }
