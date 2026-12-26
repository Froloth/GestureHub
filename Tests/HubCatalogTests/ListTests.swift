import Foundation
import HubCatalog
import Testing

/// A program whose commands are options, and what one list has that another does not.
struct ListTests {
    private static let status = Entry("mac-cu", "--status", "Show the sessions", [
        Parameter("json", .boolean, "Gives JSON").with { $0.command = [.flag("--json")] }
    ], kind: .command).with { $0.commands = [CommandUse("--status", example: ["--json"], on: .macCUCommand)] }

    private static let quit = Entry("mac-cu", "--quit-daemon", "End all sessions", kind: .command)
        .with { $0.commands = [CommandUse("--quit-daemon", on: .macCUCommand)] }

    private static let serve = Entry("mac-cu", "server", "Serve the tools on standard input", kind: .command)
        .with { $0.commands = [CommandUse("", on: .macCUCommand)] }

    private static let help = Parameter("help", .boolean, "Show this page")
        .with { $0.command = [.flag("--help"), .flag("-h")] }

    private let program = Catalog([Self.status, Self.quit, Self.serve], appVersion: "9.9",
                                  common: [.macCUCommand: [Self.help]])

    private func message(_ words: [String]) -> String {
        do { return try "is " + program.command(words, on: .macCUCommand).entry.action } catch {
            return error.localizedDescription
        }
    }

    // MARK: A program with options only

    @Test func optionsAreCommands() throws {
        #expect(program.problems.isEmpty, "\(program.problems)")
        #expect(message(["--status"]) == "is --status" && message(["--status", "--json"]) == "is --status")
        #expect(message(["--json", "--status"]) == "is --status" && message([]) == "is server")
        #expect(try program.route([], on: .macCUCommand).isEmpty)
        for word in ["--help", "-h"] {
            let call = try program.command([word], on: .macCUCommand)
            #expect(try call.entry.action == "server" && call.common.value("help", as: Bool.self) == true)
        }
    }

    /// The error names the nearest option and the page of the program.
    @Test func unknownOptions() {
        let valid = "Valid: --status, --quit-daemon, --help, -h. mac-cu --help"
        #expect(message(["--statsu"]) == "--statsu: unknown option. Nearest: --status. \(valid)")
        #expect(message(["--quit"]).hasPrefix("--quit: unknown option. "))
        #expect(message(["statsu"]).hasPrefix("statsu: unknown command. Nearest: --status. Valid: --status, "))
        #expect(message(["statsu"]).hasSuffix(". mac-cu --help"))
        #expect(message(["--status", "--jsno"]).hasPrefix("--jsno: unknown option. Nearest: --json. "))
    }

    /// mac-R7: two of them would do one thing and leave the other out.
    @Test func twoOptions() {
        #expect(message(["--status", "--quit-daemon"]) == "--quit-daemon: cannot be used with --status. mac-cu --help")
        #expect(message(["--quit-daemon", "--status"]) == "--status: cannot be used with --quit-daemon. mac-cu --help")
    }

    @Test func helpOfTheProgram() {
        let text = program.commandHelp(for: .macCUCommand)
        #expect(text.contains("mac-cu --status [--json]\nShow the sessions\n"))
        #expect(text.contains("mac-cu\nServe the tools on standard input\nExample: mac-cu"))
        #expect(text.contains("--help: flag, no value; Show this page"))
        let overview = program.commandOverview(for: .macCUCommand)
        #expect(overview.contains("\nmac-cu  Serve the tools on standard input"))
        // It has no option --all.
        #expect(overview.contains("\nmac-cu --help  Show every page.\n") && !overview.contains("--all"))
    }

    // MARK: Before the check

