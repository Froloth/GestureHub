import GestureCore
import HubCatalog
import SimulatorEngine
import SimulatorTurbo

/// Commands of `gesturectl` for these four tools that no tool has.
enum SimulatorCommand: String, CaseIterable, Sendable {
    case tapText = "ocr tap"
    case hid
    case nextLanguage = "keyboard next"
    case capsLock = "keyboard caps"
    case removeKeyboard = "keyboard remove"
    case keyboardCatalog = "keyboard catalog"
    case launchBuilt = "app launch"
    case record
    case monkey
    case example
    case exportTest = "export-xctest"
    case selftest

    var entry: Entry {
        switch self {
        case .tapText: Self.tapTextEntry
        case .hid: Self.hidEntry
        case .nextLanguage: command("Switch to the next input language of the device", [], [], ["keyboard", "switch"], needs: [.lease])
        case .capsLock: command("Press Caps Lock, which switches between Latin and the other language in a focused field if the setting for it is on", [], [], ["key"], needs: [.lease])
            .with { $0.limits = [Self.press] }
        case .removeKeyboard:
            command("Remove a keyboard from the device", [Self.word("keyboard", "Such as ko_KR")], ["ko_KR"], ["delete", "language"],
                    needs: [.lease])
        case .keyboardCatalog: command("List common keyboards and their identifiers", [], [], ["languages", "layouts", "available"])
        case .launchBuilt: Self.launchBuiltEntry
        case .record: Self.recordEntry
        case .monkey: Self.monkeyEntry
        case .example:
            command("Write an example scenario file", [Self.word("file", Self.replaces)], ["/tmp/demo.json"], ["scenario", "template", "starter"])
        case .exportTest: Self.exportTestEntry
        case .selftest: Self.selftestEntry
        }
    }

    // MARK: Building blocks

    private func command(_ purpose: String, _ shape: Shape, _ example: [String], _ keywords: [String],
                         needs: [Requirement] = []) -> Entry {
        Self.command(self, purpose, shape, example, keywords).with { $0.needs = needs }
    }

    private static func command(_ command: Self, _ purpose: String, _ shape: Shape, _ example: [String],
                                _ keywords: [String]) -> Entry {
        Entry(ToolList.command.name, command.rawValue, purpose, shape, kind: .command).with { entry in
            entry.keywords = keywords
            entry.commands = [CommandUse(command.rawValue, example: example)]
        }
    }

    private static func word(_ name: String, _ description: String) -> Parameter {
        Parameter(name, .string, description, required: true).with { $0.command = [.argument(name)] }
    }

    private static func option(_ name: String, _ option: String, _ type: ValueType, _ description: String) -> Parameter {
        Parameter(name, type, description).with { $0.command = [.option(option)] }
    }

    // MARK: Entries

    private static let press = Limit("start of the helper and the press together", SimulatorLimits.pressSeconds, "s")
    private static let replaces = "replaces an existing file"

    private static let tapTextEntry = command(.tapText, "Find text in the picture of the screen and tap its middle", [
        Parameter("text", .string, "", required: true).with { $0.command = [.text("text")] },
        Parameter("exact", .boolean, "The whole line, not a part").with { field in
            field.fallback = false
            field.command = [.flag("--exact", saying: "the whole line must be the text, not a part of it")]
        }
    ], ["Continue", "--exact"], ["touch", "press", "recognize", "canvas", "game", "click"]).with { entry in
        entry.needs = [.lease]
        entry.lists = [.web]
        entry.old = [OldName("ocr_tap", on: [.web])]
    }

    private static let hidEntry = command(.hid, "Press a key or button by its HID page and usage", [
        Parameter("page", .integer(0...65_535), "7 is the keyboard page, 12 the consumer page", required: true).with { $0.command = [.argument("page")] },
        Parameter("usage", .integer(0...65_535), "On page 7: \(keys)", required: true).with { $0.command = [.argument("usage")] },
        InputAction.hold.with { $0.type = .number(0...SimulatorLimits.longestInputDuration) }
    ], ["12", "233", "--hold", "0.1"], ["raw", "button", "key", "keyboard", "consumer", "usage", "backspace", "delete", "return", "enter",
                                      "escape", "tab", "arrow"]).with { entry in
        entry.needs = [.lease]
        entry.limits = [press]
        entry.distinctions = [Distinction("input type", "types a text into the focused field")]
    }

