import Foundation
import Testing
@testable import GestureAutomationServer
@testable import HubCatalog

/// Compare the old definitions with the served catalog.
struct DeviceEntryAuditTests {
    static func combined(_ added: [Entry] = DeviceEntries.entries) -> Catalog {
        Catalog(SimulatorCatalog.simulatorEntries + added, appVersion: "test",
                summaries: SimulatorCatalog.summaries.merging(DeviceEntries.summaries) { _, new in new },
                common: [.command: SimulatorCatalog.commonOptions])
    }

    static let catalog = GestureMCPServer.catalog

    @Test func examplesAndDefaults() {
        #expect(Self.catalog.problems == [])
        var entries = DeviceEntries.entries
        entries[0].examples.append(#"{"action":"list","typo":true}"#)
        #expect(!Self.combined(entries).problems.isEmpty)
    }

    private static let legacy: Set<String> = [
        "list_devices", "acquire_device", "release_device", "lease_status", "list_displays", "list_runtimes",
        "list_device_types", "create_device", "install_runtime", "runtime_job_status", "cancel_runtime_job",
        "device_catalog", "update_device_catalog"
    ]

    private typealias Schema = [String: [String: Any]]

    private func missing(_ fields: Schema, tool: String, list: ToolList) -> Set<String> {
        let entries = Self.catalog.served(on: list).filter { $0.1.tool == tool }
        var holes = Set<String>()
        for (name, schema) in fields {
            let values = schema["enum"] as? [String] ?? []
            if name == "action" {
                holes.formUnion(Set(values).subtracting(entries.map(\.1.action)))
                continue
            }
            let matches = entries.flatMap { $0.0.shape.everything }.filter { $0.isSpelled(name, on: list) }
            if matches.isEmpty { holes.insert(name) }
            if !matches.contains(where: { $0.type.choices.isEmpty }) {
                let known = matches.flatMap(\.type.choices).flatMap { [$0.name] + $0.old }
                holes.formUnion(Set(values).subtracting(known))
            }
        }
        return holes
    }

    @Test func publishedLists() throws {
        let sources: [(ToolList, [[String: Any]], Set<String>)] = [
            (.simulator, GestureMCPServer.v2ToolDefinitions, Set(DeviceEntries.summaries.keys)),
            (.legacy, GestureMCPServer.legacyToolDefinitions, Self.legacy)
        ]
        for (list, definitions, names) in sources {
            var checked = Set<String>()
            for definition in definitions {
                let tool = try #require(definition["name"] as? String)
                guard names.contains(tool) else { continue }
                checked.insert(tool)
                let schema = try #require(definition["inputSchema"] as? [String: Any])
                var fields = try #require(schema["properties"] as? Schema)
                #expect(missing(fields, tool: tool, list: list) == [], "\(tool)")
                fields["new_parameter"] = [:]
                #expect(missing(fields, tool: tool, list: list).contains("new_parameter"))
                if list == .simulator {
                    fields["action"] = ["enum": ["new_action"]]
                    #expect(missing(fields, tool: tool, list: list).contains("new_action"))
                }
            }
            #expect(checked == names)
        }
        #expect(missing(["button": ["enum": ["new_button"]]], tool: "physical", list: .simulator) == ["new_button"])
        let simulator = Set(SimulatorCatalog.simulatorEntries.flatMap { $0.names(on: .legacy).map(\.tool) })
        let all = Set(GestureMCPServer.legacyToolDefinitions.compactMap { $0["name"] as? String })
        #expect(all.subtracting(simulator) == Self.legacy)
    }

    @Test func recordingsParse() throws {
        for line in try lines("3c-old-calls") {
            let tool = try #require(line["tool"] as? String)
            let list: ToolList = line["list"] as? String == "legacy" ? .legacy : .simulator
            let input = try #require(line["arguments"] as? [String: Any])
            _ = try ServedList(Self.catalog, on: list).check(tool, input, files: .examples)
        }
        for line in try lines("3c-cli") {
            let words = try #require(line["words"] as? [String])
            _ = try Self.catalog.command(words.map { $0 == "$PORT" ? "8080" : $0 }, on: .command, files: .examples)
        }
    }

    private func lines(_ name: String) throws -> [[String: Any]] {
        let url = OldCall.file.deletingLastPathComponent().appendingPathComponent(name + ".jsonl")
        return try String(contentsOf: url, encoding: .utf8).split(separator: "\n").map {
            try #require(JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any])
        }
    }

    @Test func destructiveOptions() throws {
        for (list, name) in [(ToolList.new, "snapshot"), (.simulator, "name")] {
            let served = ServedList(Self.catalog, on: list)
            let args = try served.check("device", ["action": "saved", "op": "save", name: "Copy", "token": "T"]).arguments
            #expect(try args.value("overwrite", as: Bool.self) == false)
            for input: [String: Any] in [
                ["action": "saved", "op": "restore", name: "X", "token": "T"],
                ["action": "saved", "op": "save", name: "X", "token": "T", "replace": true],
                ["action": "freeze", "udid": "X"], ["action": "thaw", "udid": "X"],
                ["action": "pool", "op": "down", "create": true], ["action": "acquire", "device": "X"],
                ["action": "acquire", "ttl_seconds": 4], ["action": "acquire", "wait_seconds": 3601]
            ] { #expect(throws: InputError.self) { try served.check("device", input) } }
            #expect(throws: InputError.self) { try served.check("webinspector", ["action": "list", "app": "demo"]) }
            #expect(throws: InputError.self) { try served.check("physical", ["action": "xctest_start"]) }
            #expect(throws: InputError.self) { try served.check("physical", ["action": "xctest_start", "bundle_id": "invalid"]) }
            for action in ["xctest_tap", "xctest_wait", "xctest_type"] {
                var input = ["action": action, "label": "A", "identifier": "A"]
                if action == "xctest_type" { input["text"] = "sample" }
                #expect(throws: InputError.self) { try served.check("physical", input) }
            }
        }
    }
}
