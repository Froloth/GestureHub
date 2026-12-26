import Foundation
import HubCatalog

extension BrowserCatalog {
    private static let catalog = Catalog(actions, appVersion: "")
    // The shell has already converted command-line words to JSON and removed screenshot's output path.
    // Batch accepts the same terminal control options but must still pass strict JSON types.
    private static let terminal = Catalog(actions.map { entry in
        guard entry.action == "control", let command = entry.commands.first else { return entry }
        return entry.with { terminal in
            terminal.shape.fields = entry.shape.fields.map { field in
                field.with {
                    if $0.lists == [.browserCommand] { $0.lists = [.browserHub] }
                    if let type = command.types[$0.name] { $0.type = type }
                }
            }
        }
    }, appVersion: "")

    static func checked(_ raw: [String: Any], on list: ToolList) throws -> [String: Any] {
        var input = raw
        let old = list == .browserHub
        let fromTerminal = old && raw.str("_interface") == "terminal"
        if old {
            let name = try resolvedEngineName(raw)
            if raw["backend"] == nil { input["engine"] = name }
            if raw["verify"] != nil {
                throw BrowserError(.unsupported, "BrowserHub has no verify: it does not send pages to a decision service. Read the page with the page action instead.")
            }
        }
        do {
            let served = ServedList(fromTerminal ? terminal : catalog, on: list)
            let call = try served.check("browser", input)
            // Keep absent fields absent for profile reuse and the launcher's defaults.
            var args: [String: Any] = ["action": call.entry.action]
            for key in input.keys where key != "action" && !key.hasPrefix("_") {
                let field = old && key == "wait" ? "queue_seconds" : key
                args[field] = try call.arguments.require(field, as: Any.self)
            }
            if old, let operation = BrowserOperation.all.first(where: { $0.action == call.entry.action }) {
                if operation.action == "capabilities" { args["profile"] = nil }
                if !operation.writing, operation.action != "control" || (args.str("op") ?? "status") == "status" {
                    args["queue_seconds"] = nil
                }
            }
            if fromTerminal { args["_interface"] = "terminal" }
            args["wait"] = args.removeValue(forKey: "queue_seconds")
            if !old {
                if let engine = args.str("engine"), routed.contains(engine) {
                    args["backend"] = args.removeValue(forKey: "engine")
                }
                if let profile = args.removeValue(forKey: "extension_profile") { args["profile"] = profile }
            }
            return args
        } catch let error as InputError {
            // Keep the existing safety diagnostics on legacy callers, including unsupported engines.
            if old, raw.str("action") == "network", let limit = raw.int("limit") {
                try CDPEngine.validateNetworkLimit(limit)
            }
            var message = error.message
            if error.key == "text_limit", let limit = raw.int("text_limit"), limit < 0 {
                message = "text_limit must be 0 or greater."
            }
            if old, raw["engine"] == nil, raw["backend"] == nil, error.key == "engine",
               let operation = BrowserOperation.all.first(where: { $0.action == raw.str("action") }),
               !operation.engines.contains("apple_events") {
                let choices = operation.engines.map { (routed.contains($0) ? "backend " : "engine ") + $0 }
                throw BrowserError(.unsupported, "\(operation.action) needs one of: \(choices.joined(separator: ", ")).")
            }
            if old, error.key == "engine" { message = "engine is invalid. " + message }
            if old, let key = raw.str("action"), let entry = actions.first(where: { $0.tool == "browser" && $0.action == key }) {
                let field = error.key == "profile" ? "extension_profile" : error.key
                let owners = entry.shape.variants.filter { variant in
                    variant.fields.contains { $0.name == field || $0.name == error.key }
                }.map(\.value.name)
                if !owners.isEmpty { message += " Engines for \(error.key): " + owners.joined(separator: ", ") + "." }
            }
            throw BrowserError(.invalidRequest, message, code: "invalid_arguments")
        }
    }
}
