import ABCore
import ABProtocol
@testable import AutomatedChromeCLI
@testable import BrowserKit
import Foundation
@testable import HubCatalog
import HubCLI
import Testing

extension BrowserCatalogTests {
    static func fixture(_ path: String) throws -> Data {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        return try Data(contentsOf: url.appendingPathComponent("../../" + path))
    }

    @Test func declaredOptionsAndDefaults() throws {
        let leaves = ChromeCommands.leaves(AutomatedChromeCLI.commandSpec)
        let paths = leaves.map { $0.path.dropFirst().joined(separator: " ") }
        #expect(Set(paths) == Set(Guide.index.keys))
        for spec in leaves {
            let path = spec.path.joined(separator: " ")
            let entry = try #require(Self.catalog.entries.first { $0.name == path })
            #expect(entry.shape.fields.count == spec.parameters.count)
            for (parameter, field) in zip(spec.parameters, entry.shape.fields) {
                #expect(field.command == parameter.forms)
                #expect((field.presence == .required) == parameter.isRequired)
                #expect(!field.description.isEmpty, "\(path) \(field.name)")
                if let value = parameter.defaultValue, value != "[]", parameter.propertyName != "secretStdin" {
                    #expect(field.fallback?.text == value, "\(path) \(field.name)")
                }
                if field.name == "timeout_ms" {
                    let watch = entry.action == "events"
                    Self.checkTimeout(field, action: entry.action)
                    guard case let .whole(bounds) = field.type else { Issue.record("timeout type"); continue }
                    #expect(bounds.range == 1...(watch ? 86_400_000 : 600_000))
                }
            }
        }
    }

    @Test func declaredRPCMethodsAndParameters() throws {
        let schema = try JSONDecoder().decode(CommandFixture.self, from: Self.fixture("Tests/Fixtures/schema-v2.json"))
        let methods = ChromeCommands.all.flatMap(\.guide.methods).map(\.rawValue)
        let covered = Set(methods + BrowserCatalog.internalMethods.map(\.rawValue))
        #expect(covered == Set(CommandCatalog.all.map(\.method.rawValue)))
        #expect(covered == Set(schema.commands.map(\.method)))
        for actual in CommandCatalog.all {
            let expected = try #require(schema.commands.first { $0.method == actual.method.rawValue })
            #expect(expected.mutating == actual.isMutating)
            #expect(expected.parameters.map(\.name) == actual.parameters.map(\.name))
            for (field, declared) in zip(actual.parameters, expected.parameters) {
                #expect(field.isRequired == declared.required)
                #expect(String(describing: field.kind) == declared.kind)
            }
        }
    }

    @Test func wireCommandsParseAndCoverTheirMethods() throws {
        let data = try Self.fixture("scripts/checks/5b-wire.jsonl")
        var seen: [String: Set<String>] = [:]
        for line in data.split(separator: 10) {
            let row = try #require(JSONSerialization.jsonObject(with: line) as? [String: Any])
            let command = try #require(row["command"] as? String)
            let words = command.replacingOccurrences(of: "'", with: "").split(separator: " ").map(String.init)
            let guide = try Self.recordedCommand(words)
            for effect in try #require(row["effects"] as? [[Any]]) {
                let method = try #require(effect.first as? String)
                let fields = try #require(effect.last as? [String: Any])
                #expect(guide.methods.map(\.rawValue).contains(method), "\(command) -> \(method)")
                let rpc = try #require(RPCMethod(rawValue: method))
                let payload = try JSONSerialization.data(withJSONObject: fields)
                try CommandCatalog.validate(JSONDecoder().decode(JSONValue.self, from: payload), for: rpc)
                seen[method, default: []].formUnion(fields.keys)
            }
        }
        let exempt = ["hello", "daemon.status", "daemon.stop", "session.list", "session.close",
                      "control.status", "control.humanInput", "page.screencast"]
        for descriptor in CommandCatalog.all where !exempt.contains(descriptor.method.rawValue) {
            let name = descriptor.method.rawValue
            let expected = Set(descriptor.parameters.map(\.name)).subtracting(name == "page.type" ? ["secret"] : [])
            #expect(seen[name] == expected, "\(name)")
        }
    }

    @Test func chromiumCommandBoundaries() throws {
        try #expect(BrowserV4Command(["action": "wait", "target": "css=input", "state": "hidden"]).action == "wait")
        try #expect(BrowserV4Command(["action": "read", "view": "reader", "focus": true]).action == "read")
        try #expect(BrowserV4Command(["action": "emulate", "op": "viewport", "width": 320, "height": 600])
            .action == "emulate")
        try #expect(BrowserV4Command(["action": "hover", "target": "@e2"]).action == "hover")
        try #expect(BrowserV4Command(["action": "select", "target": "@e3", "values": ["one"]]).action == "select")
        try #expect(BrowserV4Command(["action": "console"]).action == "console")
        try #expect(BrowserV4Command(["action": "cookies"]).action == "cookies")
        for forbidden in ["takeover", "handback", "control.humanInput", "daemon stop", "command"] {
            #expect(throws: (any Error).self) { _ = try BrowserV4Command(["action": forbidden]) }
        }
        #expect(throws: (any Error).self) { _ = try BrowserV4Command(["action": "cookies", "show_values": true]) }
        #expect(throws: (any Error).self) {
            _ = try BrowserV4Command(["action": "fill", "target": "@e2", "secret_env": "NAME"])
        }
        #expect(throws: (any Error).self) {
            _ = try BrowserV4Command(["action": "emulate", "op": "viewport", "width": 0, "height": 1])
        }
        #expect(throws: (any Error).self) { _ = try BrowserV4Command(["action": "wait", "state": "gone"]) }
    }
}

