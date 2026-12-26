import Foundation
import SimBridge
import Testing
@testable import GestureCore
@testable import SimulatorEngine

/// The events that a sink sees. They are the calls of `InputBaselineTests` in the words of `InputEvent`, also for an iPhone,
/// whose events travel through the helper process and cannot be read at the bridge.
@Suite(.watchdog) struct InputEventTests {
    private func events(_ family: InputFakeSession.Family, screens: Int = 0,
                        _ body: (DeviceController) throws -> Void) rethrows -> [InputEvent] {
        let session = InputFakeSession(family, screens: screens, keyboards: InputBaselineTests.keyboards)
        defer { session.cleanUp() }
        let sink = InputRecordingSink()
        try body(DeviceController(session: session, developerDir: "", sink: sink))
        #expect(session.calls.isEmpty)
        #expect(sink.pressed.isEmpty)
        return sink.events
    }

    private func tap(_ usage: UInt32) -> [InputEvent] { [.key(usage, down: true), .key(usage, down: false)] }

    private func tap(_ page: UInt32, _ usage: UInt32) -> [InputEvent] {
        [.usage(page: page, usage: usage, down: true), .usage(page: page, usage: usage, down: false)]
    }

    @Test(arguments: [InputFakeSession.Family.phone, .other], HardwareButton.allCases)
    func buttons(family: InputFakeSession.Family, button: HardwareButton) throws {
        #expect(try events(family) { try $0.press(button, hold: 0) } == [.button(button, down: true), .button(button, down: false)])
    }

    @Test(arguments: [InputFakeSession.Family.phone, .other])
    func keysAndUsages(family: InputFakeSession.Family) throws {
        #expect(try events(family) {
            try $0.toggleSoftwareKeyboard()
            try $0.key(4, down: true)
            try $0.key(4, down: false)
            $0.forwardMacKeyEvent(MacKeyEvent(kind: .keyDown, keyCode: 11, rawModifierFlags: 0x2_0002))
            $0.releaseAllForwardedKeys()
            try $0.key(6, down: true)
            try $0.key(6, down: false)
        } == tap(0x0C, 0xB8) + tap(4) + [.key(0xE1, down: true), .key(5, down: true), .key(5, down: false), .key(0xE1, down: false)] + tap(6))
    }

    @Test func controls() throws {
        #expect(try events(.phone) {
            try $0.apply(.actionButton(hold: 0))
            try $0.apply(.cameraControl)
        } == tap(0x0B, 0x2D) + tap(0xFF00, 0x66))
        #expect(try events(.watch) {
            try $0.apply(.crown(steps: -2))
            try $0.apply(.crownPress(hold: 0))
            try $0.apply(.watchGesture(.doubleTap))
        } == [.crown(-1), .crown(-1)] + tap(0x0C, 0x40) + [.notification("com.apple.Carousel.handGesture.doubleTap")] + tap(0x2C))
        #expect(try events(.vision) {
            try $0.apply(.crown(steps: 2))
            try $0.apply(.crownPress(hold: 0))
        } == [.dial(1), .dial(1), .dialPress(down: true), .dialPress(down: false)])
        #expect(try events(.tv) {
            try $0.apply(.remote(.select))
            try $0.apply(.remote(.home))
        } == tap(0x28) + [.button(.home, down: true), .button(.home, down: false)])
        #expect(try events(.phone, screens: 2) { try $0.apply(.hinge(position: 0.5, duration: 0.2)) }
            == [.hinge(position: 0.5, duration: 0.2)])
    }

    @Test func vision() throws {
        let away = InputEvent.visionHands(pinching: false), pinch = InputEvent.visionHands(pinching: true)
        #expect(try events(.vision) { try $0.apply(.tap(at: .center, hold: 0)) } == [.visionCamera, away, pinch, away])
        #expect(try events(.vision) { try $0.apply(.zoom(at: .center, scale: 2, rotation: 30, duration: 0.05)) }
            == [.visionCamera, away, pinch, pinch, pinch, pinch, away])
        #expect(try events(.vision) { try $0.apply(.cameraReset) } == [.visionCamera])
    }

    @Test func keyboard() throws {
        let notice = InputEvent.notification("AppleKeyboardsSettingsChangedNotification")
        #expect(try events(.tv) { try $0.setHardwareKeyboard(connected: false) } == [.keyboardSetting] + tap(0xE1))
        #expect(try events(.phone) { try $0.setHardwareKeyboard(connected: true) } == [.keyboardSetting])
        #expect(try events(.phone) { try $0.setInputLanguage("ko") } == [.keyboardSetting, notice])
        #expect(try events(.phone) { try $0.typeText("aB") }
            == [.keyboardSetting, notice] + tap(4)
            + [.key(0xE1, down: true), .key(5, down: true), .key(5, down: false), .key(0xE1, down: false)])
    }

    @Test(arguments: GestureKind.allCases)
    func touchesAreTheSamplesOfThePlan(kind: GestureKind) throws {
        let spec = GestureSpec(kind: kind)
        var plan: [TouchSample] = []
        let sent = try events(.phone) {
            plan = spec.plan(geometry: $0.geometry).samples
            try GestureRunner(controller: $0).run(.gesture(spec))
        }
        #expect(!plan.isEmpty)
        #expect(sent == plan.map(InputEvent.touch))
    }

    @Test func aSinkThatThrowsStopsTheEvent() throws {
        let session = InputFakeSession(.other)
        let sink = InputRecordingSink(delivers: true) { _ in throw GestureHubError("refused") }
        let controller = DeviceController(session: session, developerDir: "", sink: sink)
        #expect(throws: GestureHubError.self) { try controller.key(4, down: true) }
        controller.closeInput()
        // Nothing was pressed, so there is nothing to lift.
        #expect(sink.events == [.key(4, down: true)])
        #expect(session.calls.isEmpty)
    }
}
