import Foundation
import SimBridge
import Testing
@testable import GestureCore
@testable import SimulatorEngine
@testable import SimulatorTurbo

/// The faults that the first version of cancel and `closeInput()` had. Each test here fails with that version.
@Suite(.watchdog) struct InputRepairTests {
    private struct Refused: Error {}

    private func controller(_ session: InputFakeSession, _ sink: InputRecordingSink = InputRecordingSink(delivers: true)) -> DeviceController {
        DeviceController(session: session, developerDir: "", sink: sink)
    }

    // MARK: A lift that fails

    @Test func aSecondCloseTriesAFailedLiftAgain() throws {
        let session = InputFakeSession(.other), device = controller(session)
        var failures = 1
        session.refuses = { call in
            guard call == "key 4 up", failures > 0 else { return false }
            failures -= 1
            return true
        }
        try device.key(4, down: true)
        try device.key(5, down: true)
        device.closeInput()
        #expect(session.calls == ["key 4 down", "key 5 down", "key 5 up"])
        device.closeInput()
        #expect(session.calls.last == "key 4 up")
        device.closeInput()
        #expect(session.calls.count == 4)
    }

    @Test func aFailedPinchEndCanBeRepeated() throws {
        let session = InputFakeSession(.vision), device = controller(session)
        defer { session.cleanUp() }
        let input = try VisionInput(controller: device)
        try input.pinchBegan(at: .center)
        session.refuses = { $0 == "hands 00" }
        #expect(throws: (any Error).self) { try input.pinchEnded() }
        session.refuses = nil
        try input.pinchEnded()
        #expect(session.calls.last == "hands 00")
    }

    // MARK: An error in the middle, and nothing pressed yet

    @Test func anErrorInAGestureLiftsTheFinger() throws {
        let session = InputFakeSession(.other), device = controller(session)
        var moves = 0
        session.refuses = { call in
            guard call.hasPrefix("touch 1 ") else { return false }
            moves += 1
            return moves == 3
        }
        #expect(throws: (any Error).self) { try GestureRunner(controller: device).run(.gesture(GestureSpec(kind: .drag))) }
        #expect(session.calls.first?.hasPrefix("touch 0 ") == true)
        #expect(session.calls.last?.hasPrefix("touch 2 ") == true)
    }

    @Test func anErrorInTextLiftsShift() throws {
        let session = InputFakeSession(.other), device = controller(session)
        session.refuses = { $0 == "key 4 down" }
        #expect(throws: (any Error).self) { try device.typeText("A") }
        #expect(session.calls == ["key e1 down", "key e1 up"])
    }

    @Test func aGestureCancelledBeforeItsFirstEventKeepsAnEarlierFinger() throws {
        let sink = InputRecordingSink(), device = controller(InputFakeSession(.other), sink), flag = CancellationFlag()
        try device.send(TouchSample(t: 0, phase: .began, points: [.center]))
        flag.cancel()
        try GestureRunner(controller: device).play(GestureSpec(kind: .tap).plan(geometry: device.geometry), cancel: flag)
        #expect(sink.events.count == 1)
        #expect(sink.pressed == [.fingers])
    }

    @Test func aPinchCancelledBeforeItsFirstEventKeepsAnEarlierPinch() throws {
        let session = InputFakeSession(.vision), sink = InputRecordingSink(), flag = CancellationFlag()
        defer { session.cleanUp() }
        let input = try VisionInput(controller: controller(session, sink))
        try input.pinchBegan(at: .center)
        let count = sink.events.count
        flag.cancel()
        try input.pinchBegan(at: NPoint(0.2, 0.2), cancel: flag)
        try input.tap(at: NPoint(0.2, 0.2), cancel: flag)
        try input.drag(from: .center, to: NPoint(0.2, 0.2), cancel: flag)
        try input.zoom(at: .center, scale: 2, cancel: flag)
        #expect(sink.events.count == count)
        #expect(input.isPinching)
    }

    // MARK: Cancelled while a press is sent

    @Test func aPinchCancelledWhileItIsSentIsLifted() throws {
        let session = InputFakeSession(.vision), flag = CancellationFlag()
        defer { session.cleanUp() }
        let sink = InputRecordingSink { if $0 == .visionHands(pinching: true) { flag.cancel() } }
        let input = try VisionInput(controller: controller(session, sink))
        try input.pinchBegan(at: .center, cancel: flag)
        #expect(sink.events.last == .visionHands(pinching: false))
        #expect(!input.isPinching)
    }

    @Test func aPointerDownCancelledWhileItIsSentIsLifted() throws {
        let session = InputFakeSession(.other), flag = CancellationFlag()
        let sink = InputRecordingSink { _ in flag.cancel() }
        defer { try? FileManager.default.removeItem(atPath: "/tmp/gesturehub-pointer-\(session.udid).json") }
        #expect(throws: CancellationError.self) {
            try SimulatorDeterministicTools.pointer(controller: controller(session, sink), action: "down", cancel: flag)
        }
        #expect(sink.events.count == 2)
        #expect(sink.pressed.isEmpty)
    }

    // MARK: Results after a cancel

    @Test func aSteadyScreenAfterACancelIsNoResult() throws {
        let session = InputFakeSession(.other, screens: 1), flag = CancellationFlag()
        session.isSteady = true
        session.onRead = { if $0 == 2 { flag.cancel() } }
        #expect(throws: CancellationError.self) { _ = try GestureRunner(controller: controller(session)).stableScreen(cancel: flag) }
        #expect(session.reads == 2)
    }

    @Test func aCancelledScreenCheckWritesNoBaseline() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("input-baselines-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let session = InputFakeSession(.other, screens: 1), flag = CancellationFlag()
        session.isSteady = true
        session.onRead = { if $0 == 2 { flag.cancel() } }
        let steps = [ScenarioStep(.expectScreen(name: "x", tolerance: 0, region: nil), pauseAfter: 0)]
        let report = GestureRunner(controller: controller(session)).test(
            Scenario(name: "cut", steps: steps), context: ScenarioRunContext(baselineDirectory: folder), cancel: flag
        )
        #expect(!report.passed)
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    // MARK: State after close

    @Test func aMacKeyAfterCloseIsNotTaken() {
        let sink = InputRecordingSink(), device = controller(InputFakeSession(.other), sink)
        device.closeInput()
        #expect(!device.forwardMacKeyEvent(MacKeyEvent(kind: .keyDown, keyCode: 0, rawModifierFlags: 0)))
        #expect(device.macKeyboard.pressedUsages.isEmpty)
        #expect(sink.events.isEmpty)
    }

    @Test func aRejectedPinchIsNoPinch() throws {
        let session = InputFakeSession(.vision)
        defer { session.cleanUp() }
        let sink = InputRecordingSink { if $0 == .visionHands(pinching: true) { throw Refused() } }
        let input = try VisionInput(controller: controller(session, sink))
        #expect(throws: Refused.self) { try input.pinchBegan(at: .center) }
        #expect(!input.isPinching)
    }

    @Test func aClosedControllerDoesNotPinch() throws {
        let session = InputFakeSession(.vision)
        defer { session.cleanUp() }
        let device = controller(session), input = try VisionInput(controller: device)
        try input.pinchBegan(at: .center)
        #expect(input.isPinching)
        device.closeInput()
        #expect(session.calls.last == "hands 00")
        #expect(!input.isPinching)
    }
}
