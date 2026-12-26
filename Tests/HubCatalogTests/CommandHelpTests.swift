import HubCatalog
import Testing

/// What the help of a command says beside its line and its fields.
struct CommandHelpTests {
    /// The words of a command can select one operation. Its help says what only this one does and needs.
    @Test func operationOfACommand() {
        let net = Entry("app", "net", "Record or fake requests", Shape(by: .selector("op"), [
            Variant("clear", "Remove all fake answers").with { variant in
                variant.needs = [.state("a running app")]
                variant.notes = [.command: "Without --udid on all devices", .new: "On the device of the token"]
            },
            Variant("list", "List the fake answers"), Variant("log")
        ])).with { entry in
            entry.limits = [Limit("answers", 50), Limit("lines", 9, on: [.new])]
            entry.commands = ["clear", "list", "log"].map { op in
                CommandUse("net \(op)", example: [], preset: ["op": .string(op)])
            }
        }
        #expect(Catalog([net], appVersion: "1").commandHelp() == """
            gesturectl net clear
            Remove all fake answers
            Needs state: a running app
            Without --udid on all devices
            Limits: answers: 50
            Example: gesturectl net clear

            gesturectl net list
            List the fake answers
            Limits: answers: 50
            Example: gesturectl net list

            gesturectl net log
            Record or fake requests
            Limits: answers: 50
            Example: gesturectl net log
            """)
    }

    /// A program has no call of help, so the format of a file stands below the commands that take it.
    @Test func formatOfAFile() {
        let play = RealTools.play.with { entry in
            entry.shape.fields = entry.shape.fields.map { field in field.with { $0.command = [.argument("file")] } }
            entry.commands = [CommandUse("run", example: ["/tmp/demo.json"])]
        }
        let own = Catalog([play, RealTools.tap, RealTools.scenario], appVersion: "1")
        for help in [own.commandHelp(), own.commandHelp(startingWith: "run")] {
            #expect(help.contains("  <file>: ") && help.contains("; its format is scenario_file, below\n"))
            #expect(help.contains("\n\nscenario_file (document): Steps that run one after another\n"))
            #expect(!help.contains("help {"))
        }
        #expect(!own.commandHelp(startingWith: "tap").contains("scenario_file"))
        #expect(own.help(tool: "app", action: "scenario").contains(#"see help {"tool":"scenario_file"}"#))
    }
}
