import CoreGraphics
import Darwin
import Foundation
import GestureCore
import XPC

// 실기기(iPhone·iPad·Apple Watch) 제어.
// - 목록·잠금 상태·화면 정보·단일 프레임 스크린샷은 `xcrun devicectl`로 읽는다.
// - 터치·버튼·키 입력은 CoreDevice를 실행 중에 dlopen해서 RemoteXPC HID 기능 연결로 보낸다.
//   Package.swift에 링크 옵션을 더하지 않으며, 심볼이 다르면 입력만 끄고 이유를 돌려준다.
// - Xcode Device Hub 화면 보기는 지원하지 않는다(avconferenced가 카메라 버퍼를 가린다).

// MARK: - Model

public enum PhysicalDevicePlatform: String, Codable, CaseIterable, Sendable {
    case iPhone, iPad, appleWatch

    public var osName: String {
        switch self {
        case .iPhone: return "iOS"
        case .iPad: return "iPadOS"
        case .appleWatch: return "watchOS"
        }
    }
}

public struct PhysicalDeviceInfo: Codable, Hashable, Sendable, Identifiable {
    public var identifier: UUID
    public var name: String
    public var platform: PhysicalDevicePlatform
    public var model: String?
    public var osVersion: String?
    /// devicectl transportType: `wired`, `localNetwork` …
    public var transport: String?
    public var connectionState: String?
    public var pairingState: String?
    public var tunnelState: String?
    /// xcodebuild `-destination id=` 값.
    public var hardwareUDID: String?

    public init(identifier: UUID, name: String, platform: PhysicalDevicePlatform, model: String? = nil,
                osVersion: String? = nil, transport: String? = nil, connectionState: String? = nil,
                pairingState: String? = nil, tunnelState: String? = nil, hardwareUDID: String? = nil) {
        self.identifier = identifier
        self.name = name
        self.platform = platform
        self.model = model
        self.osVersion = osVersion
        self.transport = transport
        self.connectionState = connectionState
        self.pairingState = pairingState
        self.tunnelState = tunnelState
        self.hardwareUDID = hardwareUDID
    }

    public var id: UUID { identifier }
    public var isIPad: Bool { platform == .iPad }
    public var isAppleWatch: Bool { platform == .appleWatch }
    public var isWired: Bool { transport == "wired" }
    public var transportName: String {
        switch transport {
        case "wired": return "USB"
        case "localNetwork": return "network"
        case let other?: return other
        case nil: return "unknown transport"
        }
    }

    /// 연결 문제를 사람이 읽을 문장으로 돌려준다. 문제가 없으면 nil.
    public var connectionProblem: String? {
        if let p = pairingState, p != "paired" {
            return isAppleWatch
                ? "pair the companion iPhone in Xcode (Window > Devices and Simulators), then trust this Mac on the Apple Watch"
                : "the device is not paired with this Mac (\(p)). Connect it with a USB cable, unlock it and tap Trust, then retry"
        }
        if connectionState?.lowercased() == "connected" || tunnelState == "connected" { return nil }
        // 네트워크로 페어링된 기기는 devicectl 호출이 터널을 올린다.
        if let t = transport, t != "wired", pairingState == "paired" { return nil }
        return "\(connectionState ?? tunnelState ?? "unknown state"). Connect it with a USB cable, or keep it unlocked "
            + "with Wi-Fi on the same network as this Mac (paired before over USB), then retry"
    }
}

public enum PhysicalDeviceError: LocalizedError, Equatable, Sendable {
    /// 기기에 닿지 못했을 때 사람에게 확인시킬 것.
    public static let reachabilityAdvice = "Check that the device is on and unlocked, connected by USB (or on the same Wi-Fi after USB pairing), "
        + "trusts this Mac, and shows as connected in `xcrun devicectl list devices`; reconnect the cable or restart the device if not, then retry."
    case identifierRequired(String)
    case noSuchDevice(String)
    case notAllowed(UUID)
    case unavailable(String)
    /// 시한 안에 기기에 닿지 못했다(멈춘 devicectl, 응답 없는 터널 등).
    case unreachable(String)
    /// devicectl이 기기에 묻기 전에 끝났다(인자 오류 등). 다시 물어도 같으므로 기다리지 않는다.
    case invocationFailed(String)
    case locked
    case lockStateUnknown
    case lockedBeforeSend
    case platformRefused(String)
    case orientationRefused(String)
    case invalidArgument(String)
    case coreDeviceUnavailable(String)
    case connectionRefused(String)
    case commandFailed(String)
    /// This connection has not selected a device.
    case nothingSelected
    /// The caller asked for a device with an approval, and there is none.
    case notApproved(UUID)
    /// A person revoked the approval of this device. It stays so until a person approves the device again.
    case approvalRevoked(UUID)
    /// The time that this connection set for its work is over. The approval of the device is still there.
    case workTimeEnded(UUID, Date)
    /// Another connection is writing to the device.
    case busy(String)
    /// The call took too long after it may have sent something.
    case unconfirmed(String)

    /// The name of the error in the contract for programs (docs/INTEGRATION.md). Never rename one.
    package var code: String {
        switch self {
        case .identifierRequired, .invalidArgument: "invalid_arguments"
        case .noSuchDevice: "no_such_device"
        case .notAllowed, .nothingSelected: "not_allowed"
        case .notApproved: "not_approved"
        case .approvalRevoked: "approval_revoked"
        case .workTimeEnded: "work_time_ended"
        case .unavailable: "unavailable"
        case .unreachable: "unreachable"
        case .locked, .lockedBeforeSend: "locked"
        case .lockStateUnknown: "lock_state_unknown"
        case .platformRefused: "unsupported"
        case .orientationRefused: "wrong_orientation"
        case .connectionRefused: "connection_refused"
        case .busy: "busy"
        case .unconfirmed: "unconfirmed"
        case .invocationFailed, .coreDeviceUnavailable, .commandFailed: "failed"
        }
    }

