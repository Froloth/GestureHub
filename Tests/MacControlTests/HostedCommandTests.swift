import AppKit
import Foundation
@testable import HubApproval
import HubCore
@testable import MacControl
import Testing

struct HostedCommandTests {
    @Test func guidesReopen() throws {
        try MacConfigurationSlot.process.install(hostedConfiguration(AreaTests.areaURL))
        let call = MacCall(AgentSession())
        defer { call.closeInput() }
        for word in ["--request-accessibility", "--request-screen-recording"] {
            let command = try #require(MacCommand([word]))
            let gate = PermissionGate()
            var prompts = 0
            var guides: [String] = []
            var request = PermissionRequests()
            request.accessibility = { gate.requestOnce(.accessibility, granted: { false }, ask: { prompts += 1 }) }
            request.screen = { _ in gate.requestOnce(.screenRecording, granted: { false }, ask: { prompts += 1 }) }
            for _ in 0..<2 {
                _ = command.permissionResponse(call, request: request) { guides.append($0.rawValue) }
            }
            let guide = word == "--request-accessibility" ? "--accessibility-guide" : "--screen-recording-guide"
            #expect(guides == [guide, guide] && prompts == 1)
        }
    }

    @Test func approveNamesTheClient() throws {
        try MacConfigurationSlot.process.install(hostedConfiguration(AreaTests.areaURL))
        let call = MacCall(AgentSession(label: "Codex"))
        defer { call.closeInput() }
        let command = try #require(MacCommand(["--approve", "Example", "org.example"]))
        var asked: [String] = []
        // Its own gate: other tests compare the count of the shared one at the same time.
        let gate = PermissionGate()
        let answer = command.approve(call, gate: gate) { name, bundleID, client, _ in
            asked = [name, bundleID ?? "", client]
            return .always
        }
        #expect(asked == ["Example", "org.example", "Codex"] && gate.count(.approval) == 1)
        #expect(answer.dict("result")?["exit"] as? Int == 2)
    }

    @Test func parentLabel() {
        let app = URL(fileURLWithPath: "/Example.app")
        #expect(MacConfiguration.agentLabel("terminal") { [app] } == "Example")
        #expect(MacConfiguration.agentLabel("Codex") { [app] } == "Codex")
    }

    @Test func privateWords() throws {
        let cases = [
            ["--mode", "--help"], ["--mode"], ["--approve", "Example", "org.example"], ["--status", "--json"],
            ["--request-accessibility"], ["--request-screen-recording"], ["--permissions"], ["--daemon"],
            ["--accessibility-guide"], ["--screen-recording-guide", "host"], ["--quit-daemon"], ["--update"]
        ]
        for words in cases {
            let command = try #require(MacCommand(words))
            let roundTrip = try #require(MacCommand(request: command.request))
            #expect(roundTrip.word.rawValue == words.first)
            #expect(roundTrip.arguments == Array(words.dropFirst()))
        }
        #expect(MacCommand(["--help"]) == nil && MacCommand([]) == nil)
        #expect(MacCommand(["--approve"]) == nil)
        let status = try #require(MacCommand(["--status"]))
        var request = status.request
        for param: [String: Any] in [
            ["word": "--hidden", "arguments": []], ["word": "--status", "arguments": ["--other"]],
            ["word": "--approve", "arguments": [42]], ["word": "--permissions", "arguments": ["extra"]],
            ["word": "--mode", "arguments": [], "hidden": true]
        ] {
            request["params"] = param
            #expect(MacCommand(request: request) == nil)
        }
        request = status.request
        request["unknown"] = true
        #expect(MacCommand(request: request) == nil)
    }
}
