import Foundation
import HubCatalog
import Testing

/// The forms that the commands of `gesturectl` have.
struct CommandTests {
    private static let point = Shape([Parameter("x", .number(0...1)), Parameter("y", .number(0...1))])

    private static let touch = Entry("gesture", "touch", "Send fingers", [
        Parameter("phase", .choice(["began", "ended"]), required: true).with { $0.command = [.argument("phase")] },
        Parameter("points", .list(of: .object(point), count: 1...10), required: true).with { field in
            field.command = [.rest("x,y")]
            field.separator = ","
        }
    ], kind: .command).with { $0.commands = [CommandUse("touch", example: ["began", "0.5,0.5"])] }

    private static let control = Entry("input", "control", "Buttons", Shape(by: .selector("control"), [
        Variant("side_button", "", [Parameter("hold", .number(0...10)).with { field in
            field.fallback = 0.1
            field.command = [.option("--hold")]
        }]),
        Variant("remote", "", [
            Parameter("remote", .choice(["up", "home"]), required: true).with { $0.command = [.argument("button")] }
        ])
    ]), kind: .command).with { entry in
        entry.commands = [
            CommandUse("side-button", example: ["--hold", "1"], preset: ["control": "side_button"]),
            CommandUse("siri", preset: ["control": "side_button"], takes: [],
                       fallbacks: ["hold": 2]),
            CommandUse("remote", example: ["up"], preset: ["control": "remote"])
        ]
    }

    private static let grant: Shape = [Parameter("service", .string), Parameter("app", .string)]

    private static let type = Entry("input", "type", "Type text", [
        Parameter("text", .string, required: true).with { $0.command = [.text("text")] },
        Parameter("method", .choice(["auto", "keys"])).with { field in
            field.fallback = "auto"
            field.command = [.flag("--keys", is: "keys", saying: "Presses keys")]
        },
        Parameter("grants", .list(of: .object(grant))).with { field in
            field.command = [.option("--grant")]
            field.separator = "="
        }
    ], kind: .command).with { $0.commands = [CommandUse("type", example: ["--keys", "a", "b"])] }

    private let catalog = Catalog([RealTools.tap, Self.touch, Self.control, Self.type], appVersion: "9.9")

    private func run(_ words: String) throws -> Arguments {
        try catalog.command(words.split(separator: " ").map(String.init)).arguments
    }

    private func refused(_ words: String) -> String {
        do {
            _ = try run(words)
            return "accepted"
        } catch {
            return error.localizedDescription
        }
    }

