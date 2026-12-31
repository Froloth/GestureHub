import GestureCore
import HubCatalog
import SimulatorEngine
import SimulatorTurbo

/// The actions of the tool `inspect`.
enum InspectAction: String, CaseIterable, Sendable {
    case screenshot
    case describe
    case wait
    case axAction = "ax_action"
    case logs
    case ocr
    case audit
    case ps
    case profile
    case benchmark
    case compare

    var entry: Entry {
        switch self {
        case .screenshot: Self.screenshotEntry
        case .describe: Self.describeEntry
        case .wait: Self.waitEntry
        case .axAction: Self.axActionEntry
        case .logs: Self.logsEntry
        case .ocr: Self.ocrEntry
        case .audit: Self.auditEntry
        case .ps: Self.processesEntry
        case .profile: Self.profileEntry
        case .benchmark: Self.benchmarkEntry
        case .compare: Self.compareEntry
        }
    }

    // MARK: Accessibility tree

    private static let describeEntry = Entry.simulator(
        "inspect", "describe", "Read the elements on the screen as text: labels, roles, values, positions", [
            Parameter("full", .boolean, "The whole tree. Without it you get \(Simulator.changes)").with { field in
                field.notes[.command] = "With gesturectl it is always the first time"
                field.fallback = false
                field.fallbacks = [.web: true]
                field.old = [OldSpelling("full"), OldSpelling("tree", on: [.simulator], type: .string, .matches("full"))]
                field.command = [.flag("--full")]
            },
            Parameter("ocr", .boolean, "Adds the text that is read from the picture, with its middle point").with { field in
                field.fallback = false
                field.command = [.flag("--ocr")]
            }
        ]).with { entry in
        entry.lists.insert(.web)
        entry.old = [OldName("ax", on: [.web], takes: ["full", "ocr"])]
        entry.keywords += ["accessibility", "ax", "tree", "hierarchy", "elements", "find", "label", "read", "see", "coordinates"]
        entry.effect = Effect(proves: "what the front app reports; values of protected text fields are never shown")
        entry.limits = [
            Limit("elements", SimulatorLimits.treeElements), Limit("depth", SimulatorLimits.treeDepth)
        ]
        entry.examples = [#"{"action":"describe","token":"T"}"#, #"{"action":"describe","token":"T","full":true}"#]
        entry.commands = [
            CommandUse("ax describe", example: ["--full"]),
            CommandUse("ax")
        ]
    }

    private static let waitEntry = Entry.simulator("inspect", "wait", "Wait until an element appears on the screen", [
        Simulator.requiredTarget,
        Parameter("seconds", .number(SimulatorLimits.waitSeconds), "Longest time").with { field in
            field.unit = "seconds"
            field.fallback = .number(SimulatorLimits.waitDefault)
            field.old = [OldSpelling("seconds"), OldSpelling("timeout", on: [.simulator])]
            field.command = [.option("--timeout")]
        }
    ]).with { entry in
        entry.keywords += ["until", "visible", "appear", "loaded", "ready", "poll", "exists", "button"]
        entry.effect = Effect(proves: "the element was visible at the end of the call")
        entry.errors = [Failure("timeout", "no visible element matched in time",
                                cure: "Read inspect describe with full true and compare the labels")]
        entry.examples = [#"{"action":"wait","token":"T","target":{"label":"Done"},"seconds":20}"#]
        entry.commands = [CommandUse("ax wait", example: ["--label", "Done", "--timeout", "20"],
                                     types: ["seconds": .number(0...SimulatorLimits.open)])]
    }

    private static let axActionEntry = Entry.simulator(
        "inspect", "ax_action", "Do an accessibility action on an element without a touch", [
            Simulator.requiredTarget.with { field in
                field.description = "An element of the accessibility tree, also outside the screen. All fields that are given "
                    + "must match, and an enabled one that offers the action is taken first"
            },
            Parameter("ax", .cases(of: SimulatorAXAction.self), "The element must offer it").with { field in
                field.fallback = .string(SimulatorAXAction.press.rawValue)
                field.command = [.argument("action")]
            },
            Simulator.describe
        ]).with { entry in
        entry.keywords += ["press", "increment", "decrement", "escape", "stepper", "slider", "activate", "voiceover"]
        entry.effect = Effect(proves: "the element accepted the action")
        entry.distinctions = [Distinction("gesture tap", "touches the screen: a point, or the middle of an element that is visible")]
        entry.examples = [#"{"action":"ax_action","token":"T","target":{"label":"Volume"},"ax":"increment"}"#]
        entry.commands = [CommandUse("ax action", example: ["--label", "Volume", "increment"])]
    }

    private static let auditEntry = Entry.simulator(
        "inspect", "audit", "Check the accessibility of the screen: touch size, missing and repeated labels, cut frames"
    ).with { entry in
        entry.lists.insert(.web)
        entry.old = [OldName("ax_audit", on: [.web], takes: [])]
        entry.keywords += ["accessibility", "a11y", "hig", "score", "contrast", "voiceover", "issues", "target"]
        entry.effect = Effect(proves: "problems of the visible, enabled controls that the front app reports: a side below 44 pt is a warning, "
            + "below 28 pt an error; so is a control without a label and a value", unproved: "color contrast")
        entry.examples = [#"{"action":"audit","token":"T"}"#]
        entry.commands = [CommandUse("ax audit")]
    }

    private static let ocrEntry = Entry.simulator(
        "inspect", "ocr", "Read the text in the picture of the screen, also from games and canvases", [
            Simulator.languages("Without it Korean, English and Japanese")
        ]).with { entry in
        entry.lists.insert(.web)
        entry.old = [OldName("ocr", on: [.web], takes: [])]
        entry.keywords += ["text", "recognize", "recognition", "vision", "read", "canvas", "metal", "game", "words"]
        entry.effect = Effect(proves: "text that was found in Korean, English and Japanese, with its confidence. x and y are the "
            + "top left corner of the text", unproved: "that all visible text was found")
        let middle = "A tap goes to the middle: x + width / 2 and y + height / 2"
        entry.notes = [.new: "center_x and center_y are the middle of the text, where a tap goes", .simulator: middle,
                       .command: middle]
        entry.examples = [#"{"action":"ocr","token":"T"}"#]
        entry.commands = [CommandUse("ocr")]
    }

    // MARK: Logs and processes

    private static let logsEntry = Entry.simulator("inspect", "logs", "Collect the log or the console output of an app", [
        Simulator.bundleID,
        Parameter("seconds", .number(SimulatorLimits.logSeconds), "Time to collect. The call lasts this long, or with console until the app ends").with { field in
            field.unit = "seconds"
            field.fallback = .number(SimulatorLimits.logDefault)
            field.notes = [.command: "0 goes on until Ctrl-C, or until the app of console ends"]
            field.command = [.option("--seconds")]
        },
        Parameter("filter", .string, "Only lines with this text").with { $0.command = [.option("--filter")] },
        Parameter("debug", .boolean, "Adds the debug level").with { field in
            field.fallback = false
            field.excludes = [Rule("console", is: true)]
            field.command = [.flag("--debug")]
        },
        Parameter("console", .boolean, "Starts the app again, reads its stdout and stderr, and ends the app "
            + "with the call").with { $0.fallback = false }
    ]).with { entry in
        entry.keywords += ["log", "print", "oslog", "stdout", "stderr", "nslog", "debug", "output"]
        entry.effect = Effect(proves: "what the app wrote during the call, not before it")
        entry.limits = [Limit("lines, the first ones; later ones are left out", SimulatorLimits.logLines, on: Simulator.mcp)]
        entry.examples = [
            #"{"action":"logs","token":"T","bundle_id":"com.example.app","seconds":5}"#,
            #"{"action":"logs","token":"T","bundle_id":"com.example.app","console":true}"#
        ]
        let anyTime: [String: ValueType] = ["seconds": .number(0...SimulatorLimits.open)]
        entry.commands = [
            CommandUse("logs", example: ["com.example.app", "--seconds", "5", "--filter", "Error"],
                       takes: ["bundle_id", "seconds", "filter", "debug"], types: anyTime),
            CommandUse("console", "Read the stdout and stderr of an app. It ends the app, starts it again, and ends it when the "
                + "command stops", example: ["com.example.app", "--seconds", "20"], preset: ["console": true],
                       takes: ["bundle_id", "seconds", "filter"],
                       fallbacks: ["seconds": .number(SimulatorLimits.consoleCommandSeconds)], types: anyTime)
        ]
    }

    private static let processesEntry = Entry.simulator("inspect", "ps", "List the processes inside the simulator", [
        Parameter("sort", .cases(of: SimulatorProcessSort.self), "rss is memory").with { field in
            field.fallback = .string(SimulatorProcessSort.cpu.rawValue)
            field.command = [.option("--sort")]
        },
        Parameter("filter", .string, "In the name, the command or the PID").with { $0.command = [.option("--filter")] }
    ]).with { entry in
        entry.lists.insert(.web)
        entry.old = [OldName("ps", on: [.web], takes: ["sort", "filter"])]
        entry.keywords += ["process", "processes", "cpu", "memory", "rss", "pid", "running", "top"]
        entry.examples = [#"{"action":"ps","token":"T","sort":"rss"}"#]
        entry.commands = [CommandUse("ps", example: ["--sort", "rss", "--filter", "Demo"])]
    }

    // MARK: Measuring

    private static let profileEntry = Entry.simulator("inspect", "profile", "Sample the call stacks of all threads of a process, also of threads that wait", [
        Parameter("process", .string, "Bundle identifier, name or PID. Without an exact match another process with a "
            + "similar name can be taken: look at the name in the result").with { field in
            field.fallback = "SpringBoard"
            field.old = ["bundle_id", "filter", OldSpelling("target", on: [.web])]
            field.command = [.argument("process"), .option("--app"), .option("--bundle")]
        },
        Parameter("seconds", .integer(SimulatorLimits.profileSeconds)).with { field in
            field.unit = "seconds"
            field.fallback = .integer(SimulatorLimits.profileDefault)
            field.command = [.option("--secs"), .option("--seconds")]
        },
        Parameter("format", .cases(of: SimulatorProfileFormat.self), "speedscope opens on speedscope.app").with { field in
            field.fallback = .string(SimulatorProfileFormat.speedscope.rawValue)
            field.ignoresCase = true
            field.command = [.option("--format")]
        },
        Parameter("path", .string, "Where the trace is written; replaces an existing file").with { field in
            let hot = "Without it the hot functions are in the result. With format text the file has only these too"
            field.notes = [
                .new: hot, .simulator: hot,
                .command: "Without it the whole trace is printed; --format text gives a short one"
            ]
            field.command = [.option("--out")]
        }
    ]).with { entry in
        entry.lists.insert(.web)
        entry.old = [OldName("profile", on: [.web], takes: ["process", "seconds", "format"])]
        entry.keywords += ["cpu", "performance", "slow", "sample", "trace", "hot", "instruments", "time", "flamegraph"]
        entry.examples = [#"{"action":"profile","token":"T","process":"com.example.app","path":"/tmp/app.json"}"#]
        entry.commands = [CommandUse("profile", example: ["com.example.app", "--secs", "5", "--out", "/tmp/app.json"],
                                     fallbacks: ["seconds": .integer(SimulatorLimits.profileCommandDefault)],
                                     types: ["seconds": .integer(SimulatorLimits.profileCommandSeconds)])]
    }

    private static let benchmarkEntry = Entry.simulator(
        "inspect", "benchmark", "Measure how fast GestureHub reads this simulator, not how fast an app is", [
            Parameter("samples", .integer(SimulatorLimits.benchmarkSamples)).with { field in
                field.fallback = .integer(SimulatorLimits.benchmarkDefault)
                field.fallbacks = [.web: .integer(SimulatorLimits.benchmarkCommandDefault)]
                field.old = ["max_size"]
                field.command = [.option("--samples")]
            },
            Parameter("freeze_test", .boolean, "Also freezes and thaws the device").with { field in
                field.fallback = false
                field.lists = [.command, .web]
                field.old = [OldSpelling("freezeTest", on: [.web])]
                field.command = [.flag("--freeze-test")]
            }
        ]).with { entry in
        entry.lists.insert(.web)
        entry.old = [OldName("benchmark", on: [.web], takes: ["samples", "freeze_test"])]
        entry.keywords += ["speed", "latency", "screenshot", "time"]
        entry.examples = [#"{"action":"benchmark","token":"T","samples":5}"#]
        entry.commands = [CommandUse("benchmark", example: ["--samples", "5"],
                                     fallbacks: ["samples": .integer(SimulatorLimits.benchmarkCommandDefault)])]
    }
}
