import Foundation
import GestureCore
import SimulatorCoordination
import Testing
@testable import GestureAutomationServer
@testable import SimulatorEngine

@Suite(.watchdog) struct EngineRepairCancellation {
    @Test func cancelAfterDown() throws {
        let store = connectionStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        final class Reference: @unchecked Sendable { weak var value: GestureMCPServer? }
        let target = Reference()
        let sink = InputRecordingSink { event in
            if case .touch(let sample) = event, sample.phase == .began {
                _ = target.value?.handleRequest(["method": "notifications/cancelled", "params": ["requestId": 2]])
            }
        }
        let server = GestureMCPServer(hub: nil, owner: "test", store: store, heartbeat: false, controllerFactory: {
            DeviceController(session: InputFakeSession(.other, udid: $0), developerDir: "", sink: sink)
        })
        target.value = server
        defer { server.closeConnection() }
        let token = try #require(connectionAcquire(server, "A"))
        let result = connectionCall(server, ["token": token, "action": "touch", "phase": "began",
                                             "points": [["x": 0.5, "y": 0.5]]], tool: "gesture", id: 2)
        #expect(result["isError"] as? Bool == true)
        #expect(String(describing: result).contains("after sending touch began"))
        #expect(sink.events.count == 2)
        #expect(sink.pressed.isEmpty)
    }

    @Test func priorFingerSurvivesCancelledMove() throws {
        let sink = InputRecordingSink()
        let device = DeviceController(session: InputFakeSession(), developerDir: "", sink: sink)
        defer { device.closeInput() }
        try device.send(TouchSample(t: 0, phase: .began, points: [.center]))
        #expect(throws: CancellationError.self) {
            try device.withInputScope { () throws -> Void in
                try device.send(TouchSample(t: 0, phase: .moved, points: [.center]))
                try device.buttonEvent(.home, down: true)
                throw CancellationError()
            }
        }
        #expect(sink.pressed == [.fingers])
    }

    @Test(arguments: [["hid", "12", "64"], ["keyboard", "caps"]])
    func cancelledBeforePress(words: [String]) throws {
        let store = connectionStore(), flag = CancellationFlag(), sink = InputRecordingSink()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let host = SimulatorCommandLine.Host(devices: { [.init(udid: "A", name: "test", isBooted: true)] }, open: {
            flag.cancel()
            return DeviceController(session: InputFakeSession(udid: $0), developerDir: "", sink: sink)
        }, store: store) { _ in Issue.record("Printed success") }
        let command = try SimulatorCommandLine(words, options: .init(owner: "test"), host: host, cancel: flag)
        #expect(throws: CancellationError.self) { try command.run() }
        #expect(flag.isCancelled && sink.events.isEmpty)
    }

    @Test func cancelDuringKeyboardWarmup() throws {
        let flag = CancellationFlag(), sink = InputRecordingSink()
        let device = DeviceController(session: InputFakeSession(.phone), developerDir: "", sink: sink)
        let child = InputChild("/bin/sh", ["-c", "echo ready; while read -r command; do echo 'has no'; done"])
        try device.dispatcher.attach(child.task) { line in
            if line.hasPrefix("has ") {
                #expect(InputDeadline.active?.cancel === flag)
                flag.cancel()
            }
        }
        defer {
            if child.task.isRunning { child.task.terminate() }
            #expect(child.end())
        }
        #expect(throws: CancellationError.self) {
            try device.preparedDown(keyboard: true, cancel: flag) { try device.key(4, down: true) }
        }
        #expect(flag.isCancelled && sink.events.isEmpty)
    }

    @Test func cancelledRawCommand() throws {
        let store = connectionStore(), cancel = CancellationFlag()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let sink = InputRecordingSink { event in
            if case .touch(let sample) = event, sample.phase == .began { cancel.cancel() }
        }
        let host = SimulatorCommandLine.Host(devices: { [.init(udid: "A", name: "test", isBooted: true)] }, open: {
            DeviceController(session: InputFakeSession(udid: $0), developerDir: "", sink: sink)
        }, store: store) { _ in Issue.record("Printed success") }
        let command = try SimulatorCommandLine(["touch", "began", "0.5,0.5"], options: .init(owner: "test"), host: host, cancel: cancel)
        #expect { try command.run() } throws: { $0.localizedDescription.contains("after sending touch began") }
        #expect(sink.events.count == 2)
        #expect(sink.pressed.isEmpty)
    }

    @Test func cancellationDuringAXWalk() {
        let flag = CancellationFlag()
        let device = DeviceController(session: InputFakeSession(), developerDir: "", sink: InputRecordingSink())
        let size = CGSize(width: 390, height: 900)
        let element = SimulatorAXElement(index: 0, role: "AXButton", label: "Continue",
                                         frame: CGRect(x: 5, y: 5, width: 120, height: 50), screenSize: size, actions: ["AXPress"])
        #expect(throws: CancellationError.self) {
            try device.axPerform(query: SimulatorAXQuery(label: "Continue"), action: .press, cancel: flag) { duringWalk in
                #expect(duringWalk === flag)
                flag.cancel()
                return SimulatorAXCapture(snapshot: .init(udid: "A", screenSize: size, elements: [element]), objects: [NSObject()])
            }
        }
        #expect(flag.isCancelled)
    }

    @Test func cancellationBeforeAXAndWebRotation() throws {
        let session = InputFakeSession(), sink = InputRecordingSink(), flag = CancellationFlag()
        let device = DeviceController(session: session, developerDir: "", sink: sink)
        flag.cancel()
        #expect(throws: CancellationError.self) {
            try device.axPerform(query: SimulatorAXQuery(label: "Continue"), action: .press, cancel: flag)
        }
        let args = try WebRequest.read("rotate", ["direction": "left"])
        #expect(throws: CancellationError.self) { try GestureWebHub().play("rotate", args, on: device, cancel: flag) }
        #expect(device.sentOrientation == nil)
        #expect(sink.events.isEmpty)
    }
}