private struct CommandFixture: Decodable {
    struct Field: Decodable {
        let name: String
        let required: Bool
        let kind: String
    }
    struct Method: Decodable {
        let method: String
        let mutating: Bool
        let parameters: [Field]
    }
    let commands: [Method]
}

extension BrowserCatalogTests {
    private static func recordedCommand(_ words: [String]) throws -> Guide {
        var input = words
        input.insert(contentsOf: ["--session", "work", "--json"], at: input.firstIndex(of: "--") ?? input.count)
        let call = try catalog.command(input, on: .browserCommand, files: .examples)
        if words.contains("--timeout-ms=123") {
            #expect(try call.arguments.require("timeout_ms", as: Int.self) == 123)
        }
        if words.contains("--") {
            #expect(try call.arguments.require("text", as: String.self) == "-hello")
        }
        return try #require(Guide.index[call.entry.action])
    }

    /// Written out here, so that a change of the shared table shows.
    private static func checkTimeout(_ field: Parameter, action: String) {
        switch action {
        case "events", "wait": #expect(field.fallback == nil)
        case "open", "back", "forward", "reload", "tab new", "frames", "feed":
            #expect(field.fallback == 30_000, "\(action)")
        case "download start": #expect(field.fallback == 60_000, "\(action)")
        default: #expect(field.fallback == 10_000, "\(action)")
        }
    }

    @Test func waitBudgets() throws {
        let wait = try #require(ChromeCommands.all.first { $0.guide.name == "wait" })
        let field = try #require(wait.optionFields.first { $0.name == "timeout_ms" })
        #expect(field.fallback == nil)
        #expect(field.description.contains("10000 on page conditions"))
        #expect(field.description.contains("30000 with download"))
        #expect(field.description.contains("60000 with for human-done"))
    }

    @Test func v4CommandHandlesWaitDownloadMediaStatusAndStorageScope() throws {
        let waitDL = try BrowserV4Command(["action": "wait", "download": true])
        #expect(waitDL.method == .downloadWait)
        #expect(waitDL.params["download"] == nil)

        let mediaStatus = try BrowserV4Command(["action": "media", "op": "status"])
        #expect(!mediaStatus.writes)
        let mediaPlay = try BrowserV4Command(["action": "media", "op": "play"])
        #expect(mediaPlay.writes)

        let storage = try BrowserV4Command(["action": "storage", "op": "get", "scope": "session", "key": "k"])
        #expect(storage.params["sessionStorage"] == .bool(true))
        #expect(storage.params["scope"] == nil)

        do {
            _ = try BrowserV4Command(["action": "DONT_ECHO_9911"])
            Issue.record("expected unknown action error")
        } catch {
            #expect(!String(describing: error).contains("DONT_ECHO_9911"))
        }
    }
}
