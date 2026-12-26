import CoreGraphics
import Foundation
import SimBridge
import Testing
@testable import GestureCore
@testable import SimulatorEngine
@testable import SimulatorTurbo

/// One function that is cancelled while it waits.
struct InputCancelCase: CustomTestStringConvertible, Sendable {
    enum Moment: Sendable {
        /// Right after the first event that meets the condition: the wait that follows it is the one to cut.
        case event(@Sendable (InputEvent) -> Bool)
        /// After it read the screen or the accessibility tree so many times.
        case polling(reads: Int)
    }

    var testDescription: String
    var family = InputFakeSession.Family.phone
    var screens = 0
    /// A function with a result throws; one without returns.
    var hasResult = false
    var moment: Moment
    var run: @Sendable (DeviceController, CancellationFlag) throws -> Void

    init(_ name: String, _ family: InputFakeSession.Family = .phone, screens: Int = 0, hasResult: Bool = false, at moment: Moment,
         run: @escaping @Sendable (DeviceController, CancellationFlag) throws -> Void) {
        testDescription = name
        self.family = family
        self.screens = screens
        self.hasResult = hasResult
        self.moment = moment
        self.run = run
    }
}

/// Serialized, because each case measures how long a function goes on after `cancel()`.
@Suite(.serialized, .watchdog) struct InputCancelTests {
    static let press = InputCancelCase.Moment.event { $0.lift != nil }
    static let setting = InputCancelCase.Moment.event { $0 == .keyboardSetting }
    static let notice = InputCancelCase.Moment.event { if case .notification = $0 { true } else { false } }
    static let hinge = InputCancelCase.Moment.event { if case .hinge = $0 { true } else { false } }

