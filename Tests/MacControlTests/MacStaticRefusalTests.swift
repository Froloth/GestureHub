import Foundation
@testable import MacControl
import Testing

/// A server that runs no call gives the text of the app for the refusals that the arguments alone decide.
struct MacStaticRefusalTests {
    @Test(arguments: ["get_app_state", "act"], [
        "System Settings", " com.apple.KeychainAccess ", "com.apple.security.agent", "Simulator", "iPhone Mirroring",
        "00000000-0000-0000-0000-000000000000"
    ]) func isTheAnswerOfTheTool(_ tool: String, _ app: String) throws {
        try MacConfigurationSlot.process.install(hostedConfiguration(AreaTests.areaURL))
        var input: [String: Any] = ["app": app]
        if tool == "act" { input["actions"] = [["type": "press_key", "key": "tab"]] }
        let call = MacCall(AgentSession(), on: .new)
        let answer = callTool(tool, input, call: call, configuration: hostedConfiguration()) {
            Issue.record("The tool went on to the Mac")
            return false
        }
        let text = (answer.dicts("content") ?? []).compactMap { $0.str("text") }.joined(separator: "\n")
        #expect(MacRefusals.text(tool, input) == text)
    }

    @Test func theOwnAppIsRefusedForInputOnly() throws {
        try MacConfigurationSlot.process.install(hostedConfiguration(AreaTests.areaURL))
        let actions = [["type": "press_key", "key": "tab"]]
        for name in ["GestureHub", "GestureHub.app", "dev.gesturehub.GestureHub"] {
            #expect(MacRefusals.text("act", ["app": name, "actions": actions])?.contains("own windows") == true)
            #expect(MacRefusals.text("get_app_state", ["app": name]) == nil)
        }
    }

    /// Whether a Mac app of the name runs decides these.
    @Test(arguments: ["iPhone Backup", "TextEdit"]) func theStateDecides(_ app: String) throws {
        try MacConfigurationSlot.process.install(hostedConfiguration(AreaTests.areaURL))
        #expect(MacRefusals.text("get_app_state", ["app": app]) == nil)
    }
}
