import Foundation
import GestureCore
import SimulatorCoordination
@testable import SimulatorTurbo
import Testing
@testable import GestureAutomationServer
@testable import SimulatorEngine

@Suite(.watchdog) struct EngineRepairRuns {
    private typealias Line = SimulatorCommandLine

    private func scenario(_ store: LeaseStore) throws -> URL {
        try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
        let file = store.directory.appendingPathComponent("scenario.json")
        let step = ScenarioStep(.button(.home, hold: 0.01), pauseAfter: 0)
        try Scenario(name: "Run", steps: [step, ScenarioStep(.button(.home, hold: 0.01), pauseAfter: 0)]).save(to: file)
        return file
    }

    @Test("sim-R16 result", arguments: [false, true], [false, true]) func interruptedJUnit(all: Bool, cancel: Bool) throws {
        let store = connectionStore(), flag = CancellationFlag()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let file = try scenario(store), xml = store.directory.appendingPathComponent("result.xml")
        let sink = InputRecordingSink { event in
            if case .button(_, down: true) = event {
                if cancel { flag.cancel() } else if let lease = store.lease(for: "B") { _ = try store.release(token: lease.token) }
            }
        }
        let host = Line.Host(devices: {
            (all ? ["A", "B"] : ["B"]).map { .init(udid: $0, name: $0, isBooted: true) }
        }, open: {
            DeviceController(session: InputFakeSession(.other, udid: $0), developerDir: "", sink: $0 == "B" ? sink : InputRecordingSink())
        }, store: store) { _ in }
        let words = ["run", file.path, "--junit", xml.path] + (all ? ["--all-devices"] : [])
        let line = try Line(words, options: .init(owner: "test"), host: host, cancel: flag)
        let reason = cancel ? "Cancelled" : "step 2"
        #expect { try line.run() } throws: { $0.localizedDescription.contains(reason) }
        let report = try String(contentsOf: xml, encoding: .utf8)
        #expect(report.components(separatedBy: "<testsuite ").count == (all ? 3 : 2))
        #expect(report.contains("<failure") && report.contains(reason))
        #expect(sink.events.count == 2 && sink.pressed.isEmpty)
    }

    @Test func mcpLosesLease() throws {
        let store = connectionStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let file = try scenario(store)
        let sink = InputRecordingSink { event in
            if case .button(_, down: true) = event, let lease = store.lease(for: "A") {
                _ = try store.release(token: lease.token)
            }
        }
        let server = GestureMCPServer(hub: nil, owner: "test", store: store, heartbeat: false, controllerFactory: {
            DeviceController(session: InputFakeSession(.other, udid: $0), developerDir: "", sink: sink)
        })
        defer { server.closeConnection() }
        let token = try #require(connectionAcquire(server, "A"))
        let result = connectionCall(server, ["token": token, "action": "scenario", "path": file.path], tool: "app", id: 2)
        #expect(result["isError"] as? Bool == true && String(describing: result).contains("step 2"))
        #expect(sink.events.count == 2 && sink.pressed.isEmpty)
    }

    @Test(arguments: [false, true])
    func windowScenarioStopsQuietlyOnlyAfterCancel(cancel: Bool) throws {
        let flag = CancellationFlag()
        let sink = InputRecordingSink { _ in
            if cancel { flag.cancel() }
            throw GestureHubError("step failed")
        }
        let device = DeviceController(session: InputFakeSession(), developerDir: "", sink: sink)
        let runner = GestureRunner(controller: device)
        let step = ScenarioStep(.button(.home, hold: 0), pauseAfter: 0)
        let script = Scenario(name: "Stop", steps: [step, step])
        var started = [Int]()
        let outcome = Result { try runner.run(script, cancel: flag) { started.append($0) } }
        if cancel {
            try outcome.get()
        } else {
            #expect { try outcome.get() } throws: { $0.localizedDescription == "step failed" }
        }
        #expect(started == [0] && sink.events.count == 1)
    }

    @Test func monkeyLosesLease() throws {
        let store = connectionStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let sink = InputRecordingSink { _ in
            if let lease = store.lease(for: "A") { _ = try store.release(token: lease.token) }
        }
        var progress = [String]()
        let host = Line.Host(devices: { [.init(udid: "A", name: "Test", isBooted: true)] }, open: { id in
            let device = DeviceController(session: InputFakeSession(.other, udid: id), developerDir: "", sink: sink)
            device.gate.beforeStart = { task in
                task.executableURL = URL(fileURLWithPath: "/usr/bin/true")
                task.arguments = []
            }
            return device
        }, store: store) { progress.append($0) }
        let line = try Line(["monkey", "--app", "a.b", "--count", "2", "--seed", "42", "--out",
                             store.directory.appendingPathComponent("monkey.json").path], options: .init(owner: "test"), host: host)
        #expect { try line.run() } throws: { $0.localizedDescription.contains("gesture 2") }
        #expect(!sink.events.isEmpty && sink.pressed.isEmpty)
        #expect(progress.count == 2)
    }

    @Test func labRenewsAndStops() throws {
        let store = connectionStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let lease = try store.acquire(.init(udid: "A", owner: "test", ttl: 5))
        let device = DeviceController(session: InputFakeSession(.other, udid: "A"), developerDir: "", sink: InputRecordingSink())
        let host = Line.Host(devices: { [] }, open: { _ in device }, store: store) { _ in }
        let line = try Line(["selftest"], options: .init(owner: "test"), host: host)
        let log = GestureLabLog(url: store.directory.appendingPathComponent("lab.jsonl"))
        let cases = (1...2).map { LabTestCase(String($0), .wait(0), expect: [], settle: 0) }
        var seen = [Int]()
        #expect {
            try GestureRunner(controller: device).runLabSuite(cases, log: log, cancel: nil,
                                                              beforeGesture: line.gestureCheck(device, token: lease.token)) { index, _ in
                seen.append(index)
                #expect((store.lease(token: lease.token)?.expiresAt ?? .distantPast) > lease.expiresAt)
                _ = try? store.release(token: lease.token)
            }
        } throws: { $0.localizedDescription.contains("gesture 2") }
        #expect(seen == [0])
    }
}
