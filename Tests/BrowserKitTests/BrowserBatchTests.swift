import Foundation
import Testing
@testable import BrowserKit

/// `--batch` and the hosted browser area give a line the same answer.
@Suite struct BrowserBatchTests {
    private func batch(backend: String? = "chromium", engine: String? = nil, browser: String? = nil) -> BrowserBatch {
        BrowserBatch(backend: backend, engine: engine, browser: browser, environment: [:])
    }

    /// Terminal authority and the old JSON spellings go together. The same call over MCP is refused.
    @Test(arguments: ["take", "release"]) func aLineTakesControlAndAnMCPCallDoesNot(operation: String) throws {
        let line = #"{"action":"control","op":"\#(operation)","session":"work","owner":"me","wait":0.5}"#
        var calls: [[String: Any]] = []
        let reply = batch().reply(to: line) { args in
            calls.append(args)
            return ["content": [["type": "text", "text": "Done."]]]
        }
        #expect(reply?["text"] as? String == "Done." && reply?["error"] == nil)
        let sent = try #require(calls.first)
        let checked = try BrowserCatalog.checked(sent, on: .browserHub)
        #expect(checked["op"] as? String == operation && checked["owner"] as? String == "me")
        #expect(checked["wait"] as? Double == 0.5)
        let agent = mcpBrowserCall(sent) { _ in
            Issue.record("An MCP call took control.")
            return [:]
        }
        #expect(agent["isError"] as? Bool == true)
    }

    @Test func aScreenshotIsInlineAndAnErrorKeepsItsKind() {
        let image: [String: Any] = ["content": [["type": "text", "text": "Screenshot."], ["type": "image", "data": "/9j/2Q=="]]]
        let shown = batch().reply(to: #"{"action":"screenshot"}"#) { _ in image }
        #expect(shown as? [String: String] == ["text": "Screenshot.", "jpeg": "/9j/2Q=="])
        let busy: [String: Any] = ["content": [["type": "text", "text": "Wait."]], "isError": true, "structuredContent": ["kind": "busy"]]
        #expect(batch().reply(to: #"{"action":"quit"}"#) { _ in busy } as? [String: String] == ["error": "Wait.", "kind": "busy"])
        let unnamed: [String: Any] = ["content": [["type": "text", "text": "Lost."]], "isError": true]
        #expect(batch().reply(to: #"{"action":"quit"}"#) { _ in unnamed } as? [String: String] == ["error": "Lost.", "kind": "browser"])
    }

    @Test func aBadLineIsAnsweredWithoutACallAndABlankOneIsSkipped() {
        for line in ["[1]", "tabs", #"{"action":"tabs","engine":"devtools"}"#] {
            let reply = batch().reply(to: line) { _ in
                Issue.record("\(line) reached the browser.")
                return [:]
            }
            #expect(reply?["kind"] as? String == "invalidRequest", "\(line)")
        }
        #expect(batch().reply(to: "  ") { _ in [:] } == nil)
    }

    @Test func theBrowserOfTheBatchIsOnlyForAppleEvents() throws {
        let lines = batch(backend: nil, browser: "Safari")
        #expect(try lines.arguments(["action": "tabs"])["browser"] as? String == "Safari")
        #expect(try lines.arguments(["action": "tabs", "browser": "Other"])["browser"] as? String == "Other")
        #expect(try lines.arguments(["action": "tabs", "engine": "devtools"])["browser"] == nil)
        #expect(try lines.arguments(["action": "tabs", "backend": "webkit"])["browser"] == nil)
    }
}