    public var errorDescription: String? {
        switch self {
        case .identifierRequired(let raw):
            return "Use a physical device identifier (UUID), never its name (got \"\(raw.prefix(80))\"). List devices, then allow that identifier."
        case .noSuchDevice(let id): return "No such physical device: \(id)."
        case .notAllowed(let id): return "Device \(id.uuidString) is not allowed in this session. On MCP use physical allow first. On the command line give the UUID directly."
        case .unavailable(let d): return "Device not connected or unavailable: \(d)."
        case .unreachable(let d), .unconfirmed(let d): return "Device not reachable: \(d). \(Self.reachabilityAdvice)"
        case .invocationFailed(let d): return "GestureHub could not run devicectl: \(d). Check the selected Xcode (xcode-select -p)."
        case .locked: return "Device is locked or requires a passcode. Unlock it yourself and retry; GestureHub never enters a passcode."
        case .lockStateUnknown: return "Cannot read the device lock state; input refused."
        case .lockedBeforeSend: return "Device became locked before the input was sent; nothing was sent. Unlock it yourself and retry."
        case .platformRefused(let d): return d
        case .orientationRefused(let d): return d
        case .invalidArgument(let d): return d
        case .coreDeviceUnavailable(let d): return "CoreDevice input is unavailable on this Mac: \(d)"
        case .connectionRefused(let d): return "Device connection refused: \(d)"
        case .commandFailed(let d), .busy(let d): return d
        case .nothingSelected: return "No allowed device: physical allow(device UUID) first."
        case .notApproved(let id):
            return "Nobody has approved device \(id.uuidString). Nothing was selected or saved. The person must choose it first."
        case .approvalRevoked(let id):
            return "The approval of device \(id.uuidString) was revoked. Nothing was selected, started or saved. A person must allow it again, "
                + "for example in the menu bar menu of GestureHub.app. "
                + "Only when the person asked for that in this conversation, call physical allow with undo_revoke:true "
                + "(not on the lists of --areas and --legacy-tools), or in a terminal gesturectl physical xctest_start with --undo-revoke."
        case .workTimeEnded(let id, let end):
            return "The time that this connection set for its work on device \(id.uuidString) ended at \(end.formatted(.iso8601)). "
                + "Nothing was started or sent. When the work takes longer, call physical allow again with a new ttl_seconds "
                + "(on the lists of --areas without it) and go on. Nobody has to approve the device again."
        }
    }
}

// MARK: - Actions

public enum PhysicalButton: String, Codable, CaseIterable, Sendable {
    case home, lock, side, volumeUp, volumeDown

    public var usagePage: UInt64 { 0x0C }
    public var usage: UInt64 {
        switch self {
        case .home: return 0x40
        case .lock, .side: return 0x30
        case .volumeUp: return 0xE9
        case .volumeDown: return 0xEA
        }
    }
    /// 현장 검증: Home은 button 기능으로 보내면 무시되고 digitizer 기능으로 보내야 동작한다.
    public var featureIdentifier: String { self == .home ? PhysicalHIDFeature.digitizer : PhysicalHIDFeature.button }
}

public enum PhysicalHIDFeature {
    public static let digitizer = "com.apple.coredevice.feature.remote.hid.digitizer"
    public static let button = "com.apple.coredevice.feature.remote.hid.button"
}

public enum PhysicalInputAction: Hashable, Sendable {
    case screenshot, tap, swipe, key, type
    case button(PhysicalButton)

    public var isInput: Bool { self != .screenshot }
    public var name: String {
        switch self {
        case .screenshot: return "screenshot"
        case .tap: return "tap"
        case .swipe: return "swipe"
        case .key: return "key"
        case .type: return "type"
        case .button(let b): return "button \(b.rawValue)"
        }
    }
    var featureIdentifier: String {
        if case .button(let b) = self { return b.featureIdentifier }
        return PhysicalHIDFeature.digitizer
    }
}

// MARK: - Orientation

/// 책상에 눕힌 기기(faceUp·faceDown)는 UI가 마지막으로 세워져 있던 방향을 유지한다.
/// CoreDevice가 `currentDeviceNonFlatOrientation`을 주면 그것을, 없으면 기억한 값을 쓴다.
public struct PhysicalOrientationTracker: Hashable, Sendable {
    public private(set) var lastNonFlat: String?

    public init(lastNonFlat: String? = nil) { self.lastNonFlat = lastNonFlat }

    public static func isFlat(_ orientation: String) -> Bool { orientation == "faceUp" || orientation == "faceDown" }
    private static func usable(_ o: String?) -> String? {
        guard let o, !o.isEmpty, o != "unknown", !isFlat(o) else { return nil }
        return o
    }

    /// 보고된 방향을 UI 방향으로 바꾼다. 보고가 없으면 nil(Apple Watch).
    public mutating func resolve(current: String?, currentNonFlat: String?) -> String? {
        guard let current else { return nil }
        if let upright = Self.usable(current) {
            lastNonFlat = upright
            return upright
        }
        if Self.isFlat(current) {
            if let reported = Self.usable(currentNonFlat) { lastNonFlat = reported }
            return lastNonFlat ?? current
        }
        return current
    }
}

public struct PhysicalDisplayState: Hashable, Sendable {
    public var nativePixels: CGSize?
    public var pointScale: Double?
    /// 디스플레이 회전(`rot0` …).
    public var rotation: String?
    /// CoreDevice가 보고한 기기 방향.
    public var reportedOrientation: String?
    /// faceUp·faceDown을 마지막 세운 방향으로 바꾼 값.
    public var orientation: String?

    public init(nativePixels: CGSize? = nil, pointScale: Double? = nil, rotation: String? = nil,
                reportedOrientation: String? = nil, orientation: String? = nil) {
        self.nativePixels = nativePixels
        self.pointScale = pointScale
        self.rotation = rotation
        self.reportedOrientation = reportedOrientation
        self.orientation = orientation
    }

    /// 세로 화면의 포인트 크기. 가로·알 수 없는 회전이면 nil.
    public var portraitPoints: CGSize? {
        guard let px = nativePixels, let scale = pointScale, scale.isFinite, scale > 0,
              px.width > 0, px.height > px.width, rotation == "rot0" else { return nil }
        return CGSize(width: px.width / scale, height: px.height / scale)
    }
}

// MARK: - Policy

public enum PhysicalDevicePlatformPolicy {
    public static let watchActions: Set<String> = ["screenshot", "tap", "swipe"]

    /// 플랫폼과 방향 규칙. 잠금·허용 검사는 `PhysicalDeviceGuard`가 맡는다.
    public static func check(_ action: PhysicalInputAction, on device: PhysicalDeviceInfo, orientation: String?) throws {
        if device.isIPad && action.isInput {
            throw PhysicalDeviceError.platformRefused(
                "Over MCP use physical xctest_start for iPad UI automation. Raw HID input is unavailable. Screenshot is allowed.")
        }
        if device.isAppleWatch && !watchActions.contains(action.name) {
            throw PhysicalDeviceError.platformRefused(
                "Apple Watch supports screenshot, tap and swipe, plus XCTest. Keyboard and iPhone buttons are unavailable.")
        }
        guard action.isInput else { return }
        // Apple Watch는 방향을 보고하지 않는다. 보고했다면 세로여야 한다.
        if device.isAppleWatch && orientation == nil { return }
        guard orientation == "portrait" else {
            throw PhysicalDeviceError.orientationRefused(
                "Raw HID input needs a portrait screen; the device reports \(orientation ?? "an unknown orientation"). Landscape is refused.")
        }
    }
}

/// What a selection may do with the approval of a device.
public enum PhysicalDeviceChoice: Sendable {
    /// Approves a device that nobody has approved yet. Refuses a revoked one.
    case ordinary
    /// Takes only a device with an approval, and changes nothing.
    case approvedOnly
    /// The person asked to approve the device again after a revoke.
    case undoRevoke
}

