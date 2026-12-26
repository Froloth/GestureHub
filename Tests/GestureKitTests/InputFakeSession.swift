import CoreGraphics
import Foundation
import GestureCore
import IOSurface
import SimBridge
@testable import SimulatorEngine

/// A device session without a device: fixed identity, no Indigo client, and a record of what would reach the device.
final class InputFakeSession: GHDeviceSession, @unchecked Sendable {
    enum Family: String {
        case phone = "iPhone", pad = "iPad", watch = "Apple Watch", tv = "Apple TV", vision = "Apple Vision", other = ""
    }

    private let identifier: String
    private let family: Family
    private let data: URL?
    private let lock = NSLock()
    private var recorded: [String] = []
    private var bright = false
    private var readCount = 0
    /// Refuses a call, given as in `calls`. Set before the controller is used.
    var refuses: ((String) -> Bool)?
    /// Called at every read with its number, before the result is returned.
    var onRead: ((Int) -> Void)?
    /// The same framebuffer at every read, so a wait for a steady screen ends at the second one.
    var isSteady = false
    /// 0: no framebuffer. 1: one screen. 2: a foldable.
    private let screens: Int

    /// `screens` gives framebuffers that change at every read, so a wait for a steady screen runs to its limit.
    init(_ family: Family = .other, udid: String = UUID().uuidString, screens: Int = 0, keyboards: [String]? = nil) {
        identifier = udid
        self.family = family
        self.screens = screens
        if let keyboards {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("input-\(UUID().uuidString)")
            let preferences = root.appendingPathComponent("Library/Preferences")
            try? FileManager.default.createDirectory(at: preferences, withIntermediateDirectories: true)
            Self.write(["AppleKeyboards": keyboards], to: preferences.appendingPathComponent(".GlobalPreferences.plist"))
            Self.write(["HWKeyboardCapsLockRomanSwitch": true],
                       to: preferences.appendingPathComponent("com.apple.keyboard.preferences.plist"))
            data = root
        } else {
            data = nil
        }
        super.init()
    }

    /// Removes the files that a test leaves for this device.
    func cleanUp() {
        if let data { try? FileManager.default.removeItem(at: data) }
        KeyboardStateCache.shared.forget(udid: identifier)
        try? FileManager.default.removeItem(at: VisionCameraStore.directory.appendingPathComponent("\(identifier).json"))
    }

    /// Calls that reached the bridge, in order.
    var calls: [String] { lock.withLock { recorded } }

    /// Reads of a framebuffer or of the device behind the accessibility adapter: shows that a wait polls.
    var reads: Int { lock.withLock { readCount } }

    private func record(_ call: String) throws {
        if refuses?(call) == true { throw NSError(domain: "InputFakeSession", code: 1) }
        lock.withLock { recorded.append(call) }
    }

    private func countRead() {
        let count = lock.withLock { readCount += 1; return readCount }
        onRead?(count)
    }

    private static func write(_ plist: [String: Any], to url: URL) {
        try? PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0).write(to: url)
    }

    private static func state(_ down: Bool) -> String { down ? "down" : "up" }

    static func touches(_ points: [CGPoint], _ phase: GHTouchPhase, _ edge: GHTouchEdge) -> String {
        "touch \(phase.rawValue) edge \(edge.rawValue) " + points.map { String(format: "%.5f,%.5f", $0.x, $0.y) }.joined(separator: " ")
    }

    // MARK: Identity

    override var udid: String { identifier }
    override var name: String { "Fake \(family.rawValue)" }
    override var productFamily: String { family.rawValue }
    override var modelIdentifier: String { "" }
    override var screenPixelSize: CGSize { CGSize(width: 1206, height: 2622) }
    override var screenScale: Double { 3 }
    override var isBooted: Bool { true }
    override func interfaceOrientation() -> Int { 1 }
    /// Not a simulator device, so every accessibility read fails.
    override var rawDevice: Any { countRead(); return NSObject() }
    override var dataPath: String? { data?.path }

    // MARK: Screens

    override func integratedDisplays() -> [GHDisplayInfo] {
        (0..<screens).map { index in
            let display = GHDisplayInfo()
            display.screenID = UInt32(index + 1)
            display.pixelSize = CGSize(width: 1000 * (index + 1), height: 2000)
            display.isCurrent = index == 0
            return display
        }
    }

    override func currentScreenID() -> UInt32 { 1 }
    override func currentDisplayUniqueID() -> String? { "FAKE" }
    override func selectScreenID(_ screenID: UInt32) -> Bool { true }
    override func copyFramebufferSurface() -> IOSurfaceRef? { screens == 0 ? nil : nextSurface() }
    override func copyFramebufferSurface(forScreenID screenID: UInt32) -> IOSurfaceRef? { screens == 0 ? nil : nextSurface() }

    private func nextSurface() -> IOSurfaceRef? {
        let width = 16, height = 32
        guard let surface = IOSurfaceCreate([
            kIOSurfaceWidth: width, kIOSurfaceHeight: height, kIOSurfaceBytesPerElement: 4, kIOSurfacePixelFormat: 0x4247_5241,
        ] as CFDictionary) else { return nil }
        countRead()
        let value: Int32 = lock.withLock { if !isSteady { bright.toggle() }; return bright ? 0xFF : 0x40 }
        IOSurfaceLock(surface, [], nil)
        memset(IOSurfaceGetBaseAddress(surface), value, IOSurfaceGetBytesPerRow(surface) * height)
        IOSurfaceUnlock(surface, [], nil)
        return surface
    }

    // MARK: Input

    override func sendTouches(_ normalizedPoints: [NSValue], phase: GHTouchPhase, edge: GHTouchEdge) throws {
        try record(Self.touches(normalizedPoints.map(\.pointValue), phase, edge))
    }

    override func send(_ button: GHHardwareButton, down: Bool) throws { try record("button \(button.rawValue) \(Self.state(down))") }

    override func sendHIDUsagePage(_ page: UInt32, usage: UInt32, down: Bool) throws {
        try record(String(format: "usage %x/%x ", page, usage) + Self.state(down))
    }

    override func sendKeyUsage(_ usage: UInt32, down: Bool) throws { try record(String(format: "key %x ", usage) + Self.state(down)) }
    override func sendDigitalCrownDelta(_ delta: Double) throws { try record("crown \(delta)") }
    override func sendDigitalDialDelta(_ delta: Double) throws { try record("dial \(delta)") }
    override func sendDialPressDown(_ down: Bool) throws { try record("dialPress \(Self.state(down))") }
    override func postDarwinNotification(_ name: String) throws { try record("notification \(name)") }
    override func setHardwareKeyboardConnected(_ connected: Bool) throws { try record("hardwareKeyboard \(connected)") }
    override func setKeyboardLanguage(_ language: String) throws { try record("language \(language)") }

    override func sendVisionCameraPosition(_ position: GHVisionVector, orientation: GHVisionQuaternion) throws { try record("camera") }

    override func sendVisionGazeOrigin(_ origin: GHVisionVector, direction: GHVisionVector,
                                       leftHand left: GHVisionHand, rightHand right: GHVisionHand) throws {
        try record("hands \(left.pinching.boolValue ? 1 : 0)\(right.pinching.boolValue ? 1 : 0)")
    }
}
