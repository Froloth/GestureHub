import Foundation
#if canImport(HubCatalog)
import HubCatalog
#endif

/// All entries of the Mac tools: get_app_state, act and tutor on both lists, the browser tool of the old list, the
/// options of the program mac-cu, what the answers say, and missing features.
public enum MacCatalog {
    public static let entries: [Entry] = (calls.map { entry in
        entry.with { $0.preparation = MacArguments.preparation(of: entry) }
    }
        + MacProgram.allCases.map(\.entry)
        + [MacResult.entry]
        + MacUnsupported.allCases.map(\.entry)).map { entry in
            // The words of a query that names the Mac. The old browser tool works in the browsers of the Mac.
            entry.with { $0.places = entry.kind == .document ? [] : ["Mac", "macOS", "MacBook"] + (entry.tool == "browser" ? browsers : []) }
        }

    private static let browsers = ["browser", "Chrome", "Safari"]

    private static let calls = DesktopAction.allCases.map(\.entry)
        + TutorAction.allCases.map(\.entry)
        + MacBrowserAction.allCases.map(\.entry)

    /// One line for each tool in the tool list.
    public static let summaries = [
        "get_app_state": "Reads the front window of a Mac app: numbered elements, and a picture if you ask for it.",
        "act": """
            Operates a Mac app with clicks, text, keys, menus, scrolling and dragging, in the background when \
            possible.
            """,
        "tutor": "Shows a person step by step what to do in a Mac app, and sees when a step is done."
    ]
}

extension MacCatalog {
    static let catalog = Catalog(entries, appVersion: bundleVersion, summaries: summaries, common: common)

    /// The options of the program, for a catalog with other areas.
    public static let common: [ToolList: [Parameter]] = [.macCUCommand: [MacProgram.help]]

    /// The whole way of a call to the arguments that the code reads.
    static func routed(_ tool: String, _ input: [String: Any], on list: ToolList) throws -> MacArguments.Routed {
        let call = try ServedList(catalog, on: list).check(tool, input)
        let (arguments, notes) = try MacArguments.arguments(call.arguments, of: call.entry, on: list)
        return (arguments, call.notes + notes)
    }

    /// The same for the worker, whose errors are those of the tools.
    static func checked(_ tool: String, _ input: [String: Any], on list: CallerList) throws -> CheckedArguments {
        guard !tool.isEmpty else { throw ToolError("The call names no tool.", reason: .invalidCall) }
        do {
            let (values, notes) = try routed(tool, input, on: list == .new ? .new : .macCU)
            return (values, notes)
        } catch let error as InputError {
            throw ToolError(otherEngine(error, tool, input) ?? error.message, reason: .invalidCall)
        }
    }

    /// An engine that other actions have is no wrong word. The nearest one would be another browser, so the text says
    /// what this action needs and what there is instead.
    private static func otherEngine(_ error: InputError, _ tool: String, _ input: [String: Any]) -> String? {
        guard tool == "browser", error.key == "engine", let action = input["action"] as? String else { return nil }
        let engine = input["engine"]
        guard engine == nil || engine is NSNull || (engine as? String).flatMap(MacBrowserEngine.init(rawValue:)) != nil else {
            return nil
        }
        return MacBrowserAction(rawValue: action)?.otherEngine
    }
}