    /// The keys that agents ask for. One call presses one key, so a shortcut with Command is not possible.
    private static let keys = [
        ("Return", Keyboard.returnKey), ("Escape", 0x29), ("Backspace", Keyboard.backspace), ("Tab", 0x2B), ("Right", 0x4F),
        ("Left", 0x50), ("Down", 0x51), ("Up", 0x52)
    ].map { "\($0.0) \($0.1)" }.joined(separator: ", ")

    private static let launchBuiltEntry = command(.launchBuilt, "Start an app, and install the newest build first when it is missing", [
        Simulator.bundleID,
        option("scheme", "--scheme", .string, "The Xcode scheme of the build"),
        Parameter("build_roots", .list(of: .string), "Folder with builds, may repeat. GESTUREHUB_BUILD_ROOTS and the "
            + "DerivedData of Xcode are searched too").with { $0.command = [.option("--build-root")] },
        Parameter("reinstall", .boolean, "Installs also when the app is there").with { field in
            field.fallback = false
            field.command = [.flag("--reinstall")]
        }
    ], ["com.example.app", "--reinstall"], ["build", "deriveddata", "install", "run", "xcode"]).with { entry in
        entry.needs = [.lease]
        entry.distinctions = [Distinction("app launch", "starts an installed app and waits until it is on the screen")]
    }

    private static let recordEntry = command(.record, "Record a video of the simulator screen", [
        word("file", "Goes as it is to simctl io recordVideo, which writes a QuickTime movie; \(replaces)"),
        option("seconds", "--seconds", .number(SimulatorDiagnostics.recordingSecondsRange), "Ctrl-C ends it earlier").with { $0.fallback = 10 },
        option("codec", "--codec", .choice(SimulatorDiagnostics.recordingCodecs.map { Choice($0) }), "").with { $0.fallback = "hevc" },
        option("display", "--display", .string, "The screen_id of a display. Without it the lit one of a foldable")
    ], ["/tmp/screen.mov", "--seconds", "5"], ["video", "movie", "capture", "film", "screencast", "mov"]).with { entry in
        entry.needs = [.state("a booted simulator")]
    }

    private static let monkeyEntry = command(.monkey, "Send random gestures to an app until it ends or the count is reached. It checks after every 5 gestures", [
        Parameter("bundle_id", .string, "", required: true).with { $0.command = [.option("--app"), .option("--bundle")] },
        option("count", "--count", .integer(1...SimulatorLimits.open), "Number of gestures").with { $0.fallback = 100 },
        option("seed", "--seed", .string, "A whole number, 0 or more. The same one gives the same gestures"),
        option("file", "--out", .string, "Scenario file that repeats the gestures. Without it monkey-<seed>.json in the current "
            + "folder; \(replaces)")
    ], ["--app", "com.example.app", "--count", "200", "--seed", "42"], ["random", "crash", "fuzz", "stress", "chaos"]).with {
        $0.needs = [.lease]
        $0.validation = SimulatorLimits.seedRange
    }

    private static let exportTestEntry = command(.exportTest, "Turn a scenario file into XCUITest code. Steps that XCUITest cannot do become comments, "
        + "and pictures are attached, not compared", [
        word("scenario", "").with { $0.document = SimulatorDocument.scenarioName },
        Parameter("bundle_id", .string).with { $0.command = [.option("--bundle"), .option("--app")] },
        option("file", "--out", .string, "Without it the code is printed; \(replaces)")
    ], ["/tmp/demo.json", "--bundle", "com.example.app", "--out", "/tmp/Demo.swift"], ["xcuitest", "swift", "uitest", "convert"])

    private static let selftestEntry = command(.selftest, "Check the standard gestures with the test app GestureLab", [
        option("only", "--only", .string, "Only cases with this text in the name. The names are Korean, such as "
            + "탭 (tap), 드래그 (drag), 스와이프 (swipe), 핀치 (pinch), 회전 (rotate)")
    ], ["--only", "핀치"], ["verify", "gesturelab", "diagnose", "gestures"]).with { entry in
        entry.needs = [.lease, .state("the app GestureLab (\(LabSuite.bundleID)) on the simulator")]
    }
}