/// 세션마다 하나의 실기기만 UUID로 허용한다. 이름은 받지 않는다.
public final class PhysicalDeviceAllowanceStore: @unchecked Sendable {
    private let lock = NSLock()
    /// It stays after its end, so that the next call can say why the device is gone.
    private var selection: PhysicalSelection?
    private let approval: ((PhysicalDeviceInfo, PhysicalDeviceChoice) throws -> PhysicalAccess)?
    private var valid: (() -> Bool)?
    private let clock: PhysicalClockSource
    private var _onRelease: ((UUID) -> Void)?
    /// 허용이 풀린 기기(다른 기기 허용, release)를 알린다. XCTest·HID 세션 정리에 쓴다.
    public var onRelease: ((UUID) -> Void)? {
        get { lock.withLock { _onRelease } }
        set { lock.withLock { _onRelease = newValue } }
    }

    public init() { (approval, clock) = (nil, PhysicalClockSource()) }

    package init(clock: PhysicalClockSource = PhysicalClockSource(),
                 approval: @escaping (PhysicalDeviceInfo, PhysicalDeviceChoice) throws -> PhysicalAccess) {
        (self.approval, self.clock) = (approval, clock)
    }

    /// The selection while its approval counts and its time runs.
    package var current: PhysicalSelection? { lock.withLock { live } }

    private var live: PhysicalSelection? { valid?() == false ? nil : selection.flatMap { clock.now() < $0.end ? $0 : nil } }

    public var allowedDevice: PhysicalDeviceInfo? { current?.device }

    /// The device of the last selection, also when a revoke or the time has ended it.
    package var lastDevice: UUID? { lock.withLock { selection?.device.identifier } }

    public static func parseIdentifier(_ raw: String) throws -> UUID {
        guard let id = UUID(uuidString: raw.trimmingCharacters(in: .whitespaces)) else {
            throw PhysicalDeviceError.identifierRequired(raw)
        }
        return id
    }

    /// `devices`는 방금 읽은 목록이다. 연결 문제가 있으면 허용하지 않는다.
    @discardableResult
    public func allow(deviceID raw: String, in devices: [PhysicalDeviceInfo],
                      as choice: PhysicalDeviceChoice = .ordinary, hardwareUDID: String? = nil,
                      for work: PhysicalWork = PhysicalWork()) throws -> PhysicalDeviceInfo {
        let id = try Self.parseIdentifier(raw)
        guard let found = devices.first(where: { $0.identifier == id }) else { throw PhysicalDeviceError.noSuchDevice(raw) }
        // The caller has checked one piece of hardware. Another one under the same UUID is another device.
        if let hardwareUDID, hardwareUDID != found.hardwareUDID {
            throw PhysicalDeviceError.noSuchDevice("\(raw) with the hardware UDID \(hardwareUDID)")
        }
        if let problem = found.connectionProblem { throw PhysicalDeviceError.unavailable(problem) }
        // A store without a host remembers no approval.
        if choice == .approvedOnly, approval == nil { throw PhysicalDeviceError.notApproved(id) }
        let access = try approval?(found, choice)
        let (previous, end, callback): (UUID?, ContinuousClock.Instant, ((UUID) -> Void)?) = lock.withLock {
            // Without a new time or purpose, a selection that is still there keeps its own.
            let kept = live.flatMap { $0.device.identifier == id && $0.device.hardwareUDID == found.hardwareUDID ? $0 : nil }
            let end = work.seconds.map(clock.end) ?? kept?.end ?? clock.end(after: PhysicalWork.usualSeconds)
            let previous = selection?.device.identifier
            selection = PhysicalSelection(device: found, purpose: work.purpose ?? kept?.purpose, end: end, clock: clock)
            valid = access?.isValid
            return (previous == id ? nil : previous, end, _onRelease)
        }
        access?.ends(end)
        if let previous { callback?(previous) }
        return found
    }

    @discardableResult
    public func release(deviceID raw: String) throws -> Bool {
        let id = try Self.parseIdentifier(raw)
        let (released, callback): (Bool, ((UUID) -> Void)?) = lock.withLock {
            guard selection?.device.identifier == id else { return (false, nil) }
            selection = nil
            valid = nil
            return (true, _onRelease)
        }
        if released { callback?(id) }
        return released
    }

    public func releaseAll() {
        let (previous, callback): (UUID?, ((UUID) -> Void)?) = lock.withLock {
            defer { selection = nil; valid = nil }
            return (selection?.device.identifier, _onRelease)
        }
        if let previous { callback?(previous) }
    }

    public func isAllowed(_ id: UUID) -> Bool { allowedDevice?.identifier == id }

    @discardableResult
    public func requireAllowed(_ id: UUID) throws -> PhysicalDeviceInfo {
        try requireAllowed(id, untilEnd: true)
    }

    /// - Parameter untilEnd: `false` for work that has begun. The end of the time does not cut it, but a revoke does.
    @discardableResult
    package func requireAllowed(_ id: UUID, untilEnd: Bool) throws -> PhysicalDeviceInfo {
        try lock.withLock {
            guard let selection, selection.device.identifier == id, valid?() != false else { throw PhysicalDeviceError.notAllowed(id) }
            guard !untilEnd || clock.now() < selection.end else { throw PhysicalDeviceError.workTimeEnded(id, selection.endDate) }
            return selection.device
        }
    }

    /// `device` was just read from the inventory. The selection is for its hardware, and the same UUID can come back with other hardware.
    package func requireAllowed(_ device: PhysicalDeviceInfo) throws {
        guard try requireAllowed(device.identifier).hardwareUDID == device.hardwareUDID else {
            throw PhysicalDeviceError.notAllowed(device.identifier)
        }
    }
}

/// 허용 → 플랫폼 → 연결 → 잠금 → 방향 순서로 검사한다.
/// 잠긴 기기에서도 단일 프레임 스크린샷은 허용하고 입력은 모두 거부한다.
public struct PhysicalDeviceGuard: Sendable {
    public let allowance: PhysicalDeviceAllowanceStore

    public init(allowance: PhysicalDeviceAllowanceStore) { self.allowance = allowance }

    /// 기기 상태를 읽기 전에 할 수 있는 검사.
    public func preflight(_ action: PhysicalInputAction, device: PhysicalDeviceInfo) throws {
        try allowance.requireAllowed(device)
        if device.isIPad && action.isInput { try PhysicalDevicePlatformPolicy.check(action, on: device, orientation: nil) }
        if let problem = device.connectionProblem { throw PhysicalDeviceError.unavailable(problem) }
        if device.isAppleWatch { try PhysicalDevicePlatformPolicy.check(action, on: device, orientation: nil) }
    }

    public func authorize(_ action: PhysicalInputAction, device: PhysicalDeviceInfo,
                          isPasscodeRequired: Bool?, orientation: String?) throws {
        try preflight(action, device: device)
        guard action.isInput else { return }
        switch isPasscodeRequired {
        case .none: throw PhysicalDeviceError.lockStateUnknown
        case .some(true): throw PhysicalDeviceError.locked
        case .some(false): break
        }
        try PhysicalDevicePlatformPolicy.check(action, on: device, orientation: orientation)
    }
}

public struct PhysicalInputReport: Hashable, Sendable {
    public var action: String
    /// 배리어 응답을 받았는지. 받아도 기기가 실제로 반응했다는 뜻은 아니다.
    public var acknowledged: Bool
    public var barrierMilliseconds: Int?
    public var unconfirmedReason: String?

