import GestureCore
import HubCatalog
import SimulatorEngine
import SimulatorTurbo

/// The actions of the tool `input`.
enum InputAction: String, CaseIterable, Sendable {
    case button
    case control
    case type
    case keyboardStatus = "keyboard_status"
    case hardwareKeyboard = "hardware_keyboard"
    case toggleKeyboard = "toggle_keyboard"
    case inputLanguage = "input_language"
    case addKeyboard = "add_keyboard"
    case orientation
    case shake
    case biometric
    case pointer
    case trackpad

    var entry: Entry {
        switch self {
        case .button: Self.buttonEntry
        case .control: Self.controlEntry
        case .type: Self.typeEntry
        case .keyboardStatus: Self.keyboardStatusEntry
        case .hardwareKeyboard: Self.hardwareKeyboardEntry
        case .toggleKeyboard: Self.toggleKeyboardEntry
        case .inputLanguage: Self.inputLanguageEntry
        case .addKeyboard: Self.addKeyboardEntry
        case .orientation: Self.orientationEntry
        case .shake: Self.shakeEntry
        case .biometric: Self.biometricEntry
        case .pointer: Self.pointerEntry
        case .trackpad: Self.trackpadEntry
        }
    }

    static let hold = Parameter("hold", .number(SimulatorLimits.leastHold...SimulatorLimits.longestInputDuration), "Time it stays down")
        .with { field in
            field.unit = "seconds"
            field.fallback = .number(SimulatorLimits.buttonHold)
            field.command = [.option("--hold")]
        }

    private static let delivered = "it was delivered; not that the app reacted"

    // MARK: Buttons

