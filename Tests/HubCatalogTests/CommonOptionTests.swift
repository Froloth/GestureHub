import Foundation
import HubCatalog
import Testing

/// Words that a shell gives, for a program whose commands share some options.
struct CommonOptionTests {
    private static func option(_ name: String, _ type: ValueType, _ form: CommandForm) -> Parameter {
        Parameter(name, type).with { $0.command = [form] }
    }

    private static let cookies = Entry("webinspector", "cookies", "Filter cookies", [
        option("name", .string, .option("--cookie")).with { $0.corrections = ["--name"] },
        option("values", .boolean, .flag("--values", saying: "With their values"))
    ], kind: .command).with { $0.commands = [CommandUse("webinspector cookies", example: ["--cookie", "sid"])] }

    private static let eval = Entry("webinspector", "eval", "Run JavaScript", [
        option("await", .boolean, .flag("--await", saying: "Waits for a promise")),
        option("code", .string, .text("JS")).with { $0.presence = .required }
    ], kind: .command).with { $0.commands = [CommandUse("webinspector eval", example: ["--await", "1 + 2"])] }

    private static let launch = Entry("app", "launch", "Start an app", [
        option("bundle_id", .string, .argument("ID")).with { $0.presence = .required },
        option("roots", .list(of: .string), .option("--build-root")), option("body", .text, .option("--body"))
    ], kind: .command).with { entry in
        entry.commands = [CommandUse("app launch", example: ["com.a", "--build-root", "/A B/it's"])]
    }

    private static let trackpad = Entry("input", "trackpad", "The trackpad of the simulator", [
        option("enabled", .boolean, .onOff("enabled")).with { $0.presence = .required }
    ], kind: .command).with { $0.commands = [CommandUse("trackpad", example: ["on"])] }

    private let catalog = Catalog([cookies, eval, launch, trackpad], appVersion: "1", common: [.command: [
        option("udid", .string, .option("--udid")), option("lease", .string, .option("--lease")),
        option("json", .boolean, .flag("--json", saying: "As JSON"))
    ]])

    private func refused(_ words: [String]) -> String {
        do {
            _ = try catalog.command(words)
            return "accepted"
        } catch {
            return error.localizedDescription
        }
    }

    /// S2: before, between and after the words of the command.
    @Test(arguments: [
        ["--lease", "T", "--json", "app", "launch", "com.a"], ["app", "--lease", "T", "launch", "--json", "com.a"],
        ["app", "launch", "com.a", "--json", "--lease", "T"]
    ])
    func everyPlace(_ words: [String]) throws {
        #expect(try catalog.route(words) == "app")
        let call = try catalog.command(words)
        #expect(try call.common.require("lease") == "T")
        #expect(try call.common.require("json") == true)
        #expect(try call.common.value("udid", as: String.self) == nil)
        #expect(try call.arguments.require("bundle_id") == "com.a")
        #expect(throws: InputError.self) { try call.arguments.value("lease", as: String.self) }
    }

    /// S2: in a free text only the declared options are read.
    @Test func freeText() throws {
        let words = ["webinspector", "eval", "--", "-x", "--foo", "--lease", "T", "+", "--await", "2"]
        let call = try catalog.command(words)
        #expect(try call.arguments.require("code") == "-- -x --foo + 2")
        #expect(try call.arguments.require("await") == true)
        #expect(try call.common.require("lease") == "T")
        #expect(refused(["webinspector", "cookies", "--foo"]).hasPrefix("--foo: unknown option"))
    }

