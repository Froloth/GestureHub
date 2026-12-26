import Foundation
import GestureCore
import SimulatorCoordination
import Testing
@testable import GestureAutomationServer
@testable import SimulatorEngine
@testable import SimulatorTurbo

@Suite(.watchdog) struct EngineRepairEvidence {
    @Test func lateLabLaunch() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let log = GestureLabLog(url: file)
        let base = Date()
        var elapsed = 0.0
        try log.waitForLaunch(offset: 0, now: { base.addingTimeInterval(elapsed) }, pause: { _ in
            elapsed += 9
            if elapsed == 18 { try? Data(#"{"kind":"launch"}"#.utf8).write(to: file) }
        })
        elapsed = 0
        #expect(throws: GestureHubError.self) {
            try log.waitForLaunch(offset: log.size, now: { base.addingTimeInterval(elapsed) }, pause: { _ in elapsed += 1 })
        }
        #expect(elapsed == 20)
        elapsed = 0
        let cancel = CancellationFlag()
        #expect(throws: CancellationError.self) {
            try log.waitForLaunch(offset: log.size, cancel: cancel, now: { base.addingTimeInterval(elapsed) }, pause: { _ in
                elapsed += 1
                cancel.cancel()
            })
        }
        #expect(elapsed == 1, "a cancelled self-test does not wait for the app")
    }

    /// F5: no command of a self-test starts after a cancel, and a cancel or the limit ends the one that runs.
    @Test(arguments: ["lookup", "terminate", "limit"]) func cancelledLab(_ step: String) throws {
        let store = connectionStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let folder = store.directory.path, flag = CancellationFlag()
        nonisolated(unsafe) var commands = [String]()
        func simctl(_ cancel: CancellationFlag) -> BoundedSimctl {
            let own = BoundedSimctl(cancel: cancel, seconds: step == "limit" ? 0.2 : 30)
            own.gate.beforeStart = { task in
                let command = task.arguments?[1] ?? ""
                commands.append(command)
                let isStuck = command == step || step == "limit"
                task.executableURL = URL(fileURLWithPath: "/bin/sh")
                task.arguments = ["-c", isStuck ? "sleep 25" : "echo \(folder)"]
                // The command runs and does not end by itself. A thread of its own comes also when the queues are full.
                guard command == "terminate" else { return }
                Thread.detachNewThread {
                    for _ in 0..<20_000 where !task.isRunning { usleep(1000) }
                    cancel.cancel()
                }
            }
            return own
        }
        var host = SimulatorCommandLine.Host(devices: { [.init(udid: "A", name: "Test", isBooted: true)] }, open: { id in
            DeviceController(session: InputFakeSession(.other, udid: id), developerDir: "", sink: InputRecordingSink())
        }, store: store) { _ in }
        host.lab = { udid, cancel in
            let log = try GestureLabLog(udid: udid, simctl: simctl(cancel))
            if step == "lookup" { cancel.cancel() }
            return log
        }
        let line = try SimulatorCommandLine(["selftest"], options: .init(owner: "test"), host: host, cancel: flag)
        if step == "limit" {
            #expect(throws: ShellTimeout.self) { try line.run() }
        } else {
            #expect(throws: CancellationError.self) { try line.run() }
        }
        #expect(commands == (step == "terminate" ? ["get_app_container", "terminate"] : ["get_app_container"]))
        #expect(store.leases().isEmpty)
    }

    @Test func consoleEffect() throws {
        let call = try AuditCall("new", "inspect", #"{"action":"logs","bundle_id":"com.example.demo","seconds":0.5,"console":true}"#)
        #expect(!call.isError && call.text.contains("effect: sent"), "\(call.text)")
        #expect(call.text.contains("whether the app started or why it exited"))
        #expect(call.effects.contains { $0.contains("--console-pty") })
    }

    @Test func missingConsoleApp() throws {
        let store = connectionStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        var commands = [[String]]()
        let server = GestureMCPServer(hub: nil, owner: "test", store: store, heartbeat: false, controllerFactory: { id in
            let device = DeviceController(session: InputFakeSession(.other, udid: id), developerDir: "", sink: InputRecordingSink())
            device.gate.beforeStart = { task in
                commands.append(task.arguments ?? [])
                task.executableURL = URL(fileURLWithPath: "/usr/bin/false")
                task.arguments = []
            }
            return device
        })
        defer { server.closeConnection() }
        let token = try #require(connectionAcquire(server, "A"))
        let result = connectionCall(server, ["token": token, "action": "logs", "bundle_id": "com.example.missing",
                                             "console": true, "filter": "hidden"], tool: "inspect", id: 2)
        let text = String(describing: result)
        #expect(result["isError"] as? Bool == true)
        #expect(text.contains("com.example.missing is not installed on A"))
        #expect(!text.contains("effect"))
        #expect(commands == [["simctl", "get_app_container", "A", "com.example.missing", "app"]])
    }

    @Test func reportsOnlyActingSteps() {
        func proof(_ action: StepAction, _ status: StepStatus) -> SimulatorCall.Proof {
            let script = Scenario(name: "audit", steps: [ScenarioStep(action)])
            let step = StepResult(index: 0, summary: "", status: status, duration: 0)
            return AppAction.scenarioProof(script, ScenarioReport(scenario: "audit", device: "A", results: [step], duration: 0))
        }
        #expect(proof(.wait(1), .passed) == .none)
        #expect(proof(.expectScreen(name: "a", tolerance: 0), .failed) == .none)
        #expect(proof(.expectScreen(name: "a", tolerance: 0), .recorded) == .sent)
        #expect(proof(.shake, .skipped) == .none)
        #expect(proof(.shake, .failed) == .partial)
    }
}
