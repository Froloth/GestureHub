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
        case .home: return "홈"
        case .lock: return "잠금(전원)"
        case .side: return "측면"
        case .siri: return "Siri"
        case .volumeUp: return "볼륨 +"
        case .volumeDown: return "볼륨 -"
        case .applePay: return "Apple Pay"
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
        case .portrait: return "세로"
        case .landscapeLeft: return "가로(왼쪽)"
        case .landscapeRight: return "가로(오른쪽)"
        case .portraitUpsideDown: return "세로(뒤집힘)"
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
    /// 접는 기기에서 마지막으로 보낸 힌지 위치(0~1). 모르면 nil.
    public internal(set) var hingePosition: Double?

    init(session: GHDeviceSession, developerDir: String) {
        self.session = session
        self.developerDir = developerDir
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
        let values = sample.points.map { NSValue(point: $0.clamped.cgPoint) }
        try session.sendTouches(values, phase: phase, edge: sample.edge.map(Self.bridgeEdge) ?? .none)
        lock.lock()
        activeFingers = sample.phase == .ended ? 0 : sample.points.count
        lock.unlock()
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

    public func key(_ usage: UInt32, down: Bool) throws {
        try session.sendKeyUsage(usage, down: down)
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

    public func setOrientation(_ orientation: DeviceOrientation) throws {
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
        guard let surface = copySurface() else { throw GestureHubError("화면 프레임버퍼를 읽지 못했습니다") }
        guard let image = SurfaceImage.cgImage(from: surface) else { throw GestureHubError("이미지로 바꾸지 못했습니다") }
        return try SurfaceImage.png(image)
    }
}

/// 외부 명령 실행 도우미.
public enum Shell {
    /// simctl 실행 파일 경로. xcrun을 거치지 않으면 호출마다 조금 빨라진다.
    public static let simctl: String = {
        let resolved = (try? run("/usr/bin/xcrun", ["-f", "simctl"]))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return FileManager.default.isExecutableFile(atPath: resolved) ? resolved : "/Applications/Xcode.app/Contents/Developer/usr/bin/simctl"
    }()

    @discardableResult
    public static func run(_ path: String, _ args: [String], input: Data? = nil) throws -> String {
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
        let outData = out.fileHandleForReading.readDataToEndOfFile()
        let errData = err.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        let output = String(decoding: outData, as: UTF8.self)
        guard task.terminationStatus == 0 else {
            let message = String(decoding: errData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw GestureHubError("\(([path] + args).joined(separator: " ")) 실패: \(message.isEmpty ? output : message)")
        }
        return output
    }
}