    public var message: String {
        if acknowledged {
            return "Sent \(action); the connection drained (barrier answered in \(barrierMilliseconds ?? 0) ms). "
                + "That does not confirm the device acted: check the device screen."
        }
        return "Submitted \(action) to the device connection; delivery is not confirmed (\(unconfirmedReason ?? "no barrier answer")). "
            + "Check the device screen for the result."
    }
}

// MARK: - Manager

public final class PhysicalDeviceManager: @unchecked Sendable {
    /// devicectl 인자를 받아 JSON의 `result`를 돌려준다. 테스트에서 바꿔 끼운다.
    public typealias DeviceCtl = (_ arguments: [String], _ timeoutSeconds: Int) throws -> [String: Any]

    public static let maxTypeLength = 200

    public let allowance: PhysicalDeviceAllowanceStore
    public let hid: PhysicalHIDBridge
    public var deviceGuard: PhysicalDeviceGuard { PhysicalDeviceGuard(allowance: allowance) }
    package let devicectl: DeviceCtl
    private let lock = NSLock()
    private var sizes: [UUID: CGSize] = [:]

    public func knownPortraitSize(_ id: UUID) -> CGSize? { lock.withLock { sizes[id] } }

    private var trackers: [UUID: PhysicalOrientationTracker] = [:]

    public init(allowance: PhysicalDeviceAllowanceStore = PhysicalDeviceAllowanceStore(),
                hid: PhysicalHIDBridge = .shared, devicectl: DeviceCtl? = nil) {
        self.allowance = allowance
        self.hid = hid
        self.devicectl = devicectl ?? PhysicalDeviceManager.runDevicectl
    }

    // MARK: devicectl

    // A background file exchange has one deadline across both copies and all reply polls.
    @TaskLocal static var devicectlDeadline: Double?

    /// devicectl 자체 `--timeout` 뒤에 더 기다리는 시간. 이 시간이 지나면 프로세스를 끝낸다.
    static let devicectlGraceSeconds: Double = 10
    /// devicectl은 `--timeout`이 5 미만이면 기기에 묻지도 않고 사용법 오류(exit 64)로 끝난다.
    static let devicectlMinimumTimeout = 5

    /// devicectl 명령줄과 벽시계 시한. 남은 시간이 5초 미만이어도 5초로 보낸다: 보내지 않으면 짧은 대기(러너 준비 확인 4초)가
    /// 한 번도 기기에 닿지 못한다. 넘치는 시간은 몇 초이고, 벽시계 시한과 physical 호출 상한(60초)이 여전히 끝을 보장한다.
    static func devicectlCommand(_ arguments: [String], json: String, timeoutSeconds: Int) -> (arguments: [String], wallClock: Double) {
        let seconds = max(devicectlMinimumTimeout, timeoutSeconds)
        let normal = Double(seconds) + devicectlGraceSeconds
        let wallClock = devicectlDeadline.map { max(0, min(normal, $0 - PhysicalClock.now)) } ?? normal
        return (["devicectl"] + arguments + ["--json-output", json, "--quiet", "--timeout", "\(seconds)"], wallClock)
    }

    public static func runDevicectl(_ arguments: [String], timeoutSeconds: Int) throws -> [String: Any] {
        let json = FileManager.default.temporaryDirectory.appendingPathComponent("gesturehub-devicectl-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: json) }
        let command = devicectlCommand(arguments, json: json.path, timeoutSeconds: timeoutSeconds)
        guard command.wallClock > 0 else { throw PhysicalDeviceError.unreachable("The device copy deadline expired.") }
        var failure: Error?
        do {
            // devicectl의 --timeout은 터널·CoreDeviceService 대기를 다 덮지 못한다. 벽시계 시한을 따로 둔다.
            try Shell.run("/usr/bin/xcrun", command.arguments, timeout: command.wallClock)
        } catch let timeout as ShellTimeout {
            throw PhysicalDeviceError.unreachable("devicectl \(arguments.prefix(3).joined(separator: " ")) did not answer within "
                + "\(Int(timeout.seconds.rounded())) seconds and was stopped")
        } catch { failure = error }
        let root = (try? Data(contentsOf: json)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        if let failure { throw devicectlFailure(arguments, failure: failure, output: root) }
        guard let result = root?["result"] as? [String: Any] else {
            throw PhysicalDeviceError.commandFailed("devicectl \(arguments.prefix(3).joined(separator: " ")) returned no result.")
        }
        return result
    }

    /// devicectl이 실패했다. JSON 출력이 없으면 기기에 묻기 전에 끝난 것(인자·사용법 오류, 실행 실패)이므로 따로 알린다.
    static func devicectlFailure(_ arguments: [String], failure: Error, output root: [String: Any]?) -> PhysicalDeviceError {
        let label = "devicectl \(arguments.prefix(3).joined(separator: " "))"
        guard let root else { return .invocationFailed("\(label) did not run: \(failure.localizedDescription.prefix(300))") }
        let chain = errorChain(root["error"] as? [String: Any])
        let codes = chain.compactMap { e in e.domain.map { "\($0) \(e.code.map(String.init) ?? "?")" } }
        let text = "\(label) failed: " + (chain.first?.text ?? failure.localizedDescription)
            + (codes.isEmpty ? "" : " (\(codes.joined(separator: " → ")))")
        // 도메인·코드를 먼저 본다. 문구는 Xcode마다 달라질 수 있어 보조로만 쓴다. 분류하지 못하면 원문을 그대로 보인다.
        let byCode = chain.contains { e in connectionErrorCodes.contains { $0.domain == e.domain && $0.code == e.code } }
        let byText = chain.contains { e in
            let t = e.text?.lowercased() ?? ""
            return connectionErrorPhrases.contains { t.contains($0) }
        }
        return byCode || byText ? .unreachable(text) : .commandFailed(text)
    }

    /// 기기에 닿지 못했음을 뜻하는 devicectl 오류(현장 확인: 연결이 끊긴 기기 → CoreDeviceError 1011).
    static let connectionErrorCodes: [(domain: String, code: Int)] = [
        ("com.apple.dt.CoreDeviceError", 1011),  // This device is not currently reachable.
        ("NSPOSIXErrorDomain", Int(ETIMEDOUT)),
    ]
    /// 코드를 모르는 연결 오류의 문구(현장 확인: Wi-Fi가 끊긴 iPhone에서 devicectl이 낸 문구).
    static let connectionErrorPhrases = ["could not be established", "not currently reachable", "timed out"]

    /// devicectl JSON `error`와 `NSUnderlyingError`를 바깥부터 펼친다.
    static func errorChain(_ error: [String: Any]?) -> [(domain: String?, code: Int?, text: String?)] {
        var chain: [(domain: String?, code: Int?, text: String?)] = []
        var current = error
        while let e = current, chain.count < 8 {
            let info = e["userInfo"] as? [String: Any]
            chain.append((e["domain"] as? String, (e["code"] as? NSNumber)?.intValue,
                          (info?["NSLocalizedDescription"] as? [String: Any])?["string"] as? String))
            current = (info?["NSUnderlyingError"] as? [String: Any])?["error"] as? [String: Any]
        }
        return chain
    }

    /// `devicectl list devices --json-output` 전체 JSON을 읽는다. 실기기 iPhone·iPad·Apple Watch만 남긴다.
    public static func parseDeviceList(_ data: Data) throws -> [PhysicalDeviceInfo] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw PhysicalDeviceError.commandFailed("The device list is not a JSON object.")
        }
        return parseDeviceList(result: (root["result"] as? [String: Any]) ?? root)
    }

