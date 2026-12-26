import Foundation
import GestureCore
import HubCatalog
import Testing
@testable import GestureAutomationServer
@testable import SimulatorEngine

@Suite(.watchdog) struct EngineRepairLimits {
    @Test func inputLimits() throws {
        #expect(SimulatorDefault.largestCrownSteps == 120_000)
        for (list, tool, input) in [
            ("new", "gesture", #"{"action":"vision_drag","x":0.5,"y":0.7,"x2":0.5,"y2":0.4,"seconds":1e308}"#),
            ("simulator", "gesture", #"{"action":"drag","x":0.5,"y":0.7,"x2":0.5,"y2":0.4,"seconds":"3600.1"}"#),
            ("legacy", "long_press", #"{"x":0.5,"y":0.5,"seconds":3601}"#),
            ("new", "input", #"{"action":"control","control":"crown","steps":-9223372036854775808}"#),
            ("simulator", "input", #"{"action":"control","control":"crown","value":-0.0}"#),
            ("legacy", "device_control", #"{"control":"crown","value":120001}"#)
        ] {
            let call = try AuditCall(list, tool, input, family: tool == "gesture" ? "Apple Vision" : "Apple Watch")
            #expect(call.isError)
            #expect(call.text.contains("out of range"), "\(call.text)")
            #expect(call.effects.isEmpty)
        }
        for words in [["crown", "-120001"], ["hid", "1", "2", "--hold", "1e308"],
                      ["hinge", "open", "--duration", "3601"], ["tap", "0.4", "0.5", "--wait", "3601"]] {
            #expect(throws: InputError.self) { try GestureMCPServer.catalog.command(words) }
        }
        _ = try GestureMCPServer.catalog.command(["crown", "-120000"])
        #expect(throws: InputError.self) { try WebRequest.read("hinge", ["seconds": 3601]) }
        _ = try WebRequest.read("net_mock_add", ["url": "/a", "latencyMs": 3_600_000])
        #expect(throws: InputError.self) { try WebRequest.read("net_mock_add", ["url": "/a", "latencyMs": Int.max]) }
        #expect(throws: InputError.self) { try GestureMCPServer.catalog.command(["net", "mock-add", "/a", "--latency", "3600001"]) }
    }

    @Test func longWaitsAreNotInput() throws {
        for words in [["logs", "a.b", "--seconds", "5400"], ["console", "a.b", "--seconds", "5400"],
                      ["ax", "wait", "--label", "Done", "--timeout", "5400"]] {
            _ = try GestureMCPServer.catalog.command(words)
        }
        func read(_ action: StepAction, _ rest: Double) throws {
            let file = try JSONEncoder().encode(Scenario(name: "Rest", steps: [ScenarioStep(action, pauseAfter: rest)]))
            let json = try #require(JSONSerialization.jsonObject(with: file) as? [String: Any])
            _ = try Arguments(json, for: ScenarioFile.entry)
        }
        try read(.wait(5400), 80700)
        try read(.wait(86100), 0)
        try read(.wait(0), 86100)
        #expect(throws: InputError.self) { try read(.wait(86101), 0) }
        #expect(throws: InputError.self) { try read(.wait(0), 86101) }
        #expect(throws: InputError.self) { try read(.wait(5401), 80700) }
        #expect(throws: InputError.self) { try read(.button(.home, hold: 3600), 82501) }
        #expect(throws: InputError.self) { try read(.button(.home, hold: 3601), 0) }
    }

    @Test func documentLimits() throws {
        for action in [StepAction.wait(86400), .control(.crown(steps: -120001)),
                       .touches(TouchSequence(samples: [TouchSample(t: 1e308, phase: .began, points: [.center])]))] {
            let file = try JSONEncoder().encode(Scenario(name: "Too long", steps: [ScenarioStep(action)]))
            let json = try #require(JSONSerialization.jsonObject(with: file) as? [String: Any])
            #expect(throws: InputError.self) { try Arguments(json, for: ScenarioFile.entry) }
        }
    }

    @Test func floorsAreListSpecific() throws {
        let size = CGSize(width: 390, height: 900)
        #expect(throws: GestureHubError.self) { try SimulatorAXGuideRenderer.gridSpacing(4, size: size, strict: true) }
        #expect(try SimulatorAXGuideRenderer.gridSpacing(4, size: size, strict: false) == 4.5)
        #expect(try SimulatorAXGuideRenderer.gridSpacing(4.5, size: size, strict: true) == 4.5)
        let examples: [(String, [String: Any])] = [
            ("gesture", ["action": "vision_tap", "x": 0.5, "y": 0.5, "seconds": 0.02] as [String: Any]),
            ("gesture", ["action": "vision_zoom", "x": 0.5, "y": 0.5, "scale": 0.01]),
            ("inspect", ["action": "screenshot", "quality": 0.01]),
            ("inspect", ["action": "screenshot", "guides": true, "grid_step": 1])
        ]
        for (tool, input) in examples {
            let call = input.merging(["token": "T"]) { _, right in right }
            #expect(throws: InputError.self) { try ServedList(GestureMCPServer.catalog).check(tool, call) }
            _ = try ServedList(GestureMCPServer.catalog, on: .simulator).check(tool, call)
        }
        _ = try GestureMCPServer.catalog.command(["vision", "tap", "0.5", "0.5", "--hold", "0.02"])
        _ = try GestureMCPServer.catalog.command(["vision", "zoom", "0.5", "0.5", "0.01"])
    }
}
