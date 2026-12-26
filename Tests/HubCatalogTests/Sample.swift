import HubCatalog
import Testing

/// `scripts/checks/3-catalog.sh` adds a case to this enum and expects that the compiler refuses it.
enum Sample: CatalogAction {
    case move

    var entry: Entry {
        switch self {
        case .move:
            Entry("cursor", "move", "Move a pointer", [
                Parameter("direction", .choice(["up", Choice("down", old: ["below"])]), required: true),
                Parameter("steps", .integer(1...10)).with { $0.fallback = 1 },
                Parameter("grid", .boolean).with { $0.fallback = false },
                Parameter("grid_step", .number(0.01...0.5)).with { $0.needs = [Rule("grid", is: true)] }
            ]).with { $0.examples = [#"{"action":"move","direction":"up"}"#] }
        }
    }

    func run(_ arguments: Arguments, on backend: (String) -> Void) throws {
        switch self {
        case .move:
            let step = try arguments.require("grid") ? arguments.value("grid_step", as: Double.self) : nil
            let direction = try arguments.require("direction", as: String.self)
            backend("\(direction) \(try arguments.require("steps", as: Int.self)) \(step ?? 0)")
        }
    }
}

let sampleCatalog = Catalog([Sample.move.entry], appVersion: "test") { _ in .available }

/// What the backend gets shows that a value has an effect. The coverage shows only that a sent value was read.
@Test func oneDispatchRunsTheCase() throws {
    let served = ServedList(sampleCatalog)
    let inputs: [[String: Any]] = [
        ["action": "move", "direction": "down"],
        ["action": "move", "direction": "up", "steps": 3, "grid": true, "grid_step": 0.25]
    ]
    var sent: [String] = []
    var coverage = Coverage(Sample.move.entry)
    for input in inputs {
        let call = try served.check("cursor", input)
        try Sample.run(call) { sent.append($0) }
        try coverage.add(call.arguments)
    }
    #expect(sent == ["down 1 0.0", "up 3 0.25"])
    try coverage.check()
}

@Test func wrongCallsNeverReachTheBackend() throws {
    let served = ServedList(sampleCatalog)
    var sent: [String] = []
    #expect(throws: InputError.self) {
        try Sample.call("cursor", ["action": "move", "direction": "left"], in: served) { sent.append($0) }
    }
    let foreign = try ServedList(RealTools.catalog).check("gesture", ["action": "tap", "x": 0, "y": 0])
    #expect(throws: InputError.self) { try Sample.run(foreign) { sent.append($0) } }
    #expect(sent.isEmpty)
}

/// Only a successful read of a value that the caller sent counts, and only a declared key can be read.
@Test func readsThatDoNotCount() throws {
    let entry = Sample.move.entry
    let arguments = try Arguments(["direction": "up"], for: entry)
    #expect(throws: InputError.self) { try arguments.value("undeclared", as: String.self) }
    #expect(throws: InputError.self) { try arguments.isSent("undeclared") }
    #expect(throws: InputError.self) { try arguments.value("direction", as: Int.self) }
    #expect(try arguments.isSent("direction"))
    #expect(try !arguments.isSent("steps"))
    _ = try arguments.require("steps", as: Int.self)
    var coverage = Coverage(entry)
    try coverage.add(arguments)
    #expect(coverage.unread == ["direction", "grid", "grid_step", "steps"])
    #expect(throws: InputError.self) { try coverage.check() }
    let foreign = try Arguments([:], for: RealTools.screenshot)
    #expect(throws: InputError.self) { try coverage.add(foreign) }
}

/// C13: what a rule of the entry reads says nothing about the handler, also not inside an object or a list.
@Test func aValidatorProvesNoRead() throws {
    let arguments = try Arguments(["label": "a", "steps": [["id": "a", "title": "One"]]], for: MoreTools.guide)
    var coverage = Coverage(MoreTools.guide)
    try coverage.add(arguments)
    #expect(coverage.unread == ["label", "steps", "steps.id", "steps.title"])
}

/// F7: the same for an object in a list of lists.
@Test func aValidatorProvesNoReadAtAnyDepth() throws {
    let cell = ValueType.object([Parameter("title", .string)])
    let entry = Entry("t", "board", "", [Parameter("rows", .list(of: .list(of: cell)))]).with { entry in
        entry.validation = Validation("no title is long") { arguments, _ in
            let rows: [[Arguments]] = try arguments.require("rows")
            for one in rows.joined() { _ = try one.value("title", as: String.self) }
        }
    }
    let arguments = try Arguments(["rows": [[["title": "A"]]]], for: entry)
    var before = Coverage(entry)
    try before.add(arguments)
    #expect(before.unread == ["rows", "rows.title"])
    let rows: [[Arguments]] = try arguments.require("rows")
    #expect(try rows[0][0].require("title") == "A")
    var after = Coverage(entry)
    try after.add(arguments)
    #expect(after.unread.isEmpty)
}
