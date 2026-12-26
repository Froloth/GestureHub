import Foundation
@testable import HubCatalog
@testable import MacControl
import Testing

/// The entries against the tool list, the key tables, the modes and the options of the program, in both directions:
/// what one side has and the other has not is a problem.
struct MacSchemaTests {
    /// The code reads these, and the tool list of today does not name them.
    private static let unlisted = [
        "get_app_state queue_seconds: not in the tool list", "browser profile: not in the tool list"
    ]

    @Test func toolListIsCovered() { #expect(Self.problems(MacCatalog.entries, tools) == Self.unlisted) }

    /// Which engine can do which action. The base class of the engines ends the process for most of the others.
    @Test func eachActionHasItsEngines() throws {
        let refused = MacBrowserAction.allCases.flatMap { action in
            let known = action.entry.shape.variants.map(\.value.name)
            return MacBrowserEngine.allCases
                .map(\.rawValue)
                .filter { !known.contains($0) }
                .map { "\(action.rawValue) \($0)" }
        }
        let expected = ["key apple_events", "response_body apple_events", "quit apple_events", "quit extension"]
        #expect(Set(refused) == Set(expected))
        // The code says the same: these three have an error of their own in the base class.
        let call = MacCall(AgentSession())
        defer { call.closeInput() }
        let base = BrowserEngine(appName: "Fake", call: call)
        #expect(throws: ToolError.self) { try base.press("a") }
        #expect(throws: ToolError.self) { try base.responseBody("1") }
        #expect(throws: ToolError.self) { try base.quit() }
        let source = try MacCatalogTests.source("Browser.swift")
        #expect(source.ranges(of: "override func quit()").count == 1)
    }

    static func problems(_ entries: [Entry], _ tools: [[String: Any]]) -> [String] {
        let served = Catalog(entries, appVersion: "9.9").served(on: .macCU).filter { $0.0.kind == .action }
        let named = tools.compactMap { $0["name"] as? String }
        let missing = Set(served.map(\.1.tool)).symmetricDifference(named).map { "\($0): a tool on one side only" }
        return missing.sorted() + tools.flatMap { definition -> [String] in
            let tool = definition["name"] as? String ?? "", own = served.filter { $0.1.tool == tool }
            guard var schema = definition["inputSchema"] as? [String: Any],
                  var keys = schema["properties"] as? [String: [String: Any]] else { return ["\(tool): no schema"] }
            // `select` is an old name for select_tab that the list does not have.
            let actions = Set(own.map(\.1.action)).subtracting(["", "select"])
            let listed = Set((keys.removeValue(forKey: "action")?["enum"] as? [String]) ?? [])
            schema["properties"] = keys
            return actions.symmetricDifference(listed).sorted().map { "\(tool) \($0): an action on one side only" }
                + compare(schema, own.flatMap(\.0.shape.everything), at: tool)
        }
    }

    private static func compare(_ schema: [String: Any], _ all: [Parameter], at path: String) -> [String] {
        guard let keys = schema["properties"] as? [String: [String: Any]] else { return [] }
        let fields = all.filter { $0.isTaken(on: .macCU) }
        let extra = fields.filter { field in !keys.keys.contains { field.isSpelled($0, on: .macCU) } }
        let unnamed = Set(extra.map(\.name)).sorted().map { "\(path) \($0): not in the tool list" }
        return unnamed + keys.sorted { $0.key < $1.key }.flatMap { key, type -> [String] in
            let own = fields.filter { $0.isSpelled(key, on: .macCU) }, name = "\(path) \(key)"
            guard !own.isEmpty else { return ["\(name): no entry has it"] }
            let values = Set(type["enum"] as? [String] ?? [])
            let known = Set(own.flatMap(\.type.choices).map(\.name))
            let isEqual = values.isEmpty || values == known
            let inner = type["items"] as? [String: Any] ?? type
            let below = own.flatMap(\.type.shapes).flatMap(\.everything)
            return (isEqual ? [] : ["\(name): other values"]) + compare(inner, below, at: name)
        }
    }

    // MARK: Planted defects

    @Test func aMissingActionIsFound() {
        let entries = MacCatalog.entries.filter { $0.name != "tutor focus" }
        #expect(Self.problems(entries, tools).contains("tutor focus: an action on one side only"))
    }

    @Test func aMissingToolIsFound() {
        #expect(Self.problems(MacCatalog.entries.filter { $0.tool != "act" }, tools)
            .contains("act: a tool on one side only"))
    }

    @Test func aMissingParameterIsFound() {
        let entries = Self.changing("act") { $0.shape.fields.removeAll { $0.name == "goal" } }
        #expect(Self.problems(entries, tools).contains("act goal: no entry has it"))
    }

    @Test func aParameterTooManyIsFound() {
        let entries = Self.changing("act") { $0.shape.fields.append(Parameter("hold", .boolean)) }
        #expect(Self.problems(entries, tools).contains("act hold: not in the tool list"))
    }

    @Test func aMissingValueIsFound() {
        let entries = Self.changing("act") { entry in
            entry.shape.fields = entry.shape.fields.map { field in
                field.name == "tree" ? field.with { $0.type = .choice(["delta"]) } : field
            }
        }
        #expect(Self.problems(entries, tools).contains("act tree: other values"))
    }

