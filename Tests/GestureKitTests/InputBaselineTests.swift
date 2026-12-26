import CoreGraphics
import Foundation
import SimBridge
import Testing
@testable import GestureCore
@testable import SimulatorEngine

/// What reaches the device without a cancellation flag and without a sink. These calls were written down from the code
/// before input could be cancelled, and this file ran on that code too (only `plainController` differs).
@Suite(.watchdog) struct InputBaselineTests {
    static let keyboards = ["en_US@sw=QWERTY;hw=Automatic", "ko_KR@sw=Korean;hw=Automatic", "emoji@sw=Emoji"]
    static let languageNotice = "notification AppleKeyboardsSettingsChangedNotification"

    private func plainController(_ session: GHDeviceSession) -> DeviceController {
        DeviceController(session: session, developerDir: "", sink: nil)
    }

    private func calls(_ family: InputFakeSession.Family, _ body: (DeviceController) throws -> Void) rethrows -> [String] {
        let session = InputFakeSession(family, keyboards: Self.keyboards)
        defer { session.cleanUp() }
        try body(plainController(session))
        return session.calls
    }

    @Test(arguments: [
        (HardwareButton.home, "button 0"), (.lock, "button 1"), (.side, "button 2"), (.siri, "button 3"),
        (.applePay, "button 4"), (.volumeUp, "usage c/e9"), (.volumeDown, "usage c/ea"),
    ])
    func buttons(button: HardwareButton, expected: String) throws {
        #expect(try calls(.other) { try $0.press(button, hold: 0) } == ["\(expected) down", "\(expected) up"])
    }

    @Test func usagesAndKeys() throws {
        #expect(try calls(.other) {
            try $0.hidUsage(page: 0x0B, usage: 0x2D, down: true)
            try $0.hidUsage(page: 0x0B, usage: 0x2D, down: false)
            try $0.toggleSoftwareKeyboard()
            try $0.key(4, down: true)
            try $0.key(4, down: false)
        } == ["usage b/2d down", "usage b/2d up", "usage c/b8 down", "usage c/b8 up", "key 4 down", "key 4 up"])
    }

    @Test func forwardedMacKeys() throws {
        let shift: UInt = 0x2_0002
        #expect(try calls(.other) {
            $0.forwardMacKeyEvent(MacKeyEvent(kind: .flagsChanged, keyCode: 0x38, rawModifierFlags: shift))
            $0.forwardMacKeyEvent(MacKeyEvent(kind: .keyDown, keyCode: 0, rawModifierFlags: shift))
            $0.forwardMacKeyEvent(MacKeyEvent(kind: .keyUp, keyCode: 0, rawModifierFlags: shift))
            $0.forwardMacKeyEvent(MacKeyEvent(kind: .keyDown, keyCode: 11, rawModifierFlags: shift))
            $0.releaseAllForwardedKeys()
            // Forwarded keys are queued; this one waits for them.
            try $0.key(6, down: true)
            try $0.key(6, down: false)
        } == ["key e1 down", "key 4 down", "key 4 up", "key 5 down", "key 5 up", "key e1 up", "key 6 down", "key 6 up"])
    }

    @Test func watchControls() throws {
        #expect(try calls(.watch) {
            try $0.apply(.crown(steps: 3))
            try $0.apply(.crown(steps: -2))
            try $0.apply(.crownPress(hold: 0))
            try $0.apply(.sideButton(hold: 0))
            try $0.apply(.actionButton(hold: 0))
            try $0.apply(.watchGesture(.doubleTap))
            try $0.apply(.watchGesture(.wristFlick))
        } == ["crown 1.0", "crown 1.0", "crown 1.0", "crown -1.0", "crown -1.0", "usage c/40 down", "usage c/40 up",
              "usage c/95 down", "usage c/95 up", "usage ff01/200 down", "usage ff01/200 up",
              "notification com.apple.Carousel.handGesture.doubleTap", "key 2c down", "key 2c up",
              "notification com.apple.Carousel.handGesture.wristFlick", "key 29 down", "key 29 up"])
    }

    @Test func remoteButtons() throws {
        #expect(try calls(.tv) { controller in
            for button in RemoteButton.allCases { try controller.apply(.remote(button)) }
        } == ["52", "51", "50", "4f", "28", "29", "2c"].flatMap { ["key \($0) down", "key \($0) up"] } + ["button 0 down", "button 0 up"])
    }

    @Test func visionControls() throws {
        #expect(try calls(.vision) {
            try $0.apply(.crown(steps: -2))
            try $0.apply(.crownPress(hold: 0))
        } == ["dial -1.0", "dial -1.0", "dialPress down", "dialPress up"])
        #expect(try calls(.vision) { try $0.apply(.tap(at: .center, hold: 0)) } == ["camera", "hands 00", "hands 01", "hands 00"])
        #expect(try calls(.vision) { try $0.apply(.drag(from: .center, to: NPoint(0.5, 0.2), duration: 0.05, style: .follow)) }
            == ["camera", "hands 00", "hands 01", "hands 01", "hands 01", "hands 01", "hands 00"])
        #expect(try calls(.vision) { try $0.apply(.zoom(at: .center, scale: 2, rotation: 0, duration: 0.05)) }
            == ["camera", "hands 00", "hands 11", "hands 11", "hands 11", "hands 11", "hands 00"])
        #expect(try calls(.vision) {
            try $0.apply(.cameraMove(right: 1, up: 0, forward: 0))
            try $0.apply(.cameraReset)
        } == ["camera", "camera"])
    }

    @Test func keyboardSettings() throws {
        #expect(try calls(.tv) { try $0.setHardwareKeyboard(connected: true) } == ["hardwareKeyboard true"])
        #expect(try calls(.tv) { try $0.setHardwareKeyboard(connected: false) }
            == ["hardwareKeyboard false", "key e1 down", "key e1 up"])
        #expect(try calls(.tv) { try $0.setInputLanguage("ko") } == ["language ko_KR", Self.languageNotice])
    }

    @Test func typing() throws {
        #expect(try calls(.tv) { try $0.typeText("aB") }
            == ["language en_US", Self.languageNotice, "key 4 down", "key 4 up",
                "key e1 down", "key 5 down", "key 5 up", "key e1 up"])
        // Starts in Korean and changes with Caps Lock: "a", then "가" as r and k.
        #expect(try calls(.tv) { try $0.typeText("a가", mode: .keys) }
            == ["language ko_KR", Self.languageNotice, "key 39 down", "key 39 up", "key 4 down", "key 4 up",
                "key 39 down", "key 39 up", "key 15 down", "key 15 up", "key e down", "key e up"])
    }

    @Test(arguments: GestureKind.allCases)
    func gestures(kind: GestureKind) throws {
        let spec = GestureSpec(kind: kind)
        var expected: [String] = []
        let sent = try calls(.other) { controller in
            expected = spec.plan(geometry: controller.geometry).samples.map { sample in
                let phase: GHTouchPhase = switch sample.phase { case .began: .began; case .moved: .moved; case .ended: .ended }
                return InputFakeSession.touches(sample.points.map(\.clamped.cgPoint), phase,
                                                sample.edge.map(DeviceController.bridgeEdge) ?? .none)
            }
            try GestureRunner(controller: controller).run(.gesture(spec))
        }
        #expect(!expected.isEmpty)
        #expect(sent == expected)
    }
}
