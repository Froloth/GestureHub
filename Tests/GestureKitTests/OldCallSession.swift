import CoreGraphics
import Foundation
import GestureCore
import IOSurface
import SimBridge
@testable import SimulatorEngine

/// A device without a device for `OldCallTests`: it writes down each touch, key, notification and command with all its
/// values, and starts no real program.
final class OldCallSession: GHDeviceSession, InputSink, @unchecked Sendable {
    private let identifier: String
    private let family: String
    private let folder: URL
    private let screens: Int
    private let lock = NSLock()
    private var recorded: [String] = []
    private var time = 0.0
    private var children = 0
    /// What `defaults write` left, for the settings that a call reads back.
    private var settings: [String: String] = [:]
    var keepsSettings = true

    /// `folder` holds the files of the call. `screens`: 0 for no framebuffer, 2 for a foldable.
    init(udid: String, family: String, screens: Int, folder: URL) {
        identifier = udid
        self.family = family
        self.screens = screens
        self.folder = folder
        super.init()
    }

    /// What reached the device. A run of samples of the same kind shows its first one, its number and its last one.
    var effects: [String] {
        var out: [String] = [], run: [String] = []
        func close() {
            if run.count > 2 { out += [run[0], "… \(run.count - 2) more", run[run.count - 1]] } else { out += run }
            run = []
        }
        for call in lock.withLock({ recorded }) {
            let kind = call.split(separator: "|")[0]
            if !call.contains("|") || run.first.map({ $0.split(separator: "|")[0] != kind }) == true { close() }
            if call.contains("|") { run.append(call) } else { out.append(call) }
        }
        close()
        return out
    }

    func record(_ call: String) { lock.withLock { recorded.append(call) } }

    // MARK: Commands

    /// Replaces each child by a shell that prints a fixed answer. The helper process answers every request with yes.
    func replace(_ task: Process) {
        let arguments = task.arguments ?? []
        let program = task.executableURL?.lastPathComponent ?? ""
        let line = ([program] + arguments).joined(separator: " ")
        let number = lock.withLock { children += 1; return children }
        let input = folder.appendingPathComponent("stdin-\(number)")
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        if arguments.contains("hidserve") {
            task.arguments = ["-c", """
            echo ready
            while read -r a rest; do
              case "$a" in
                has|digitizer) echo "$a yes" ;;
                *) echo "$a $rest" >> "$0"; echo ok ;;
              esac
            done
            """, helperFile.path]
            return
        }
        record("run \(line)")
        if task.standardInput is Pipe {
            task.arguments = ["-c", "cat > \"$0\"; printf %s \"$1\"", input.path, answer(to: arguments)]
        } else {
            task.arguments = ["-c", "printf %s \"$1\"", "sh", answer(to: arguments)]
        }
    }

    var helperFile: URL { folder.appendingPathComponent("helper") }

    /// The text that went into a command and into the helper, in order.
    var inputs: [String] {
        let files = (0...lock.withLock { children }).map { folder.appendingPathComponent("stdin-\($0)") }
        let texts = files.compactMap { try? String(contentsOf: $0, encoding: .utf8) }.map { "input \($0)" }
        let helper = (try? String(contentsOf: helperFile, encoding: .utf8)) ?? ""
        let lines = helper.split(separator: "\n").map { "helper \($0)" }
        // The engine sends this one from a queue of its own, so its place among the others changes from run to run.
        let reset = "helper keyboard reset"
        return texts + lines.filter { $0 == reset } + lines.filter { $0 != reset }
    }

    private func answer(to arguments: [String]) -> String {
        if arguments.suffix(2) == ["launchctl", "list"] { return "321\t0\tUIKitApplication:com.example.demo[1a2b][rb-legacy]\n" }
        if arguments.contains("get_app_container") { return folder.appendingPathComponent("Demo.app").path + "\n" }
        if arguments.contains("stream") || arguments.contains("--console-pty") { return "first line\nsecond line\n" }
        if let verb = arguments.firstIndex(where: { ["write", "read", "delete"].contains($0) }), verb + 2 < arguments.count {
            return setting(arguments[verb], arguments[verb + 2], arguments.last ?? "")
        }
        if arguments == ["export", "com.apple.iphonesimulator", "-"] {
            let kept = lock.withLock { settings }
            let data = try? PropertyListSerialization.data(fromPropertyList: kept, format: .xml, options: 0)
            return data.map { String(decoding: $0, as: UTF8.self) } ?? ""
        }
        guard arguments.contains("ui"), let setting = arguments.last else { return "" }
        return ["appearance": "dark\n", "content_size": "large\n", "increase_contrast": "disabled\n"][setting] ?? ""
    }

    private static let kept: Set<String> = ["timezone", "ReduceMotionEnabled", "GraphicsQualityOverride", "CapturePointer",
                                            "AssistiveTouchMouseEnabled"]