    @Test func aMissingKindOfActionIsFound() {
        let entries = Self.changing("act") { entry in
            entry.shape.fields = entry.shape.fields.map { field in
                field.name == "actions" ? field.with { $0.type = .list(of: .object(Self.withoutDrag)) } : field
            }
        }
        let found = Self.problems(entries, tools)
        #expect(found.contains("act actions type: other values"))
        #expect(found.contains("act actions to_x: no entry has it"))
    }

    private static let withoutDrag: Shape = {
        var shape = ActItem.shape
        shape.variants.removeAll { $0.value.name == "drag" }
        return shape
    }()

    private static func changing(_ name: String, _ change: (inout Entry) -> Void) -> [Entry] {
        MacCatalog.entries.map { $0.name == name ? $0.with(change) : $0 }
    }

    /// The audit of the catalog sees a wrong example, a wrong nearest call and a wrong default.
    @Test func theAuditFindsDefects() {
        let defects: [(String, (inout Entry) -> Void)] = [
            ("act", { $0.examples.append(#"{"app":"A","actions":[{"type":"hover"}]}"#) }),
            ("act", { $0.examples.append(#"{"app":"A","chain":"begin","end":true}"#) }),
            ("tutor start", { $0.examples = [#"{"action":"start","app":"A","steps":[]}"#] }),
            ("act hold", { $0 = MacUnsupported.hold.entry.with { $0.nearest = .call(Call("act", "{}")) } }),
            ("mac-cu --mode", { $0.commands = [CommandUse("--mode", example: ["show=dark"], on: .macCUCommand)] })
        ]
        for (name, change) in defects {
            let found = Catalog(Self.changing(name, change), appVersion: "9.9").problems
            #expect(!Set(found).subtracting(MacCatalogTests.catalog.problems).isEmpty, "\(name)")
        }
    }

    // MARK: Keys

    @Test func pageKeysAreThoseOfTheCode() throws {
        for name in MacBrowserAction.keyNames + ["ArrowUp", "ENTER", "a", "7", "+"] { _ = try KeyTab.press(name) }
        for name in Set(namedKeys.keys).subtracting(MacBrowserAction.keyNames) where name.count > 1 {
            #expect(throws: ToolError.self, "\(name)") { try KeyTab.press(name) }
        }
        let modifiers = Set(MacBrowserAction.modifierNames).union(modifierFlags.keys)
        for name in modifiers {
            let isTaken = (try? KeyTab.press(name + "+a")) != nil
            #expect(isTaken == MacBrowserAction.modifierNames.contains(name), "\(name)")
        }
        let letters = (UInt8(ascii: "a")...UInt8(ascii: "z")).map { String(UnicodeScalar($0)) }
        let editing = try letters.filter { try KeyTab.press("cmd+" + $0).contains { $0["commands"] != nil } }
        #expect(editing == MacBrowserAction.editingKeys.sorted())
    }

    @Test func theTableOfPageKeysIsWhole() throws {
        let source = try MacCatalogTests.source("Browser.swift")
        let start = try #require(source.range(of: "private let cdpKeys: [String: (String, Int)] = ["))
        let end = try #require(source.range(of: "\n]", range: start.upperBound..<source.endIndex))
        let table = source[start.upperBound..<end.lowerBound]
        let names = table.matches(of: #/"([a-z0-9]+)": \(/#).map { String($0.1) }
        #expect(names.sorted() == MacBrowserAction.keyNames.sorted())
    }

    // MARK: The program

    @Test func everyOptionOfTheProgramHasAnEntry() throws {
        let source = try MacCatalogTests.source("main.swift")
        #expect(Self.options(in: source) == Set(MacProgram.allCases.map(\.rawValue)).subtracting([""]))
        #expect(Self.options(in: source + #"if cliArgs.contains("--new") { }"#).contains("--new"))
    }

    private static func options(in source: String) -> Set<String> {
        let options = Set(source.matches(of: #/"(--[a-z-]+)"/#).map { String($0.1) })
        // The program starts itself with these; --json belongs to --status.
        let own: Set<String> = ["--approve", "--daemon", "--json"]
        return options.subtracting(own)
    }

    @Test func everyModeIsShown() {
        let page = MacCatalogTests.catalog.help(tool: MacProgram.name, action: MacProgram.mode.rawValue, on: .macCU)
        for mode in modeChoices {
            for value in mode.values { #expect(page.contains("\(mode.name)=\(value)")) }
        }
    }
}

/// Keeps the key events of a page instead of a Chrome.
private final class KeyTab: CDPEngine {
    private var events: [[String: Any]] = []

    static func press(_ name: String) throws -> [[String: Any]] {
        let call = MacCall(AgentSession())
        defer { call.closeInput() }
        let tab = KeyTab(appName: "Fake", call: call)
        _ = try tab.press(name)
        return tab.events
    }

    override func sendCDP(_: String, _ params: [String: Any], press: CDPPress?) -> [String: Any] {
        press?.sent = true
        events.append(params)
        return [:]
    }
}