    static func parseDeviceList(result: [String: Any]) -> [PhysicalDeviceInfo] {
        let kinds: [String: PhysicalDevicePlatform] = ["iPhone": .iPhone, "iPad": .iPad, "appleWatch": .appleWatch]
        return ((result["devices"] as? [[String: Any]]) ?? []).compactMap { item in
            let props = item["properties"] as? [String: Any]
            let hw = (props?["hardware"] as? [String: Any]) ?? (item["hardwareProperties"] as? [String: Any])
            guard let kind = (hw?["deviceType"] as? String).flatMap({ kinds[$0] }), hw?["reality"] as? String == "physical",
                  let raw = item["identifier"] as? String, let id = UUID(uuidString: raw) else { return nil }
            let conn = (props?["connection"] as? [String: Any]) ?? (item["connectionProperties"] as? [String: Any])
            let legacyConn = item["connectionProperties"] as? [String: Any]
            let dev = item["deviceProperties"] as? [String: Any]
            let software = props?["software"] as? [String: Any]
            let tunnel = (legacyConn?["tunnelState"] as? String) ?? (conn?["tunnelState"] as? String)
            let state = (conn?["state"] as? String) ?? (tunnel == "connected" ? "connected" : tunnel.map { "tunnel \($0)" })
            let version = (dev?["osVersionNumber"] as? String)
                ?? ((software?["osVersionNumber"] as? [String: Any])?["stringValue"] as? String)
            let name = (dev?["name"] as? String) ?? ((props?["identity"] as? [String: Any])?["name"] as? String) ?? ""
            return PhysicalDeviceInfo(
                identifier: id, name: name, platform: kind, model: hw?["marketingName"] as? String,
                osVersion: version.map { "\(kind.osName) \($0)" },
                transport: (conn?["transportType"] as? String) ?? (legacyConn?["transportType"] as? String),
                connectionState: state, pairingState: (conn?["pairingState"] as? String) ?? (legacyConn?["pairingState"] as? String),
                tunnelState: tunnel, hardwareUDID: hw?["udid"] as? String)
        }
    }

    /// `devicectl device info displays` 결과에서 주 화면을 읽는다.
    public static func parseDisplayState(_ result: [String: Any], tracker: inout PhysicalOrientationTracker) -> PhysicalDisplayState {
        var state = PhysicalDisplayState()
        if let primary = (result["displays"] as? [[String: Any]])?.first(where: { ($0["primary"] as? Bool) == true }) {
            state.nativePixels = Self.size(primary["nativeSize"])
            state.pointScale = (primary["pointScale"] as? NSNumber)?.doubleValue
            state.rotation = primary["currentOrientation"] as? String
        }
        if let o = result["orientation"] as? [String: Any] {
            state.reportedOrientation = o["currentDeviceOrientation"] as? String
            state.orientation = tracker.resolve(current: state.reportedOrientation ?? "unknown",
                                                currentNonFlat: o["currentDeviceNonFlatOrientation"] as? String)
        }
        return state
    }

    private static func size(_ value: Any?) -> CGSize? {
        if let a = value as? [NSNumber], a.count == 2 { return CGSize(width: a[0].doubleValue, height: a[1].doubleValue) }
        if let d = value as? [String: Any], let w = d["width"] as? NSNumber, let h = d["height"] as? NSNumber {
            return CGSize(width: w.doubleValue, height: h.doubleValue)
        }
        return nil
    }

    // MARK: Inventory and allowance

    public func listDevices() throws -> [PhysicalDeviceInfo] {
        Self.parseDeviceList(result: try devicectl(["list", "devices"], 15))
    }

    public func device(_ id: UUID) throws -> PhysicalDeviceInfo {
        guard let d = try listDevices().first(where: { $0.identifier == id }) else { throw PhysicalDeviceError.noSuchDevice(id.uuidString) }
        return d
    }

    @discardableResult
    public func allow(deviceID: String, as choice: PhysicalDeviceChoice = .ordinary, hardwareUDID: String? = nil,
                      for work: PhysicalWork = PhysicalWork()) throws -> PhysicalDeviceInfo {
        _ = try PhysicalDeviceAllowanceStore.parseIdentifier(deviceID)  // 이름이면 목록을 읽기 전에 거부한다.
        return try allowance.allow(deviceID: deviceID, in: listDevices(), as: choice, hardwareUDID: hardwareUDID, for: work)
    }

    @discardableResult
    public func release(deviceID: String) throws -> Bool { try allowance.release(deviceID: deviceID) }

    // MARK: Device state

    public func isPasscodeRequired(_ id: UUID) throws -> Bool {
        guard let p = try devicectl(["device", "info", "lockState", "--device", id.uuidString], 15)["passcodeRequired"] as? Bool else {
            throw PhysicalDeviceError.lockStateUnknown
        }
        return p
    }

    public func displayState(_ id: UUID) throws -> PhysicalDisplayState {
        let result = try devicectl(["device", "info", "displays", "--device", id.uuidString], 15)
        return lock.withLock {
            var tracker = trackers[id] ?? PhysicalOrientationTracker()
            defer { trackers[id] = tracker }
            let display = Self.parseDisplayState(result, tracker: &tracker)
            sizes[id] = display.portraitPoints
            return display
        }
    }

    // MARK: Screenshot

    /// 단일 프레임 PNG. 잠긴 기기에서도 허용한다.
    public func screenshot(deviceID: UUID) throws -> Data {
        let device = try self.device(deviceID)
        try deviceGuard.authorize(.screenshot, device: device, isPasscodeRequired: nil, orientation: nil)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("gesturehub-device-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: url) }
        _ = try devicectl(["device", "capture", "screenshot", "--device", deviceID.uuidString, "--destination", url.path], 15)
        guard let png = try? Data(contentsOf: url), png.starts(with: [0x89, 0x50, 0x4E, 0x47]) else {
            throw PhysicalDeviceError.connectionRefused("Screenshot failed; check pairing and the connection.")
        }
        return png
    }

    // MARK: Input

    public func tap(deviceID: UUID, x: Double, y: Double, holdSeconds: Double = 0.05) throws -> PhysicalInputReport {
        try checkSeconds(holdSeconds)
        return try performInput(.tap, deviceID: deviceID) { input, size in
            let p = try Self.normalized(x, y, in: size)
            try input.send(PhysicalHIDMessage.touch(p, phase: 0), feature: PhysicalHIDFeature.digitizer)
            usleep(UInt32(holdSeconds * 1_000_000))
            try input.send(PhysicalHIDMessage.touch(p, phase: 2), feature: PhysicalHIDFeature.digitizer)
        }
    }

    public func swipe(deviceID: UUID, from: CGPoint, to: CGPoint, seconds: Double = 0.3) throws -> PhysicalInputReport {
        try checkSeconds(seconds)
        return try performInput(.swipe, deviceID: deviceID) { input, size in
            let a = try Self.normalized(from.x, from.y, in: size), b = try Self.normalized(to.x, to.y, in: size)
            let f = PhysicalHIDFeature.digitizer
            try input.send(PhysicalHIDMessage.touch(a, phase: 0), feature: f)
            for step in 1...12 {
                usleep(UInt32(seconds / 12 * 1_000_000))
                let t = CGFloat(step) / 12
                try input.send(PhysicalHIDMessage.touch(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t), phase: 1), feature: f)
            }
            try input.send(PhysicalHIDMessage.touch(b, phase: 2), feature: f)
        }
    }

