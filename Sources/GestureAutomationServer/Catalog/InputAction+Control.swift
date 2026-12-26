import GestureCore
import HubCatalog

/// `input control`: what only some devices have.
extension InputAction {
    private static let angle = Parameter("angle_degrees", .number(0...180), "0 is closed, 180 is open").with { field in
        field.unit = "degrees"
        // On the old lists the value is the part of the way, 0 to 1.
        field.old = [OldSpelling("value", .scaled(180)).saying("0 is closed, 1 is open"), OldSpelling("angle", on: [.web])]
        field.fallbacks = [.web: 180]
        field.excludes = ["posture"]
    }

    private static func family(_ families: DeviceFamily...) -> Requirement { .family(families.map(\.label)) }
    private static let crowned = family(.watch, .vision)
    private static let hasButton = Requirement.state("a device with this button")

    /// The angle of each name, from the type that moves the hinge.
    private static let postures = HingePosture.allCases
        .map { "\($0.rawValue) \(Int(($0.position * 180).rounded()))" }.joined(separator: ", ")

    private static let hinge = Variant(
        "hinge", "Fold or unfold an iPhone Duo", [
            angle,
            Parameter("posture", .cases(of: HingePosture.self), "A named angle: \(postures) degrees"),
            Simulator.onlyCommand(Parameter("position", .string, "closed, book, open, 0 (closed) to 1 (open), or degrees such as 90deg",
                                            required: true)).with { $0.command = [.argument("position")] },
            Simulator.seconds("Time of the movement", SimulatorLimits.hingeSeconds).with { field in
                field.lists = [.command, .web]
                field.fallbacks = [.web: .number(SimulatorLimits.webHingeSeconds)]
                field.command = [.option("--duration")]
            }
        ]).with { variant in
            variant.needs = [.state("a foldable device, such as iPhone Duo")]
            let cancelled = "A cancelled movement still goes to its end; then the error says that it was sent"
            variant.notes = [
                .new: "Without angle_degrees and posture the call reads the angle. \(cancelled)",
                .simulator: "Without value and posture the call reads the angle. \(cancelled)",
                .legacy: "value or posture is needed; this list cannot read the angle. \(cancelled)",
                .command: cancelled
            ]
        }

    private static let crown = Variant("crown", "Turn the crown of an Apple Watch or an Apple Vision Pro", [
        Parameter("steps", .whole(Bounds(SimulatorLimits.crownSteps, not: [0])), "Negative turns down", required: true).with { field in
            field.old = ["value"]
            field.fallbacks = [.simulator: 1, .legacy: 1, .command: 1]
            field.command = [.argument("steps")]
        }
    ]).with { $0.needs = [crowned] }

    private static let remote = Variant("remote", "Press a button of the Apple TV remote", [
        Parameter("remote", .cases(of: RemoteButton.self), "", required: true).with { field in
            field.old = [OldSpelling("button", keepsName: true)]
            field.command = [.argument("button")]
        }
    ]).with { $0.needs = [family(.tv)] }

    private static let shape = Shape([Simulator.describe], by: .selector("control"), [
        hinge,
        crown,
        Variant("crown_press", "Press the crown", [hold]).with { $0.needs = [crowned] },
        Variant("side_button", "Press the side button of an Apple Watch", [hold]).with {
            $0.needs = [family(.watch)]
            $0.keywords = ["press"]
        },
        Variant("action_button", "Press the action button of an iPhone or an Apple Watch Ultra", [hold])
            .with { $0.needs = [hasButton] },
        Variant("camera_control", "Press the camera control of an iPhone").with { $0.needs = [hasButton] },
        remote,
        Variant(Choice("double_tap", old: ["doubletap"]), "Apple Watch: tap two fingers together. It also sends Space")
            .with {
                $0.needs = [family(.watch)]
                $0.keywords = ["double", "tap"]
            },
        Variant(Choice("wrist_flick", old: ["wristflick"]), "Apple Watch: flick the wrist. It also sends Escape")
            .with { $0.needs = [family(.watch)] }
    ])

    static let controlEntry = Entry.simulator(
        "input", "control", "Fold a hinge, turn a crown, press a side or action button, use the TV remote or a Watch gesture",
        shape, legacy: "device_control").with { entry in
        entry.lists.insert(.web)
        entry.old.append(OldName("hinge", on: [.web], preset: ["control": "hinge"], takes: ["angle_degrees"]))
        entry.keywords += ["fold", "unfold", "foldable", "duo", "angle", "degrees", "digital", "watch", "tv", "camera", "pinch", "wrist"]
        entry.effect = Effect(proves: "it was delivered")
        entry.distinctions = [Distinction("input button", "presses the buttons of an iPhone or iPad: home, lock, volume, Siri")]
        entry.notes = Dictionary(uniqueKeysWithValues: Simulator.mcp.map {
            ($0, "For a hinge, source motion is a reading, and last_command is the last position that was sent. A read that finds "
                + "neither is an error" + ($0 == .new ? ". After a move, effect verified means a reading within 10 degrees of the target" : ""))
        })
        entry.examples = [
            #"{"action":"control","token":"T","control":"hinge","angle_degrees":90}"#,
            #"{"action":"control","token":"T","control":"crown","steps":-3}"#,
            #"{"action":"control","token":"T","control":"remote","remote":"select"}"#,
            #"{"action":"control","token":"T","control":"crown_press"}"#,
            #"{"action":"control","token":"T","control":"side_button","hold":2}"#,
            #"{"action":"control","token":"T","control":"action_button"}"#,
            #"{"action":"control","token":"T","control":"camera_control"}"#,
            #"{"action":"control","token":"T","control":"double_tap"}"#,
            #"{"action":"control","token":"T","control":"wrist_flick"}"#
        ]
        entry.commands = [
            command("hinge", ["90deg"], "hinge"),
            command("crown", ["-3"], "crown"),
            command("crown-press", ["--hold", "1"], "crown_press"),
            command("side-button", [], "side_button"),
            command("action-button", [], "action_button"),
            command("camera-control", [], "camera_control"),
            command("remote", ["select"], "remote"),
            command("watch-gesture doubletap", [], "double_tap"),
            command("watch-gesture wristflick", [], "wrist_flick")
        ]
    }

    private static func command(_ words: String, _ example: [String], _ control: Constant) -> CommandUse {
        CommandUse(words, example: example, preset: ["control": control])
    }
}
