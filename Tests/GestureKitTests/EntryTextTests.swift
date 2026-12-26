import Foundation
import GestureCore
import SimulatorEngine
import Testing
@testable import GestureAutomationServer
@testable import HubCatalog

/// Statements of the entries that no parser checks, compared with the code that they are about.
@Suite(.watchdog) struct EntryTextTests {
    private static let catalog = GestureMCPServer.catalog

    // MARK: Signs

    /// What a sign promises: the sign of the value to send, and whether the head is where the text says.
    private struct Sign: Sendable {
        let text: String
        let value: Double
        let holds: @Sendable (VisionCamera) -> Bool
    }

    /// x points to the right, y up and z to the person.
    private static let signs = [
        Sign(text: HeadSign.right, value: -1) { $0.x < 0 },
        Sign(text: HeadSign.up, value: -1) { $0.y < 0 },
        Sign(text: HeadSign.forward, value: -1) { $0.z > 0 },
        Sign(text: HeadSign.depth, value: -1) { $0.z < 0 },
        Sign(text: HeadSign.yaw, value: 1) { $0.forward.x < 0 },
        Sign(text: HeadSign.pitch, value: 1) { $0.forward.y > 0 },
        Sign(text: HeadSign.orbitYaw, value: 1) { $0.x > 0 },
        Sign(text: HeadSign.orbitPitch, value: 1) { $0.y > 0 && $0.forward.y < 0 }
    ]

    private static func sign(in text: String) throws -> Sign {
        let found = signs.filter { text.contains($0.text) }
        try #require(found.count == 1, "\(text)")
        return found[0]
    }

    /// The pose that reached the device. It gets no angles that a reader can compare, so those come from the answer.
    private static func pose(_ call: AuditCall) throws -> VisionCamera {
        let sent = try #require(call.effects.last { $0.hasPrefix("camera| ") }, "\(call)")
        let place = sent.dropFirst("camera| ".count).prefix { $0 != " " }.split(separator: ",").compactMap { Double($0) }
        try #require(place.count == 3)
        func angle(_ names: String) throws -> Double {
            let match = try Regex("(?:\(names))\"?:? ?([-0-9.]+)", as: (Substring, Substring).self).firstMatch(in: call.text)
            return try #require(match.flatMap { Double($0.1) }, "\(call.text)")
        }
        return try VisionCamera(x: place[0], y: place[1], z: place[2], yaw: angle("degrees|yaw|좌우"), pitch: angle("pitch|위아래"))
    }

    /// Every number of the head, on every list, goes where its text says.
    @Test(.enabled(if: OldCallTests.environment["GESTUREHUB_STATE_DIR"] != nil), arguments: ["new", "simulator", "gesturectl"])
    func headSigns(_ name: String) throws {
        let list: ToolList = name == "new" ? .new : name == "simulator" ? .simulator : .command
        var checked: Set<String> = []
        for variant in GestureAction.visionCamera.entry.shape.variants(on: list) {
            let operation = variant.value.name
            let fields = variant.fields.filter { $0.isTaken(on: list) && $0.name != "distance" }
            for (index, field) in fields.enumerated() {
                let sign = try Self.sign(in: Shown(field, on: list).description)
                let values = fields.indices.map { $0 == index ? sign.value * (field.unit == "meters" ? 0.5 : 20) : 0 }
                let call: AuditCall
                if list == .command {
                    let words = values.map { "\($0)" }.joined(separator: " ")
                    call = try AuditCall(command: "vision camera \(operation) \(words)", family: "Apple Vision")
                } else {
                    let own = zip(fields, values).map { "\"\($0.label(on: list))\":\($1)" }.joined(separator: ",")
                    let input = #"{"action":"vision_camera","op":"\#(operation)",\#(own)}"#
                    call = try AuditCall(name, "gesture", input, family: "Apple Vision")
                }
                #expect(try sign.holds(Self.pose(call)), "\(name) \(operation) \(field.name): \(sign.text). \(call)")
                checked.insert(operation)
            }
        }
        #expect(checked == ["set", "move", "turn", "orbit"])
    }

