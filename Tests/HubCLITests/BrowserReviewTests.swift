import ABCore
@testable import AutomatedChromeCLI
@testable import BrowserKit
import Foundation
@testable import HubCatalog
import HubCLI
import Testing

extension BrowserCatalogTests {
    @Test func automationSurface() {
        let actions = Self.catalog.entries.filter { $0.tool == "browser" && $0.kind == .action && $0.lists == [.new] }
        #expect(actions.count == 50)
        for entry in actions {
            #expect(!Self.needsApproval(entry.needs), "\(entry.name)")
            #expect(!entry.examples.isEmpty, "\(entry.name)")
            let text = ([entry.purpose] + entry.shape.fields.map(\.description)).joined(separator: " ")
            #expect(!text.contains("--"), "\(entry.name) \(text)")
            #expect(!text.contains("top-level"), "\(entry.name) \(text)")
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
        let kit = Catalog(BrowserCatalog.actions, appVersion: "fixture")
        let page = try #require(kit.entries.first { $0.name == "browser page" })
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

    @Test func fieldVocabulary() {
        let entries = Self.catalog.entries.filter { $0.tool == "browser" && $0.kind == .action && $0.lists == [.new] }
        let allFields = entries.flatMap(\.shape.nested)
        let groups = Dictionary(grouping: allFields, by: \.name)
        for (name, fields) in groups {
            #expect(Set(fields.map(\.unit)).count == 1, "\(name)")
            #expect(Set(fields.map(\.type.jsonName)).count == 1, "\(name)")
        }
    }

    @Test func namedKeysAndHeaders() throws {
        let keys = [
            "enter", "return", "tab", "escape", "esc", "backspace", "delete", "insert", "space", "arrowup",
            "arrowdown", "arrowleft", "arrowright", "home", "end", "pageup", "pagedown",
            "f1", "f2", "f3", "f4", "f5", "f6", "f7", "f8", "f9", "f10", "f11", "f12"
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
