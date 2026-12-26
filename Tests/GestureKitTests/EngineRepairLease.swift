import Foundation
import GestureCore
import SimulatorCoordination
import SimulatorTurbo
import Testing
@testable import GestureAutomationServer
@testable import SimulatorEngine

@Suite(.watchdog) struct EngineRepairLease {
    @Test(arguments: [true, false]) func renewalAndLossStopBeforeNextInput(protect: Bool) throws {
        let store = LeaseStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let lease = try store.acquire(.init(udid: "A", owner: "first", ttl: 5))
        let sink = InputRecordingSink()
        let device = DeviceController(session: InputFakeSession(.other, udid: "A"), developerDir: "", sink: sink)
        let down = TouchSample(t: 0, phase: .began, points: [.center])
        let scenario = Scenario(name: "Run", steps: [
            ScenarioStep(.touches(TouchSequence(samples: [down])), pauseAfter: 0),
            ScenarioStep(.button(.home, hold: 0), pauseAfter: 0)
        ])
        do {
            _ = try GestureRunner(controller: device).leasedTest(scenario, context: .init(), store: store,
                                                                token: lease.token, cancel: nil, onResult: { result in
                #expect(result.index == 0)
                #expect((store.lease(token: lease.token)?.expiresAt ?? .distantPast) > lease.expiresAt)
                #expect((store.lease(token: lease.token)?.expiresAt ?? .distantFuture) < Date().addingTimeInterval(310))
                if protect { try? store.protect(udid: "A", note: nil); return }
                _ = try? store.release(token: lease.token)
                _ = try? store.acquire(.init(udid: "A", owner: "second"))
            })
            Issue.record("Used a different lease")
        } catch {
            #expect(error.localizedDescription.contains("step 2"))
        }
        #expect(store.lease(for: "A")?.owner == (protect ? "first" : "second"))
        #expect(sink.events.count == 2)
        #expect(sink.pressed.isEmpty)
    }

    @Test func expiryBeforeCommandLaunch() throws {
        final class Clock: @unchecked Sendable { var value = Date() }
        let clock = Clock(), store = connectionStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let lease = try store.acquire(.init(udid: "A", owner: "first"))
        let device = DeviceController(session: InputFakeSession(udid: "A"), developerDir: "", sink: InputRecordingSink())
        var child: Process?
        device.gate.beforeStart = { task in
            task.executableURL = URL(fileURLWithPath: "/usr/bin/true")
            task.arguments = []
            child = task
            clock.value = .distantFuture
        }
        let scenario = Scenario(name: "Run", steps: [ScenarioStep(.shake, pauseAfter: 0)])
        #expect {
            try GestureRunner(controller: device).leasedTest(scenario, context: .init(), store: store,
                                                           token: lease.token, cancel: nil, now: { clock.value })
        } throws: { $0.localizedDescription.contains("step 1") }
        #expect(child != nil && child?.isRunning == false && child?.processIdentifier == 0)
    }

    @Test func commandLifetime() throws {
        let store = connectionStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let plan: [([String], Double)] = [
            (["longpress", "0.5", "0.4", "--duration", "900"], 1200),
            (["button", "side", "--hold", "600"], 900),
            (["type", String(repeating: "a", count: 8000)], 660),
            (["hinge", "open", "--duration", "3600"], 3900),
            (["console", "a.b", "--seconds", "5400"], 5700),
            (["console", "a.b", "--seconds", "0"], 86400)
        ]
        for (words, expected) in plan {
            for owned in [true, false] {
                let token = owned ? nil : try store.acquire(.init(udid: "A", owner: "test", ttl: 5)).token
                defer { if let token { _ = try? store.release(token: token) } }
                var remaining = 0.0
                let host = SimulatorCommandLine.Host(devices: { [.init(udid: "A", name: "Test", isBooted: true)] }, open: { id in
                    remaining = store.lease(for: id)?.expiresAt.timeIntervalSinceNow ?? 0
                    throw GestureHubError("stop here")
                }, store: store) { _ in }
                let line = try SimulatorCommandLine(words + (token.map { ["--lease", $0] } ?? []), options: .init(owner: "test"), host: host)
                #expect { try line.run() } throws: { $0.localizedDescription == "stop here" }
                #expect(abs(remaining - (owned ? max(3600, expected) : expected)) < 5)
            }
        }
    }

    @Test func composedStepTooLong() {
        var spec = GestureSpec(kind: .tap)
        spec.taps = 20
        spec.tapInterval = 3600
        spec.pressDuration = 3600
        let scenario = Scenario(name: "Too long", steps: [ScenarioStep(.gesture(spec))])
        #expect(throws: GestureHubError.self) { try SimulatorLimits.checkStepDurations(scenario) }
    }

    @Test func expiredStepNeverStarts() throws {
        let store = LeaseStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let lease = try store.acquire(.init(udid: "A", owner: "first"))
        let sink = InputRecordingSink()
        let device = DeviceController(session: InputFakeSession(.other, udid: "A"), developerDir: "", sink: sink)
        let script = Scenario(name: "Run", steps: [ScenarioStep(.button(.home, hold: 0), pauseAfter: 0)])
        #expect {
            try GestureRunner(controller: device).leasedTest(script, context: .init(), store: store,
                                                           token: lease.token, cancel: nil, now: { .distantFuture })
        } throws: { $0.localizedDescription.contains("step 1") }
        #expect(sink.events.isEmpty)
    }
}
