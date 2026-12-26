import Foundation
import HubCatalog
import Testing

/// Rules on the values themselves. Each test names the number of the review.
@Suite struct Rules {
    /// S1: the limit is the one of the code: bytes for one text, characters for another.
    @Test func longTexts() {
        func start(_ label: String, _ title: String) -> String {
            refusal(MoreTools.guide, ["label": label, "steps": [["title": title]]])
        }
        #expect(start("12345678", "ééééé") == "accepted")
        #expect(start("ééééé", "a").hasPrefix("label: has 5 characters and 10 bytes, expected at most 8 bytes"))
        #expect(start("a", "123456").contains("steps[0].title: has 6 characters and 6 bytes, expected at most 5 char"))
        #expect(start("", "a").hasPrefix("label: is empty"))
    }

    /// S1: a rule that no type can say runs for calls and for examples, and help shows it.
    @Test func ownValidator() {
        func start(_ steps: [[String: Any]]) -> String { refusal(MoreTools.guide, ["steps": steps]) }
        #expect(start([["id": "a", "title": "A"], ["id": "b", "title": "B"]]) == "accepted")
        #expect(start([["id": "a", "title": "A"], ["id": "a", "title": "B"]]).contains("two steps have one id"))
        #expect(start([["title": "  "]]).contains("a title is blank"))
        let twice = MoreTools.guide.with { entry in
            entry.examples = [#"{"action":"start","steps":[{"id":"a","title":"A"},{"id":"a","title":"B"}]}"#]
        }
        #expect(Catalog([twice], appVersion: "1").problems.contains { $0.contains("two steps have one id") })
        let page = MoreTools.catalog.help(tool: "tutor", action: "start")
        #expect(page.contains("\nRule: every id is different, and no title is blank\n"))
        #expect(page.contains("label: text, at most 8 bytes"))
    }

    /// S8: a document is checked inline and from its file. What belongs to someone else is not, and help says so.
    @Test func documents() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        func play(_ scenario: Any) -> String { refusal(RealTools.play, ["scenario": scenario]) }
        let step: [String: Any] = ["action": ["shake": [String: Any]()]]
        #expect(play(["name": "a", "steps": [step]]) == "accepted")
        #expect(play(["name": "a", "steps": [["action": ["swim": 1]]]])
            .hasPrefix("scenario.steps[0].action.swim: unknown key"))
        #expect(play(file.path).contains("there is no file"))
        try Data("[]".utf8).write(to: file)
        #expect(play(file.path).contains("does not hold a JSON object"))
        try Data(#"{"name":"a","typo":1,"steps":[]}"#.utf8).write(to: file)
        #expect(play(file.path).hasPrefix("scenario.typo: unknown key"))
        try Data(#"{"name":"a","steps":[]}"#.utf8).write(to: file)
        #expect(play(file.path) == "accepted")
        let wrong = RealTools.play.with { $0.examples = [#"{"action":"scenario","scenario":{"typo":1}}"#] }
        #expect(Catalog([wrong, RealTools.scenario], appVersion: "1").problems.contains { $0.contains("typo") })
        #expect(refusal(MoreTools.mock, ["body": ["any": ["key": 1]]]) == "accepted")
        #expect(MoreTools.catalog.help(tool: "app", action: "mock").contains("any object, its keys are not checked"))
    }

    /// S9: a whole number that the program cannot hold is refused, and a large one keeps its last digit.
    @Test func wholeNumbers() throws {
        let entry = Entry("t", "", "", [Parameter("n", .integer)]).with { $0.lists = [.new, .simulator] }
        func read(_ text: String, on list: ToolList = .new) throws -> Int {
            let value = try JSONSerialization.jsonObject(with: Data(text.utf8), options: .fragmentsAllowed)
            return try Arguments(["n": value], for: entry, on: list).require("n")
        }
        #expect(try read("9007199254740993") == 9_007_199_254_740_993)
        #expect(try read("9223372036854775807") == .max)
        #expect(try read("-9223372036854775808") == .min)
        #expect(try read(#""9007199254740993""#, on: .simulator) == 9_007_199_254_740_993)
        #expect(try read(#""1e3""#, on: .simulator) == 1000)
        #expect(try read("2.0") == 2)
        for text in ["18446744073709551616", "9223372036854775808", "1.5", "1e30", "true"] {
            #expect(throws: InputError.self) { try read(text) }
        }
        #expect(throws: InputError.self) { try read(#""9223372036854775808""#, on: .simulator) }
        let near = Entry("t", "", "", [Parameter("n", .integer(0...9_007_199_254_740_992))])
        #expect(refusal(near, ["n": 9_007_199_254_740_993]).contains("9007199254740993 is out of range"))
    }

    /// S10: a rule compares the value that the handler gets, also when it is a default.
    @Test func defaultsInRules() {
        let entry = Entry("t", "", "", [
            Parameter("scale", .number).with { $0.fallback = 1 },
            Parameter("x", .number).with { $0.needs = [Rule("scale", is: 1)] },
            Parameter("y", .number).with { $0.excludes = [Rule("scale", is: 1.0)] }
        ])
        #expect(refusal(entry, ["x": 2]) == "accepted")
        #expect(refusal(entry, ["x": 2, "scale": 1.0]) == "accepted")
        #expect(refusal(entry, ["x": 2, "scale": 2]).hasPrefix("x: needs scale = 1"))
        #expect(refusal(entry, ["y": 2]).hasPrefix("y: cannot be used with scale = 1"))
        #expect(refusal(entry, ["y": 2, "scale": 2]) == "accepted")
    }

    /// `false` asks for nothing, so it does not fill a group that wants at least one.
    @Test func falseIsNotOneOfThem() {
        let entry = Entry("t", "", "", Shape([
            Parameter("role", .string), Parameter("mine", .boolean), Parameter("count", .integer)
        ], groups: [.some(["role", "mine", "count"])]))
        #expect(refusal(entry, ["mine": false]).hasPrefix("role, mine, count: give at least one of them"))
        #expect(refusal(entry, ["mine": true]) == "accepted")
        #expect(refusal(entry, ["mine": false, "role": "a"]) == "accepted")
        #expect(refusal(entry, ["count": 0]) == "accepted")
    }

    /// S11: the nearest value comes from every member of a union, and an entry can know a usual mistake.
    @Test func nearestValues() {
        let state = ValueType.union([.choice(["visible", "attached"]), .choice(["hidden", "detached"]), .null])
        let entry = Entry("t", "", "", [
            Parameter("state", state),
            Parameter("cookie", .string).with { $0.corrections = ["name"] },
            Parameter("game", .string)
        ])
        #expect(refusal(entry, ["state": "hidde"])
            .hasPrefix("state: unknown value hidde. Nearest: hidden. Valid: visible, attached, hidden, detached"))
        #expect(refusal(entry, ["name": "sid"]).hasPrefix("name: unknown key. Nearest: cookie."))
    }

    /// N2: an empty text is no answer to a question with true or false, also on the old lists.
    @Test func emptyBooleans() {
        for list in [ToolList.new, .simulator, .web] {
            #expect(refusal(RealTools.tap, ["x": 0, "y": 1, "describe": ""], on: list)
                .hasPrefix("describe: expected true or false, got \"\""))
        }
    }

    /// A rule that a reader would not guess says why, and what is true for one list stands only there.
    @Test func reasonsAndNotes() {
        let entry = RealTools.screenshot.with { entry in
            entry.shape = [
                Parameter("a", .integer).with { $0.excludes = [Rule("b", because: "b has its own")] },
                Parameter("b", .integer)
            ]
            entry.notes = [.command: "Prints the size"]
            entry.commands = [CommandUse("shot")]
        }
        #expect(refusal(entry, ["a": 1, "b": 2]).contains("b has its own"))
        let catalog = Catalog([entry], appVersion: "1"), page = catalog.help(tool: "inspect", action: "screenshot")
        #expect(page.contains("not with b, because b has its own") && !page.contains("Prints the size"))
        #expect(catalog.commandHelp(startingWith: "shot").contains("\nPrints the size\n"))
    }

    /// Words that only their order tells apart are not shown as a choice.
    @Test func orderOfWords() {
        func usage(_ form: (String) -> CommandForm) -> String {
            let fields = ["a", "b"].map { name in Parameter(name, .integer).with { $0.command = [form(name)] } }
            let entry = RealTools.screenshot.with { entry in
                entry.shape = Shape(fields, groups: [.some(["a", "b"])])
                entry.commands = [CommandUse("shot", example: [])]
            }
            return Catalog([entry], appVersion: "1").commandHelp(startingWith: "shot")
        }
        #expect(usage { .argument($0) }.hasPrefix("gesturectl shot [<a>] [<b>]\n"))
        #expect(usage { .option("--\($0)") }.hasPrefix("gesturectl shot (--a <value> | --b <value>)...\n"))
    }

    /// N1: the web hub has its own names in the entry. No agent sees them.
    @Test func webNames() throws {
        let entry = Entry("gesture", "turn", "Turn the device", [
            Parameter("angle_degrees", .number(0...360), required: true).with { field in
                field.old = [OldSpelling("angle", on: [.web]), OldSpelling("value", on: [.simulator])]
                field.fallbacks = [.web: 90]
            }
        ]).with { entry in
            entry.lists = [.new, .simulator, .web]
            entry.old = [OldName("rotate_device", on: [.web])]
            entry.examples = [#"{"action":"turn","angle_degrees":180}"#]
        }
        let catalog = Catalog([entry], appVersion: "1")
        #expect(catalog.problems.isEmpty)
        func angle(_ tool: String, _ input: [String: Any], on list: ToolList) throws -> Double {
            try ServedList(catalog, on: list).check(tool, input).arguments.require("angle_degrees")
        }
        #expect(try angle("rotate_device", ["angle": "45"], on: .web) == 45)
        #expect(try angle("rotate_device", [:], on: .web) == 90)
        #expect(try angle("gesture", ["action": "turn", "value": 45], on: .simulator) == 45)
        #expect(throws: InputError.self) { try angle("rotate_device", ["value": 45], on: .web) }
        #expect(throws: InputError.self) { try angle("gesture", ["action": "turn", "angle": 45], on: .simulator) }
        #expect(throws: InputError.self) { try angle("gesture", ["action": "turn"], on: .new) }
        for text in [catalog.help(), catalog.help(tool: "gesture", action: "turn"), catalog.reference] {
            #expect(!text.contains("rotate_device") && !text.contains("web hub") && !text.contains("spelling angle"))
        }
        #expect(catalog.help(query: "rotate_device").hasPrefix("No entry covers"))
    }
}