    @Test func examplesAreCorrect() { #expect(catalog.problems.isEmpty) }

    /// Only the forms that a command has: positions, a second spelling, a flag. No line for `describe`.
    @Test func help() {
        let text = catalog.commandHelp()
        #expect(text.hasPrefix("""
            gesturectl tap <x> <y> [--touches <value>] [--fast]
            Touch a point or an element
              <x>: number 0 to 1; fraction of the screen, not pixels; required
              <y>: number 0 to 1; fraction of the screen, not pixels; required
              --touches <value> or --fingers <value>: whole number 1 to 10; default 1
              --fast: flag, no value; Without the pause
            Example: gesturectl tap 0.5 0.5 --touches 2

            gesturectl ax tap (--label <value> | --identifier <value>)... [--index <value>]
            Touch a point or an element
              --label <value>: text
              --identifier <value>: text
              --index <value>: whole number 0 to 100000
              At least one of: --label, --identifier
            Example: gesturectl ax tap --label OK

            gesturectl touch <phase> <x,y>...
            """))
        #expect(text.contains("\ngesturectl siri\nButtons\nExample: gesturectl siri\n"))
        #expect(text.contains("\ngesturectl remote <button>\n"))
        #expect(text.contains("\ngesturectl type <text...> [--keys] [--grant <value>]...\n"))
        #expect(!text.contains("describe"))
        #expect(catalog.commandHelp(startingWith: "ax").hasPrefix("gesturectl ax tap ("))
    }

    /// What help advertises works: every example, and the shortest form of every usage line.
    @Test func advertisedCommandsWork() throws {
        let lines = catalog.commandHelp().split(separator: "\n").map(String.init)
        let examples = lines.filter { $0.hasPrefix("Example: gesturectl ") }.map { $0.dropFirst(20) }
        #expect(examples.count == 7)
        for example in examples { _ = try run(String(example)) }
        let shortest = ["tap 0 0", "ax tap --label a", "touch began 0,0", "side-button", "siri", "remote up", "type a"]
        for words in shortest { _ = try run(words) }
    }

    @Test func positionsAndOptions() throws {
        let tap = try run("tap 0.25 1 --fast --touches 3")
        #expect(try tap.require("x", as: Double.self) == 0.25)
        #expect(try tap.require("fingers") == 3)
        #expect(try tap.require("fast") == true)
        #expect(try run("tap 0 0 --fingers 2").require("fingers") == 2)
        #expect(refused("tap 0 0 7").hasPrefix("7: one argument too many"))
        #expect(refused("tap 0 0 --touch 7").hasPrefix("--touch: unknown option. Nearest: --touches"))
        #expect(refused("tap 0 0 --touches").hasPrefix("--touches: needs a value"))
        #expect(refused("tap 0 0 --touches 1 --fingers 2").contains("given twice"))
        #expect(refused("tap 0 0 --label OK").hasPrefix("--label: unknown option"))
        #expect(refused("tap 0").hasPrefix("y: is missing"))
        #expect(refused("tap -1 0").contains("x: -1 is out of range"))
        #expect(refused("tpa 0 0").contains("unknown command. Nearest: tap"))
    }

    @Test func fieldsOfAnObject() throws {
        let target: Arguments = try run("ax tap --label OK --index 2").require("target")
        #expect(try target.require("label") == "OK")
        #expect(try target.require("index") == 2)
        #expect(refused("ax tap --index 2").hasPrefix("--label, --identifier: give at least one"))
        #expect(refused("ax tap --label OK --index x").hasPrefix("--index: expected whole number"))
        #expect(refused("ax tap").contains("--label, --identifier, --index"))
        #expect(refused("ax tap 0.5 0.5").hasPrefix("0.5: one argument too many"))
    }

    @Test func wordsWithSeveralValues() throws {
        let points: [Arguments] = try run("touch began 0.1,0.2 0.3,0.4").require("points")
        #expect(try points.map { try $0.require("y", as: Double.self) } == [0.2, 0.4])
        #expect(refused("touch began 0.1").hasPrefix("x,y: expected x,y, got 0.1"))
        #expect(refused("touch began 0.1,0.2,0.3").contains("y: expected number"))
        #expect(refused("touch began").contains("is missing"))
        let grants: [Arguments] = try run("type a --grant photos=com.a --grant camera=com.b").require("grants")
        #expect(try grants.map { try $0.require("app", as: String.self) } == ["com.a", "com.b"])
    }

    /// F3: the options of a command may stand before it, and the command decides how many words belong to one.
    @Test func ownOptionsBeforeTheCommand() throws {
        #expect(try run("--touches 2 tap 0.5 0.5").require("fingers") == 2)
        #expect(try run("--fast --touches 2 tap 0.5 0.5").require("fast") == true)
        #expect(try run("ax --label OK tap").require("target", as: Arguments.self).require("label") == "OK")
        #expect(try run("--keys type a").require("method") == "keys")
        func place(_ name: String, _ option: String, _ index: Int) -> Parameter {
            Parameter(name, .number, required: true).with { $0.command = [.part(option, index)] }
        }
        let swipe = Entry("t", "swipe", "", [place("x", "--at", 0), place("y", "--at", 1)], kind: .command)
            .with { $0.commands = [CommandUse("swipe", example: ["--at", "1", "2"])] }
        let at = Parameter("at", .number).with { $0.command = [.option("--at")] }
        let edge = Entry("t", "edge", "", [at], kind: .command)
            .with { $0.commands = [CommandUse("edge")] }
        let own = Catalog([edge, swipe], appVersion: "1")
        #expect(try own.command(["--at", "1", "2", "swipe"]).arguments.require("y", as: Double.self) == 2)
        #expect(try own.command(["--at", "1", "edge"]).arguments.require("at", as: Double.self) == 1)
        #expect(try own.command(["--at=1", "2", "swipe"]).arguments.require("y", as: Double.self) == 2)
        #expect(throws: InputError.self) { try own.command(["--at", "1", "swipe"]) }
        let error = #expect(throws: InputError.self) { try own.command(["--at", "SECRET", "swpie"]) }
        #expect(error?.message.hasPrefix("--at: no command that has this option is there") == true)
    }

    /// `console` is `logs` with another default and no upper limit; `at` and `click` share a parameter.
    @Test func commandsWithOwnDefaults() throws {
        let seconds = Parameter("seconds", .number(0...15)).with { field in
            field.fallback = 3
            field.command = [.option("--seconds")]
        }
        let logs = Entry("inspect", "logs", "", [seconds], kind: .command).with { entry in
            entry.commands = [
                CommandUse("logs"),
                CommandUse("console", example: ["--seconds", "60"], fallbacks: ["seconds": 10],
                           types: ["seconds": .number(0...(.infinity))])
            ]
        }
        let mode = Parameter.selector("mode").with { $0.command = [.argument("mode")] }
        let pointer = Entry("input", "pointer", "", Shape(by: mode, [
            Variant("at", "", [seconds]), Variant("click", "", [seconds]), Variant("up")
        ]), kind: .command).with { $0.commands = [CommandUse("pointer", example: ["click", "--seconds", "1"])] }
        let own = Catalog([logs, pointer], appVersion: "1")
        #expect(own.problems.isEmpty)
        #expect(try own.command(["logs"]).arguments.require("seconds", as: Double.self) == 3)
        #expect(try own.command(["console"]).arguments.require("seconds", as: Double.self) == 10)
        #expect(throws: InputError.self) { try own.command(["logs", "--seconds", "60"]) }
        #expect(throws: InputError.self) { try own.command(["pointer", "up", "--seconds", "1"]) }
        #expect(throws: InputError.self) { try own.command(["pointer"]) }
    }

    @Test func wordsThatStandForValues() throws {
        #expect(try run("type a b").require("text") == "a b")
        #expect(try run("type a b").require("method") == "auto")
        #expect(try run("type --keys a").require("method") == "keys")
        // Every word that is no option of the command is text, wherever it stands, also `--`.
        #expect(try run("type -- -a").require("text") == "-- -a")
        #expect(try run("type -a --keys b").require("text") == "-a b")
        #expect(try run("type a --name b --keys").require("text") == "a --name b")
        #expect(try run("type a --name b --keys").require("method") == "keys")
        // C11: a flag that is given twice says nothing new, as before.
        #expect(try run("type --keys a --keys").require("text") == "a")
        #expect(try run("type --keys a --keys").require("method") == "keys")
        #expect(try run("side-button").require("control") == "side_button")
        #expect(try run("side-button").require("hold", as: Double.self) == 0.1)
        #expect(try run("siri").require("hold", as: Double.self) == 2)
        #expect(refused("siri --hold 1").hasPrefix("--hold: unknown option"))
        #expect(refused("remote").contains("is missing, expected one of up, home"))
        #expect(refused("remote left").contains("unknown value left"))
    }
}
