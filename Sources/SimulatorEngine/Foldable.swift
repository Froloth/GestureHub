import Foundation
import CoreGraphics
import GestureCore
import IOSurface
import SimBridge

/// 가상 힌지 센서(`monitormotion`)를 SpringBoard 자세와 맞추는 규칙.
package enum HingeSensorSync {
    static let source = "hinge-slider-control"
    static let attempts = 2
    /// 센서는 요청한 각도 근처에서 멈춘다(iPhone Duo iOS 27.2 실측: 60→58.5°, 100→94.9°, 160→156.9°, 160에서 40→46.2°).
    static let tolerance = 10.0
    /// 센서가 보낸 각도까지 움직이는 데 걸리는 최대 시간(초). 실측으로는 0.7초 안에 멈췄다.
    static let settle = 1.5

    /// 위치(0 닫힘 ~ 1 펼침)를 센서에 보낼 각도(0~180°, 0.1° 단위)로 바꾼다.
    static func degrees(position: Double) -> Double {
        guard position.isFinite else { return 0 }
        return (min(1, max(0, position)) * 1800).rounded() / 10
    }

    /// 다시 읽은 센서 각도가 보낸 각도와 맞는지. 읽지 못했으면 false.
    package static func agrees(target: Double, observed: Double?) -> Bool {
        guard let observed, observed.isFinite else { return false }
        return abs(observed - target) <= tolerance
    }
}

/// 시뮬레이터 안에서 실행하는 도우미(SimHelper/GestureHubSimHelper)의 위치.
public enum SimHelper {
    public static var path: String? {
        (try? SimHelperBuilder.resolveSimHelper())?.path
    }

    @discardableResult
    static func run(udid: String, _ args: [String], gate: SpawnGate, timeout: Double? = nil) throws -> String {
        try gate.run("/usr/bin/xcrun", ["simctl", "spawn", udid, resolve(gate: gate).path] + args, timeout: timeout, awaitDelivery: true)
    }

    /// 없으면 만든다. 만드는 명령도 gate가 열려 있을 때만 시작한다.
    static func resolve(gate: SpawnGate) throws -> URL {
        try SimHelperBuilder.prebuiltSimHelper()
            ?? SimHelperBuilder.build(cacheRoot: SimHelperBuilder.defaultCacheRoot,
                                      sourceDirectory: SimHelperBuilder.bundledSourceDirectory, gate: gate).simHelper
    }
}

extension DeviceController {
    /// 화면이 두 개 이상 붙은 접는 기기인지. 기기 카탈로그가 hinge: false로 막으면 화면이 둘이어도 아니다.
    public var isFoldable: Bool {
        if profile.hinge == false { return false }
        return session.integratedDisplays().count >= 2
    }

    public var displays: [GHDisplayInfo] { session.integratedDisplays() }