    public func press(_ button: PhysicalButton, deviceID: UUID, holdSeconds: Double = 0.1) throws -> PhysicalInputReport {
        try checkSeconds(holdSeconds)
        return try performInput(.button(button), deviceID: deviceID) { input, _ in
            try input.send(PhysicalHIDMessage.button(button, down: true), feature: button.featureIdentifier)
            usleep(UInt32(holdSeconds * 1_000_000))
            try input.send(PhysicalHIDMessage.button(button, down: false), feature: button.featureIdentifier)
        }
    }

    /// US 배열 하드웨어 키보드 글자만 보낸다.
    public func type(_ text: String, deviceID: UUID) throws -> PhysicalInputReport {
        guard !text.isEmpty, text.count <= Self.maxTypeLength else {
            throw PhysicalDeviceError.invalidArgument("type accepts 1 to \(Self.maxTypeLength) characters per call.")
        }
        guard Keyboard.canType(text) else {
            throw PhysicalDeviceError.invalidArgument("type supports only US keyboard characters; unsupported text is refused.")
        }
        let strokes = Keyboard.strokes(for: text)
        return try performInput(.type, deviceID: deviceID) { input, _ in
            for s in strokes {
                let chord = s.shift ? [UInt64(Keyboard.leftShift), UInt64(s.usage)] : [UInt64(s.usage)]
                for u in chord { try input.send(PhysicalHIDMessage.key(usage: u, down: true), feature: PhysicalHIDFeature.digitizer); usleep(15_000) }
                for u in chord.reversed() { try input.send(PhysicalHIDMessage.key(usage: u, down: false), feature: PhysicalHIDFeature.digitizer); usleep(15_000) }
            }
        }
    }

    private func checkSeconds(_ s: Double) throws {
        guard s.isFinite, (0.02...10).contains(s) else { throw PhysicalDeviceError.invalidArgument("seconds must be between 0.02 and 10.") }
    }

    static func normalized(_ x: Double, _ y: Double, in size: CGSize) throws -> CGPoint {
        guard x.isFinite, y.isFinite, x >= 0, y >= 0, x < size.width, y < size.height else {
            throw PhysicalDeviceError.invalidArgument(
                "Coordinates must be inside the \(Int(size.width))×\(Int(size.height)) portrait screen in points.")
        }
        return CGPoint(x: x / size.width, y: y / size.height)
    }

    private func performInput(_ action: PhysicalInputAction, deviceID: UUID,
                              deliver: (PhysicalHIDInput, CGSize) throws -> Void) throws -> PhysicalInputReport {
        let device = try self.device(deviceID)
        try deviceGuard.preflight(action, device: device)
        let locked = try isPasscodeRequired(deviceID)
        let display = try displayState(deviceID)
        try deviceGuard.authorize(action, device: device, isPasscodeRequired: locked, orientation: display.orientation)
        guard let size = display.portraitPoints else {
            throw PhysicalDeviceError.orientationRefused("Cannot determine a primary portrait display; landscape and unknown orientation are refused.")
        }
        if case .unavailable(let reason) = hid.probe() { throw PhysicalDeviceError.coreDeviceUnavailable(reason) }
        let feature = action.featureIdentifier
        let input = try hid.openInput(deviceID: deviceID, features: [PhysicalHIDFeature.digitizer, feature])
        try allowance.requireAllowed(device)
        guard try !isPasscodeRequired(deviceID) else { throw PhysicalDeviceError.lockedBeforeSend }
        try allowance.requireAllowed(device)
        try deliver(input, size)
        let drained = input.drain(feature)
        if drained.barrier == .acknowledged {
            // 현장 검증: 배리어 직후 연결을 닫으면 탭이 무시된다. 결과를 늦추지 않고 500ms 더 붙잡는다.
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) { withExtendedLifetime(input) {} }
            return PhysicalInputReport(action: action.name, acknowledged: true,
                                       barrierMilliseconds: Int((drained.seconds * 1000).rounded()), unconfirmedReason: nil)
        }
        withExtendedLifetime(input) { _ = usleep(500_000) }
        return PhysicalInputReport(action: action.name, acknowledged: false, barrierMilliseconds: nil,
                                   unconfirmedReason: drained.barrier.reason)
    }
}

// MARK: - HID messages

enum PhysicalHIDMessage {
    static func dictionary(_ entries: [String: Any]) -> xpc_object_t {
        let d = xpc_dictionary_create(nil, nil, 0)
        for (k, v) in entries {
            switch v {
            case let s as String: xpc_dictionary_set_string(d, k, s)
            case let b as Bool: xpc_dictionary_set_bool(d, k, b)
            case let u as UInt64: xpc_dictionary_set_uint64(d, k, u)
            case let f as Double: xpc_dictionary_set_double(d, k, f)
            case let sub as [String: Any]: xpc_dictionary_set_value(d, k, dictionary(sub))
            case let obj as xpc_object_t: xpc_dictionary_set_value(d, k, obj)
            default: break
            }
        }
        return d
    }
    static func envelope(_ type: String, feature: String, payload: xpc_object_t) -> xpc_object_t {
        dictionary(["messageType": type, "isBarrier": false, "featureIdentifier": feature, "payload": payload])
    }
    /// `point`는 0…1로 정규화한 좌표. phase 0 down, 1 move, 2 up.
    static func touch(_ point: CGPoint, phase: UInt64) -> xpc_object_t {
        envelope("IndigoDigitizerEvent", feature: PhysicalHIDFeature.digitizer, payload: dictionary([
            "pointOne": ["x": Double(point.x), "y": Double(point.y)], "eventType": phase, "edge": UInt64(0), "target": UInt64(0),
        ]))
    }
    static func button(_ button: PhysicalButton, down: Bool) -> xpc_object_t {
        envelope("IndigoButtonEvent", feature: button.featureIdentifier, payload: dictionary([
            "usagePage": button.usagePage, "usageCode": button.usage, "state": UInt64(down ? 1 : 2),
        ]))
    }
    static func key(usage: UInt64, down: Bool) -> xpc_object_t {
        envelope("IndigoKeyboardButtonEvent", feature: PhysicalHIDFeature.digitizer,
                 payload: dictionary(["usageCode": usage, "state": UInt64(down ? 1 : 2)]))
    }
    static func barrier() -> xpc_object_t { dictionary(["isBarrier": true]) }
    static func feature(of message: xpc_object_t) -> String? {
        xpc_dictionary_get_string(message, "featureIdentifier").map { String(cString: $0) }
    }
}