    /// The same words in the scenario file, with what the player does for each step.
    @Test func headSignsOfScenarios() throws {
        let start = VisionCamera.initial
        let steps: [String: [String: @Sendable (Double) -> VisionCamera]] = [
            "camera": [
                "x": { VisionCamera(x: $0) }, "y": { VisionCamera(y: $0) }, "z": { VisionCamera(z: $0) },
                "yaw": { VisionCamera(yaw: $0) }, "pitch": { VisionCamera(pitch: $0) }
            ],
            "cameraMove": [
                "right": { start.moved(right: $0) }, "up": { start.moved(up: $0) }, "forward": { start.moved(forward: $0) }
            ],
            "cameraRotate": ["yaw": { start.rotated(yaw: $0) }, "pitch": { start.rotated(pitch: $0) }],
            "cameraOrbit": ["yaw": { start.orbited(yaw: $0) }, "pitch": { start.orbited(pitch: $0) }]
        ]
        var fields: [String: Parameter] = [:]
        func collect(_ shape: Shape, _ path: String) {
            for field in shape.everything {
                fields[path + field.name] = field
                for inner in field.type.shapes { collect(inner, path + field.name + ".") }
            }
        }
        collect(SimulatorDocument.scenario.entry.shape, "")
        for (step, values) in steps {
            for (name, move) in values {
                let own = fields.filter { path, _ in
                    let parts = path.split(separator: ".").map(String.init)
                    return parts.contains("vision") && parts.contains(step) && parts.last == name
                }
                let field = try #require(own.values.first, "\(step) \(name)")
                let sign = try Self.sign(in: field.description)
                #expect(sign.holds(move(sign.value * (field.unit == "meters" ? 0.5 : 20))), "\(step) \(name): \(sign.text)")
            }
        }
    }

    // MARK: Files

    /// A caller loses a file only when it was named, and the text of that value says so.
    @Test func replacedFilesAreNamed() throws {
        let written = [
            "inspect screenshot": ["path"], "inspect profile": ["path"], "inspect compare": ["diff_path"],
            "app scenario": ["junit", "artifacts"], "gesturectl record": ["file"], "gesturectl monkey": ["file"],
            "gesturectl example": ["file"], "gesturectl export-xctest": ["file"]
        ]
        for (name, keys) in written {
            let entry = try #require(Self.catalog.entries.first { $0.name == name }, "\(name)")
            let known = entry.shape.everything.map(\.name)
            #expect(Set(keys).isSubset(of: known), "\(name): \(known)")
            for field in entry.shape.everything where keys.contains(field.name) {
                #expect(field.description.contains("replaces"), "\(name) \(field.name): \(field.description)")
            }
        }
    }

    // MARK: Settings

    /// Set for a program that GestureHub starts, never read from the caller.
    private static let handedOn: Set<String> = [
        "GESTUREHUB_NET_DIR", "GESTUREHUB_BUNDLE_ID", "GESTUREHUB_KEY", "GESTUREHUB_PORT", "GESTUREHUB_SESSION",
        "GESTUREHUB_TARGET", "GESTUREHUB_TRANSPORT"
    ]

    /// Private inputs to the isolated debug recorder. These must never appear in public help.
    private static let recorder = Set(["GESTUREHUB_TEST_INVENTORY", "GESTUREHUB_TEST_BUDGET", "GESTUREHUB_3C_FIXTURE"])

