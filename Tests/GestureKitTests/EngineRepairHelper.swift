import Darwin
import Foundation
import GestureCore
import os
import Testing
@testable import SimulatorEngine

@Suite(.watchdog) struct EngineRepairHelper {
    @Test func cancelledBuildAndClosedPipes() throws {
        let gate = SpawnGate(name: "test"), flag = CancellationFlag()
        var attempted: Process?
        gate.beforeStart = { attempted = $0; flag.cancel() }
        #expect(throws: CancellationError.self) {
            try InputDeadline.limited(2, cancel: flag) {
                try gate.run("/usr/bin/true", [])
            }
        }
        #expect(attempted?.processIdentifier == 0)
        gate.beforeStart = nil
        let fifo = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let created = mkfifo(fifo.path, 0o600)
        try #require(created == 0)
        defer { try? FileManager.default.removeItem(at: fifo) }
        #expect(throws: ShellTimeout.self) {
            try InputDeadline.limited(0.2, cancel: nil) {
                try gate.run("/bin/sh", ["-c", #"exec 1>&- 2>&- 3<>"$0"; read -t 5 -r line <&3"#, fifo.path], timeout: 30)
            }
        }
    }

    @Test(arguments: ["key", "usage", "keyboard usage", "button", "shift"])
    func lostDownReply(route: String) throws {
        final class Launch: @unchecked Sendable { var gate: SpawnGate? }
        let launch = Launch(), session = InputFakeSession(.phone)
        let sink = InputRecordingSink(delivers: true) { _ in launch.gate?.close() }
        let device = DeviceController(session: session, developerDir: "", sink: sink)
        launch.gate = device.gate
        let child = InputChild("/bin/sh", ["-c", """
            echo ready
            while read -r command; do
                case "$command" in
                    has*) echo "has no" ;;
                    *) exit 0 ;;
                esac
            done
            """])
        try device.dispatcher.attach(child.task)
        defer {
            if child.task.isRunning { child.task.terminate() }
            #expect(child.end())
        }
        #expect(throws: SimHIDDispatcher.Unanswered.self) {
            switch route {
            case "key": try device.key(4, down: true)
            case "usage": try device.hidUsage(page: 12, usage: 64, down: true)
            case "keyboard usage": try device.keyboardUsage(page: 7, usage: 4, down: true)
            case "button": try device.buttonEvent(.home, down: true)
            default: _ = try device.pressShiftViaHelper()
            }
        }
        #expect(sink.events.count == 2 && sink.pressed.isEmpty)
        #expect(device.unliftedInput.isEmpty)
        #expect(session.calls.count == 1 && session.calls.first?.hasSuffix(" up") == true)
    }

    @Test func lostShiftLiftsOnReplacementAndDetachesKeyboard() throws {
        let step = CancellationFlag(), session = InputFakeSession(.phone)
        let dispatcher = SimHIDDispatcher(udid: session.udid, gate: SpawnGate(name: "test"))
        let first = InputChild("/bin/sh", ["-c", """
            echo ready
            while read -r line; do
                case "$line" in
                    has*) echo 'has no' ;;
                    0x*) exit 0 ;;
                    *) echo ok ;;
                esac
            done
            """])
        let second = InputChild("/bin/sh", ["-c", "echo ready; while read -r line; do echo ok; done"])
        defer {
            for child in [first, second] where child.task.processIdentifier > 0 {
                if child.task.isRunning { child.task.terminate() }
                #expect(child.end())
            }
        }
        try dispatcher.attach(first.task) { line in
            if line.hasPrefix("0x") { step.cancel() }
        }
        let sent = OSAllocatedUnfairLock(initialState: [String]())
        let sink = InputRecordingSink(delivers: true) { event in
            guard case .key(_, down: false) = event else { return }
            #expect(step.isCancelled && SpawnGate.step == nil)
            #expect(InputDeadline.active?.seconds == 10 && InputDeadline.active?.cancel == nil)
            try dispatcher.attach(second.task) { line in
                if line != "keyboard reset" { sent.withLock { $0.append(line) } }
            }
        }
        let device = DeviceController(session: session, developerDir: "", sink: sink)
        #expect(throws: SimHIDDispatcher.Unanswered.self) {
            try SpawnGate.$step.withValue(step) { try device.setHardwareKeyboard(connected: false) }
        }
        let commands = sent.withLock { $0 }
        #expect(commands.count == 2)
        #expect(commands.first?.hasPrefix("0x7 0xE1 0 ") == true && commands.last == "keyboard off")
        #expect(device.unliftedInput.isEmpty)
    }

    @Test func noRetryAfterEOF() throws {
        let gate = SpawnGate(name: "test")
        let dispatcher = SimHIDDispatcher(udid: UUID().uuidString, gate: gate)
        let child = InputChild("/bin/sh", ["-c", "echo ready; read -r command; exit 0"])
        try dispatcher.attach(child.task)
        gate.close()
        // An already attached helper can receive the command. A second launch is refused by the closed gate.
        #expect(throws: SimHIDDispatcher.Unanswered.self) { try dispatcher.hinge(position: 0.25, duration: 0) }
        #expect(child.end())
    }

    @Test func oldEOFDoesNotCloseNewAttachment() throws {
        let gate = SpawnGate(name: "test")
        let dispatcher = SimHIDDispatcher(udid: UUID().uuidString, gate: gate)
        let script = ["-c", "echo ready; while read -r command; do echo ok; done"]
        let first = InputChild("/bin/sh", script), second = InputChild("/bin/sh", script)
        try dispatcher.attach(first.task)
        defer {
            for child in [first, second] where child.task.processIdentifier > 0 {
                if child.task.isRunning { child.task.terminate() }
                #expect(child.end())
            }
        }
        let output = try #require(first.task.standardOutput as? Pipe)
        let stale = try #require(output.fileHandleForReading.readabilityHandler)
        try dispatcher.attach(second.task)
        let eof = Pipe()
        try eof.fileHandleForWriting.close()
        stale(eof.fileHandleForReading)
        try dispatcher.hinge(position: 0.7, duration: 0)
    }

    @Test func hingeReplySurvivesCancellation() throws {
        let flag = CancellationFlag()
        let device = DeviceController(session: InputFakeSession(.phone, screens: 2), developerDir: "", sink: InputRecordingSink(delivers: true))
        let child = InputChild("/bin/sh", ["-c", "echo ready; while read -r command; do echo ok; done"])
        try device.dispatcher.attach(child.task) { line in
            if line.hasPrefix("hinge ") { flag.cancel() }
        }
        defer {
            if child.task.isRunning { child.task.terminate() }
            #expect(child.end())
        }
        #expect {
            try device.setHinge(position: 0.25, duration: 20, cancel: flag)
        } throws: { $0.localizedDescription.contains("after sending hinge") }
        #expect(device.hingePosition == 0.25)
        #expect(device.dispatcher.isRunning)
    }

    @Test func cancelledMoveAndLiftKeepHelperRoute() throws {
        let move = CancellationFlag(), lift = CancellationFlag()
        let session = InputFakeSession(.phone)
        let sink = InputRecordingSink(delivers: true) { event in
            if case .touch(let sample) = event, sample.phase == .ended { lift.cancel() }
        }
        let device = DeviceController(session: session, developerDir: "", sink: sink)
        let child = InputChild("/bin/sh", ["-c", """
            echo ready
            while read -r command; do
                case "$command" in
                    digitizer*) echo "digitizer no" ;;
                    *) echo ok ;;
                esac
            done
            """])
        var sent = [String]()
        try device.dispatcher.attach(child.task) { line in
            if line.hasPrefix("touch ") { sent.append(line) }
            if line.contains("0x4 ") { move.cancel() }
        }
        defer {
            if child.task.isRunning { child.task.terminate() }
            #expect(child.end())
        }
        try device.send(TouchSample(t: 0, phase: .began, points: [.center]))
        try device.send(TouchSample(t: 0, phase: .moved, points: [.center]), cancel: move)
        #expect(move.isCancelled && device.dispatcher.isRunning && device.isHolding(.fingers))
        try device.send(TouchSample(t: 0, phase: .ended, points: [.center]), cancel: lift)
        #expect(lift.isCancelled && device.dispatcher.isRunning && !device.isHolding(.fingers))
        #expect(sent.count == 3 && sent.last?.contains("0x3 0 ") == true)
        #expect(session.calls.isEmpty)
    }

    @Test func springBoardWaitCoversMovement() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let file = root.appendingPathComponent("Sources/SimulatorEngine/Resources/SimHelper/main.m")
        let source = try String(contentsOf: file, encoding: .utf8)
        #expect(source.contains("double timeout = fmax(15.0, duration + 10.0)"))
        #expect(source.contains("deadline = dispatch_time(DISPATCH_TIME_NOW, (int64_t)(timeout * NSEC_PER_SEC))"))
        #expect(source.contains("dispatch_semaphore_wait(done, deadline)"))
    }

    @Test func posePublishedAtDelivery() throws {
        let sink = InputRecordingSink()
        let device = DeviceController(session: InputFakeSession(.phone, screens: 2), developerDir: "", sink: sink)
        _ = try device.postHinge(position: 0, duration: 0)
        #expect(device.hingePosition == 0)
        _ = try device.postHinge(position: 1, duration: 0)
        #expect(device.hingePosition == 1)
        device.closeInput()
        #expect(throws: GestureHubError.self) { try device.postHinge(position: 0, duration: 0) }
        #expect(device.hingePosition == 1)
    }
}
