import Foundation
import HubCatalog

/// Entries with the difficult forms of real tools. They are samples of the types, not the entries of the areas.
enum RealTools {
    private static let old: Set<ToolList> = [.simulator]
    private static let snapshot = Parameter("snapshot", .string, required: true).with { $0.old = ["name"] }

    private static let savedShape = Shape(by: .selector("op", default: "list"), [
        Variant("list"),
        Variant("save", "Shuts down, copies, boots again", [
            Parameter("token", .string, required: true).with { $0.isLease = true },
            snapshot,
            Parameter("overwrite", .boolean, "Replaces a snapshot of the same name").with { field in
                field.fallback = false
                field.fallbacks = [.simulator: true, .legacy: true]
                field.old = ["create"]
                field.destroys = true
                field.keepsDestroying = [.simulator, .legacy]
            }
        ]),
        Variant("restore", "", [
            snapshot,
            Parameter("to_udid", .string).with { $0.old = [OldSpelling("udid"), OldSpelling("to")] },
            Parameter("overwrite", .boolean).with { field in
                field.fallback = false
                field.needs = ["to_udid"]
                field.lists = [.new]
            }
        ]),
        Variant("delete", "", [snapshot])
    ])

    /// `device saved`: other parameters for each `op`, old names, and a default that differs on the old list.
    static let saved = Entry("device", "saved", "Snapshots of a simulator: list, save, restore, delete",
                             savedShape).with { entry in
        entry.lists = [.new, .simulator, .legacy]
        entry.old = [
            OldName("device", "saved", on: old),
            OldName("saved_states", on: [.legacy], preset: ["op": "list"], takes: []),
            OldName("save_state", on: [.legacy], preset: ["op": "save"],
                    takes: ["token", "snapshot", "overwrite"])
        ]
        entry.keywords = ["backup", "clone"]
        entry.needs = [.lease, .engine(["simulator"]), .family(["iPhone", "iPad"])]
        entry.effect = Effect(changes: "a folder with the data of the device", destroys: "with overwrite, the old one")
        entry.limits = [Limit("snapshots", 20)]
        entry.errors = [Failure("exists", "a snapshot has this name", cure: "Give overwrite true or another name")]
        entry.examples = [
            #"{"action":"saved","op":"save","token":"T","snapshot":"clean"}"#, #"{"action":"saved"}"#,
            #"{"action":"saved","op":"restore","snapshot":"clean"}"#,
            #"{"action":"saved","op":"delete","snapshot":"clean"}"#
        ]
    }

    private static func position(_ name: String) -> Parameter {
        Parameter(name, .number(0...1)).with { field in
            field.unit = "fraction of the screen, not pixels"
            field.command = [.argument(name)]
            field.presence = .requiredOn([.command])
        }
    }

    static let target = Parameter("target", .object(Shape([
        Parameter("label", .string).with { $0.command = [.option("--label")] },
        Parameter("identifier", .string).with { $0.command = [.option("--identifier")] },
        Parameter("index", .integer(0...100_000)).with { $0.command = [.option("--index")] }
    ], groups: [.some(["label", "identifier"])]))).with { $0.command = [.inside] }

