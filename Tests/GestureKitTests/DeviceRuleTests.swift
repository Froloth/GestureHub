import Foundation
import Testing
@testable import GestureAutomationServer
@testable import HubCatalog

struct DeviceRuleTests {
    private static let catalog = DeviceEntryAuditTests.catalog

    @Test func explicitFalseOnEveryAction() throws {
        for list in [ToolList.new, .simulator, .legacy] {
            let served = ServedList(Self.catalog, on: list)
            for entry in DeviceEntries.entries where entry.kind == .action {
                for name in entry.names(on: list) {
                    let shape = entry.shape.limited(to: name)
                    let examples = Self.catalog.examples(of: entry, as: name, on: list)
                    let variants = shape.selector == nil ? [Optional<String>.none] : shape.variants(on: list).map { Optional($0.value.name) }
                    for variant in variants {
                        let fields = shape.fields + (shape.variants.first { $0.value.name == variant }?.fields ?? [])
                        let flags = fields.filter { field in
                            guard field.isTaken(on: list), case .boolean = field.type else { return false }
                            return true
                        }
                        guard !flags.isEmpty else { continue }
                        let example = try #require(examples.first { variant == nil || $0.variant == variant })
                        var input = try #require(example.call.input)
                        // A true flag from the example may require another one, such as available for include_beta.
                        for field in flags { input[field.label(on: list)] = false }
                        let args = try served.check(name.tool, input, files: .examples).arguments
                        for field in flags {
                            #expect(try args.value(field.name, as: Bool.self) == false, "\(name.name) \(field.name)")
                        }
                    }
                }
            }
        }
    }

    @Test func choicesDependOnListAndValue() throws {
        let beta: [String: Any] = ["action": "runtimes", "include_beta": true]
        #expect(throws: InputError.self) { try ServedList(Self.catalog).check("library", beta) }
        _ = try ServedList(Self.catalog, on: .simulator).check("library", beta)
        _ = try ServedList(Self.catalog, on: .legacy).check("list_runtimes", ["include_beta": true])
        _ = try Self.catalog.command(["runtimes", "--beta"])
        for list in [ToolList.new, .simulator] {
            let served = ServedList(Self.catalog, on: list)
            _ = try served.check("library", ["action": "runtimes", "include_beta": false])
            _ = try served.check("device", ["action": "acquire", "udid": "U", "create": false])
            let target = list == .new ? "navigate_url" : "url"
            for action in ["network", "console"] {
                _ = try served.check("webinspector", ["action": action, target: "https://example.org", "reload": false])
                let both: [String: Any] = ["action": action, target: "https://example.org", "reload": true]
                if list == .new {
                    #expect(throws: InputError.self) { try served.check("webinspector", both) }
                } else {
                    _ = try served.check("webinspector", both)
                }
            }
        }
        for (key, value) in ["name": "A", "runtime": "iOS", "family": "iPhone", "create": true] as [String: Any] {
            let input: [String: Any] = ["udid": "U", key: value]
            var action = input
            action["action"] = "acquire"
            #expect(throws: InputError.self) { try ServedList(Self.catalog).check("device", action) }
            _ = try ServedList(Self.catalog, on: .simulator).check("device", action)
            _ = try ServedList(Self.catalog, on: .legacy).check("acquire_device", input)
        }
        _ = try Self.catalog.command(["mcp", "--areas", "simulator", "--legacy-tools"])
    }

    @Test func webTakeover() throws {
        let web = ServedList(Self.catalog, on: .web)
        for bad: [String: Any] in [[:], ["udid": "U"], ["force": true], ["udid": "U", "force": false],
                                   ["token": "T", "udid": "U", "force": true]] {
            #expect(throws: InputError.self) { try web.check("pool_release", bad) }
        }
        _ = try web.check("pool_release", ["token": "T", "force": false])
        _ = try web.check("pool_release", ["udid": "U", "force": true])
        for name in ["boot", "shutdown", "restart", "freeze", "thaw", "pool_down", "saved_save", "saved_restore"] {
            var input: [String: Any] = ["force": true]
            if name.hasPrefix("saved_") { input["name"] = "Copy" }
            _ = try web.check(name, input)
        }
    }

    @Test func publishedChoicesAppearInPagesAndExamples() throws {
        let definitions = GestureMCPServer.legacyToolDefinitions
        for (action, legacy, key) in [("device_types", "list_device_types", "family"), ("install_runtime", "install_runtime", "platform")] {
            let definition = try #require(definitions.first { $0["name"] as? String == legacy })
            let schema = try #require(definition["inputSchema"] as? [String: Any])
            let properties = try #require(schema["properties"] as? [String: [String: Any]])
            let published = try #require(properties[key])
            let text = published["description"] as? String
            let values = try #require(published["enum"] as? [String] ?? text?.components(separatedBy: ", "))
            for list in [ToolList.simulator, .legacy] {
                let entries = Self.catalog.served(on: list).filter { $0.0.action == action || (key == "family" && $0.0.tool == "device") }
                for (entry, name) in entries {
                    guard let field = entry.shape.limited(to: name).everything.first(where: { $0.name == key }) else { continue }
                    let page = Self.catalog.help(tool: name.tool, action: name.action.isEmpty ? nil : name.action, on: list)
                    #expect(Shown(field, on: list).type.choices.map(\.name) == values)
                    for value in values { #expect(page.contains(value), "\(name.name) \(value)") }
                    for example in Self.catalog.examples(of: entry, as: name, on: list) {
                        if let value = example.call.input?[key] as? String {
                            #expect(values.contains(value))
                            #expect(page.contains(example.call.text))
                        } else if entry.action == action {
                            Issue.record("Missing \(key) in \(name.name)")
                        }
                    }
                }
            }
        }
    }
}
