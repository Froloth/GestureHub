import Foundation
import SimBridge
import Testing
@testable import GestureCore
@testable import SimulatorEngine
@testable import SimulatorTurbo

/// `DeviceController.closeInput()`: lifts what the controller holds, and nothing follows.
@Suite(.watchdog) struct InputCloseTests {
    private func controller(_ family: InputFakeSession.Family = .phone, sink: InputRecordingSink,
                            session: InputFakeSession? = nil) -> DeviceController {
        DeviceController(session: session ?? InputFakeSession(family), developerDir: "", sink: sink)
    }

    private func expectClosed(_ result: Result<Void, any Error>?, _ controller: DeviceController,
                              sourceLocation: SourceLocation = #_sourceLocation) {
        guard case .failure(let error) = result else {
            Issue.record("Not refused: \(String(describing: result))", sourceLocation: sourceLocation)
            return
        }
        #expect(error.localizedDescription == "Input to \(controller.name) is closed", sourceLocation: sourceLocation)
    }

    private func expectRefused(_ controller: DeviceController, sourceLocation: SourceLocation = #_sourceLocation,
                               _ body: () throws -> Void) {
        expectClosed(Result { try body() }, controller, sourceLocation: sourceLocation)
    }

    @Test func duringADrag() throws {
        let sink = InputRecordingSink(), device = controller(sink: sink)
        var spec = GestureSpec(kind: .drag)
        spec.duration = 5
        let worker = InputWorker { try GestureRunner(controller: device).run(.gesture(spec)) }
        #expect(sink.wait { $0.count > 10 })
        device.closeInput()
        let atClose = sink.events
        #expect(device.isInputClosed)
        guard case .touch(let last) = atClose.last, case .touch(let before) = atClose.dropLast().last else {
            Issue.record("no touches")
            return
        }
        #expect(last.phase == .ended && before.phase == .moved)
        #expect(last.points == before.points)
        #expect(atClose.count { if case .touch(let sample) = $0 { sample.phase == .ended } else { false } } == 1)
        expectClosed(worker.result(), device)
        Thread.sleep(forTimeInterval: 1)
        #expect(sink.events == atClose)
    }

    struct Held: CustomTestStringConvertible, Sendable {
        var testDescription: String
        var family: InputFakeSession.Family
        var lift: InputEvent
        /// What reaches the bridge when the events are delivered (families without a helper process).
        var call: String
        var press: @Sendable (DeviceController) throws -> Void
    }

    static let held: [Held] = [
        Held(testDescription: "touch began", family: .other,
             lift: .touch(TouchSample(t: 0, phase: .ended, points: [NPoint(0.25, 0.75)])), call: "touch 2 edge 0 0.25000,0.75000") {
            try $0.send(TouchSample(t: 0, phase: .began, points: [NPoint(0.25, 0.75)]))
        },
        Held(testDescription: "pointer down", family: .other,
             lift: .touch(TouchSample(t: 0, phase: .ended, points: [NPoint(0.25, 0.75)])), call: "touch 2 edge 0 0.25000,0.75000") {
            _ = try SimulatorDeterministicTools.pointer(controller: $0, action: "down", nx: 0.25, ny: 0.75)
        },
        Held(testDescription: "key", family: .other, lift: .key(4, down: false), call: "key 4 up") { try $0.key(4, down: true) },
        Held(testDescription: "Mac key", family: .other, lift: .key(4, down: false), call: "key 4 up") {
            $0.forwardMacKeyEvent(MacKeyEvent(kind: .keyDown, keyCode: 0, rawModifierFlags: 0))
        },
        Held(testDescription: "button", family: .other, lift: .button(.volumeUp, down: false), call: "usage c/e9 up") {
            try $0.buttonEvent(.volumeUp, down: true)
        },
        Held(testDescription: "usage", family: .other, lift: .usage(page: 11, usage: 45, down: false), call: "usage b/2d up") {
            try $0.hidUsage(page: 11, usage: 45, down: true)
        },
        Held(testDescription: "keyboard usage", family: .other, lift: .usage(page: 12, usage: 0xB8, down: false), call: "usage c/b8 up") {
            try $0.keyboardUsage(page: 12, usage: 0xB8, down: true)
        },
        Held(testDescription: "dial press", family: .vision, lift: .dialPress(down: false), call: "dialPress up") {
            try $0.dialPress(down: true)
        },
        Held(testDescription: "pinch", family: .vision, lift: .visionHands(pinching: false), call: "hands 00") {
            try VisionInput(controller: $0).pinchBegan(at: .center, twoHanded: true)
        },
    ]

