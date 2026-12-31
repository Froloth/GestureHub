import Foundation
import HubCatalog
import Testing

/// The names of `docs/INTEGRATION.md` for the tools that have fields of their own.
struct ProgramContractTests {
    private func reply(_ info: [String: Any]?, isError: Bool = true) throws -> Data {
        var result: [String: Any] = ["content": [["type": "text", "text": "It did not work."]]]
        if isError { result["isError"] = true }
        result["structuredContent"] = info
        let message: [String: Any] = ["jsonrpc": "2.0", "id": 7, "result": result]
        return try JSONSerialization.data(withJSONObject: message, options: .sortedKeys)
    }

    private func info(_ reply: Data) throws -> [String: Any] {
        let message = try #require(JSONSerialization.jsonObject(with: reply) as? [String: Any])
        #expect(message["id"] as? Int == 7)
        let result = try #require(message["result"] as? [String: Any])
        return try #require(result["structuredContent"] as? [String: Any])
    }

    @Test(arguments: [
        (["code": "stale_ref", "kind": "browser", "effect": "refused"], "stale_ref"), (["kind": "timeout"], "timeout"),
        (["code": "timeout", "effect": "unverifiable"], "unconfirmed"), (["code": "effect_unknown"], "unconfirmed"),
        (["code": "resource_busy", "effect": "refused"], "busy"), (["kind": "invalidArguments"], "invalid_arguments"),
        (["kind": "missingTab"], "missing_tab"), (["kind": "javascript"], "failed"),
        (["effect": "sent", "hint": "Look again."], "unconfirmed"), (["effect": "partial"], "unconfirmed"),
        (["effect": "refused"], "refused"), (["effect": "none"], "refused"), ([:], "failed"), (nil, "failed")
    ] as [([String: String]?, String)])
    func everyErrorGetsAName(_ given: [String: String]?, _ code: String) throws {
        let named = try info(ProgramContract.naming(reply(given)))
        let error = try #require(named["error"] as? [String: Any])
        #expect(error["code"] as? String == code)
        #expect(error["message"] as? String == "It did not work.")
        // The fields of the tool stay.
        for (key, value) in given ?? [:] { #expect(named[key] as? String == value) }
    }

    /// The Mac tools say why in `recovery`.
    @Test(arguments: [
        ("invalid_call", "refused", "invalid_arguments"), ("resource_busy", "refused", "busy"),
        ("approval_denied", "refused", "approval_denied"), ("stale_target", "none", "stale_target"),
        ("stale_target", "partial", "unconfirmed"), ("unknown", "refused", "refused")
    ])
    func aReasonGivesTheName(_ reason: String, _ effect: String, _ code: String) throws {
        let named = try info(ProgramContract.naming(reply(["effect": effect, "recovery": ["reason": reason]])))
        #expect((named["error"] as? [String: Any])?["code"] as? String == code)
    }

    @Test func otherAnswersStayAsTheyAre() throws {
        let named = try reply(ProgramContract.error("no_runner", "None is alive."))
        #expect(ProgramContract.naming(named) == named)
        let good = try reply(["tabs": "\"isError\":true"], isError: false)
        #expect(ProgramContract.naming(good) == good)
        let wrong = Data(#"{"error":{"code":-32601,"message":"\"isError\":true"},"id":1,"jsonrpc":"2.0"}"#.utf8)
        #expect(ProgramContract.naming(wrong) == wrong)
    }
}