    private func setting(_ verb: String, _ key: String, _ value: String) -> String {
        lock.withLock {
            guard keepsSettings, Self.kept.contains(key) else { return "" }
            if verb == "write" { settings[key] = ["true": "1", "false": "0"][value] ?? value }
            if verb == "delete" { settings[key] = nil }
            return verb == "read" ? settings[key] ?? "" : ""
        }
    }

    // MARK: Identity

    override var udid: String { identifier }
    override var name: String { "Old \(family)" }
    override var productFamily: String { family }
    override var modelIdentifier: String { "" }
    override var screenPixelSize: CGSize { CGSize(width: 1000, height: 2000) }
    override var screenScale: Double { 2 }
    override var isBooted: Bool { true }
    override func interfaceOrientation() -> Int { 1 }
    /// Not a simulator device, so every accessibility read fails.
    override var rawDevice: Any { NSObject() }
    override var dataPath: String? { folder.appendingPathComponent("data").path }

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
    override func copyFramebufferSurface() -> IOSurfaceRef? { screens == 0 ? nil : surface() }
    override func copyFramebufferSurface(forScreenID screenID: UInt32) -> IOSurfaceRef? { screens == 0 ? nil : surface() }

    private func surface() -> IOSurfaceRef? {
        let height = 256
        guard let surface = IOSurfaceCreate([
            kIOSurfaceWidth: 128, kIOSurfaceHeight: height, kIOSurfaceBytesPerElement: 4, kIOSurfacePixelFormat: 0x4247_5241
        ] as CFDictionary) else { return nil }
        IOSurfaceLock(surface, [], nil)
        memset(IOSurfaceGetBaseAddress(surface), 0xC0, IOSurfaceGetBytesPerRow(surface) * height)
        IOSurfaceUnlock(surface, [], nil)
        return surface
    }

    // MARK: Input

    /// Only here is the planned time of a touch visible.
    func willSend(_ event: InputEvent) throws -> Bool {
        if case .touch(let sample) = event { lock.withLock { time = sample.t } }
        return true
    }

    private static func state(_ down: Bool) -> String { down ? "down" : "up" }

    private static func text(_ vector: GHVisionVector) -> String {
        String(format: "%.3f,%.3f,%.3f", vector.x, vector.y, vector.z).replacingOccurrences(of: "-0.000", with: "0.000")
    }

    private static func text(_ hand: GHVisionHand) -> String { (hand.pinching.boolValue ? "pinch " : "open ") + text(hand.position) }

    override func sendTouches(_ normalizedPoints: [NSValue], phase: GHTouchPhase, edge: GHTouchEdge) throws {
        let points = normalizedPoints.map(\.pointValue).map { String(format: "%.4f,%.4f", $0.x, $0.y) }
        let at = lock.withLock { time }
        record("touch \(phase.rawValue) edge \(edge.rawValue)| \(points.joined(separator: " ")) at \(String(format: "%.3f", at)) s")
    }

    override func send(_ button: GHHardwareButton, down: Bool) throws { record("button \(button.rawValue) \(Self.state(down))") }

    override func sendHIDUsagePage(_ page: UInt32, usage: UInt32, down: Bool) throws {
        record(String(format: "usage %x/%x ", page, usage) + Self.state(down))
    }

    override func sendKeyUsage(_ usage: UInt32, down: Bool) throws { record(String(format: "key %x ", usage) + Self.state(down)) }
    override func sendDigitalCrownDelta(_ delta: Double) throws { record("crown \(delta)") }
    override func sendDigitalDialDelta(_ delta: Double) throws { record("dial \(delta)") }
    override func sendDialPressDown(_ down: Bool) throws { record("dialPress \(Self.state(down))") }
    override func postDarwinNotification(_ name: String) throws { record("notification \(name)") }
    override func setHardwareKeyboardConnected(_ connected: Bool) throws { record("hardwareKeyboard \(connected)") }
    override func setKeyboardLanguage(_ language: String) throws { record("language \(language)") }

    override func sendVisionCameraPosition(_ position: GHVisionVector, orientation: GHVisionQuaternion) throws {
        let turn = [orientation.x, orientation.y, orientation.z, orientation.w].map { String(format: "%.3f", abs($0)) }
        record("camera| \(Self.text(position)) turn \(turn.joined(separator: ","))")
    }

    override func sendVisionGazeOrigin(_ origin: GHVisionVector, direction: GHVisionVector,
                                       leftHand left: GHVisionHand, rightHand right: GHVisionHand) throws {
        let hands = "\(left.pinching.boolValue ? 1 : 0)\(right.pinching.boolValue ? 1 : 0)"
        record("hands \(hands)| gaze \(Self.text(direction)) left \(Self.text(left)) right \(Self.text(right))")
    }
}
