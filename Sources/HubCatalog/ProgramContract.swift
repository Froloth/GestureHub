package import Foundation

/// What a program that has no language model may rely on. `docs/INTEGRATION.md` describes it.
package enum ProgramContract {
    /// Raise it when a field or a code changes its meaning or goes. New ones do not count.
    package static let number = 1
    /// For `capabilities.experimental` of the reply to `initialize`.
    package static var capability: [String: Any] { ["gesturehub": ["contract": number]] }

    package static func error(_ code: String, _ message: String) -> [String: Any] {
        ["error": ["code": code, "message": message]]
    }

    /// The result of a call that failed before a tool got it.
    package static func failure(_ code: String, _ message: String) -> [String: Any] {
        ["isError": true, "content": [["type": "text", "text": message]], "structuredContent": error(code, message)]
    }

    /// Simulators and real devices name their errors themselves. The browser and the Mac tools have fields of their
    /// own, so this gives a failed answer the common name when it has none.
    package static func naming(_ reply: Data) -> Data {
        // Every answer comes by here. `contains` takes 0.6 s for a picture of 3 MB, this 0.2 ms.
        let failed = reply.range(of: Data(#""isError":true"#.utf8))
        guard failed != nil,
              var message = try? JSONSerialization.jsonObject(with: reply) as? [String: Any],
              var result = message["result"] as? [String: Any], result["isError"] as? Bool == true else { return reply }
        var info = result["structuredContent"] as? [String: Any] ?? [:]
        guard info["error"] == nil else { return reply }
        let texts = (result["content"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }
        info.merge(error(code(of: info), texts.first ?? "")) { $1 }
        result["structuredContent"] = info
        message["result"] = result
        let options: JSONSerialization.WritingOptions = [.sortedKeys, .withoutEscapingSlashes]
        return (try? JSONSerialization.data(withJSONObject: message, options: options)) ?? reply
    }

    private static func code(of info: [String: Any]) -> String {
        let effect = info["effect"] as? String
        // The most important one: input may have gone out, so a program must not simply repeat it.
        if ["sent", "partial", "unverifiable"].contains(effect) { return "unconfirmed" }
        // The browser has `code` and `kind`, the Mac tools have the reason of `recovery`.
        let reason = (info["recovery"] as? [String: Any])?["reason"]
        switch (info["code"] ?? info["kind"] ?? reason) as? String {
        case "effect_unknown", "partial_execution": return "unconfirmed"
        case "resource_busy": return "busy"
        case "invalidRequest", "invalidArguments", "invalid_call": return "invalid_arguments"
        case "missingTab": return "missing_tab"
        case "browser", "javascript": return "failed"
        case let name? where name != "unknown": return name
        default: return effect == "refused" || effect == "none" ? "refused" : "failed"
        }
    }
}