    /// 힌지를 position(0 닫힘 ~ 1 완전히 펼침)까지 움직이고, 켜진 화면으로 미러링·입력 대상을 옮긴다.
    ///
    /// 어느 화면이 켜질지는 각도만으로 정해지지 않는다. SpringBoard(SBFHingeState)는 지금 자세에 따라 문턱을 바꾼다.
    /// 펼침(openFlat)에서는 닫힘 구간이 0~0.47이지만, 108°의 반쯤 펼침에서는 0~0.30, 56°에서는 0~0.16으로 줄어든다.
    /// 그래서 180°에서 108°, 56°로 조금씩 접으면 안쪽 화면이 켜진 채로 있고, 180°에서 56°로 한 번에 접으면 바깥 화면으로 바뀐다
    /// (iOS 27.1 SpringBoard 로그 "prepare pose before"로 확인). 각도로 짐작하지 않고, 전환이 끝나 한 화면만 켜질 때까지 본다.
    ///
    /// 취소는 기다리는 동안에만 듣는다. 힌지 이벤트 하나는 SpringBoard가 움직임을 마칠 때까지(duration) 걸리고 중간에 멈출 수 없다.
    public func setHinge(position: Double, duration: Double = 0.4, waitForSensor: Bool = true, cancel: CancellationFlag? = nil) throws {
        if cancel?.isCancelled == true { return }
        guard isFoldable else { throw GestureHubError(String(localized: "\(name)은(는) 접는 기기가 아닙니다")) }
        try SimulatorDefault.checkInputDuration(duration)
        EngineEnvironment.shared.beforeSimulatorCommand?(udid)
        let target = min(1, max(0, position))
        let delivered: Bool
        do {
            delivered = try InputDeadline.limited(duration + SimHIDDispatcher.hingeAnswer + 10, cancel: cancel) {
                try cancel?.check()
                return try postHinge(position: target, duration: duration)
            }
        } catch is CancellationError where cancel?.isCancelled == true { return }
        if delivered, cancel?.isCancelled == true { throw GestureHubError("Cancelled after sending hinge", code: "unconfirmed") }
        if delivered, waitForSensor {
            syncHingeSensor(position: target, cancel: cancel)
        } else if delivered {
            DispatchQueue.global(qos: .utility).async { [weak self] in
                self?.syncHingeSensor(position: target, cancel: cancel)
            }
        }
        try endingQuietly(cancel) { try settleLitDisplay(timeout: waitForSensor ? 2.0 : 0.9, cancel: cancel) }
        if delivered, cancel?.isCancelled == true { throw GestureHubError("Cancelled after sending hinge", code: "unconfirmed") }
    }

    /// SpringBoard 시험 도구(SBSDisplayToolService)는 자세만 바꾸고 가상 힌지 센서는 그대로 둔다. 그래서 `monitormotion`
    /// (`liveHingeAngle`)이 펼친 기기에서도 0°를 읽었다(iPhone Duo iOS 27.2 실측). 같은 각도를 Virtualization
    /// `hinge-slider-control`로도 보내 센서를 자세와 맞추고, 센서가 움직임을 마칠 때까지(최대 `settle`초) 다시 읽어 확인한다.
    /// 맞지 않으면 한 번만 다시 보낸다. 실패해도 자세는 이미 바뀌었으므로 던지지 않는다.
    func syncHingeSensor(position: Double, cancel: CancellationFlag? = nil) {
        let degrees = HingeSensorSync.degrees(position: position)
        for _ in 0..<HingeSensorSync.attempts {
            if cancel?.isCancelled == true { return }
            do {
                try whileInputOpen {
                    guard hingePosition == position else { throw CancellationError() }
                    try SimulatorXPC.sendVendorDeviceControl(session: session, dispatcher: dispatcher, source: HingeSensorSync.source,
                                                             type: "range", value: degrees)
                }
            } catch { return }
            // 보낸 직전에는 스트림이 이전 값을 먼저 내므로, 센서가 멈출 때까지 짧게 거듭 읽는다.
            let deadline = Date().addingTimeInterval(HingeSensorSync.settle)
            repeat {
                GestureRunner.sleep(for: 0.15, cancel: cancel)
                if cancel?.isCancelled == true { return }
                let observed = try? SimulatorXPC.readLiveHingeAngle(session: session, udid: udid, timeout: 1, cancel: cancel)
                if HingeSensorSync.agrees(target: degrees, observed: observed) { return }
            } while Date() < deadline
        }
    }

    /// 화면 전환 애니메이션이 끝나 한 화면만 켜진 상태가 두 번 이어질 때까지(최대 2초) 기다리고, 그 화면으로 옮긴다.
    @discardableResult
    public func settleLitDisplay(timeout: TimeInterval = 2) -> UInt32? {
        // 플래그가 없으면 던지지 않는다.
        try? settleLitDisplay(timeout: timeout, cancel: nil)
    }

    /// settleLitDisplay(timeout:)과 같고, 취소되면 CancellationError를 던진다.
    @discardableResult
    public func settleLitDisplay(timeout: TimeInterval = 2, cancel: CancellationFlag?) throws -> UInt32? {
        let deadline = Date().addingTimeInterval(timeout)
        var last: UInt32?
        var steady = 0
        repeat {
            let levels = displayLevels()
            let lit = levels.filter { $0.value >= Self.offThreshold }.map(\.key)
            if lit.count == 1 {
                steady = lit[0] == last ? steady + 1 : 1
                last = lit[0]
                if steady >= 2 { break }
            } else {
                steady = 0
                last = nil
            }
            GestureRunner.sleep(for: 0.12, cancel: cancel)
            try cancel?.check()
        } while Date() < deadline
        return followLitDisplay()
    }