    /// The code of `gesturectl` reads these variables and no others.
    @Test func settingsAreThoseOfTheCode() throws {
        let sources = OldCall.file.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources")
        let modules = ["gesturectl", "GestureAutomationServer", "GestureCore", "HubMCP", "PhysicalDeviceKit", "SimulatorCoordination",
                       "SimulatorEngine", "SimulatorTurbo", "WebInspectorKit"]
        var read: Set<String> = []
        for module in modules {
            let folder = sources.appendingPathComponent(module)
            let files = try #require(FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil))
            for case let file as URL in files where file.pathExtension == "swift" && !file.path.contains("/Catalog/") {
                let text = try String(contentsOf: file, encoding: .utf8)
                read.formUnion(text.matches(of: #/"(GESTUREHUB_[A-Z0-9_]+)"|\["(CI|DEVELOPER_DIR)"\]/#).map { String($0.1 ?? $0.2 ?? "") })
            }
        }
        // The helper runs in the simulator, where simctl gives it the variables with this prefix.
        let helper = try String(contentsOf: sources.appendingPathComponent("SimulatorEngine/Resources/SimHelper/main.m"), encoding: .utf8)
        read.formUnion(helper.matches(of: #/getenv\("(\w+)"\)/#).map { "SIMCTL_CHILD_" + $0.1 })
        #expect(read.subtracting(Self.handedOn).subtracting(Self.recorder) == Set(SimulatorCatalog.settings.map(\.name)))
        let help = Self.catalog.commandHelp()
        for setting in SimulatorCatalog.settings { #expect(help.contains(setting.name)) }
    }

    // MARK: Lists

    /// The lists that the server gives, not the entries: an old client sees the tools of before and `help`.
    @Test func oldListsAreServedAsBefore() throws {
        let old: [(ToolList, [[String: Any]])] = [
            (.legacy, GestureMCPServer.legacyToolDefinitions), (.simulator, GestureMCPServer.v2ToolDefinitions)
        ]
        for (list, definitions) in old {
            let served = GestureMCPServer.tools(on: list)
            #expect(served.last?["name"] as? String == "help")
            #expect(OldCallRun.json(Array(served.dropLast())) == OldCallRun.json(definitions), "\(list)")
        }
    }

    struct Pair: Sendable {
        let name: String
        let other: String
        let commands: String
    }

    private static let pairs = [
        Pair(name: "app launch", other: "gesturectl app launch", commands: ""), Pair(name: "gesturectl app launch", other: "app launch", commands: "MCP app launch"),
        Pair(name: "input button", other: "input control", commands: "gesturectl hinge, gesturectl crown, gesturectl crown-press, gesturectl side-button, "
            + "gesturectl action-button, gesturectl camera-control, gesturectl remote, gesturectl watch-gesture doubletap or "
            + "gesturectl watch-gesture wristflick"),
        Pair(name: "input control", other: "input button", commands: "gesturectl button"),
        Pair(name: "app install", other: "app app_cache", commands: "gesturectl app-cache install, gesturectl app-cache inspect, gesturectl app-cache diff "
            + "or gesturectl app-cache clear"),
        Pair(name: "app app_cache", other: "app install", commands: "gesturectl app install"),
        Pair(name: "app location", other: "app sensor_replay", commands: ""), Pair(name: "app sensor_replay", other: "app location", commands: "gesturectl env"),
        Pair(name: "gesture tap", other: "inspect ax_action", commands: "gesturectl ax action"),
        Pair(name: "inspect ax_action", other: "gesture tap", commands: "gesturectl tap or gesturectl ax tap"),
        Pair(name: "input pointer", other: "input trackpad", commands: "gesturectl trackpad"), Pair(name: "gesturectl hid", other: "input type", commands: "gesturectl type")
    ]

    /// Two actions with nearly the same name or the same words. On every list the page of the first names the second as that
    /// list calls it, and a command names every command of the other one.
    @Test(arguments: pairs)
    func confusedPairs(_ pair: Pair) throws {
        let other = pair.other
        let entry = try #require(Self.catalog.entries.first { $0.name == pair.name })
        let second = try #require(Self.catalog.entries.first { $0.name == other })
        let subjects = Self.catalog.subjects.filter { $0.entry.name == pair.name }
        #expect(subjects.contains(where: \.list.isCommand) == !entry.commands.isEmpty && !subjects.isEmpty)
        for subject in subjects {
            let page = subject.page(in: Self.catalog)
            let own = second.names(on: subject.list).first?.name
            let elsewhere = second.kind == .command ? other : "\(other) of gesturectl mcp"
            let expected = subject.list.isCommand ? pair.commands : own ?? elsewhere
            #expect(page.contains("Not to be confused with \(expected), which "), "\(page)")
        }
    }

    // MARK: Pages

    private static func help(_ command: String) -> String {
        let pages = catalog.commandHelp(startingWith: command.split(separator: " ").first.map(String.init))
        return pages.components(separatedBy: "\n\n").first { page in
            page == "gesturectl \(command)" || ["\n", " <", " [", " (", " --"].contains { page.hasPrefix("gesturectl \(command)\($0)") }
        } ?? ""
    }

    struct CommandText: Sendable {
        let command: String
        let says: [String]
        let never: [String]
    }

    private static let commandTexts = [
        CommandText(command: "console", says: ["It ends the app, starts it again, and ends it when the command stops"], never: ["Collect the log"]),
        CommandText(command: "net capture", says: ["Needs device family: iPhone, iPad", "<enabled: on|off>: on or off", "Ends the app and starts it again",
                                                 "an app under capture goes on recording until it ends"], never: ["true"]),
        CommandText(command: "net mock-add", says: ["Needs state: an app that net capture started again", "gesturectl net capture <bundle-id> on --relaunch"],
         never: ["relaunch true"]),
        CommandText(command: "selftest", says: ["Needs state: the app GestureLab (dev.gesturehub.GestureLab) on the simulator"], never: ["lease"]),
        CommandText(command: "vision tap", says: ["Needs device family: Apple Vision"], never: ["portrait"]),
        CommandText(command: "vision camera orbit", says: ["Needs device family: Apple Vision"], never: []),
        CommandText(command: "monkey", says: ["Rule: ", "0 to 18446744073709551615"], never: []),
        CommandText(command: "fidelity", says: ["fast (Low quality and Reduce Motion on), high (Normal quality and Reduce Motion off)"], never: []),
        CommandText(command: "env", says: ["--location <value>: latitude,longitude; ", "    latitude: number -90 to 90; degrees; required",
                 "--grant <value>: list of service=bundle_id; ", "    bundle_id: text; Bundle identifier of the app; required"], never: ["object"]),
        CommandText(command: "touch", says: ["<x,y>...: list of x,y, 1 to 10 items; ", "    x: number 0 to 1; fraction 0-1 of the portrait screen"], never: ["object"]),
        CommandText(command: "sensor-replay", says: ["<timeline.json>: text; The path of the file; required", "with the package SensorReplay",
                           "gesturectl env, which sets the place for every app with --location"], never: ["The timeline itself", "app location"]),
        CommandText(command: "app-cache install", says: ["always or only when its code changed", "Without it the app is always installed"], never: []),
        CommandText(command: "app install", says: ["Only app-cache install with --if-changed skips an app that did not change"], never: []),
        CommandText(command: "pointer", says: ["Without both the stored position"], never: ["Without x and y"]),
        CommandText(command: "keyboard hardware", says: ["on or off; ", "; default on"], never: ["true"]), CommandText(command: "ui contrast", says: ["on or off; required"], never: ["true"]),
        CommandText(command: "trackpad", says: ["on or off; required"], never: ["true"]),
        CommandText(command: "screenshot", says: ["seconds; Wait after each fold; default ", "; needs --dual\n"], never: ["= true"])
    ]

    /// R1 to R9: what a reader of the help of a command could not know, or read in the words of another list.
    @Test(arguments: commandTexts)
    func helpOfCommands(_ text: CommandText) {
        let page = Self.help(text.command)
        #expect(!page.isEmpty)
        for own in text.says { #expect(page.contains(own), "\(own) is not in \(page)") }
        for own in text.never { #expect(!page.contains(own), "\(own) is in \(page)") }
    }

    struct ToolText: Sendable {
        let tool: String
        let action: String
        let list: ToolList
        let says: String
    }

    private static let toolTexts = [
        ToolText(tool: "app", action: "fidelity", list: ToolList.new, says: "fast (Low quality and Reduce Motion on)"),
        ToolText(tool: "app", action: "net", list: .new, says: "op capture with relaunch true starts it so"),
        ToolText(tool: "app", action: "net", list: .simulator, says: "op capture with grant true starts it so"),
        ToolText(tool: "library", action: "runtimes", list: .new, says: "size is there only with available:true"),
        ToolText(tool: "app", action: "app_cache", list: .new, says: "gesturectl app-cache install always installs, unless --if-changed is given"),
        ToolText(tool: "app", action: "app_cache", list: .simulator, says: "gesturectl app-cache install always installs, unless --if-changed is given"),
        ToolText(tool: "app", action: "app_cache", list: .simulator, says: "enabled: true or false; true skips the installation when the code is the same, "),
        ToolText(tool: "app", action: "sensor_replay", list: .new, says: "with the package SensorReplay"),
        ToolText(tool: "inspect", action: "logs", list: .new, says: "Command: gesturectl console <bundle-id> [--seconds <value>] [--filter <value>]: Read the stdout")
    ]

    /// The same for the tools.
    @Test(arguments: toolTexts)
    func helpOfTools(_ text: ToolText) {
        let page = Self.catalog.help(tool: text.tool, action: text.action, on: text.list)
        #expect(page.contains(text.says), "\(page)")
    }

    /// The app reads these values from a file and tells the person so. It has no setting for them, so help names the file.
    @Test func valuesOfTheBudgetFileNameTheFile() {
        for list in [ToolList.new, .simulator] {
            for (action, key) in [("budget", "ceilingOverride"), ("release", "idleShutdownSeconds")] {
                let page = Self.catalog.help(tool: "device", action: action, on: list)
                #expect(page.contains("\(key) in coordination/budget.json") && page.contains("No action writes it"), "\(page)")
            }
        }
    }

    /// R9: the eyes and hands of a scenario have no portrait screen.
    @Test func pointsOfAScenario() throws {
        let page = Self.catalog.help(tool: "scenario_file")
        let start = try #require(page.range(of: "vision: object; Eyes, hands")).upperBound
        let end = try #require(page.range(of: "camera: object; A pose", range: start..<page.endIndex)).lowerBound
        #expect(page[start..<end].contains("x: number; fraction 0-1 of the view"))
        #expect(!page[start..<end].contains("portrait"))
        #expect(page[..<start].contains("portrait screen"))
    }

    /// R2: the live state follows from what the operation needs.
    @Test(arguments: [
        ("Apple Watch", "Now, op capture: not now: the leased device is of another family. Acquire iPhone or iPad"),
        ("iPhone", "Now, op capture, log, mock_list, mock_clear: available")
    ])
    func captureNeedsAPhone(_ family: String, _ expected: String) {
        let catalog = Self.catalog.with { GestureMCPServer.liveState($0, families: [family]) }
        let page = catalog.help(tool: "app", action: "net")
        #expect(page.contains("\n\(expected)\n"), "\(page.suffix(400))")
    }
}