    /// `gesture tap`: a point or a target, and a target takes no fingers. The command has positions and an option.
    static let tap = Entry("gesture", "tap", "Touch a point or an element", Shape([
        position("x"),
        position("y"),
        target,
        Parameter("fingers", .integer(1...10)).with { field in
            field.fallback = 1
            field.excludes = ["target"]
            field.command = [.option("--touches"), .option("--fingers")]
        },
        Parameter("fast", .boolean).with { field in
            field.command = [.flag("--fast", saying: "Without the pause")]
            field.lists = [.command]
        },
        Parameter("describe", .boolean).with { $0.fallback = false }
    ], groups: [.one([["x", "y"], ["target"]])])).with { entry in
        entry.lists = [.new, .simulator, .legacy]
        entry.old = [OldName("gesture", "tap", on: old), OldName("tap", on: [.legacy])]
        entry.keywords = ["press", "click"]
        entry.examples = [#"{"action":"tap","x":0.5,"y":0.5}"#, #"{"action":"tap","target":{"label":"OK"}}"#]
        entry.commands = [
            CommandUse("tap", example: ["0.5", "0.5", "--touches", "2"], takes: ["x", "y", "fingers", "fast"]),
            CommandUse("ax tap", example: ["--label", "OK"], takes: ["target"])
        ]
    }

    private static let controls = Shape(by: .selector("control").with { $0.ignoresCase = true }, [
        Variant("crown", "", [
            Parameter("steps", .integer(-100...100, not: [0]), required: true).with { $0.old = ["value"] }
        ]),
        Variant("hinge", "", [
            Parameter("angle_degrees", .number(0...180), required: true).with { field in
                field.unit = "degrees, 0 is closed"
                field.old = [OldSpelling("value", .scaled(180)).saying("0 is closed, 1 is open")]
            }
        ]),
        Variant(Choice("double_tap", old: ["doubletap"]))
    ])

    /// `input control`: an old name with another unit, a value that is not 0, and values only the old lists took.
    static let control = Entry("input", "control", "Turn a crown or fold a device", controls).with { entry in
        entry.lists = [.new, .simulator]
        entry.examples = [
            #"{"action":"control","control":"crown","steps":3}"#,
            #"{"action":"control","control":"hinge","angle_degrees":90}"#,
            #"{"action":"control","control":"double_tap"}"#
        ]
    }

    /// `act.actions` of the Mac tool: items that depend on their `type`. `act` has no action.
    private static let item = Shape(by: .selector("type"), [
        Variant("click", "", [Parameter("element", .integer, required: true), Parameter("count", .integer(1...3))]),
        Variant("set_value", "", [
            Parameter("element", .integer, required: true), Parameter("text", .text, required: true)
        ]),
        Variant("menu", "", [Parameter("path", .list(of: .string, count: 1...8), required: true)]),
        Variant("wait", "", [Parameter("seconds", .number(0...10))])
    ])

    static let act = Entry("act", "", "Do things in a Mac app", [
        Parameter("app", .string, required: true), Parameter("actions", .list(of: .object(item), count: 1...50))
    ]).with { entry in
        entry.lists = [.new, .macCU]
        entry.needs = [.permission("Accessibility"), .approval("this app")]
        entry.examples = [#"{"app":"Notes","actions":[{"type":"click","element":4},{"type":"menu","path":["File"]}]}"#]
    }

    /// `expect.value` of the tutor: text or boolean by `kind`. `expect: null` removes the check.
    private static let expect = Shape(by: .selector("kind"), [
        Variant("checked", "", [Parameter("value", .boolean).with { $0.fallback = true }]),
        Variant("value_equals", "", [Parameter("value", .union([.text, .number]), required: true)]),
        Variant("any_change")
    ])

    static let update = Entry("tutor", "update", "Change a step", [
        Parameter("step_patch", .object([
            Parameter("title", .string), Parameter("expect", .union([.object(expect), .null]))
        ]), required: true)
    ]).with { $0.examples = [#"{"action":"update","step_patch":{"expect":null}}"#] }

    /// A scenario file: a document, and a parameter that holds it. Each step is an object with one key.
    private static let step = Shape([
        Parameter("wait", .object([Parameter("seconds", .number(0...60), required: true)])),
        Parameter("button", .object([Parameter("name", .string, required: true), Parameter("hold", .number)])),
        Parameter("shake", .object([]))
    ], groups: [.one([["wait"], ["button"], ["shake"]])])

    static let scenario = Entry("scenario_file", "", "Steps that run one after another", [
        Parameter("name", .string, required: true),
        Parameter("steps", .list(of: .object([Parameter("action", .object(step), required: true)])), required: true)
    ], kind: .document).with { $0.examples = [#"{"name":"Demo","steps":[{"action":{"shake":{}}}]}"#] }

    static let play = Entry("app", "scenario", "Play a scenario file", [
        Parameter("scenario", .union([.string, .anyObject]), required: true).with { $0.document = "scenario_file" }
    ]).with { $0.examples = [#"{"action":"scenario","scenario":"/tmp/demo.json"}"#] }

    static let wait = Entry("inspect", "wait", "Wait until an element appears", [
        target.with { $0.presence = .required }
    ]).with { entry in
        entry.lists = [.new, .simulator]
        entry.examples = [#"{"action":"wait","target":{"label":"Done"}}"#]
    }

    static let shotCall = Call("inspect", #"{"action":"screenshot"}"#)

    static let screenshot = Entry("inspect", "screenshot", "Save a picture of the screen").with { entry in
        entry.keywords = ["capture", "image", "portrait"]
        entry.lists = [.new, .simulator]
        entry.examples = [#"{"action":"screenshot"}"#]
    }

    static let gone = Entry.unsupported(
        "inspect", "wait_gone", "Wait until an element is gone or disappears",
        because: "the simulator tools only wait for an element to appear",
        nearest: .call(Call("inspect", #"{"action":"wait","target":{"label":"Next"}}"#))
    )

    static let foreign = Entry("browser", "wait", "Wait until a selector appears or is gone").with { entry in
        entry.lists = [.browserHub]
        entry.examples = [#"{"action":"wait"}"#]
    }

    static let entries = [
        saved, tap, control, act, update, scenario, play, wait, screenshot, gone, foreign
    ]
    static let catalog = Catalog(entries, appVersion: "9.9") { _ in .available }
}

/// The message of a refused call.
func refusal(_ entry: Entry, _ input: [String: Any], on list: ToolList = .new) -> String {
    do {
        _ = try Arguments(input, for: entry, on: list, others: RealTools.entries)
        return "accepted"
    } catch {
        return error.localizedDescription
    }
}
