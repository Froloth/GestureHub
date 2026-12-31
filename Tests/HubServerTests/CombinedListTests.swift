import AutomatedChromeCLI
import BrowserKit
import Foundation
import GestureAutomationServer
import HubCatalog
import HubList
import HubMCP
@testable import HubServer
import MacControl
import Testing

struct CombinedListTests {
    @Test func rejectsAmbiguousDispatchAndReservedHelp() throws {
        let entry = Entry("tabs", "read", "List tabs.")
        let one = CombinedList.Source(Catalog([entry], appVersion: "1"))
        let duplicate = CombinedList.Source(Catalog([entry, entry], appVersion: "1"))
        let help = CombinedList.Source(Catalog([Entry("help", "", "Other help.")], appVersion: "1"))
        let write = CombinedList.Source(Catalog([Entry("tabs", "write", "Replace tabs.")], appVersion: "1"))
        for sources: [CombinedList.Area: CombinedList.Source] in [
            [.mac: one, .browser: one], [.mac: one, .browser: write], [.mac: duplicate], [.browser: help]
        ] {
            #expect(throws: CombinedList.Collision.self) { try CombinedList(sources, appVersion: "1") }
        }
    }

    @Test func keepsActionOrderAndOnlyTheNamesOfThisList() throws {
        let entries = ["zoom", "add"].map { action in
            Entry("tabs", action, "Do \(action).").with { entry in
                entry.lists.insert(.browserHub)
                entry.old = [OldName("old", action, on: [.browserHub])]
                entry.examples = [#"{"action":"\#(action)"}"#]
            }
        }
        let browser = CombinedList.Source(Catalog(entries, appVersion: "1"))
        let current = try CombinedList([.browser: browser], appVersion: "1")
        let old = try CombinedList([.browser: browser], on: .browserHub, appVersion: "1")
        #expect(current.area(for: "old", action: "add") == nil)
        #expect(old.area(for: "tabs", action: "add") == nil)
        #expect(old.area(for: "old", action: "zoom") == .browser)
        #expect(current.served.catalog.entries.map(\.action) == ["zoom", "add"])
        #expect(try current.help(["tool": "tabs", "action": "zoom"]).contains("Do zoom."))
        #expect(try current.area(for: "tabs") == .browser)
        let error = #expect(throws: InputError.self) { try current.area(for: "tbas") }
        #expect(error?.nearest == "tabs")
        #expect(error?.valid == ["tabs"])
    }
}

extension CombinedListTests {
    private func names(_ tools: [[String: Any]]) -> [String] {
        tools.compactMap { $0["name"] as? String }
    }

    @Test func hostedSchemasAndExamples() throws {
        let combined = try HostedList.make(areas: Set(CombinedList.Area.allCases), appVersion: "1")
        let simulator = GestureMCPServer.tools(on: .new).dropLast()
        let mac = Catalog(MacCatalog.entries, appVersion: "1", summaries: MacCatalog.summaries)
        let browser = Catalog(BrowserCatalog.entries, appVersion: "1", summaries: ["browser": BrowserCatalog.summary])
        let expected = Array(simulator) + mac.tools().dropLast() + browser.tools()
        #expect(names(combined.tools).count == 13)
        #expect(try JSONSerialization.data(withJSONObject: combined.tools, options: .sortedKeys)
                == JSONSerialization.data(withJSONObject: expected, options: .sortedKeys))
        for tool in combined.tools {
            let schema = try #require(tool["inputSchema"] as? Schema)
            try checkFields(schema, key: "")
            try checkSelectors(schema, tool: #require(tool["name"] as? String))
        }
        let problems = combined.served.catalog.problems
        #expect(problems.isEmpty, "\(problems)")
        for entry in combined.served.catalog.entries where entry.kind == .action {
            #expect(combined.area(for: entry.tool, action: entry.action) != nil)
            #expect(!entry.examples.isEmpty)
        }
        let tabs = try combined.help(["tool": "browser", "action": "tabs"])
        for engine in ["apple_events", "devtools", "extension", "chromium", "webkit"] {
            #expect(tabs.contains(engine))
        }
        #expect(combined.area(for: "browser", action: "console") == nil)
    }