    private static let tidy = Entry("act", "", "Do things", [
        Parameter("goal", .string), Parameter("app", .string, required: true)
    ]).with { entry in
        entry.lists = [.new, .macCU]
        entry.examples = [#"{"app":"Notes"}"#]
        entry.preparation = Preparation { input, list in
            guard list.isOld else { return (input, []) }
            let isBlank = (input["goal"] as? String)?.isEmpty == true
            return (input.filter { !isBlank || $0.key != "goal" }, isBlank ? ["no goal"] : [])
        }
        entry.validation = Validation("no app is called None on the new list") { call, _ in
            guard !call.list.isOld, try call.require("app") == "None" else { return }
            throw InputError("app", "is None", help: "help {}")
        }
    }

    /// The area brings an old call into the form of the entry, and the notes are for the answer.
    @Test func preparation() throws {
        let catalog = Catalog([Self.tidy], appVersion: "1")
        #expect(catalog.problems.isEmpty)
        let call = try ServedList(catalog, on: .macCU).check("act", ["app": "Notes", "goal": ""])
        #expect(try call.notes == ["no goal"] && call.arguments.value("goal", as: String.self) == nil)
        #expect(try ServedList(catalog, on: .macCU).check("act", ["app": "Notes"]).notes.isEmpty)
        let error = #expect(throws: InputError.self) {
            try ServedList(catalog, on: .new).check("act", ["app": "Notes", "goal": ""])
        }
        #expect(error?.message.hasPrefix("goal: is empty") == true)
        let digests = try [1, 2].map { revision in
            let entry = Self.tidy.with { $0.preparation = Preparation(revision: revision) { input, _ in (input, []) } }
            return try Catalog([entry], appVersion: "1").digest()
        }
        #expect(Set(digests).count == 2)
    }

    /// A rule can be an error on one list only.
    @Test func aRuleKnowsTheList() throws {
        let catalog = Catalog([Self.tidy], appVersion: "1")
        #expect(throws: InputError.self) { try ServedList(catalog, on: .new).check("act", ["app": "None"]) }
        #expect(try ServedList(catalog, on: .macCU).check("act", ["app": "None"]).notes.isEmpty)
    }

    // MARK: What one list has

    private static let drag = Entry("act", "", "Operate an app", [
        Parameter("actions", .list(of: .object(Shape(by: .selector("type"), [
            Variant("drag", "Move something to another place", [
                Parameter("x_px", .number, required: true).with { $0.old = ["x"] },
                Parameter("speed", .number).with { $0.fallback = 1 }
            ]).with { $0.keywords = ["reorder"] },
            Variant("wait", "Rest for a time")
        ]))), required: true)
    ]).with { entry in
        entry.lists = [.new, .macCU]
        entry.examples = [#"{"actions":[{"type":"drag","x_px":3},{"type":"wait"}]}"#]
    }

    private static func missing(_ about: Set<ToolList>?) -> Entry {
        let nearest = Call("act", #"{"actions":[{"type":"wait"}]}"#)
        let entry = Entry.unsupported("act", "hover", "Move the pointer without a click", because: "nothing moves it",
                                      nearest: .call(nearest))
        return entry.with { $0.about = about }
    }

    /// The objects in a list have their names of each list too, and no defaults that nobody wrote.
    @Test func examplesInTheWordsOfTheList() {
        let page = Catalog([Self.drag], appVersion: "1").help(tool: "act", on: .macCU)
        #expect(page.contains(#"Example: act {"actions":[{"type":"drag","x":3},{"type":"wait"}]}"#), "\(page)")
    }

    /// The purpose of a kind inside a list finds the tool. The words of the tool itself count more.
    @Test func kindsAreFound() {
        let catalog = Catalog([Self.drag, Self.missing(nil)], appVersion: "1")
        #expect(catalog.help(query: "reorder").hasPrefix("act: Operate an app"))
        #expect(catalog.help(query: "move something to another place").hasPrefix("act: Operate an app"))
        #expect(catalog.help(query: "move the pointer").hasPrefix("act hover (does not exist): "))
    }

    /// A missing feature can be missing on one list only. The others do not say that it does not exist.
    @Test func absentOnOneList() {
        let catalog = Catalog([Self.drag, Self.missing([.macCU])], appVersion: "1")
        #expect(catalog.help(tool: "act", action: "hover", on: .macCU).hasPrefix("act hover (does not exist): "))
        #expect(catalog.help(query: "hover").hasPrefix("act hover (does not exist on mac-cu): "))
        #expect(catalog.help(on: .macCU).contains("Does not exist; help gives the nearest way:\nact: hover"))
        #expect(!catalog.help().contains("Does not exist"))
    }

    /// The caller can use the first one, also when another list has a better match.
    @Test func ownListFirst() {
        let own = Entry("inspect", "log", "Read what the app writes").with { $0.lists = [.simulator] }
        let other = Entry("browser", "console", "Read the log of the page").with { entry in
            entry.lists = [.macCU]
            entry.keywords = ["log"]
        }
        let catalog = Catalog([other, own], appVersion: "1")
        #expect(catalog.help(query: "read the log", on: .simulator).hasPrefix("inspect log: "))
        #expect(catalog.help(query: "read the log", on: .macCU).hasPrefix("browser console: "))
        #expect(catalog.help(query: "browser console", on: .simulator).hasPrefix("browser console: "))
    }
}
