import Foundation
import HubCatalog
import Testing

@Suite struct Outputs {
    private let catalog = RealTools.catalog

    private func json(_ value: Any) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes])
        return String(bytes: data, encoding: .utf8) ?? ""
    }

    private func schema(_ entries: [Entry]) throws -> String {
        try json(#require(Catalog(entries, appVersion: "1").tools().first?["inputSchema"]))
    }

    /// The whole schema of a tool with two actions: one flat object, no oneOf, no value set in a description.
    @Test func flatSchema() throws {
        let still = Entry("cursor", "stop", "Stop it", [Parameter("steps", .integer(0...3)).with { $0.unit = "steps" }])
        let text = try schema([Sample.move.entry, still])
        #expect(text == """
            {"additionalProperties":false,"properties":{"action":{"enum":["move","stop"],"type":"string"},\
            "direction":{"enum":["up","down"],"type":"string"},"grid":{"type":"boolean"},\
            "grid_step":{"type":"number"},\
            "steps":{"description":"steps","type":"integer"}},\
            "required":["action"],"type":"object"}
            """)
    }

    /// `act` has no `action`. Its items keep `additionalProperties` false, with the keys of all types.
    @Test func schemaWithoutSelector() throws {
        let text = try schema([RealTools.act])
        #expect(text == """
            {"additionalProperties":false,"properties":{"actions":{"items":{"additionalProperties":false,"properties":{\
            "count":{"type":"integer"},"element":{"type":"integer"},\
            "path":{"items":{"type":"string"},"type":"array"},\
            "seconds":{"type":"number"},"text":{"type":"string"},\
            "type":{"enum":["click","set_value","menu","wait"],"type":"string"}},"required":["type"],"type":"object"},\
            "type":"array"},"app":{"type":"string"}},"required":["app"],"type":"object"}
            """)
    }

    @Test func schemaOfUnions() throws {
        let plain = Entry("t", "", "", [Parameter("body", .union([.string, .anyObject]))])
        #expect(try schema([plain]).contains(#""body":{"type":["string","object"]}"#))
        #expect(try schema([RealTools.update]).contains(#"{"type":"null"}"#))
        // `value` is a boolean for one kind and text or a number for another.
        #expect(try schema([RealTools.update]).contains(#""value":{"type":["boolean","string","number"]}"#))
        // `values` is required for one command, and `session` for both.
        #expect(try schema([MoreTools.command]).contains(#""required":["session"]"#))
        #expect(try schema([RealTools.saved]).contains(#""op":{"enum":["list","save","restore","delete"]"#))
    }

    @Test func toolList() throws {
        let tools = catalog.tools().compactMap { $0["name"] as? String }
        #expect(tools == ["device", "gesture", "input", "act", "tutor", "app", "inspect", "help"])
        #expect(try !json(catalog.tools()).contains("wait_gone"))
    }

    @Test func entriesAreCorrect() {
        #expect(catalog.problems.isEmpty)
        #expect(MoreTools.catalog.problems.isEmpty)
    }

    /// S13: a change of any fact that any list serves gives another version, also one that only an old list shows.
    @Test func digests() throws {
        // The same on every run and every Mac. A change of the catalog format changes it.
        let sample = try sampleCatalog.digest()
        #expect(sample == "777306d8")
        let pool = MoreTools.pool, before = try Catalog([pool], appVersion: "1").digest()
        #expect(try Catalog([pool], appVersion: "2").digest() == before)
        #expect(try Catalog([pool], appVersion: "1").digest(with: [Data("tool".utf8)]) != before)
        let changes: [(inout Entry) -> Void] = [
            { $0.shape.variants[1].fields[0].fallbacks[.simulator] = 3 },
            { $0.shape.variants[1].fields[0].old = ["size"] },
            { $0.shape.variants[2].keywords = ["kill"] },
            { $0.keywords = ["farm"] },
            { $0.limits = [Limit("pools", 2)] },
            { $0.lists.insert(.web) },
            { $0.commands = [CommandUse("pool")] },
            // C16: no page and no schema shows these, and a call means something else with them.
            { $0.shape.selector?.ignoresCase = true },
            { $0.shape.variants[1].fields[0].oldChoicesOn = [.web] },
            { $0.shape.variants[1].fields[0].corrections = ["number"] },
            { $0.shape.variants[2].fields[0].keepsDestroying = [.legacy] },
            { $0.byteLimit = 1 },
            { $0.validation = Validation("a rule", revision: 1) { _, _ in } },
            { $0.validation = Validation("a rule", revision: 2) { _, _ in } }
        ]
        let digests = try changes.map { try Catalog([pool.with($0)], appVersion: "1").digest() }
        #expect(Set(digests + [before]).count == changes.count + 1)
        let options = [ToolList.command: [Parameter("udid", .string).with { $0.command = [.option("--udid")] }]]
        #expect(try Catalog([pool], appVersion: "1", common: options).digest() != before)
        let settings = [ToolList.command: [Setting("HUB_DEBUG")]]
        #expect(try Catalog([pool], appVersion: "1", settings: settings).digest() != before)
    }

    private static func shot(_ shape: Shape, _ command: CommandUse? = nil) -> Entry {
        RealTools.screenshot.with { entry in
            entry.shape = shape
            entry.commands = [command].compactMap(\.self)
        }
    }

    /// `a` overwrites something when it is true, and it is false.
    private static func destroying(_ change: (inout Parameter) -> Void) -> Parameter {
        Parameter("a", .boolean).with { field in
            field.fallback = false
            field.destroys = true
            field.command = [.flag("--a", saying: "Overwrites it")]
            change(&field)
        }
    }

    /// Each mistake that `problems` must find.
    @Test(arguments: [
        ("default", shot([Parameter("a", .integer(1...3)).with { $0.fallback = 9 }])),
        ("default", shot([Parameter("a", .integer).with { $0.fallback = "1" }])),
        ("refused", RealTools.screenshot.with { $0.examples = [#"{"action":"screenshot","a":1}"#] }),
        ("unknown key b", shot([Parameter("a", .integer).with { $0.needs = ["b"] }])),
        ("unknown key b", shot(Shape([], groups: [.some(["b"])]))),
        ("unknown document", RealTools.play.with { $0.shape.fields[0].document = "other" }),
        ("refused", RealTools.gone.with { $0.nearest = .call(Call("inspect", #"{"action":"wait","label":"a"}"#)) }),
        ("refused", RealTools.scenario.with { $0.examples = [#"{"name":"a"}"#] }),
        ("no reason", RealTools.gone.with { $0.reason = "" }),
        ("declared twice", RealTools.act.with { $0.shape.fields += $0.shape.fields }),
        ("refused", RealTools.tap.with { $0.commands = [CommandUse("tap", example: ["1"])] }),
        ("no example for inspect screenshot", RealTools.screenshot.with { $0.examples = [] }),
        ("no example for device saved delete", RealTools.saved.with { $0.examples.removeLast() }),
        ("no example for save_state save on", RealTools.saved.with { $0.examples.removeFirst() }),
        ("op list selects two variants", RealTools.saved.with { $0.shape.variants.append(Variant("list")) }),
        ("control doubletap selects two variants on gesturectl mcp --areas", RealTools.control.with { entry in
            entry.shape.variants.append(Variant("doubletap"))
        }),
        ("inspect wait: two entries on gesturectl mcp --areas", RealTools.screenshot.with { entry in
            entry.old = [OldName("inspect", "wait", on: [.simulator])]
        }),
        ("the default true of a is refused", shot([Parameter("a", .boolean).with { field in
            field.fallback = true
            field.refusals = [Refusal(true, on: [.new], "it is not safe", nearest: .call(RealTools.shotCall))]
        }])),
        ("the default true of a deletes", shot([Parameter("a", .boolean).with { field in
            field.fallback = true
            field.destroys = true
        }])),
        // C15: an old list has such a default only by name, and a name that is not needed is a mistake too.
        ("deletes or overwrites on gesturectl mcp --areas", shot([destroying { $0.fallbacks = [.simulator: true] }])),
        ("a names gesturectl mcp --legacy-tools as an exc", shot([destroying { $0.keepsDestroying = [.legacy] }])),
        ("a names gesturectl mcp as an exception", shot([destroying { field in
            field.fallback = true
            field.keepsDestroying = [.new]
        }])),
        // C15: what a command changes is a declaration too.
        ("gesturectl shot: the default true of a deletes", shot([destroying { _ in }], CommandUse(
            "shot", fallbacks: ["a": true]))),
        ("gesturectl shot: the default is refused", shot([destroying { _ in }], CommandUse(
            "shot", types: ["a": .integer]))),
        ("changes the unknown parameter b", shot([destroying { _ in }], CommandUse("shot", fallbacks: ["b": true]))),
        ("gesturectl shot: --a sets the default", shot([destroying { $0.destroys = nil }], CommandUse(
            "shot", fallbacks: ["a": true]))),
        ("the defaults of a and b exclude each other", shot([
            destroying { $0.excludes = [Rule("b", is: 1)] }, Parameter("b", .integer).with { $0.fallback = 1 }
        ])),
        // E1, E3: a flag for another value than true, and a flag without any text.
        ("--b sets a to false and has no text", shot([destroying { field in
            field.command = [.flag("--b", is: false)]
        }], CommandUse("shot"))),
        ("--b has no text", shot([destroying { $0.command = [.flag("--b")] }], CommandUse("shot"))),
        ("no entry is called inspect photo", RealTools.screenshot.with { entry in
            entry.distinctions = [Distinction("inspect photo", "is another one")]
        }),
        ("is refused: a: unknown key", shot([Parameter("b", .boolean).with { field in
            let call = Call("inspect", #"{"action":"screenshot","a":1}"#)
            field.refusals = [Refusal(true, on: [.simulator], "it is not safe", nearest: .call(call))]
        }])),
        ("unknown command", RealTools.gone.with { $0.nearest = .command(["imaginary", "--never"]) }),
        ("no list and no command", RealTools.screenshot.with { $0.lists = [] })
    ])
    func mistakes(_ text: String, _ entry: Entry) {
        let others = RealTools.entries.filter { $0.name != entry.name }
        #expect(Catalog(others + [entry], appVersion: "1").problems.contains { $0.contains(text) })
    }
}
