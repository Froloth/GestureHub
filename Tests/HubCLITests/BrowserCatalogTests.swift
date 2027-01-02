import ABCore
@testable import AutomatedChromeCLI
@testable import BrowserKit
import Foundation
@testable import HubCatalog
import Testing

@Suite struct BrowserCatalogTests {
    static let catalog = Catalog(BrowserCatalog.entries, appVersion: "fixture")

    @Test func auditBrowserExamples() {
        let problems = Self.catalog.problems
        #expect(problems.isEmpty, "\(problems)")
    }

    private static var legacy: [Entry] {
        BrowserCatalog.entries.filter { $0.lists.contains(.browserHub) }
    }

    @Test func oldSchemaAndRoutesStayCovered() throws {
        let input = try #require(browserToolDefinition["inputSchema"] as? [String: Any])
        let properties = try #require(input["properties"] as? [String: [String: Any]])
        let known = try #require(properties["action"]?["enum"] as? [String])
        let backends = try #require(properties["backend"]?["enum"] as? [String])
        let engines = try #require(properties["engine"]?["enum"] as? [String])
        #expect(Set(engines + backends) == Set(BrowserCatalog.engines))
        #expect(Set(Self.legacy.map(\.action)) == Set(known).union(BackendActions.backendOnly).union(["console"]))
        let fields = Self.legacy.flatMap(\.shape.fields).filter { $0.lists?.contains(.browserHub) ?? true }
        let keys = Set(fields.map { $0.old.first?.name ?? $0.name }).union(["action"])
        #expect(keys == Set(properties.keys).union(["profile", "presentation", "op"]))
        for field in fields {
            let key = field.old.first?.name ?? field.name
            guard let declared = properties[key] else { continue }
            #expect(field.type.jsonName == declared["type"] as? String, "\(key)")
            if let choices = declared["enum"] as? [String] {
                let values = Set(field.type.choices.map(\.name))
                #expect(!values.isEmpty && values.isSubset(of: choices), "\(key)")
                if key == "tree" { #expect(values == Set(choices)) }
            }
        }
        let names = Set(Self.legacy.flatMap(\.old).map(\.action))
        #expect(names == Set(known).union(BackendActions.backendOnly).union(["console", "select"]))
    }

    @Test func recordedCallsParseUnderTheirActualNames() throws {
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../scripts/checks/5b-old-calls.jsonl")
        let lines = try String(contentsOf: path, encoding: .utf8).split(separator: "\n")
        var seen: [String: Set<String>] = [:]
        for line in lines {
            let row = try #require(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
            let call = try #require(row["call"] as? [String: Any])
            let name = try #require(call["action"] as? String)
            let (entry, alias) = try Self.catalog.resolve("browser", name, on: .browserHub)
            _ = try Self.catalog.arguments(call, for: entry, as: alias, on: .browserHub, files: .examples)
            seen[name, default: []].formUnion(call.keys)
        }
        let expected = Set(browserActions).subtracting(["console"]).union(["select"])
        #expect(Set(seen.keys) == expected)
        for action in expected {
            let (entry, _) = try Self.catalog.resolve("browser", action, on: .browserHub)
            let fields = entry.shape.fields.filter { $0.lists?.contains(.browserHub) ?? true }
            let declared = Set(fields.map { $0.old.first?.name ?? $0.name }).union(["action"])
            #expect(seen[action] == declared, "Unrecorded or undeclared input for \(action)")
        }
    }

    @Test func numberedMenuSelection() throws {
        let kit = Catalog(BrowserCatalog.actions, appVersion: "fixture")
        let fill = try #require(kit.entries.first { $0.name == "browser fill" })
        for variant in fill.shape.variants {
            let engine = variant.value.name
            let menu: [String: Any] = ["engine": engine, "element": 3, "option": "Blue"]
            let call = try Arguments(menu, for: fill)
            #expect(try call.require("option", as: String.self) == "Blue")
            var both = menu
            both["text"] = ""
            #expect(throws: InputError.self) { try Arguments(both, for: fill) }
            let missing: [String: Any] = ["engine": engine, "element": 3]
            #expect(throws: InputError.self) { try Arguments(missing, for: fill) }
        }
        let (entry, alias) = try Self.catalog.resolve("browser", "fill", on: .browserHub)
        let old: [String: Any] = ["engine": "automated_chrome", "element": 3, "option": "Blue"]
        #expect(throws: InputError.self) {
            try Self.catalog.arguments(old, for: entry, as: alias, on: .browserHub, files: .examples)
        }
    }

    @Test func engineFieldsAndBoundsAreChecked() throws {
        let kit = Catalog(BrowserCatalog.actions, appVersion: "fixture")
        let page = try #require(kit.entries.first { $0.name == "browser page" })
        for engine in page.shape.variants.map(\.value.name) {
            let key = engine == "apple_events" ? "session" : "browser"
            #expect(throws: InputError.self) { try Arguments(["engine": engine, key: "foreign"], for: page) }
        }
        let wait = try #require(kit.entries.first { $0.name == "browser wait" })
        let network = try #require(kit.entries.first { $0.name == "browser network" })
        let fill = try #require(kit.entries.first { $0.name == "browser fill" })
        #expect(throws: InputError.self) { try Arguments(["engine": "webkit", "seconds": 0.49], for: wait) }
        #expect(throws: InputError.self) { try Arguments(["engine": "chromium", "limit": -1], for: network) }
        #expect(throws: InputError.self) { try Arguments(["engine": "devtools", "element": 1], for: fill) }
        let clear: [String: Any] = ["engine": "chromium", "element": 0, "text": ""]
        let arguments = try Arguments(clear, for: fill)
        #expect(try arguments.require("text", as: String.self).isEmpty)
        #expect(try arguments.require("queue_seconds", as: Double.self) == 15)
    }
}
