import Foundation
@testable import HubCatalog
@testable import MacControl
import Testing

/// The tool list and the instructions of the name `mac-cu`: those of the standalone program, with named corrections.
struct MacServedTests {
    /// Every text of a value with its path.
    private static func leaves(_ value: Any, _ path: String = "") -> [String: String] {
        switch value {
        case let object as [String: Any]:
            object.reduce(into: [:]) { found, item in
                found.merge(leaves(item.value, path + "." + item.key)) { first, _ in first }
            }
        case let list as [Any]:
            list.enumerated().reduce(into: [:]) { found, item in
                found.merge(leaves(item.element, path + "[\(item.offset)]")) { first, _ in first }
            }
        default: [path: "\(value)"]
        }
    }

    /// Nothing else is different: a client that knows the old list finds every key and word again.
    @Test func onlyNamedCorrections() {
        let old = Self.leaves(tools), new = Self.leaves(Array(MacCatalog.servedTools.prefix(tools.count)))
        let changed = Set(old.keys).union(new.keys).filter { old[$0] != new[$0] }.sorted()
        let names = tools.compactMap { $0["name"] as? String }
        let place = { (tool: String) in "[\(names.firstIndex(of: tool) ?? -1)]" }
        let value = place("tutor") + ".inputSchema.properties.steps.items.properties.expect.properties.value.type"
        let expected = [
            place("act") + ".description", place("browser") + ".description",
            place("tutor") + ".inputSchema.properties.step_patch.description", value, value + "[0]", value + "[1]"
        ]
        #expect(changed == expected.sorted())
        #expect(MacCatalog.servedTools.compactMap { $0["name"] as? String } == names + ["help"])
    }

    /// The app and a client compare the version, so changed content needs a changed version.
    @Test func versionNamesTheContent() throws {
        func digest(_ tools: [[String: Any]], _ instructions: String) throws -> String {
            let list = try JSONSerialization.data(withJSONObject: tools, options: .sortedKeys)
            return try MacCatalog.catalog.digest(with: [list, Data(instructions.utf8)])
        }
        let now = try digest(MacCatalog.servedTools, MacCatalog.servedInstructions)
        #expect(Catalog.macDigest == now)
        #expect(try now != digest(tools + [Catalog.helpTool], MacCatalog.servedInstructions))
        #expect(try now != digest(MacCatalog.servedTools, serverInstructions))
    }

    private static func description(_ tool: String) throws -> String {
        try #require(MacCatalog.servedTools.first { $0["name"] as? String == tool }?["description"] as? String)
    }

    @Test("mac-f1 text") func partialIsNamed() {
        #expect(MacCatalog.servedInstructions.contains("partial: an error came after something was done"))
    }

    @Test("mac-f2 text") func whenAReceiptComes() throws {
        #expect(try Self.description("act").contains("returned without an error (else it gives no receipt)"))
    }

    @Test("mac-f10 text") func whatNetworkGives() throws {
        let text = "network of apple_events has only type, status, time, size and address"
        #expect(try Self.description("browser").contains(text))
    }

    @Test("mac-f12 text") func whichToolsRefuseADevice() {
        #expect(MacCatalog.servedInstructions.contains("get_app_state and act refuse Simulator"))
    }

    @Test("mac-f5 text") func aPatchHasNoID() {
        let texts = Self.leaves(MacCatalog.servedTools).values
        #expect(texts.contains { $0.hasSuffix("same fields as steps items, without id.") })
    }

    /// The schema of the old list takes a boolean, and so does the call.
    @Test("mac-f4 same") func aCheckForOff() throws {
        let tutor = try #require(MacCatalog.servedTools.first { $0["name"] as? String == "tutor" })
        var schema: Any = tutor
        let path = "inputSchema properties steps items properties expect properties value type"
        for key in path.components(separatedBy: " ") {
            schema = try #require((schema as? [String: Any])?[key], "\(key)")
        }
        #expect(schema as? [String] == ["string", "boolean"])
        let input = try OldMacCall.object(#"""
            {"action":"start","app":"A","steps":[{"title":"T","target":{"title":"X"},\#
            "expect":{"kind":"checked","value":false}}]}
            """#)
        let steps = try MacCatalogTests.routed("tutor", input, on: .macCU).arguments["steps"] as? [[String: Any]]
        #expect((steps?.first?["expect"] as? [String: Any])?["value"] as? Bool == false)
    }

    /// PLAN: the first sentence names help, on every list.
    @Test func helpIsFirst() throws {
        try MacConfigurationSlot.process.install(hostedConfiguration(AreaTests.areaURL))
        #expect(MacCatalog.servedInstructions.hasPrefix("Call help when you do not know an action"))
        let reply = handle(["id": 1, "method": "initialize"])
        #expect((reply?["result"] as? [String: Any])?["instructions"] as? String == MacCatalog.servedInstructions)
    }

    /// Only the new list promises that each error ends with the call of help.
    @Test func errorsOfTheNewListEndWithHelp() {
        let error = ToolError("No such window.")
        let input: [String: Any] = ["action": "next"]
        #expect(error.explained(by: "tutor", input, on: .old).message == "No such window.")
        #expect(error.explained(by: "tutor", input, on: .new).message
            == "No such window.\nhelp {\"tool\":\"tutor\",\"action\":\"next\"}")
        #expect(error.explained(by: "act", [:], on: .new).message == "No such window.\nhelp {\"tool\":\"act\"}")
        let wrong = ToolError("x: unknown. help {}", reason: .invalidCall)
        #expect(wrong.explained(by: "act", [:], on: .new).message == wrong.message)
    }
}
