import Foundation
import HubInput
@testable import MacControl
import Testing

/// The valid calls of the tools before the catalog, with what each one did. This test wrote them down on the unchanged
/// code with `GESTUREHUB_RECORD_OLD_CALLS=1`. A line without `effects` is new and waits for that.
struct OldMacCall: Codable, CustomTestStringConvertible {
    /// The tool and the parameter that the call is for.
    let id: String
    let tool: String
    /// JSON text, so that a number keeps its form.
    let arguments: String
    /// Earlier calls of the same tool.
    var before: [String]?
    /// Another session holds what the call needs, and lets go once the call waits.
    var isBusy: Bool?
    var effects: [String]?
    var result: String?

    var testDescription: String { id }

    static let file = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("scripts/checks/4c-old-calls.jsonl")

    static let all: [Self] = {
        do {
            return try String(contentsOf: file, encoding: .utf8).split(separator: "\n")
                .map { try JSONDecoder().decode(Self.self, from: Data($0.utf8)) }
        } catch {
            fatalError("\(file.lastPathComponent): \(error)")
        }
    }()

    static func json(_ object: Any) -> String {
        let options: JSONSerialization.WritingOptions = [.sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed]
        let data = try? JSONSerialization.data(withJSONObject: object, options: options)
        return data.flatMap { String(bytes: $0, encoding: .utf8) } ?? "not JSON"
    }

    static func object(_ text: String) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    }

    /// Each key that the call sends: `actions.click_at.x` for a key of an action, `steps.expect.kind` for a step.
    func keys() throws -> Set<String> { Self.keys(try Self.object(arguments), below: "") }

    static func keys(_ object: [String: Any], below prefix: String) -> Set<String> {
        object.reduce(into: []) { keys, pair in
            keys.insert(prefix + pair.key)
            let inner = (pair.value as? [String: Any]).map { [$0] } ?? pair.value as? [[String: Any]] ?? []
            for item in inner {
                let type = pair.key == "actions" ? "." + (item["type"] as? String ?? "") : ""
                keys.formUnion(Self.keys(item, below: prefix + pair.key + type + "."))
            }
        }
    }

    /// The call once more for each key that it sends, without that key: `act actions.click_at.count`.
    func shorter() throws -> [(path: String, call: Self)] {
        let input = try Self.object(arguments)
        let name = [tool, input["action"] as? String].compactMap(\.self).joined(separator: " ")
        return Self.shorter(input, below: "").filter { $0.path != "action" }.map { path, less in
            (name + " " + path, Self(id: id, tool: tool, arguments: Self.json(less), before: before, isBusy: isBusy))
        }
    }

    private static func shorter(_ object: [String: Any],
                                below prefix: String) -> [(path: String, less: [String: Any])] {
        func with(_ key: String, _ value: Any?) -> [String: Any] {
            var copy = object
            copy[key] = value
            return copy
        }
        return object.sorted { $0.key < $1.key }.flatMap { key, value in
            var calls = [(path: prefix + key, less: with(key, nil))]
            if let inner = value as? [String: Any] {
                calls += shorter(inner, below: prefix + key + ".").map { ($0.path, with(key, $0.less)) }
            }
            let items = value as? [[String: Any]] ?? []
            for (index, item) in items.enumerated() {
                let type = key == "actions" ? "." + (item["type"] as? String ?? "") : ""
                calls += shorter(item, below: prefix + key + type + ".").map { call in
                    var changed = items
                    changed[index] = call.less
                    return (call.path, with(key, changed))
                }
            }
            return calls
        }
    }
}

@Suite(.serialized) @MainActor
struct OldMacCallTests {
    nonisolated static let records = ProcessInfo.processInfo.environment["GESTUREHUB_RECORD_OLD_CALLS"] == "1"

    @Test(.enabled(if: !records), arguments: OldMacCall.all)
    func sameAsBefore(_ old: OldMacCall) throws {
        KeyboardLayoutCache.shared.refresh()
        let effects = try #require(old.effects, "Not recorded yet: record it on the code before the routing")
        let now = try OldMacRun(old).recorded()
        #expect(now.effects == effects)
        #expect(now.result == old.result)
    }

    /// The same calls through the entries and `MacArguments`. A value that the check loses or changes, a wrong default
    /// and a name that the code does not know do something else here.
    @Test(.enabled(if: !records), arguments: OldMacCall.all)
    func sameWithCheckedArguments(_ old: OldMacCall) throws {
        KeyboardLayoutCache.shared.refresh()
        let effects = try #require(old.effects, "Not recorded yet: record it on the code before the routing")
        let now = try OldMacRun(old, isRouted: true).recorded()
        #expect(now.effects == effects)
        #expect(now.result == old.result)
    }

    /// The file is frozen: a new recording that drops a call would lose what only that call shows.
    @Test func everyCallIsThere() {
        #expect(OldMacCall.all.count == 154)
        #expect(Set(OldMacCall.all.map(\.id)).count == OldMacCall.all.count)
    }

    /// The comparison sees another value and another result.
    @Test(.enabled(if: !records)) func aChangeIsSeen() throws {
        KeyboardLayoutCache.shared.refresh()
        let old = try #require(OldMacCall.all.first { $0.id == "act click_at x,y" })
        let other = OldMacCall(id: old.id, tool: old.tool,
                               arguments: old.arguments.replacingOccurrences(of: "60.5", with: "61"))
        let now = try OldMacRun(other).recorded()
        #expect(now.effects != old.effects)
    }

    /// The replay with checked arguments sees a wrong default: with count 2 the call clicks twice.
    @Test(.enabled(if: !records)) func aWrongDefaultIsSeen() throws {
        KeyboardLayoutCache.shared.refresh()
        let old = try #require(OldMacCall.all.first { $0.id == "act click_at x,y" })
        var input = try MacCatalogTests.routed(old.tool, OldMacCall.object(old.arguments), on: .macCU).arguments
        var actions = try #require(input["actions"] as? [[String: Any]])
        #expect(actions[0]["count"] as? Int == 1)
        actions[0]["count"] = 2
        input["actions"] = actions
        let other = OldMacCall(id: old.id, tool: old.tool, arguments: OldMacCall.json(input))
        #expect(try OldMacRun(other).recorded().effects != old.effects)
    }

    @Test func record() throws {
        KeyboardLayoutCache.shared.refresh()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let lines = try OldMacCall.all.map { old in
            try #require(String(bytes: try encoder.encode(try OldMacRun(old).recorded()), encoding: .utf8))
        }
        let text = lines.joined(separator: "\n") + "\n"
        try #require(!text.contains("/Users/"), "A call names a local path")
        if Self.records {
            try Data(text.utf8).write(to: OldMacCall.file)
            return
        }
        var frozen = try Data(contentsOf: OldMacCall.file)
        for (old, line) in zip(OldMacCall.all, lines) {
            let bytes = (line + "\n").utf8
            guard frozen.starts(with: bytes) else {
                Issue.record("First differing recording: \(old.id)")
                return
            }
            frozen.removeFirst(bytes.count)
        }
        if !frozen.isEmpty { Issue.record("Extra bytes after \(OldMacCall.all.last?.id ?? "start")") }
    }
}