    /// 지금 켜진(미러링 중인) 화면이 바깥 화면인지 안쪽 화면인지. 작은 화면이 바깥 화면이다.
    public var currentDisplayRole: String? {
        let all = displays
        guard all.count >= 2, let current = all.first(where: \.isCurrent) else { return nil }
        let smallest = all.min { $0.pixelSize.width * $0.pixelSize.height < $1.pixelSize.width * $1.pixelSize.height }
        return current.screenID == smallest?.screenID ? String(localized: "바깥 화면") : String(localized: "안쪽 화면")
    }

    /// 화면별 평균 밝기(screenID → 0~1).
    func displayLevels() -> [UInt32: Double] {
        var levels: [UInt32: Double] = [:]
        for display in displays {
            guard let surface = session.copyFramebufferSurface(forScreenID: display.screenID),
                  let image = SurfaceImage.cgImage(from: surface) else { continue }
            levels[display.screenID] = Self.meanBrightness(image)
        }
        return levels
    }

    /// 접는 기기에서 내용이 그려지고 있는(켜진) 화면을 골라 미러링 대상으로 삼는다. 고른 screenID를 돌려준다.
    @discardableResult
    public func followLitDisplay() -> UInt32? {
        let candidates = displays
        guard candidates.count >= 2 else { return nil }
        let current = session.currentScreenID()
        let levels = displayLevels()
        guard let best = levels.max(by: { $0.value < $1.value }) else { return nil }
        // 꺼진 화면은 완전히 검다(0.000). 힌지가 움직이는 동안에는 두 화면 모두 내용이 있을 수 있으므로,
        // 지금 화면이 실제로 꺼졌을 때만 옮긴다. 밝기만 비교해 옮기면 어두운 앱에서 화면이 오락가락했다.
        let currentLevel = levels[current] ?? 0
        guard best.key != current, currentLevel < Self.offThreshold, best.value >= Self.offThreshold else { return current }
        session.selectScreenID(best.key)
        return best.key
    }

    /// 화면별 평균 밝기(디버그용).
    public func displayBrightness() -> [(screenID: UInt32, brightness: Double)] {
        displays.compactMap { display in
            guard let surface = session.copyFramebufferSurface(forScreenID: display.screenID),
                  let image = SurfaceImage.cgImage(from: surface) else { return nil }
            return (display.screenID, Self.meanBrightness(image))
        }
    }

    /// 이보다 어두우면 꺼진 화면으로 본다(꺼진 화면은 0.000, 검은 배경 앱도 상태 막대·글자로 이보다 밝다).
    static let offThreshold = 0.002

    /// 화면의 평균 밝기(0~1). 꺼진 화면은 0에 가깝다.
    static func meanBrightness(_ image: CGImage) -> Double {
        let w = 32, h = 32
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &pixels, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return 0 }
        ctx.interpolationQuality = .low
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        var sum = 0
        for i in stride(from: 0, to: pixels.count, by: 4) { sum += Int(pixels[i]) + Int(pixels[i + 1]) + Int(pixels[i + 2]) }
        return Double(sum) / Double(w * h * 3 * 255)
    }
}

// MARK: - Rotation and display routing (devicectl `device info displays`)

extension DeviceOrientation {
    /// Clockwise quarter-turn order used by the simulator framebuffer (`rot0` ... `rot270`).
    public static let clockwiseOrder: [DeviceOrientation] = [.portrait, .landscapeRight, .portraitUpsideDown, .landscapeLeft]

    public var clockwiseIndex: Int {
        switch self {
        case .portrait: return 0
        case .landscapeRight: return 1
        case .portraitUpsideDown: return 2
        case .landscapeLeft: return 3
        }
    }

