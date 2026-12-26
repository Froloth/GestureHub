import Foundation

/// `browserctl --batch`: each line holds the arguments of one `browser` call as JSON, with the spellings of the old
/// name. A line has the rights of a terminal, so `control` may take and release; the same call over MCP may not.
public struct BrowserBatch {
    private let backend: String?
    private let engine: String?
    private let browser: String?
    private let environment: [String: String]

    /// The words that stand before `--batch` are the defaults of its lines.
    public init(backend: String?, engine: String?, browser: String?, environment: [String: String]) {
        (self.backend, self.engine, self.browser, self.environment) = (backend, engine, browser, environment)
    }

    /// The arguments of one line. `browser` applies only to a line for Apple Events.
    public func arguments(_ line: [String: Any]) throws -> [String: Any] {
        var args = try commandLineArguments(line, backendFlag: backend, engineFlag: engine, environment: environment)
        if let browser, args["browser"] == nil, args["backend"] == nil,
           args["engine"] == nil || args["engine"] as? String == "apple_events" {
            args["browser"] = browser
        }
        return args
    }

    /// `text` and an optional `jpeg` (base64), or `error` and `kind`. Nil for a blank line, which has no answer.
    public func reply(to line: String, call: ([String: Any]) -> [String: Any]) -> [String: Any]? {
        guard !line.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        guard let object = parseJSONDict(Data(line.utf8)) else {
            return Self.refusal("Each line is one JSON object of browser tool arguments.")
        }
        do { return Self.projection(call(try arguments(object))) }
        catch let error as BrowserError { return Self.refusal(error.message, error.kind) }
        catch { return Self.refusal("\(error)") }
    }

    /// The answer of the tool as one flat object.
    static func projection(_ result: [String: Any]) -> [String: Any] {
        let content = result.dicts("content") ?? []
        let text = content.compactMap { $0.str("type") == "text" ? $0.str("text") : nil }.joined(separator: "\n")
        var reply: [String: Any] = result.bool("isError") == true
            ? ["error": text, "kind": result.dict("structuredContent")?.str("kind") ?? BrowserError.Kind.browser.rawValue]
            : ["text": text]
        if let jpeg = content.first(where: { $0.str("type") == "image" })?.str("data") { reply["jpeg"] = jpeg }
        return reply
    }

    private static func refusal(_ message: String, _ kind: BrowserError.Kind = .invalidRequest) -> [String: Any] {
        ["error": message, "kind": kind.rawValue]
    }
}