    @Test(arguments: held)
    func liftsWhatIsHeld(item: Held) throws {
        let session = InputFakeSession(item.family), sink = InputRecordingSink(delivers: true)
        defer {
            session.cleanUp()
            try? FileManager.default.removeItem(atPath: "/tmp/gesturehub-pointer-\(session.udid).json")
        }
        let device = controller(sink: sink, session: session)
        try item.press(device)
        #expect(sink.wait { $0.last?.lift == item.lift })
        let count = sink.events.count
        let closing = InputWorker { device.closeInput() }
        #expect(closing.result() != nil)
        device.closeInput()
        #expect(sink.events.count == count + 1)
        #expect(sink.events.last == item.lift)
        #expect(session.calls.last == item.call)
        #expect(session.calls.count == count + 1)
        expectRefused(device) { try device.key(5, down: true) }
        #expect(sink.events.count == count + 1)
    }

    @Test func liftsInTheReverseOrder() throws {
        let sink = InputRecordingSink(), device = controller(sink: sink)
        try device.key(Keyboard.leftShift, down: true)
        try device.key(4, down: true)
        try device.key(5, down: true)
        try device.key(4, down: false)
        device.closeInput()
        #expect(Array(sink.events.suffix(2)) == [.key(5, down: false), .key(Keyboard.leftShift, down: false)])
        #expect(sink.pressed.isEmpty)
    }

    @Test func waitsForTheEventInProgress() throws {
        let entered = DispatchSemaphore(value: 0), leave = DispatchSemaphore(value: 0)
        let sink = InputRecordingSink { event in
            guard event == .key(4, down: true) else { return }
            entered.signal()
            _ = leave.wait(timeout: .now() + InputRecordingSink.limit)
        }
        let device = controller(sink: sink)
        let typing = InputWorker {
            try device.key(4, down: true)
            try device.key(5, down: true)
        }
        try #require(entered.wait(timeout: .now() + InputRecordingSink.limit) == .success)
        let closing = InputWorker { device.closeInput() }
        let deadline = Date().addingTimeInterval(InputRecordingSink.limit)
        while !device.isInputClosed, Date() < deadline { usleep(500) }
        #expect(device.isInputClosed)
        #expect(closing.result(within: 0.1) == nil)
        #expect(sink.events == [.key(4, down: true)])
        leave.signal()
        #expect(closing.result() != nil)
        expectClosed(typing.result(), device)
        #expect(sink.events == [.key(4, down: true), .key(4, down: false)])
    }

    @Test func leavesTheKeysOfAnotherController() throws {
        let session = InputFakeSession(.other)
        let first = InputRecordingSink(delivers: true), second = InputRecordingSink(delivers: true)
        let closing = controller(sink: first, session: session), staying = controller(sink: second, session: session)
        try closing.key(4, down: true)
        try staying.key(5, down: true)
        closing.closeInput()
        #expect(first.events == [.key(4, down: true), .key(4, down: false)])
        #expect(second.pressed == [.key(5)])
        #expect(session.calls == ["key 4 down", "key 5 down", "key 4 up"])
        try staying.key(5, down: false)
        #expect(!staying.isInputClosed)
        #expect(session.calls.last == "key 5 up")
    }