    /// Value for the foldable `orientation-picker-control` vendor HID control.
    public var vendorPickerValue: String {
        switch self {
        case .portrait: return "portrait"
        case .landscapeLeft: return "landscape-left"
        case .landscapeRight: return "landscape-right"
        case .portraitUpsideDown: return "pud"
        }
    }

    /// Framebuffer rotation the display reports for this pose. A foldable's inner screen is mounted a quarter turn off.
    public func screenRotation(inner: Bool) -> String {
        "rot\(((clockwiseIndex + (inner ? 1 : 0)) % 4) * 90)"
    }
}

/// Adds `active` from `backlightState` when devicectl leaves it out. `unknown` stays undecided.
public func normalizedSimulatorDisplay(_ display: [String: Any]) -> [String: Any] {
    var r = display
    if (r["active"] as? Bool) == nil, let state = r["backlightState"] as? String, state != "unknown" { r["active"] = state == "activeOn" }
    return r
}

/// Picks the integrated display that input and rotation go to.
///
/// iOS 26.5 single-screen simulators report `backlightState: "unknown"` with no `active` key, so a lone primary
/// display with an unknown or omitted backlight is still the routed display.
public func routedIntegratedDisplay(_ integrated: [[String: Any]]) -> [String: Any]? {
    let displays = integrated.map(normalizedSimulatorDisplay)
    if let active = displays.first(where: { $0["active"] as? Bool == true }) { return active }
    guard displays.count == 1, let only = displays.first, (only["active"] as? Bool) == nil,
          only["primary"] as? Bool == true else { return nil }
    let backlight = only["backlightState"] as? String
    guard backlight == nil || backlight == "unknown" else { return nil }
    return only
}

/// One reading of the routed display's framebuffer rotation.
public struct SimulatorRotationObservation: Equatable, Sendable {
    public let display: String
    public let rotation: String
    public let foldable: Bool
    public let primary: Bool

    public init(display: String, rotation: String, foldable: Bool, primary: Bool) {
        (self.display, self.rotation, self.foldable, self.primary) = (display, rotation, foldable, primary)
    }

    /// Reads the `displays` array of `devicectl device info displays`.
    public static func read(_ displays: [[String: Any]]) -> Self? {
        let integrated = displays.filter { ($0["type"] as? [String: Any])?["integrated"] != nil }
        guard let active = routedIntegratedDisplay(integrated), let rotation = active["currentOrientation"] as? String,
              ["rot0", "rot90", "rot180", "rot270"].contains(rotation) else { return nil }
        return Self(display: String(describing: active["displayId"] ?? "main"), rotation: rotation,
                    foldable: integrated.count > 1, primary: active["primary"] as? Bool ?? true)
    }

    /// The device pose this framebuffer rotation means. A foldable's outer (primary) screen at `rot0` is ambiguous.
    public var inferredOrientation: DeviceOrientation? {
        guard !(foldable && primary && rotation == "rot0") else { return nil }
        return DeviceOrientation.clockwiseOrder.first { $0.screenRotation(inner: foldable && !primary) == rotation }
    }
}

/// Tracks the last pose sent to a device so that relative turns and the presented frame stay consistent while the guest
/// has not confirmed the rotation yet.
public struct SimulatorRotationState: Sendable {
    public private(set) var reference: DeviceOrientation?
    public private(set) var presentation: DeviceOrientation?
    public private(set) var pendingGuest: DeviceOrientation?
    public private(set) var lastObservation: SimulatorRotationObservation?

    public init() {}

    public var nextClockwise: DeviceOrientation {
        let order = DeviceOrientation.clockwiseOrder
        return order[((reference ?? .portrait).clockwiseIndex + 1) % 4]
    }

    public mutating func observe(_ observation: SimulatorRotationObservation?) {
        guard let observation else { return }
        if pendingGuest == observation.inferredOrientation { pendingGuest = nil }
        if presentation == nil, pendingGuest == nil, observation != lastObservation, let inferred = observation.inferredOrientation {
            reference = inferred
        }
        lastObservation = observation
    }