    private static let buttonEntry = Entry.simulator("input", "button", "Press a hardware button: home, lock, volume, Siri", [
        Parameter("button", .cases(of: HardwareButton.self), "The button to press",
                  required: true).with { field in
            field.fallbacks = [.web: "home"]
            field.command = [.argument("button")]
        },
        hold,
        Simulator.describe
    ], legacy: "press_button").with { entry in
        entry.lists.insert(.web)
        entry.old.append(OldName("button", on: [.web], takes: ["button"]))
        entry.keywords += ["press", "power", "sleep", "sound", "volume", "applepay", "hardware", "key"]
        entry.effect = Effect(proves: delivered)
        entry.notes = [.new: "home twice, one call right after the other, opens the app switcher"]
        entry.distinctions = [Distinction("input control", "is for the crown and the side and action buttons of an Apple Watch, "
            + "the action button and camera control of an iPhone, and the TV remote")]
        entry.examples = [#"{"action":"button","token":"T","button":"home"}"#]
        entry.commands = [CommandUse("button", example: ["side", "--hold", "2"])]
    }

    private static let shakeEntry = Entry.simulator("input", "shake", "Shake the device", [Simulator.describe]).with { entry in
        entry.keywords += ["motion", "undo"]
        entry.effect = Effect(proves: delivered)
        entry.examples = [#"{"action":"shake","token":"T"}"#]
        entry.commands = [CommandUse("shake")]
    }

    private static let orientationEntry = Entry.simulator("input", "orientation", "Rotate the device", [
        Parameter("orientation", .cases(of: DeviceOrientation.self), "", required: true).with { field in
            field.lists = [.new, .simulator, .legacy, .command]
            field.command = [.argument("orientation")]
        },
        // The page turns the device by a quarter.
        Parameter("direction", .choice(["left", "right"])).with { field in
            field.fallbacks = [.web: "right"]
            field.lists = [.web]
        },
        Simulator.describe
    ], legacy: "set_orientation").with { entry in
        entry.lists.insert(.web)
        entry.old.append(OldName("rotate", on: [.web], takes: ["direction"]))
        entry.keywords += ["rotate", "rotation", "landscape", "portrait", "turn"]
        entry.effect = Effect(changes: "the app rotates only when it allows this orientation. x and y of every gesture, the "
            + "direction of a swipe and the edge of a swipe from an edge stay those of the portrait screen",
                              proves: "on MCP effect verified: the display shows the new orientation. sent: it could not be read, "
                                + "or it did not change", unproved: "that the app turned")
        entry.examples = [#"{"action":"orientation","token":"T","orientation":"landscapeLeft"}"#]
        entry.commands = [CommandUse("orientation", example: ["landscapeLeft"])]
    }

    private static let biometricEntry = Entry.simulator(
        "input", "biometric", "Answer Face ID, Touch ID or Optic ID, or enroll the device", [
            Parameter("event", .cases(of: BiometricAction.self), "match lets the person in, nomatch refuses", required: true)
                .with { field in
                    field.fallbacks = [.simulator: "match", .web: "match"]
                    field.needs = (["match", "nomatch"] as [Constant]).map { Rule("sensor", when: $0, on: [.new]) }
                    field.old = ["mode", "text", OldSpelling("action", on: [.web])]
                    field.ignoresCase = true
                    field.command = [.argument("event")]
                },
            Parameter("sensor", .cases(of: BiometricKind.self), "For match and nomatch: touch sends only Touch ID; face and optic "
                + "send Face ID and Touch ID").with { field in
                let whole = "it is about the device, not about one sensor"
                field.fallbacks = [.simulator: "face", .command: "face", .web: "face"]
                field.excludes = (["enroll", "unenroll"] as [Constant]).map { Rule("event", is: $0, on: [.new], because: whole) }
                field.notes = [.simulator: "enroll and unenroll do not use it", .command: "enroll and unenroll do not use it"]
                field.old = ["keyboard"]
                field.ignoresCase = true
                field.command = [.option("--kind")]
            },
            Simulator.describe
        ]).with { entry in
        entry.lists.insert(.web)
        entry.old = [OldName("biometric", on: [.web], takes: ["event"])]
        entry.keywords += ["face", "faceid", "touchid", "fingerprint", "passkey", "unlock", "authentication", "login",
                          "reject", "fail", "failure", "deny", "prompt"]
        entry.effect = Effect(proves: "the event was sent; not that an app was asking for it")
        entry.examples = [
            #"{"action":"biometric","token":"T","event":"enroll"}"#,
            #"{"action":"biometric","token":"T","event":"match","sensor":"face"}"#
        ]
        entry.commands = [CommandUse("biometric", example: ["match", "--kind", "face"])]
    }

    // MARK: Text and keyboards

    private static let typeEntry = Entry.simulator("input", "type", "Type text into the focused field", [
        Parameter("text", .string, "", required: true).with { $0.command = [.text("text")] },
        Parameter("method", .cases(of: TextInputMode.self), "auto types Latin letters, digits and signs as keys and pastes "
            + "the rest; keys also types Hangul as keys of the 2-set layout (Dubeolsik), to test the input method. Keys need "
            + "a keyboard of the device for their letters, Latin or ko_KR; add a missing one first").with { field in
            field.fallback = .string(TextInputMode.auto.rawValue)
            field.old = ["mode"]
            field.command = [.flag("--keys", is: "keys", saying: "also types Hangul as keys of the 2-set layout (Dubeolsik), to "
                + "test the input method. Without it Hangul is pasted")]
        },
        Simulator.describe
    ], legacy: "type_text").with { entry in
        entry.lists.insert(.web)
        entry.old.append(OldName("type", on: [.web], takes: ["text"]))
        entry.keywords += ["write", "enter", "input", "keyboard", "keys", "paste", "korean", "hangul", "string"]
        entry.effect = Effect(changes: "pasted text replaces the pasteboard of the simulator. The input language changes while "
            + "it types, and goes back at the end when the first one is known; otherwise the new one stays", proves: delivered,
                              unproved: "whether a field has the focus. Tap it first")
        entry.examples = [#"{"action":"type","token":"T","text":"hello"}"#]
        entry.notes[.command] = "Quote the whole phrase as one argument. Separate words such as --as <word>, --help, -h, "
            + "--keys and the common options are read as options and are not typed."
        entry.commands = [CommandUse("type", example: ["hello", "world"])]
    }

    private static let keyboardStatusEntry = Entry.simulator(
        "input", "keyboard_status", "Read the input language and the keyboards of the device", legacy: "keyboard_status"
    ).with { entry in
        entry.keywords += ["language", "layout", "installed", "current"]
        entry.examples = [#"{"action":"keyboard_status","token":"T"}"#]
        entry.commands = [
            CommandUse("keyboard status"),
            CommandUse("keyboard")
        ]
    }

    private static let hardwareKeyboardEntry = Entry.simulator(
        "input", "hardware_keyboard", "Connect or disconnect the hardware keyboard, which hides or shows the software one", [
            Parameter("connected", .boolean, "A connected one hides the software keyboard", required: true).with { field in
                field.fallbacks = [.simulator: true, .legacy: true, .command: true]
                field.command = [.onOff("connected")]
            },
            Simulator.describe
        ], legacy: "set_hardware_keyboard").with { entry in
        entry.keywords += ["software", "onscreen", "hide", "show", "external"]
        entry.effect = Effect(proves: delivered)
        entry.examples = [#"{"action":"hardware_keyboard","token":"T","connected":false}"#]
        entry.commands = [CommandUse("keyboard hardware", example: ["off"])]
    }

    private static let toggleKeyboardEntry = Entry.simulator(
        "input", "toggle_keyboard", "Show or hide the software keyboard", [Simulator.describe],
        legacy: "toggle_software_keyboard").with { entry in
        entry.keywords += ["software", "onscreen", "hide", "dismiss"]
        entry.effect = Effect(proves: delivered, unproved: "whether it is shown or hidden now")
        entry.examples = [#"{"action":"toggle_keyboard","token":"T"}"#]
        entry.commands = [CommandUse("keyboard toggle")]
    }

    private static let inputLanguageEntry = Entry.simulator(
        "input", "input_language", "Change the input language to one of the keyboards of the device", [
            Parameter("language", .string, "ko, en, ja, a mode such as ko_KR, or the identifier of a keyboard of the "
                + "device, but not emoji. One that is not there is an error; add it first", required: true)
                .with { $0.command = [.argument("language")] },
            Simulator.describe
        ], legacy: "set_input_language").with { entry in
        entry.keywords += ["keyboard", "switch", "korean", "english", "japanese"]
        entry.effect = Effect(proves: "the change was sent. The call waits about 1 s, because apps take it late",
                              unproved: "the language of the focused field")
        entry.examples = [#"{"action":"input_language","token":"T","language":"ko"}"#]
        entry.commands = [CommandUse("keyboard language", example: ["ko"])]
    }

    private static let addKeyboardEntry = Entry.simulator("input", "add_keyboard", "Add a keyboard to the device", [
        Parameter("keyboard", .string, "Such as ko_KR or ja_JP-Romaji; gesturectl keyboard catalog lists common ones", required: true)
            .with { $0.command = [.argument("keyboard")] },
        Simulator.describe
    ], legacy: "add_keyboard").with { entry in
        entry.keywords += ["language", "install", "layout"]
        entry.effect = Effect(proves: "on MCP effect verified: the setting of the device lists the keyboard",
                              unproved: "whether iOS has a keyboard of that name")
        entry.examples = [#"{"action":"add_keyboard","token":"T","keyboard":"ko_KR"}"#]
        entry.commands = [CommandUse("keyboard add", example: ["ko_KR"])]
    }

    // MARK: Pointer

    private static func pixels(_ name: String, _ description: String) -> Parameter {
        Parameter(name, .number, description).with { field in
            field.unit = "device pixels, not a fraction"
            field.command = [.option("--\(name)")]
        }
    }

    private static let place = ["x", "y"].map { name in
        Simulator.position(name, "Without both the stored position", required: false).with { field in
            field.command = [.option("--n\(name)")]
        }
    }

    private static let steps = [pixels("dx", "Without it 0"), pixels("dy", "Without it 0")]

    /// A touch at a stored position. The simulator has no pointer, so the new list does not have this action.
    private static let pointerEntry = Entry.simulator(
        "input", "pointer", "Touches at a stored position. It moves no pointer and shows no hover", Shape(
            [Simulator.describe], by: .selector("mode").with { field in
                field.fallbacks = [.simulator: "click"]
                field.ignoresCase = true
                field.command = [.argument("mode")]
            }, [
                Variant("at", "Stores a position. Sends nothing", place),
                Variant("move", "Moves the stored position. Sends nothing", steps),
                Variant("click", "One tap", place, groups: [.together(["x", "y"])]),
                Variant("down", "A finger goes down and stays", place, groups: [.together(["x", "y"])]),
                Variant("up", "The finger goes up at the stored position"),
                Variant("scroll", "A drag from the stored position", [
                    pixels("dx", "").with { $0.fallback = 0 },
                    pixels("dy", "Negative moves the finger up, which shows what is further down").with { $0.fallback = .integer(SimulatorLimits.scrollPixels) }
                ]),
                Variant("remove", "Forgets the stored position. Sends nothing")
            ])).with { entry in
        entry.lists = [.simulator]
        entry.distinctions = [Distinction("input trackpad", "gives the pointer of the Mac to the simulator")]
        entry.keywords += ["mouse", "cursor", "click", "scroll"]
        entry.effect = Effect(changes: "a stored position for this device, 0.5 and 0.5 at first", proves: delivered)
        entry.examples = [
            #"{"action":"pointer","token":"T","mode":"click","x":0.5,"y":0.5}"#,
            #"{"action":"pointer","token":"T","mode":"at","x":0.5,"y":0.5}"#,
            #"{"action":"pointer","token":"T","mode":"move","dx":40,"dy":0}"#,
            #"{"action":"pointer","token":"T","mode":"down"}"#,
            #"{"action":"pointer","token":"T","mode":"up"}"#,
            #"{"action":"pointer","token":"T","mode":"scroll","dy":-300}"#,
            #"{"action":"pointer","token":"T","mode":"remove"}"#
        ]
        entry.notes[.command, default: ""] += " For a hold across commands, give the same --udid or --lease each time."
        entry.commands = [CommandUse("pointer", example: ["click", "--nx", "0.5", "--ny", "0.5"])]
    }

    private static let trackpadEntry = Entry.simulator(
        "input", "trackpad", "Let the simulator capture the pointer of the Mac, and switch AssistiveTouch for it", [
            Parameter("enabled", .boolean, "", required: true).with { field in
                field.fallbacks = [.simulator: true]
                field.old = ["connected"]
                field.command = [.onOff("enabled")]
            },
            Simulator.describe
        ]).with { entry in
        entry.keywords += ["mouse", "pointer", "cursor", "ipad", "capture"]
        entry.effect = Effect(changes: "only two settings: pointer capture of Simulator on this Mac, for every device, and "
            + "the mouse switch of AssistiveTouch on this device", proves: "both settings were written")
        entry.examples = [#"{"action":"trackpad","token":"T","enabled":true}"#]
        entry.commands = [CommandUse("trackpad", example: ["on"])]
    }
}
