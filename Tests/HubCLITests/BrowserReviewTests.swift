import ABCore
@testable import AutomatedChromeCLI
@testable import BrowserKit
import Foundation
@testable import HubCatalog
import HubCLI
import Testing

extension BrowserCatalogTests {
    @Test func automationSurface() throws {
        let allowed: Set<String> = [
            "back", "click", "console capture", "console clear", "console", "cookie clear", "cookie delete",
            "cookie list", "dialog accept", "dialog dismiss", "dialog status", "download list", "drag",
            "emulate reset", "emulate ua", "emulate viewport", "eval", "events", "fill", "forward", "get",
            "hover", "network clear", "network har", "network list", "open", "pdf", "press", "record start",
            "record status", "record stop", "reload", "request-human", "route add", "route clear", "route list",
            "route remove", "screenshot", "scroll", "select", "snapshot", "storage clear", "storage delete",
            "tab close", "tab list", "tab new", "tab switch", "trace start", "trace stop", "type", "upload", "wait"
        ]
        let hidden: Set<String> = ["session", "json", "secretEnv", "secretStdin", "showValues", "showSensitive",
                                   "watch", "maxEvents", "attributeArg"]
        let entry = try #require(Self.catalog.entries.first { $0.name == "browser command" })
        #expect(Set(entry.shape.variants.map(\.value.name)) == allowed)
        #expect(ChromeCommands.terminalOnly == hidden)
        #expect(!Self.needsApproval(entry.needs))
        for variant in entry.shape.variants {
            let name = variant.value.name
            let spec = try #require(ChromeCommands.all.first { $0.commandName == name })
            var expected = Set(spec.spec.parameters.filter { !hidden.contains($0.propertyName) }.map(\.catalogName))
            if name == "events" { expected.remove("timeout_ms") }
            if name == "fill" { expected.insert("option") }
            let fields = variant.fields.flatMap(\.type.shapes).flatMap(\.fields)
            #expect(Set(fields.map(\.name)) == expected, "\(name)")
            let text = ([variant.purpose] + fields.map(\.description)).joined(separator: " ")
            let toolText = name == "cookie list"
                ? text.replacingOccurrences(
                    of: "A shell reads them with browserctl cookie list --show-values.", with: "")
                : text
            #expect(!toolText.contains("--"), "\(name) \(text)")
            #expect(!text.contains("top-level"), "\(name) \(text)")
            #expect(!Self.needsApproval(variant.needs))
            #expect(!variant.needs.contains(.state("open session")))
            if name == "open" { #expect(text.contains("persistent profile")) }
            if name == "record start" {
                #expect(text.contains("Use command click, fill and press."))
                #expect(text.contains("Keys sent with press are always clear."))
            }
            for field in fields where ["files", "output", "save_as", "path"].contains(field.name) {
                if name == "cookie delete" { continue }
                #expect(field.description.lowercased().contains("absolute"))
                if ["trace stop", "record stop"].contains(name) { #expect(field.presence == .required) }
            }
        }
    }

    private static func needsApproval(_ needs: [Requirement]) -> Bool {
        needs.contains { need in
            if case .approval = need { return true }
            return false
        }
    }

    @Test func engineMatrix() {
        let all: Set<String> = ["chromium", "webkit", "devtools", "extension", "apple_events", "automated_chrome"]
        let approved: Set<String> = ["apple_events", "extension", "devtools"]
        let subset: [String: Set<String>] = [
            "control": ["chromium", "webkit"], "capabilities": ["chromium", "webkit"],
            "network": all.subtracting(["webkit"]), "response_body": all.subtracting(["webkit", "apple_events"]),
            "quit": all.subtracting(["extension", "apple_events"])
        ]
        for operation in BrowserOperation.all {
            let action = operation.action
            let supported = subset[action] ?? all
            #expect(Set(operation.engines) == supported, "\(action)")
            let old = Self.catalog.help(tool: "browser", action: action, on: .browserHub)
            #expect(operation.legacy.needs.isEmpty)
            if operation.oldOnly { continue }
            let current = operation.current
            #expect(!Self.needsApproval(current.needs))
            let offered = Set(current.shape.variants.map(\.value.name))
            #expect(offered == supported.subtracting(["automated_chrome"]), "\(action)")
            for variant in current.shape.variants {
                let engine = variant.value.name
                #expect(Self.needsApproval(variant.needs) == approved.contains(engine), "\(action) \(engine)")
                let keys = Set(variant.fields.map(\.name))
                if action == "cookies" { #expect(variant.purpose.contains("Values hidden."), "\(engine)") }
                if ["click", "fill"].contains(action) { #expect(keys.contains("ref"), "\(engine)") }
                if engine == "extension" {
                    #expect(keys.contains("extension_profile") && !keys.contains("profile"))
                }
                for need in variant.needs {
                    switch need {
                    case .state("visible page") where action == "key": continue
                    case .permission(let given), .state(let given):
                        // The old name has no menu option, so it always types.
                        let text = given.replacingOccurrences(of: ", except with option", with: "")
                        #expect(old.contains("Needs " + text + "."), "\(action) \(engine) \(text)")
                    default: break
                    }
                }
            }
        }
    }

    @Test func engineSpellings() throws {
        let page = try #require(Self.catalog.entries.first { $0.name == "browser page" })
        let old = ["engine": "automated_chrome"]
        do {
            _ = try Arguments(old, for: page)
            Issue.record("Legacy engine accepted on the new list")
        } catch let error as InputError {
            #expect(error.nearest == "chromium")
        }
        let (entry, alias) = try Self.catalog.resolve("browser", "page", on: .browserHub)
        let call = try Self.catalog.arguments(old, for: entry, as: alias, on: .browserHub, files: .examples)
        #expect(try call.require("engine", as: String.self) == "automated_chrome")
        let control = ["browser", "control", "take", "--backend", "chromium", "--wait", "9"]
        let input = try Self.catalog.command(control, on: .browserCommand)
        #expect(try input.arguments.require("queue_seconds", as: Double.self) == 9)
        let status = try Self.catalog.command(["browser", "control", "--backend", "chromium"], on: .browserCommand)
        #expect(try status.arguments.require("op", as: String.self) == "status")
        #expect(try status.arguments.value("queue_seconds", as: Double.self) == nil)
        _ = try Arguments(["engine": "extension", "extension_profile": "work"], for: page)
        #expect(throws: InputError.self) { try Arguments(["engine": "extension", "profile": "work"], for: page) }
    }

    /// Compare units and meanings in the new list. Nested CLI names can have a narrower, named context.
    @Test func fieldVocabulary() {
        let entries = Self.catalog.entries.filter { $0.tool == "browser" && $0.kind == .action }
        let allFields = entries.flatMap(\.shape.nested)
        let groups = Dictionary(grouping: allFields, by: \.name)
        for (name, fields) in groups {
            #expect(Set(fields.map(\.unit)).count == 1, "\(name)")
            #expect(Set(fields.map(\.type.jsonName)).count == 1, "\(name)")
        }
        let exceptions: [String: Set<String>] = [
            "key": ["press", "storage delete"], "state": ["console capture", "wait"],
            "path": ["cookie delete", "network har", "record stop", "trace stop"],
            "text": ["type", "dialog accept", "wait"], "status": ["network list", "route add"],
            "url": ["cookie delete", "network list", "open", "tab new", "wait"]
        ]
        for (name, contexts) in exceptions {
            let uses = ChromeCommands.all.filter { command in
                command.guide.access == .page && command.optionFields.contains { $0.name == name }
            }
            #expect(Set(uses.map(\.commandName)) == contexts, "\(name)")
        }
        let top = entries.filter { $0.action != "command" }.flatMap(\.shape.everything)
        let nested = ChromeCommands.all.filter { $0.guide.access == .page }.flatMap(\.optionFields)
        let common = Set(top.map(\.name)).intersection(nested.map(\.name))
        #expect(common == ["key", "limit", "option", "tab", "text", "url"])
    }

    @Test func namedKeysAndHeaders() throws {
        let keys = [
            "enter", "tab", "escape", "esc", "backspace", "delete", "space", "arrowup", "arrowdown", "arrowleft",
            "arrowright", "home", "end", "pageup", "pagedown"
        ]
        let press = try #require(ChromeCommands.all.first { $0.guide.name == "press" })
        let field = try #require(press.optionFields.first { $0.name == "key" })
        let text = try #require(field.description.components(separatedBy: " or one").first)
        #expect(Set(text.lowercased().split(separator: " ").map(String.init)) == Set(keys))
        for key in keys { _ = try KeyPress(parsing: key) }
        let network = try #require(Guide.index["network list"])
        let words = network.evidence.lowercased()
            .split { !$0.isLetter && $0 != "-" }
            .map(String.init)
        #expect(HTTPHeader.sensitiveNames.isSubset(of: Set(words)))
    }
}
