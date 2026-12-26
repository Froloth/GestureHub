import Foundation
@testable import HubCatalog
import Testing

/// R1, R4 to R8: what an entry declares is on every page of it, and a page that leaves out something fails.
struct FactTests {
    private static let place = ValueType.object([
        Parameter("latitude", .number(-90...90), "North of the equator", required: true).with { field in
            field.unit = "degrees"
            field.command = [.argument("latitude")]
        },
        Parameter("longitude", .number, required: true).with { $0.command = [.argument("longitude")] }
    ])

    /// One of everything that an entry can say.
    private static let visit = Entry("app", "visit", "Go to a place", Shape([
        Parameter("place", place, "Where the app is").with { field in
            field.command = [.option("--place")]
            field.separator = ","
        },
        Parameter("quality", .choice([Choice("fast", "Low quality"), Choice("high", "Normal quality")])).with { field in
            field.command = [.option("--quality")]
            field.notes = [.command: "Only for this window", .new: "Only for this session"]
            field.excludes = [Rule("place", because: "a place has no picture")]
        }
    ], by: .selector("op"), [
        Variant("go", "Goes there").with { variant in
            variant.needs = [.family(["iPhone"])]
            variant.notes = [.command: "Ctrl-C ends it", .new: "A cancel ends it"]
        },
        Variant("back", "Goes home")
    ])).with { entry in
        entry.needs = [.lease, .state("an app with a map")]
        entry.distinctions = [Distinction("inspect screenshot", "shows the place only")]
        entry.effect = Effect(changes: "the place of every app", destroys: "the route", proves: "the system took it",
                              unproved: "that the app read it")
        entry.leavesOut = "a route. Outside of the app, a map has one"
        entry.limits = [Limit("places", 20)]
        entry.validation = Validation("no place is given twice") { _, _ in }
        entry.errors = [Failure("far", "it is on the moon", cure: "Stay on Earth")]
        entry.examples = [#"{"action":"visit","op":"go"}"#, #"{"action":"visit","op":"back"}"#]
        entry.commands = ["go", "back"].map { CommandUse("visit \($0)", preset: ["op": .string($0)]) }
    }

    private static let catalog = Catalog([visit, RealTools.screenshot], appVersion: "1")

    @Test func pagesHaveEveryFact() {
        #expect(Self.catalog.problems.isEmpty, "\(Self.catalog.problems)")
        for own in [RealTools.catalog, MoreTools.catalog] {
            let missing = own.leftOut { $0.page(in: own) }
            #expect(missing.isEmpty, "\(missing)")
        }
    }

    /// One fact of each kind is taken from the real page of `help` and of a command.
    @Test(arguments: Fact.Kind.allCases) func aDroppedFactIsFound(_ kind: Fact.Kind) {
        for isCommand in [false, true] {
            let subjects = Self.catalog.subjects.filter { subject in
                subject.entry.name == Self.visit.name && subject.list.isCommand == isCommand
            }
            let found = subjects.compactMap { subject in subject.facts.first { $0.kind == kind }.map { (subject, $0) } }
            guard let (subject, fact) = found.first else {
                #expect(!isCommand && kind == .word, "The sample has no \(kind.rawValue)")
                continue
            }
            let page = subject.page(in: Self.catalog)
            guard page.contains(fact.text) else {
                #expect(isCommand && Fact.notOnCommands[kind] != nil, "\(fact.text) is not in \(page)")
                continue
            }
            let missing = Self.catalog.leftOut { other in
                let text = other.page(in: Self.catalog)
                return other.title == subject.title ? text.replacingOccurrences(of: fact.text, with: "") : text
            }
            #expect(missing.contains("\(subject.title) leaves out the \(kind.rawValue): \(fact.text)"), "\(missing)")
        }
    }

    /// S4: a fact that another parameter has too is looked for in its own line, a rule needs no reason to count, and
    /// neither does a rule about several parameters. The elements of a list have choices too.
    @Test(arguments: [
        ("  y: number; degrees\n", "  y: number\n", "unit: degrees"),
        ("; when true, needs relaunch = true", "", "relation: when true, needs relaunch = true"),
        ("; when true, needs relaunch = true", "; needs relaunch = true", "relation: when true, needs relaunch = true"),
        ("needs relaunch = true", "needs relaunch = false", "relation: when true, needs relaunch = true"),
        ("; not with x", "", "relation: not with x"), ("fast (Low quality)", "fast", "choice: fast (Low quality)"),
        ("  Together: x, y\n", "", "relation: x"),
        ("Exactly one of: x and y, or modes", "Exactly one of: x, or modes", "relation: x and y")
    ])
    func oneDroppedPlaceIsFound(_ line: String, _ planted: String, _ fact: String) {
        let unit: (inout Parameter) -> Void = { $0.unit = "degrees" }
        let entry = Entry("app", "net", "Record requests", Shape([
            Parameter("x", .number).with(unit), Parameter("y", .number).with(unit), Parameter("relaunch", .boolean),
            Parameter("enabled", .boolean).with { $0.needs = [Rule("relaunch", is: true, when: true)] },
            Parameter("file", .string).with { $0.excludes = ["x"] },
            Parameter("modes", .list(of: .choice([Choice("fast", "Low quality")])))
        ], groups: [.together(["x", "y"]), .one([["x", "y"], ["modes"]])]))
        let own = Catalog([entry], appVersion: "1")
        #expect(own.leftOut { $0.page(in: own) }.isEmpty)
        let missing = own.leftOut { subject in
            let page = subject.page(in: own)
            #expect(page.contains(line), "\(page)")
            return page.replacingOccurrences(of: line, with: planted)
        }
        #expect(missing.contains { $0.hasSuffix(" leaves out the \(fact)") }, "\(missing)")
    }

    /// S5: the description of the new name is wrong for a spelling that says the opposite.
    @Test func anInvertedSpellingExplainsItself() {
        func problems(_ old: OldSpelling) -> [String] {
            let field = Parameter("force", .boolean, "true installs it in any case").with { $0.old = [old] }
            return Catalog([Entry("app", "net", "Install", [field]).with { $0.examples = [#"{"action":"net"}"#] }],
                           appVersion: "1").problems
        }
        let old = OldSpelling("enabled", .inverted)
        #expect(problems(old) == ["app net: enabled says the opposite of the new name and has no text of its own"])
        #expect(problems(old.saying("true skips it")).isEmpty)
    }

    /// A new property of a declaration is a fact, or stands here with the reason why no page needs it.
    @Test func everyPropertyIsKnown() {
        let entry = [
            "tool", "action", "purpose", "shape", "needs", "distinctions", "effect", "leavesOut", "notes", "limits",
            "errors", "validation", "reason", "commands", "relatedCommand"
        ]
        let entrySilent = [
            "kind": "the title and the first line say it", "keywords": "for the search",
            "phrases": "for the search", "scope": "for the order of a search", "places": "for the order of a search",
            "old": "the line of old names",
            "lists": "the server that has it", "byteLimit": "the error for a large file has it",
            "examples": "the audit runs them", "nearest": "the audit runs it",
            "ways": "the lines of the live state name each of them", "about": "the title and the first line say it",
            "preparation": "the notes of the answer say what it changed",
            "earlier": "an old list shows it in the place of the reason",
            "alwaysRefuses": "the purpose says it, and there is no example"
        ]
        let variant = ["value", "purpose", "fields", "groups", "needs", "notes"]
        let variantSilent = ["lists": "it is not there", "keywords": "for the search"]
        let field = ["name", "type", "description", "notes", "unit", "needs", "excludes", "refusals", "separator"]
        let fieldSilent = [
            "presence": "required", "fallback": "default", "fallbacks": "default", "old": "old spelling",
            "lists": "it is not there", "document": "see help", "documentText": "the type of the list",
            "isLease": "from device acquire", "command": "the form", "ignoresCase": "nobody needs it",
            "oldChoicesOn": "accepted aliases do not change the published names",
            "corrections": "only the error has them", "destroys": "deletes or overwrites",
            "keepsDestroying": "the default of an old list", "hiddenOnCommands": "omitted from unrelated command pages",
            "earlier": "an old list shows it in the place of the description"
        ]
        let command = ["list", "words", "example", "preset", "takes", "fallbacks", "types", "purpose"]
        func labels(_ value: Any) -> [String] { Mirror(reflecting: value).children.compactMap(\.label).sorted() }
        #expect(labels(Self.visit) == (entry + entrySilent.keys).sorted())
        #expect(labels(Variant("a")) == (variant + variantSilent.keys).sorted())
        #expect(labels(Parameter("a", .string)) == (field + fieldSilent.keys).sorted())
        #expect(labels(CommandUse("a")) == command.sorted())
        #expect(labels(Effect()) == ["changes", "destroys", "proves", "unproved"])
        // An old list shows `earlier` in the place of the cause.
        #expect(labels(Failure("a", "", cure: "")) == ["cause", "code", "cure", "earlier"])
        #expect(labels(Choice("a")) == ["name", "old", "purpose"])
        #expect(labels(Distinction("a", "")) == ["entry", "lists", "text"])
    }

    /// R5, R6, R4: the whole text, as a reader gets it.
    @Test func helpOfACommand() {
        #expect(Self.catalog.commandHelp(startingWith: "visit").hasPrefix("""
            gesturectl visit go [--place <value>] [--quality <value>]
            Goes there
            Not to be confused with MCP inspect screenshot, which shows the place only
            Needs state: an app with a map; device family: iPhone
            Changes: the place of every app
            Destroys: the route
            Not checked: that the app read it
            Leaves out: a route. Outside of the app, a map has one
            Ctrl-C ends it
            Limits: places: 20
            Rule: no place is given twice
              --place <value>: latitude,longitude; Where the app is
                latitude: number -90 to 90; degrees; North of the equator; required
                longitude: number; required
              --quality <value>: one of fast (Low quality), high (Normal quality); Only for this window; \
            not with --place, because a place has no picture
            Example: gesturectl visit go
            """))
    }

    /// An error names the values alone.
    @Test func errorsStayShort() {
        let input: [String: Any] = ["action": "visit", "op": "go", "quality": 3]
        #expect(refusal(Self.visit, input).contains("expected one of fast, high, got 3"))
    }

    /// R1: nobody sees what a command sets by itself, so it has to say it.
    @Test func aPresetIsExplained() {
        func problems(_ purpose: String) -> [String] {
            let logs = Entry("inspect", "logs", "Read a log", [Parameter("console", .boolean, "Starts the app again")])
                .with { $0.commands = [CommandUse("console", purpose, preset: ["console": true])] }
                .with { $0.examples = [#"{"action":"logs"}"#] }
            return Catalog([logs], appVersion: "1").problems
        }
        #expect(problems("") == ["inspect logs: gesturectl console sets console and does not say what that does"])
        #expect(problems("Starts the app again and reads its output").isEmpty)
        let page = Catalog([Self.visit.with { $0.commands[0].purpose = "Goes there at once" }, RealTools.screenshot],
                           appVersion: "1")
        #expect(page.commandHelp(startingWith: "visit").contains("--quality <value>]\nGoes there at once\nNot"))
        #expect(page.help(tool: "app", action: "visit")
            .contains("Command: gesturectl visit go [--place <value>] [--quality <value>]: Goes there at once\n"))
    }

    /// R3: each command of an entry does another part of it, so a distinction names all of them.
    @Test func distinctionsNameEveryCommand() {
        let shot = RealTools.screenshot.with { $0.distinctions = [Distinction("app visit", "moves the device")] }
        let own = Catalog([Self.visit, shot.with { $0.commands = [CommandUse("shot")] }], appVersion: "1")
        #expect(own.commandHelp(startingWith: "shot")
            .contains("Not to be confused with gesturectl visit go or gesturectl visit back, which moves the device\n"))
        #expect(own.help(tool: "inspect", action: "screenshot")
            .contains("Not to be confused with app visit, which moves the device\n"))
        // This list does not have it.
        #expect(own.help(tool: "inspect", action: "screenshot", on: .simulator)
            .contains("Not to be confused with app visit of gesturectl mcp, which moves the device\n"))
        let one = shot.with { $0.distinctions = [Distinction("app visit", "moves the device", on: [.command])] }
        let other = Catalog([Self.visit, one], appVersion: "1")
        #expect(!other.help(tool: "inspect", action: "screenshot").contains("confused"))
    }

    /// R9: a command has `on` and `off`, and a flag stands alone in a rule.
    @Test func wordsOfACommand() {
        let entry = Entry("app", "net", "Record requests", [
            Parameter("enabled", .boolean).with { field in
                field.fallback = true
                field.command = [.onOff("enabled")]
            },
            Parameter("both", .boolean).with { field in
                field.command = [.flag("--both", saying: "both screens")]
                field.needs = [Rule("file", when: true)]
            },
            Parameter("file", .string).with { field in
                field.command = [.option("--file")]
                field.needs = [Rule("both", is: true)]
            }
        ]).with { $0.commands = [CommandUse("net")] }
        let own = Catalog([entry], appVersion: "1")
        #expect(own.commandHelp(startingWith: "net").contains("""

              <enabled: on|off>: on or off; default on
              --both: flag, no value; both screens; needs --file
              --file <value>: text; needs --both

            """))
        #expect(own.help(tool: "app", action: "net").contains("\n  enabled: true or false; default true\n"))
        #expect(own.help(tool: "app", action: "net").contains("\n  file: text; needs both = true\n"))
        let error = #expect(throws: InputError.self) { try own.command(["net", "--file", "a"], on: .command) }
        #expect(error?.message.hasPrefix("--file: needs --both") == true)
    }
}