// MARK: - Dynamic CoreDevice HID bridge

public enum PhysicalHIDAvailability: Equatable, Sendable {
    case available
    case unavailable(String)
}

final class PhysicalOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func claim() -> Bool { lock.withLock { defer { done = true }; return !done } }
}

final class PhysicalBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: T?
    var value: T? {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

/// RemoteXPC 기능 연결 하나.
final class PhysicalHIDLink {
    enum Barrier: Equatable {
        case acknowledged, failed(String), timedOut, unsupported
        var reason: String? {
            switch self {
            case .acknowledged: return nil
            case .failed(let r): return r
            case .timedOut: return "no barrier answer in time"
            case .unsupported: return "barrier unavailable"
            }
        }
    }
    private static let replyQueue = DispatchQueue(label: "gesturehub.physical.barrier", autoreleaseFrequency: .workItem)
    let feature: String
    let connection: xpc_object_t
    private let peer: AnyObject
    private let sendMessage: UnsafeMutableRawPointer
    private let sendWithReply: UnsafeMutableRawPointer?

    init(feature: String, peer: AnyObject, connection: xpc_object_t,
         sendMessage: UnsafeMutableRawPointer, sendWithReply: UnsafeMutableRawPointer?) {
        self.feature = feature
        self.peer = peer
        self.connection = connection
        self.sendMessage = sendMessage
        self.sendWithReply = sendWithReply
    }

    func send(_ message: xpc_object_t) {
        unsafeBitCast(sendMessage, to: (@convention(c) (xpc_object_t, xpc_object_t) -> Void).self)(connection, message)
    }

    func barrier(timeout: Double) -> Barrier {
        // RemoteXPC는 응답이 올 때까지 블록을 붙잡는다. @escaping이 아니면 SIGTRAP으로 죽는다(현장 확인).
        typealias Handler = @convention(block) (xpc_object_t) -> Void
        typealias SendWithReply = @convention(c) (xpc_object_t, xpc_object_t, DispatchQueue, @escaping Handler) -> Void
        guard let fn = sendWithReply else { return .unsupported }
        let done = DispatchSemaphore(value: 0), reply = PhysicalBox<xpc_object_t>()
        let handler: Handler = { reply.value = $0; done.signal() }
        unsafeBitCast(fn, to: SendWithReply.self)(connection, PhysicalHIDMessage.barrier(), Self.replyQueue, handler)
        guard done.wait(timeout: .now() + timeout) == .success, let ev = reply.value else { return .timedOut }
        if xpc_get_type(ev) == XPC_TYPE_ERROR {
            return .failed(xpc_dictionary_get_string(ev, XPC_ERROR_KEY_DESCRIPTION).map { String(cString: $0) } ?? "connection error")
        }
        guard xpc_get_type(ev) == XPC_TYPE_DICTIONARY else { return .failed("unexpected reply") }
        if let err = xpc_dictionary_get_value(ev, "errorContainer") { return .failed(String(String(describing: err).prefix(200))) }
        return .acknowledged
    }
}

/// 한 입력 동작에 쓰는 기능 연결 묶음. 메시지는 featureIdentifier로 연결을 고른다.
final class PhysicalHIDInput {
    let links: [String: PhysicalHIDLink]
    init(links: [String: PhysicalHIDLink]) { self.links = links }

    func send(_ message: xpc_object_t, feature: String) throws {
        guard let link = links[PhysicalHIDMessage.feature(of: message) ?? feature] else {
            throw PhysicalDeviceError.connectionRefused("The device's \(feature.split(separator: ".").last ?? "") connection is not open; nothing was sent.")
        }
        link.send(message)
    }

    func drain(_ feature: String, timeout: Double = 2) -> (barrier: PhysicalHIDLink.Barrier, seconds: Double) {
        let start = CFAbsoluteTimeGetCurrent()
        let b = links[feature]?.barrier(timeout: timeout) ?? .failed("no connection")
        return (b, CFAbsoluteTimeGetCurrent() - start)
    }
}

/// CoreDevice.framework를 실행 중에 연다. 링크 시점 의존성이 없다.
///
/// Swift 메서드는 self를 swiftself 레지스터로 받는다. 클로저 문맥도 같은 레지스터로 넘어가므로,
/// (함수 포인터, 객체) 쌍을 구체 타입 필드를 가진 구조체로 비트캐스트해서 부른다.
/// 제네릭 `F`로 캐스트하면 재추상화 썽크가 끼어 호출 규약이 깨진다.
public final class PhysicalHIDBridge: @unchecked Sendable {
    public typealias OpenFramework = (String) -> UnsafeMutableRawPointer?
    public typealias FindSymbol = (UnsafeMutableRawPointer?, String) -> UnsafeMutableRawPointer?

    public static let shared = PhysicalHIDBridge()
    public static let frameworkPath = "/Library/Developer/PrivateFrameworks/CoreDevice.framework/CoreDevice"

    static let sharedManagerSymbol = "$s10CoreDevice0B7ManagerC6sharedACvgZ"
    static let devicesSymbol = "$s10CoreDevice0B7ManagerC7devicesSDy10Foundation4UUIDVAA06RemoteB0CGvgTj"
    static let descriptionSymbol = "$s10CoreDevice06RemoteB0C11descriptionSSvg"
    static let connectionSymbol = "$s10CoreDevice06RemoteB0C13xpcConnection22forFeatureIdentifiedBy7Mercury07XPCPeerE0_pSS_tYaKFTu"
    static let peerProtocolSymbol = "$s7Mercury17XPCPeerConnectionMp"
    public static let requiredSymbols = [sharedManagerSymbol, devicesSymbol, descriptionSymbol, connectionSymbol, peerProtocolSymbol]
    public static let requiredXPCSymbols = ["xpc_remote_connection_send_message", "xpc_remote_connection_send_message_with_reply"]

    private struct Thick { var function: UnsafeRawPointer; var context: UnsafeRawPointer? }
    private struct ManagerGetter { var call: () -> AnyObject }
    private struct DevicesGetter { var call: () -> [UUID: AnyObject] }
    private struct DescriptionGetter { var call: () -> String }
    /// class-bound 존재 타입 `any XPCPeerConnection`(객체, witness table). 객체는 +1로 온다.
    private struct PeerExistential { var object: UInt; var witness: UInt }
    private struct ConnectionCall { var call: (String) async throws -> PeerExistential }

    private let openFramework: OpenFramework
    private let findSymbol: FindSymbol
    private let lock = NSLock()
    private var handle: UnsafeMutableRawPointer?
    private var cached: PhysicalHIDAvailability?

    public init(openFramework: @escaping OpenFramework = { dlopen($0, RTLD_LAZY | RTLD_LOCAL) },
                findSymbol: @escaping FindSymbol = { dlsym($0 ?? UnsafeMutableRawPointer(bitPattern: -2), $1) }) {
        self.openFramework = openFramework
        self.findSymbol = findSymbol
    }

    static func protocolIsClassBound(_ descriptor: UnsafeMutableRawPointer) -> Bool {
        descriptor.load(as: UInt32.self) & (1 << 16) == 0
    }

    /// 한 번 검사하고 결과를 기억한다. 실패하면 이유에 빠진 경로나 심볼 이름을 담는다.
    public func probe() -> PhysicalHIDAvailability {
        lock.withLock {
            if let cached { return cached }
            let result: PhysicalHIDAvailability
            if let missing = Self.requiredXPCSymbols.first(where: { findSymbol(nil, $0) == nil }) {
                result = .unavailable("RemoteXPC symbol missing: \(missing). Select a supported Xcode and macOS.")
            } else if let h = handle ?? openFramework(Self.frameworkPath) {
                handle = h
                if let missing = Self.requiredSymbols.first(where: { findSymbol(h, $0) == nil }) {
                    result = .unavailable("CoreDevice symbol missing: \(missing). The installed Xcode's CoreDevice ABI differs; screenshots still work through devicectl.")
                } else if let d = findSymbol(h, Self.peerProtocolSymbol), !Self.protocolIsClassBound(d) {
                    result = .unavailable("Unsupported Mercury peer ABI (XPCPeerConnection is no longer class-bound).")
                } else {
                    result = .available
                }
            } else {
                result = .unavailable("CoreDevice framework missing at \(Self.frameworkPath). Install or select Xcode.")
            }
            cached = result
            return result
        }
    }

    private func symbol(_ name: String) throws -> UnsafeMutableRawPointer {
        if case .unavailable(let r) = probe() { throw PhysicalDeviceError.coreDeviceUnavailable(r) }
        guard let p = findSymbol(lock.withLock({ handle }), name) else { throw PhysicalDeviceError.coreDeviceUnavailable("symbol missing: \(name)") }
        return p
    }

    private func thick(_ name: String, _ object: AnyObject?) throws -> Thick {
        // 클로저 값이 문맥을 소유하므로 +1을 넘긴다. 클로저가 사라질 때 해제된다.
        Thick(function: UnsafeRawPointer(try symbol(name)),
              context: object.map { UnsafeRawPointer(Unmanaged.passRetained($0).toOpaque()) })
    }

    private func remoteDevice(_ id: UUID, appearWait: Double) throws -> AnyObject {
        // DeviceManager.shared는 main 큐에서 초기화를 마친다. main 스레드에서 부르면 멈춘다.
        guard !Thread.isMainThread else {
            throw PhysicalDeviceError.coreDeviceUnavailable("call physical input off the main thread.")
        }
        let manager = unsafeBitCast(try thick(Self.sharedManagerSymbol, nil), to: ManagerGetter.self).call()
        let devices = unsafeBitCast(try thick(Self.devicesSymbol, manager), to: DevicesGetter.self).call
        let end = Date().addingTimeInterval(appearWait)
        repeat {
            if let d = devices()[id] { return d }
            usleep(100_000)
        } while Date() < end
        throw PhysicalDeviceError.noSuchDevice(id.uuidString)
    }

    /// RemoteDevice.description은 "이름 (상태, OS …)" 꼴이다. 기기 이름 자체에 " ("가 들어 있어도 마지막 괄호 구간을 읽는다.
    static func parseConnectionState(from description: String) -> String? {
        let parts = description.components(separatedBy: " (")
        guard parts.count >= 2, let tail = parts.last else { return nil }
        return tail.trimmingCharacters(in: CharacterSet(charactersIn: ")"))
            .components(separatedBy: ", ").first
    }

    private func connectionState(_ device: AnyObject) throws -> String? {
        let text = unsafeBitCast(try thick(Self.descriptionSymbol, device), to: DescriptionGetter.self).call()
        return Self.parseConnectionState(from: text)
    }

    func openLink(deviceID: UUID, feature: String, timeout: Double = 20) throws -> PhysicalHIDLink {
        let device = try remoteDevice(deviceID, appearWait: 3)
        let state = try connectionState(device)
        guard state == "Connected" else { throw PhysicalDeviceError.unavailable(state ?? "unknown state") }
        let connect = unsafeBitCast(try thick(Self.connectionSymbol, device), to: ConnectionCall.self).call
        let done = DispatchSemaphore(value: 0), once = PhysicalOnce(), box = PhysicalBox<Result<PeerExistential, Error>>()
        let task = Task.detached {
            let r: Result<PeerExistential, Error>
            do { r = .success(try await connect(feature)) } catch { r = .failure(error) }
            if once.claim() { box.value = r; done.signal() }
            else if case .success(let late) = r, let raw = UnsafeRawPointer(bitPattern: late.object) {
                Unmanaged<AnyObject>.fromOpaque(raw).release()  // 시간 초과 뒤에 온 연결은 버린다.
            }
        }
        guard done.wait(timeout: .now() + timeout) == .success || !once.claim() else {
            task.cancel()
            throw PhysicalDeviceError.connectionRefused("HID connection (\(feature.split(separator: ".").last ?? "")) timed out; check pairing and try again")
        }
        if box.value == nil { done.wait() }
        let existential: PeerExistential
        switch box.value! {
        case .success(let e): existential = e
        case .failure(let e): throw PhysicalDeviceError.connectionRefused(String(String(describing: e).prefix(300)))
        }
        guard let raw = UnsafeRawPointer(bitPattern: existential.object) else { throw PhysicalDeviceError.connectionRefused("empty Mercury peer") }
        let peer = Unmanaged<AnyObject>.fromOpaque(raw).takeRetainedValue()
        var mirror: Mirror? = Mirror(reflecting: peer)
        while let current = mirror {
            if let conn = current.children.first(where: { $0.label == "connection" })?.value as? xpc_object_t {
                return PhysicalHIDLink(feature: feature, peer: peer, connection: conn,
                                       sendMessage: try xpcSymbol(Self.requiredXPCSymbols[0]),
                                       sendWithReply: findSymbol(nil, Self.requiredXPCSymbols[1]))
            }
            mirror = current.superclassMirror
        }
        throw PhysicalDeviceError.connectionRefused("remote connection unavailable in Mercury peer")
    }

    private func xpcSymbol(_ name: String) throws -> UnsafeMutableRawPointer {
        guard let p = findSymbol(nil, name) else { throw PhysicalDeviceError.coreDeviceUnavailable("RemoteXPC symbol missing: \(name)") }
        return p
    }

    func openInput(deviceID: UUID, features: [String]) throws -> PhysicalHIDInput {
        var links: [String: PhysicalHIDLink] = [:]
        for f in features where links[f] == nil { links[f] = try openLink(deviceID: deviceID, feature: f) }
        return PhysicalHIDInput(links: links)
    }
}