    /// S3: no word becomes another value in silence.
    @Test func missingValues() throws {
        for word in ["on", "ON"] {
            #expect(try catalog.command(["trackpad", word]).arguments.require("enabled") == true)
        }
        #expect(try catalog.command(["trackpad", "off"]).arguments.require("enabled") == false)
        for word in ["yes", "1", "true", ""] {
            #expect(refused(["trackpad", word])
                .hasPrefix("enabled: expected on or off, got \"\(word)\". Valid: on, off"))
        }
        #expect(refused(["webinspector", "cookies", "--cookie", ""]).hasPrefix("--cookie: the value is empty"))
        #expect(refused(["webinspector", "cookies", "--cookie", "--values"]).hasPrefix("--cookie: needs a value"))
        #expect(refused(["webinspector", "cookies", "--cookie", "--lease", "T"]).hasPrefix("--cookie: needs a value"))
        #expect(refused(["webinspector", "cookies", "--udid", ""]).hasPrefix("--udid: the value is empty"))
        // The type of a body says that it may be empty.
        let empty: String = try catalog.command(["app", "launch", "com.a", "--body", ""]).arguments.require("body")
        #expect(empty.isEmpty)
    }

    /// S4: an example is a list of words, so help can write each one for a shell.
    @Test func quotedExamples() throws {
        #expect(catalog.problems.isEmpty)
        let help = catalog.commandHelp()
        #expect(help.contains("\ngesturectl app launch <ID> [--build-root <value>]... [--body <value>]\n"))
        #expect(help.contains(#"Example: gesturectl app launch com.a --build-root '/A B/it'\''s'"#))
        #expect(help.contains("\n\nOptions of every command of gesturectl. They may stand before it, "))
        let roots = try catalog.command(["app", "launch", "com.a", "--build-root", "/A B", "--build-root", "/C"])
        #expect(try roots.arguments.require("roots") == ["/A B", "/C"])
    }

    /// S11: the whole command counts, and a usual mistake has its own answer.
    @Test func nearestCommands() {
        #expect(refused(["webinspector", "cokies"])
            .hasPrefix("webinspector cokies: unknown command. Nearest: webinspector cookies"))
        #expect(refused(["--json", "webinspector", "evl", "1"]).contains("Nearest: webinspector eval"))
        #expect(refused(["webinspector", "cookies", "--name", "sid"])
            .hasPrefix("--name: unknown option. Nearest: --cookie. Valid: --cookie, --values, --udid, --lease, --json"))
        #expect(refused(["--json"]).hasPrefix("gesturectl: the command is missing"))
        let alone = refused(["webinspector"])
        #expect(alone.hasPrefix("webinspector: unknown command. Nearest: webinspector eval. Valid: webinspector "))
        #expect(!alone.contains("trackpad"), "only the commands with this first word can be meant")
    }

    /// C11: a token is a secret. No error repeats the value of an option, wherever it stands.
    @Test(arguments: [
        ["--lease", "SECRET", "webinspector", "evl"], ["webinspector", "--lease", "SECRET", "evl"],
        ["webinspector", "evl", "--lease", "SECRET"], ["webinspector", "evl", "--laese", "SECRET"],
        ["--laese", "SECRET", "webinspector", "eval", "1"], ["webinspector", "--laese", "SECRET", "evl"],
        ["--lease=SECRET", "webinspector", "evl"], ["trackpad", "--laese=SECRET", "on"],
        ["trackpad", "--laese", "SECRET"]
    ])
    func noSecretInAnError(_ words: [String]) {
        let error = refused(words)
        #expect(error != "accepted" && !error.contains("SECRET"))
    }

    @Test func theCommandIsNamedWithoutItsOptions() {
        for words in [["--lease", "T", "webinspector", "evl"], ["webinspector", "--lease", "T", "evl"],
                      ["webinspector", "evl", "--lease", "T"]] {
            #expect(refused(words).hasPrefix("webinspector evl: unknown command. Nearest: webinspector eval."))
        }
        #expect(refused(["--laese", "T", "trackpad", "on"])
            .hasPrefix("--laese: unknown option before the command. Nearest: --lease. Valid: --udid, --lease, --json"))
        #expect(refused(["trackpad", "--json", "on", "--json"]) == "accepted")
    }

    // MARK: One word for an option and its value

    /// `--name=value` before any command, and behind one that takes no text.
    @Test func assignedValues() throws {
        for words in [["--lease=T", "trackpad", "on"], ["trackpad", "--lease=T", "on"], ["trackpad", "on", "--lease=T"],
                      ["--lease=T", "webinspector", "eval", "1"], ["webinspector", "--lease=T", "eval", "1"]] {
            #expect(try catalog.command(words).common.require("lease") == "T")
        }
        let app = try catalog.command(["--body=a=b", "app", "launch", "com.a", "--build-root=--json"]).arguments
        #expect(try app.require("body") == "a=b")
        #expect(try app.require("roots") == ["--json"])
        #expect(try catalog.command(["webinspector", "eval", "--lease=T"]).arguments.require("code") == "--lease=T")
        #expect(refused(["trackpad", "on", "--lease="]).hasPrefix("--lease: the value is empty. "))
        #expect(refused(["app", "launch", "com.a", "--body="]).hasPrefix("--body: the value is empty. "))
        #expect(refused(["trackpad", "on", "--json=SECRET"]).hasPrefix("--json: takes no value. "))
        #expect(refused(["--lease=A", "--lease=SECRET", "webinspector", "eval", "1"])
            .hasPrefix("--lease: is given twice"))
    }

    /// Behind `--` every word is an argument. In a text it is text.
    @Test func endOfTheOptions() throws {
        let app = try catalog.command(["app", "launch", "--json", "--", "--lease"]).arguments
        #expect(try app.require("bundle_id") == "--lease")
        #expect(try catalog.command(["webinspector", "cookies", "--"]).arguments.value("name", as: String.self) == nil)
        #expect(refused(["trackpad", "--", "on", "--json"]).hasPrefix("--json: one argument too many"))
        #expect(try catalog.command(["webinspector", "eval", "--", "1"]).arguments.require("code") == "-- 1")
    }

    @Test func groupHelpForUnknownSubcommand() throws {
        #expect(try catalog.route(["--json", "webinspector", "evl"]) == "webinspector")
    }

    private func split(_ words: String) -> [String] { words.split(separator: " ").map(String.init) }

    private static let refusedWords: [(String, String)] = [
        ("--lease=SECRET vision drga", "vision: unknown command. "),
        ("--udid --lease SECRET vision drga", "--udid: needs a value. "),
        ("--lease=SECRET acquire --bogus", "acquire: unknown command. "),
        ("--laese SECRET lease", "--laese: unknown option before the command. "),
        ("--laese=SECRET lease", "--laese: unknown option before the command. "),
        ("--lease SECRET", "gesturectl: the command is missing. "), ("--lease", "--lease: needs a value. "),
        ("--udid --lease SECRET lease", "--udid: needs a value. "),
        ("--lease=SECRET lease", "lease: unknown command. "),
        ("--udid eval --lease=--udid lease", "lease: unknown command. "),
        ("--build-root SECRET lease", "lease: unknown command. "),
        ("SECRET", "gesturectl: unknown command. "), ("SECRET trackpad", "gesturectl: unknown command. "),
        ("--lease T token-9", "gesturectl: unknown command. "), ("lse", "lse: unknown command. ")
    ]

    /// F1: the code of the other commands starts only with a command that it knows, and no error has a word that can be
    /// the value of an option.
    @Test(arguments: refusedWords)
    func refusedBeforeAnyCodeStarts(_ words: String, _ start: String) {
        let error = #expect(throws: InputError.self) { try catalog.route(split(words)) }
        #expect(error?.message.hasPrefix(start) == true, "\(error?.message ?? "")")
        #expect(error?.message.contains("SECRET") == false)
        if start.contains("unknown command") {
            #expect(error?.valid.contains("trackpad") == true && error?.valid.contains("app launch") == true)
        }
    }

    /// A known first word is named, and a second one only when it can be a command.
    @Test func wordsInAnUnknownCommand() {
        #expect(refused(["webinspector", "SECRET"]).hasPrefix("webinspector: unknown command. "))
        #expect(refused(["webinspector", "mock-lst"]).hasPrefix("webinspector mock-lst: unknown command. "))
    }

    struct Program: Sendable {
        let words: String
        var name: String?
        var asksForHelp = true
        let rest: String
    }

    private static let programs = [
        Program(words: "--as mac-cu trackpad on", name: "mac-cu", asksForHelp: false, rest: "trackpad on"),
        Program(words: "trackpad -h", rest: "trackpad"), Program(words: "--help", rest: ""),
        Program(words: "app launch -- -h", asksForHelp: false, rest: "app launch -- -h"),
        Program(words: "--as a app launch --help -- --as", name: "a", rest: "app launch -- --as"),
        Program(words: "webinspector eval -- -h", rest: "webinspector eval --"),
        Program(words: "lease -- --help", rest: "lease --")
    ]

    /// `--as`, `--help` and `-h` belong to the program, up to `--`. A text takes no `--`, so there they always do.
    @Test(arguments: programs) func wordsOfTheProgram(_ program: Program) throws {
        let own = try catalog.programWords(split(program.words))
        #expect(own.name == program.name)
        #expect(own.asksForHelp == program.asksForHelp)
        #expect(own.words == split(program.rest))
    }

    @Test(arguments: [["--as"], ["--as", "--lease", "SECRET", "trackpad", "on"], ["trackpad", "on", "--as"],
                      ["--as", "--", "trackpad"]])
    func aProgramWithoutItsName(_ words: [String]) {
        let error = #expect(throws: InputError.self) { try catalog.programWords(words) }
        #expect(error?.message == "--as: needs a value. gesturectl --help")
    }

    /// S7: a command is on no list of tools, and help says where it is.
    @Test func onlyCommands() {
        #expect(catalog.tools().compactMap { $0["name"] as? String } == ["help"])
        #expect(catalog.help(tool: "input", action: "trackpad")
            .contains("Not in this list. Served by command: gesturectl trackpad"))
    }
}
