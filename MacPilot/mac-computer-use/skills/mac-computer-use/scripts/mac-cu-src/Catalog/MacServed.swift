import Foundation
#if canImport(HubCatalog)
import HubCatalog
#endif

/// The tool list and the instructions that the app serves under the name `mac-cu`. They are those of the standalone
/// program with `help`, and with what these said wrong. Every other key and word is the same, so clients that know the
/// old list find it again.
extension MacCatalog {
    static let servedTools: [[String: Any]] = tools.map { tool in
        var tool = tool
        switch tool["name"] as? String {
        case "act": tool = corrected(tool, ["description"], receipt)
        case "browser": tool = corrected(tool, ["description"], network)
        case "tutor":
            tool = corrected(tool, ["inputSchema", "properties", "step_patch", "description"], patch)
            tool = changed(tool, value + ["type"]) { _ in ["string", "boolean"] }
        default: break
        }
        return tool
    } + [Catalog.helpTool]

    static let servedInstructions = """
        Call help when you do not know an action: help {} lists all, help {"query":"…"} finds one, \
        help {"tool":"tutor","action":"start"} gives its parameters, limits and errors.

        """ + corrected(serverInstructions, effect, devices)

    // MARK: What the texts said, and what is true

    private typealias Correction = (old: String, new: String)

    /// mac-f2
    private static let receipt: Correction = (
        "one safe, confirmed ineffective background action, get_app_state",
        """
        one safe background action that returned without an error (else it gives no receipt) and did nothing, get_app_state
        """)
    /// mac-f10
    private static let network: Correction = (
        "both add await, key and network.",
        """
        both add await, key and network with method, ID and body; network of apple_events has only type, status, time, \
        size and address.
        """
    )
    /// mac-f5
    private static let patch: Correction = ("same fields as steps items.", "same fields as steps items, without id.")
    /// mac-f4
    private static let value = [
        "inputSchema", "properties", "steps", "items", "properties", "expect", "properties", "value"
    ]
    /// mac-f1
    private static let effect: Correction = (
        "check structuredContent.effect,",
        "check structuredContent.effect (refused: nothing was done; partial: an error came after something was done),"
    )
    /// mac-f12
    private static let devices: Correction = (
        "Simulator and iPhone/iPad/Watch targets start GestureHub and refuse with its next_call.",
        "get_app_state and act refuse Simulator and iPhone/iPad/Watch targets, start GestureHub and give its next_call."
    )

    private static func corrected(_ text: String, _ corrections: Correction...) -> String {
        corrections.reduce(text) { text, correction in
            assert(text.contains(correction.old), "The text is not there: \(correction.old)")
            return text.replacingOccurrences(of: correction.old, with: correction.new)
        }
    }

    private static func corrected(_ tool: [String: Any], _ path: [String], _ correction: Correction) -> [String: Any] {
        changed(tool, path) { ($0 as? String).map { corrected($0, correction) } }
    }

    private static func changed(_ object: [String: Any], _ path: [String], _ change: (Any?) -> Any?) -> [String: Any] {
        guard let key = path.first else { return object }
        var object = object
        let rest = Array(path.dropFirst())
        object[key] = rest.isEmpty ? change(object[key]) : changed(object[key] as? [String: Any] ?? [:], rest, change)
        return object
    }
}