    /// The known limit: one device has one key, so the first lift is the lift for both. Nobody keeps it down.
    @Test func theFirstLiftOfASharedKeyIsSent() throws {
        let session = InputFakeSession(.other)
        let first = DeviceController(session: session, developerDir: "", sink: nil)
        let second = DeviceController(session: session, developerDir: "", sink: nil)
        try first.key(Keyboard.leftShift, down: true)
        try second.key(Keyboard.leftShift, down: true)
        try second.key(Keyboard.leftShift, down: false)
        #expect(session.calls == ["key e1 down", "key e1 down", "key e1 up"])
        first.closeInput()
        #expect(session.calls.suffix(2) == ["key e1 up", "key e1 up"])
    }

    @Test func refusesEveryEventAndCommand() throws {
        let session = InputFakeSession(.vision, screens: 2, keyboards: InputBaselineTests.keyboards), sink = InputRecordingSink()
        defer { session.cleanUp() }
        let device = controller(sink: sink, session: session)
        let vision = try VisionInput(controller: device)
        device.closeInput()
        let calls: [(DeviceController) throws -> Void] = [
            { try $0.send(TouchSample(t: 0, phase: .began, points: [.center])) },
            { try $0.press(.home) },
            { try $0.key(4, down: true) },
            { try $0.hidUsage(page: 12, usage: 64, down: true) },
            { try $0.keyboardUsage(page: 12, usage: 64, down: true) },
            { try $0.apply(.crown(steps: 1)) },
            { try $0.apply(.crownPress(hold: 0)) },
            { try $0.setHinge(position: 1) },
            { try $0.setHardwareKeyboard(connected: true) },
            { try $0.setInputLanguage("ko") },
            { try $0.postNotification("x") },
            { try $0.apply(.cameraReset) },
            { _ in try vision.tap(at: .center) },
            { try $0.type("a") },
            { try $0.paste("a") },
            { try $0.setKeyboards([InputKeyboard("en_US")]) },
            { try $0.setOrientation(.portrait) },
            { try $0.setDevicectlOrientation(.portrait) },
            { try $0.shake() },
            { try $0.setAppearance(dark: true) },
            { try $0.setContentSize(.large) },
            { try $0.setIncreaseContrast(true) },
            { try $0.openURL("about:blank") },
            { try $0.launch(bundleID: "x") },
            { try $0.terminate(bundleID: "x") },
            { try $0.setLocation(latitude: 0, longitude: 0) },
            { try $0.push(bundleID: "x", payload: "{}") },
            { try $0.privacy(grant: true, service: "photos", bundleID: "x") },
            { try $0.overrideStatusBar(true) },
            { try $0.streamAppLogs(bundleID: "x") { _ in } },
            { try $0.launchWithConsolePTY(bundleID: "x") { _ in } },
            { _ = try $0.probeCapabilities() },
            { try $0.seedPhotos(imagePaths: ["x"]) },
            { try SimulatorBiometrics.perform(controller: $0, action: .enroll) },
            { try SimulatorBiometrics.perform(controller: $0, action: .match) },
            { try $0.install(appPath: "/x.app") },
            { try SimulatorDeterministicTools.setTrackpad(controller: $0, enabled: false) },
            { _ = try SimulatorDeterministicTools.fidelity(controller: $0) },
            { _ = try SimulatorDeterministicTools.applyEnvironment(controller: $0, appearance: "dark") },
            { _ = try SimulatorDeterministicTools.applyEnvironment(controller: $0, timezone: "UTC") },
            { _ = try SimulatorDeterministicTools.applyEnvironment(controller: $0, restart: true) },
            { try SimulatorNetworkManager.shared.setCapture(controller: $0, bundleID: "x", enabled: false) },
        ]
        for call in calls { expectRefused(device) { try call(device) } }
        device.releaseAllForwardedKeys()
        #expect(sink.events.isEmpty)
        #expect(session.calls.isEmpty)
    }
}