    public mutating func sent(_ orientation: DeviceOrientation, after observation: SimulatorRotationObservation?, presentsDevice: Bool = true) {
        reference = orientation
        presentation = presentsDevice ? orientation : nil
        pendingGuest = presentsDevice ? nil : orientation
        lastObservation = observation
    }

    private static let lock = NSLock()
    private static var states: [String: SimulatorRotationState] = [:]

    /// Rotation state per simulator UDID.
    public static func current(udid: String) -> SimulatorRotationState {
        lock.lock(); defer { lock.unlock() }
        return states[udid] ?? SimulatorRotationState()
    }

    static func store(_ state: SimulatorRotationState, udid: String) {
        lock.lock(); states[udid] = state; lock.unlock()
    }
}

/// A hinge angle and where it comes from.
package struct HingeReading: Equatable, Sendable {
    package enum Source: String, Sendable {
        /// Read from the motion service of the device.
        case motion
        /// The last position that was sent. The device did not tell its angle.
        case lastCommand = "last_command"
    }

    package let degrees: Double
    package let source: Source
}

extension DeviceController {
    /// Live hinge angle in degrees (0 closed ... 180 open flat). Falls back to the last sent hinge position when the
    /// simulator's motion service is unavailable. nil when neither is known.
    public func liveHingeAngle(timeout: TimeInterval = 2) -> Double? { hingeReading(timeout: timeout)?.degrees }

    /// The angle with its source, so that a caller never takes the last command for a measurement.
    package func hingeReading(timeout: TimeInterval = 2, cancel: CancellationFlag? = nil) -> HingeReading? {
        guard isFoldable else { return nil }
        if let angle = try? SimulatorXPC.readLiveHingeAngle(session: session, udid: udid, timeout: timeout, cancel: cancel) {
            return HingeReading(degrees: angle, source: .motion)
        }
        return hingePosition.map { HingeReading(degrees: $0 * 180, source: .lastCommand) }
    }

    /// The routed display's rotation, read from `devicectl device info displays`. nil when devicectl gives none.
    public func rotationObservation() -> SimulatorRotationObservation? {
        SimulatorDiagnostics.displays(udid: udid, gate: gate).flatMap(SimulatorRotationObservation.read)
    }

    /// Rotates the device. Foldables ignore `devicectl device orientation set`, so they get the
    /// `orientation-picker-control` vendor HID control; other devices use devicectl.
    ///
    /// Cancelled while the displays are read, it sends nothing and returns.
    public func setDeviceOrientation(_ orientation: DeviceOrientation, cancel: CancellationFlag? = nil) throws {
        try endingQuietly(cancel) { try sendOrientation(orientation, cancel: cancel) }
    }

    package func sendOrientation(_ orientation: DeviceOrientation, cancel: CancellationFlag?) throws {
        try cancel?.check()
        guard isFoldable else {
            try setDevicectlOrientation(orientation)
            sentOrientation = orientation
            return
        }
        let before = rotationObservation()
        try cancel?.check()
        var state = SimulatorRotationState.current(udid: udid)
        state.observe(before)
        try whileInputOpen {
            try cancel?.check()
            try SimulatorXPC.sendVendorDeviceControl(session: session, dispatcher: dispatcher, source: "orientation-picker-control",
                                                     type: "enum", value: orientation.vendorPickerValue)
        }
        state.sent(orientation, after: before)
        SimulatorRotationState.store(state, udid: udid)
        sentOrientation = orientation
    }

    /// Reads the displays until they show this pose. nil when the device does not say it: no reading, or the outer
    /// screen of a foldable, whose upright picture fits several poses.
    package func confirms(_ orientation: DeviceOrientation, timeout: TimeInterval = 2, cancel: CancellationFlag? = nil) -> Bool? {
        let deadline = Date().addingTimeInterval(timeout)
        var seen: Bool?
        repeat {
            if cancel?.isCancelled == true { return seen }
            guard let reading = rotationObservation() else { return seen }
            if let pose = reading.inferredOrientation {
                if pose == orientation { return true }
                seen = false
            }
            GestureRunner.sleep(for: 0.2, cancel: cancel)
        } while Date() < deadline
        return seen
    }
}