    static let cases: [InputCancelCase] = [
        .init("press", at: press) { try $0.press(.home, hold: 20, cancel: $1) },
        .init("toggleSoftwareKeyboard", at: press) { try $0.toggleSoftwareKeyboard(cancel: $1) },
        .init("type, before the first key", at: notice) { try $0.type("a", cancel: $1) },
        .init("typeText, between keys", at: .event { $0 == .key(4, down: false) }) { try $0.typeText("ab", interval: 20, cancel: $1) },
        .init("typeText, with Shift and a key down", at: .event { $0 == .key(5, down: true) }) {
            try $0.typeText("B", interval: 20, cancel: $1)
        },
        .init("setInputLanguage", hasResult: true, at: setting) { try $0.setInputLanguage("ko", cancel: $1) },
        .init("setInputLanguage, settling", hasResult: true, at: notice) { try $0.setInputLanguage("ko", cancel: $1) },
        .init("nextInputLanguage", hasResult: true, at: notice) { try $0.nextInputLanguage(cancel: $1) },
        .init("setHardwareKeyboard on", at: setting) { try $0.setHardwareKeyboard(connected: true, cancel: $1) },
        .init("setHardwareKeyboard off", .tv, at: setting) { try $0.setHardwareKeyboard(connected: false, cancel: $1) },
        .init("apply crown", .watch, at: .event { $0 == .crown(1) }) { try $0.apply(.crown(steps: 1000), cancel: $1) },
        .init("apply crown press", .watch, at: press) { try $0.apply(.crownPress(hold: 20), cancel: $1) },
        .init("apply side button", .watch, at: press) { try $0.apply(.sideButton(hold: 20), cancel: $1) },
        .init("apply action button", at: press) { try $0.apply(.actionButton(hold: 20), cancel: $1) },
        .init("apply camera control", at: press) { try $0.apply(.cameraControl, cancel: $1) },
        .init("apply watch gesture", .watch, at: press) { try $0.apply(.watchGesture(.doubleTap), cancel: $1) },
        .init("apply remote", .tv, at: press) { try $0.apply(.remote(.up), cancel: $1) },
        .init("apply dial press", .vision, at: press) { try $0.apply(.crownPress(hold: 20), cancel: $1) },
        .init("apply hinge", screens: 2, at: hinge) { try $0.apply(.hinge(position: 0.5, duration: 0), cancel: $1) },
        .init("setHinge", screens: 2, at: hinge) { try $0.setHinge(position: 0.5, duration: 0, cancel: $1) },
        .init("settleLitDisplay", screens: 2, hasResult: true, at: .polling(reads: 3)) { try $0.settleLitDisplay(timeout: 20, cancel: $1) },
        .init("apply Vision tap", .vision, at: press) { try $0.apply(.tap(at: .center, hold: 20), cancel: $1) },
        .init("VisionInput.tap", .vision, at: press) { try VisionInput(controller: $0).tap(at: .center, hold: 20, cancel: $1) },
        .init("VisionInput.drag, holding", .vision, at: press) {
            try VisionInput(controller: $0).drag(from: .center, to: NPoint(0.5, 0.2), duration: 1, holdBefore: 20, cancel: $1)
        },
        .init("apply Vision drag", .vision, at: press) {
            try $0.apply(.drag(from: .center, to: NPoint(0.5, 0.2), duration: 20, style: .scroll), cancel: $1)
        },
        .init("VisionInput.zoom", .vision, at: press) {
            try VisionInput(controller: $0).zoom(at: .center, scale: 2, duration: 20, cancel: $1)
        },
        .init("VisionInput.hover", .vision, at: .event { $0 == .visionCamera }) {
            try VisionInput(controller: $0).hover(at: .center, cancel: $1)
        },
        .init("VisionInput.pinchBegan", .vision, at: .event { $0 == .visionHands(pinching: false) }) {
            let input = try VisionInput(controller: $0)
            input.dwell = 20
            try input.pinchBegan(at: .center, cancel: $1)
        },
        .init("stableScreen", screens: 1, hasResult: true, at: .polling(reads: 3)) {
            _ = try GestureRunner(controller: $0).stableScreen(timeout: 20, cancel: $1)
        },
        .init("run expectScreen", screens: 1, at: .polling(reads: 3)) {
            try GestureRunner(controller: $0).run(.expectScreen(name: "x", tolerance: 0, region: nil), cancel: $1)
        },
        .init("run button", at: press) { try GestureRunner(controller: $0).run(.button(.home, hold: 20), cancel: $1) },
        .init("run text", at: notice) { try GestureRunner(controller: $0).run(.text("a"), cancel: $1) },
        .init("run control", .watch, at: press) { try GestureRunner(controller: $0).run(.control(.sideButton(hold: 20)), cancel: $1) },
        .init("run Vision", .vision, at: press) { try GestureRunner(controller: $0).run(.vision(.tap(at: .center, hold: 20)), cancel: $1) },
        .init("run long press", at: press) {
            var spec = GestureSpec(kind: .longPress)
            spec.pressDuration = 20
            try GestureRunner(controller: $0).run(.gesture(spec), cancel: $1)
        },
        .init("axWait", hasResult: true, at: .polling(reads: 1)) {
            try $0.axWait(query: SimulatorAXQuery(label: "none"), timeout: 20, pollInterval: 20, cancel: $1)
        },
        .init("pointer click", hasResult: true, at: press) {
            _ = try SimulatorDeterministicTools.pointer(controller: $0, action: "click", cancel: $1)
        },
        .init("pointer scroll", hasResult: true, at: press) {
            _ = try SimulatorDeterministicTools.pointer(controller: $0, action: "scroll", cancel: $1)
        },
        .init("fold capture", screens: 2, hasResult: true, at: hinge) {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("\($0.udid).png")
            _ = try FoldableDualScreenshot.capture(controller: $0, baseOutputURL: file, settleSeconds: 20, cancel: $1)
        },
    ]

    /// Milliseconds from `cancel()` to the end of the function. nil when it had ended before: that attempt shows nothing.
    private func cancelOnce(_ item: InputCancelCase) throws -> Double? {
        let session = InputFakeSession(item.family, screens: item.screens, keyboards: InputBaselineTests.keyboards)
        defer {
            session.cleanUp()
            try? FileManager.default.removeItem(atPath: "/tmp/gesturehub-pointer-\(session.udid).json")
        }
        let sink = InputRecordingSink(), flag = CancellationFlag()
        let controller = DeviceController(session: session, developerDir: "", sink: sink)
        let worker = InputWorker { try item.run(controller, flag) }
        switch item.moment {
        case .event(let met):
            #expect(sink.wait { $0.contains(where: met) })
        case .polling(let reads):
            let deadline = Date().addingTimeInterval(InputRecordingSink.limit)
            while session.reads < reads, Date() < deadline { usleep(1000) }
            #expect(session.reads >= reads)
        }
        let cancelled = DispatchTime.now().uptimeNanoseconds
        flag.cancel()
        let result = try #require(worker.result())
        if item.hasResult {
            #expect(throws: CancellationError.self) { try result.get() }
        } else {
            #expect(throws: Never.self) { try result.get() }
        }
        #expect(sink.pressed.isEmpty)
        #expect(session.calls.isEmpty)
        let count = sink.events.count
        // Nothing of the function runs on after it ended.
        usleep(20_000)
        #expect(sink.events.count == count)
        return worker.endedAt > cancelled ? Double(worker.endedAt - cancelled) / 1_000_000 : nil
    }