    @Test(arguments: 0..<8)
    func availableAreas(mask: Int) throws {
        let areas = CombinedList.Area.allCases.enumerated().compactMap { index, area in
            mask & (1 << index) == 0 ? nil : area
        }
        let combined = try HostedList.make(areas: Set(areas), appVersion: "1")
        let tools = names(combined.tools)
        #expect(tools.filter { $0 == "help" }.count == 1)
        let overview = try combined.help([:])
        let failure = #expect(throws: InputError.self) { try combined.area(for: "brower") }
        let error = try #require(failure)
        for (area, tool) in [(CombinedList.Area.mac, "get_app_state"), (.simulator, "gesture"), (.browser, "browser")] {
            let present = areas.contains(area)
            #expect(tools.contains(tool) == present)
            #expect(error.valid.contains(tool) == present)
            #expect(overview.split(separator: "\n").contains { $0 == tool || $0.hasPrefix("\(tool):") } == present)
            #expect(combined.instructions.contains("\(tool) —") == present)
        }
        #expect((error.nearest == "browser") == areas.contains(.browser))
    }

    @Test func liveHelpAndCompatibilityLists() throws {
        let combined = try HostedList.make(areas: [.mac, .browser], appVersion: "1",
                                           browserHelp: { _ in .unknown }, macHelp: { _ in
            .unavailable(reason: "reader offline", cure: "reconnect")
        })
        #expect(try combined.help(["tool": "get_app_state"]).contains("reader offline"))
        let tabs = try combined.help(["tool": "browser", "action": "tabs"])
        #expect(!tabs.contains("reader offline"))
        for list in [ToolList.simulator, .legacy] {
            let original = GestureMCPServer.tools(on: list)
            let value = try CombinedList([.simulator: .init(GestureMCPServer.catalog)], on: list, appVersion: "1")
            #expect(Set(names(value.tools)) == Set(names(original)))
        }
        let oldMac = CombinedList.Source(Catalog(MacCatalog.entries, appVersion: "1"))
        let oldBrowser = CombinedList.Source(Catalog(BrowserCatalog.entries, appVersion: "1"))
        let mac = try CombinedList([.mac: oldMac], on: .macCU, appVersion: "1")
        let browser = try CombinedList([.browser: oldBrowser], on: .browserHub, appVersion: "1")
        #expect(mac.area(for: "browser", action: "tabs") == .mac)
        #expect(browser.area(for: "browser", action: "tabs") == .browser)
        #expect(browser.area(for: "browser", action: "select") == .browser)
    }
}

extension CombinedListTests {
    private typealias Schema = [String: Any]

    private func checkSelectors(_ schema: Schema, tool: String) throws {
        let fields = try #require(schema["properties"] as? [String: Schema])
        if let action = fields["action"], tool != "help" { #expect(action["enum"] is [String]) }
        if tool == "browser" {
            let options = try #require(fields["options"]?["properties"] as? [String: Schema])
            #expect(options["action"]?["enum"] is [String])
            #expect(options["target"]?["type"] as? String == "string")
        }
        if tool == "tutor" {
            for step in [fields["step_patch"], fields["steps"]?["items"] as? Schema] {
                let properties = try #require(step?["properties"] as? [String: Schema])
                let target = try #require(properties["target"]?["properties"] as? [String: Schema])
                #expect(target["rect"]?["properties"] is [String: Schema])
            }
        }
    }

    /// - Parameter shared: the unit that the object of the field says for all its parts.
    private func checkFields(_ node: Schema, key: String, shared: String? = nil) throws {
        #expect(node["$ref"] == nil && node["$defs"] == nil)
        if node["type"] as? String == "object" {
            #expect(node["additionalProperties"] as? Bool == false)
            let fields = try #require(node["properties"] as? [String: Schema])
            let unit = key.isEmpty ? nil : node["description"] as? String
            for (name, field) in fields { try checkFields(field, key: name, shared: unit) }
        }
        let measured = ["x", "x2", "y", "y2", "dx", "dy", "from", "to", "at", "width", "height",
                        "distance", "scale", "pages", "text_limit", "grid_step", "max_size",
                        "hold", "hold_before_move", "pitch", "latitude", "longitude",
                        "x_px", "y_px", "to_x_px", "to_y_px"]
        if measured.contains(key), ["integer", "number"].contains(node["type"] as? String) {
            let unit = node["description"] as? String ?? shared ?? ""
            #expect(!unit.isEmpty, "\(key) lacks a unit")
        }
        if ["engine", "command", "op", "mode", "direction", "button", "state", "property", "level"].contains(key),
           node["type"] as? String == "string" {
            #expect(node["enum"] is [String], "\(key) lacks choices")
        }
        if let items = node["items"] as? Schema { try checkFields(items, key: key) }
        for item in node["anyOf"] as? [Schema] ?? [] { try checkFields(item, key: key) }
    }
}