    /// A function that goes on waiting takes its full wait at every attempt. A machine under load delays only some attempts.
    @Test(arguments: cases)
    func endsWithin100Milliseconds(item: InputCancelCase) throws {
        var measured: [Double?] = []
        for _ in 0..<8 {
            let time = try cancelOnce(item)
            measured.append(time)
            if let time, time <= 100 { return }
        }
        Issue.record("\(item.testDescription) ended \(measured) ms after cancel (nil: it was not waiting)")
    }

    /// Some functions first read the device with a child process. A cancel during that read comes before the first event.
    @Test(arguments: ["typeText", "typeText with Shift", "setInputLanguage", "setHardwareKeyboard off"])
    func aCancelWhileTheDeviceIsReadSendsNothing(name: String) throws {
        let isTyping = name.hasPrefix("typeText")
        // Without the files the lists come from `defaults` in the device.
        let session = InputFakeSession(.phone, keyboards: isTyping ? nil : InputBaselineTests.keyboards)
        defer { session.cleanUp() }
        if let data = session.dataPath {
            try FileManager.default.removeItem(atPath: data + "/Library/Preferences/com.apple.keyboard.preferences.plist")
        }
        let sink = InputRecordingSink(), flag = CancellationFlag()
        let controller = DeviceController(session: session, developerDir: "", sink: sink)
        controller.gate.beforeStart = { task in
            flag.cancel()
            task.executableURL = URL(fileURLWithPath: "/usr/bin/false")
        }
        defer { controller.gate.beforeStart = nil }
        switch name {
        case "typeText": try controller.typeText("a", cancel: flag)
        case "typeText with Shift": try controller.typeText("A", cancel: flag)
        case "setInputLanguage": #expect(throws: CancellationError.self) { try controller.setInputLanguage("ko", cancel: flag) }
        default: try controller.setHardwareKeyboard(connected: false, cancel: flag)
        }
        #expect(flag.isCancelled)
        #expect(sink.events.isEmpty)
    }

    @Test func aCancelledFlagSendsNothing() throws {
        let flag = CancellationFlag()
        flag.cancel()
        for item in Self.cases {
            let session = InputFakeSession(item.family, screens: item.screens, keyboards: InputBaselineTests.keyboards)
            defer { session.cleanUp() }
            let sink = InputRecordingSink()
            try? item.run(DeviceController(session: session, developerDir: "", sink: sink), flag)
            #expect(sink.events.isEmpty, "\(item.testDescription)")
        }
    }

    // MARK: A test that is cut short

    private func report(cancelAt moment: @escaping (Int) -> Bool, steps: [ScenarioStep]) -> (ScenarioReport, InputRecordingSink) {
        let sink = InputRecordingSink(), flag = CancellationFlag()
        let controller = DeviceController(session: InputFakeSession(.phone), developerDir: "", sink: sink)
        let report = GestureRunner(controller: controller).test(
            Scenario(name: "cut", steps: steps), context: ScenarioRunContext(), cancel: flag,
            onStep: { if moment($0) { flag.cancel() } }
        )
        return (report, sink)
    }

    @Test func aTestThatIsCutShortHasNotPassed() {
        let steps = [ScenarioStep(.button(.home, hold: 0), pauseAfter: 0), ScenarioStep(.button(.lock, hold: 0), pauseAfter: 0)]
        let (whole, _) = report(cancelAt: { _ in false }, steps: steps)
        #expect(whole.passed && whole.results.map(\.status) == [.passed, .passed])
        let (cut, sink) = report(cancelAt: { $0 == 1 }, steps: steps)
        #expect(!cut.passed)
        #expect(cut.results.map(\.status) == [.passed, .failed])
        #expect(sink.events == [.button(.home, down: true), .button(.home, down: false)])
    }

    @Test func aTestCancelledBetweenStepsHasNotPassed() {
        let flag = CancellationFlag()
        let controller = DeviceController(session: InputFakeSession(.phone), developerDir: "", sink: InputRecordingSink())
        let steps = (0..<3).map { _ in ScenarioStep(.button(.home, hold: 0), pauseAfter: 0) }
        let report = GestureRunner(controller: controller).test(
            Scenario(name: "cut", steps: steps), context: ScenarioRunContext(), cancel: flag, onResult: { _ in flag.cancel() }
        )
        #expect(!report.passed)
        #expect(report.results.map(\.status) == [.passed, .failed])
    }
}
