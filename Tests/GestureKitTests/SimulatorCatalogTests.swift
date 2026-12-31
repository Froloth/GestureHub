import Foundation
import GestureCore
import SimulatorCoordination
import SimulatorEngine
import Testing
@testable import GestureAutomationServer
@testable import HubCatalog

/// The entries of gesture, input, inspect and app, compared with the code and the lists that they describe.
struct SimulatorCatalogTests {
    private static let tools = ["gesture", "input", "inspect", "app"]
    private let catalog = Catalog(SimulatorCatalog.simulatorEntries, appVersion: "9.9", summaries: SimulatorCatalog.summaries,
                                  common: [.command: SimulatorCatalog.commonOptions])

    /// Every example, nearest call, command and default goes through the parser.
    @Test func entriesAreCorrect() { #expect(catalog.problems == []) }

    /// The app and a client compare the version, so changed content needs a changed version.
    @Test func versionNamesTheContent() throws {
        let digest = try GestureMCPServer.catalog.digest(with: Self.served())
        #expect(Catalog.serverDigest == digest)
    }

    @Test func writerLimitsMatchTheDeviceQueue() {
        let wait = Limit("wait for another writer of this device", 60, "s", on: [.new, .simulator])
        let reads: Set<PhysicalAction> = [.list, .screenshot, .ocr, .status, .ping, .describe, .wait, .testOCR, .allow, .release]
        for action in PhysicalAction.allCases {
            let limits = action.entry.limits
            #expect(limits.contains(wait) == !reads.contains(action))
            if !reads.contains(action) {
                #expect(limits.contains(Limit("one MCP call after its turn", 60, "s", on: [.new, .simulator])))
            }
        }
        let writers: Set<InspectorAction> = [.eval, .navigate, .reload, .console, .network]
        for action in InspectorAction.allCases {
            #expect(action.entry.limits.contains(wait) == writers.contains(action))
        }
        let changes = PhysicalAction.allow.entry.effect.changes
        #expect(changes.contains("Nothing is reserved between your calls."))
        #expect(changes.contains("Standalone clients, direct HID commands and Xcode do not wait for these turns."))
    }

    /// F6: a list or a text that the server puts together in another way is another content too.
    @Test func versionCountsWhatIsServed() throws {
        let digest = try GestureMCPServer.catalog.digest(with: Self.served())
        for list in Self.lists {
            let old = try GestureMCPServer.catalog.digest(with: Self.served(tools: { other in
                var tools = GestureMCPServer.tools(on: other)
                if other == list { tools[0]["inputSchema"] = ["type": "object"] }
                return tools
            }))
            let text = try GestureMCPServer.catalog.digest(with: Self.served(instructions: { other in
                (other == list ? "." : "") + GestureMCPServer.instructions(on: other)
            }))
            #expect(Set([digest, old, text]).count == 3, "\(list.name)")
        }
    }

    private static let lists = [ToolList.new, .simulator, .legacy]

    /// What a client of each list gets for `tools/list` and `initialize`.
    private static func served(tools: (ToolList) -> [[String: Any]] = GestureMCPServer.tools(on:),
                               instructions: (ToolList) -> String = GestureMCPServer.instructions(on:)) throws -> [Data] {
        try lists.map { try JSONSerialization.data(withJSONObject: tools($0), options: .sortedKeys) }
            + lists.map { Data(instructions($0).utf8) }
    }

    // MARK: The lists before the merge

    @Test(arguments: OldCall.all)
    func oldCallsAreAccepted(_ old: OldCall) throws {
        guard old.list != "gesturectl" else {
            _ = try catalog.command(old.arguments.split(separator: "\n").map(String.init), on: .command, files: .examples)
            return
        }
        guard OldCall.refused.contains(old.id) else {
            _ = try parse(old)
            return
        }
        #expect(throws: InputError.self) { try parse(old) }
    }

    private func parse(_ old: OldCall) throws -> (Entry, Arguments) {
        let list: ToolList = old.list == "legacy" ? .legacy : .simulator
        var input = try #require(JSONSerialization.jsonObject(with: Data(old.arguments.utf8)) as? [String: Any])
        input["token"] = "T"
        let (entry, name) = try catalog.resolve(old.tool, input["action"], on: list)
        return (entry, try catalog.arguments(input, for: entry, as: name, on: list, files: .examples))
    }

    /// These have no replaceable place: the elements of the tree come from a booted simulator, and so do the process to
    /// sample and the folder of an app.
    private static let unrecordable: Set<String> = [
        "gesture tap target", "inspect wait", "inspect ax_action", "inspect audit", "inspect profile",
        "inspect screenshot guides", "inspect screenshot grid_step", "app sensor_replay",
        // Its only call destroyed the keychain and is refused now: sim-H2.
        "app env reset_keychain"
    ]

    /// Every parameter that an old list takes, and every one of each variant, has a recorded call.
    @Test(arguments: ["simulator", "legacy"])
    func everyOldParameterIsRecorded(_ name: String) throws {
        let list = try #require(ReadCall.lists[name])
        let sent = try OldCall.all.filter { $0.list == name && !OldCall.refused.contains($0.id) }.reduce(into: Set<String>()) { sent, old in
            let read = try ReadCall(old)
            sent.formUnion([read.entry.name] + read.sent.map { "\(read.entry.name) \($0)" })
        }
        let declared = catalog.served(on: list).filter { Self.tools.contains($0.0.tool) }.flatMap { entry, _ in
            [entry.name] + entry.paths(on: list).filter { $0 != "token" }.map { "\(entry.name) \($0)" }
        }
        let missing = Set(declared).subtracting(sent).filter { path in
            !Self.unrecordable.contains { path == $0 || path.hasPrefix($0 + " ") || path.hasPrefix($0 + ".") }
        }
        #expect(missing.sorted() == [])
    }

    /// Every action, key and value of the published lists is in the entries.
    @Test func publishedListsAreCovered() throws {
        let lists: [(ToolList, [[String: Any]])] = [
            (.simulator, GestureMCPServer.v2ToolDefinitions), (.legacy, GestureMCPServer.legacyToolDefinitions)
        ]
        for (list, definitions) in lists {
            let served = catalog.served(on: list)
            for definition in definitions {
                let tool = try #require(definition["name"] as? String)
                let entries = served.filter { $0.1.tool == tool }
                if list == .simulator, !Self.tools.contains(tool) { continue }
                if list == .legacy, entries.isEmpty {
                    #expect(Self.otherLegacyTools.contains(tool), "\(tool)")
                    continue
                }
                let schema = try #require(definition["inputSchema"] as? [String: Any])
                let keys = try #require(schema["properties"] as? [String: [String: Any]])
                for (key, type) in keys {
                    let values = type["enum"] as? [String] ?? []
                    if key == "action" {
                        #expect(Set(entries.map(\.1.action)) == Set(values), "\(tool)")
                        continue
                    }
                    let fields = entries.flatMap { $0.0.shape.everything }.filter { $0.isSpelled(key, on: list) }
                    #expect(!fields.isEmpty, "\(tool) \(key)")
                    let known = fields.flatMap(\.type.choices).flatMap { [$0.name] + $0.old }
                    let isFree = fields.contains { $0.type.choices.isEmpty }
                    #expect(isFree || Set(values).isSubset(of: known), "\(tool) \(key)")
                }
            }
        }
    }

    /// The tools for devices; stage 3c describes them.
    private static let otherLegacyTools: Set<String> = [
        "list_devices", "acquire_device", "release_device", "lease_status", "list_displays", "list_runtimes",
        "list_device_types", "create_device", "install_runtime", "runtime_job_status", "cancel_runtime_job",
        "device_catalog", "update_device_catalog"
    ]

    // MARK: The leniency of the old lists

    private static let number = Entry("t", "", "", [Parameter("v", .number)]).with { $0.lists = [.simulator] }
    private static let boolean = Entry("t", "", "", [Parameter("v", .boolean)]).with { $0.lists = [.simulator] }
    private static let text = Entry("t", "", "", [Parameter("v", .string)]).with { $0.lists = [.simulator] }

    private static let values: [String] = [
        "1", "0", "1.5", "-2", "true", "false", "null", #""""#, #""1""#, #""0""#, #""1.5""#, #"" 1""#, #""1e3""#, #""0x10""#,
        #""nan""#, #""inf""#, #""abc""#, #""true""#, #""YES""#, #""on""#, #""off""#, #""no""#, #""false""#, "[1]", #"{"a":1}"#
    ]

    /// What the helper functions of the server read, the parser reads too. Where they gave nothing, the parser says why.
    @Test(arguments: values)
    func readsLikeTheHelpers(_ json: String) throws {
        let input = try #require(JSONSerialization.jsonObject(with: Data("{\"v\":\(json)}".utf8)) as? [String: Any])
        let isAbsent = json == "null" || json == #""""#
        let double = Result { try Arguments(input, for: Self.number, on: .simulator).value("v", as: Double.self) }
        if let old = GestureMCPServer.double(input, "v") {
            #expect(try double.get() == old)
        } else if isAbsent {
            #expect(try double.get() == nil)
        } else {
            #expect(throws: InputError.self) { try double.get() }
        }
        let bool = Result { try Arguments(input, for: Self.boolean, on: .simulator).value("v", as: Bool.self) }
        if let new = try? bool.get() { #expect(new == GestureMCPServer.bool(input, "v")) }
        let known = ["1", "0", "true", "false", #""1""#, #""0""#, #""true""#, #""YES""#, #""on""#, #""off""#, #""no""#, #""false""#]
        // An empty text was false here and true there.
        if json == #""""# { #expect(throws: InputError.self) { try bool.get() } }
        let isRead = ((try? bool.get()) ?? nil) != nil
        #expect(isRead == known.contains(json), "\(json)")
        let string = Result { try Arguments(input, for: Self.text, on: .simulator).value("v", as: String.self) }
        if let old = GestureMCPServer.optionalString(input, "v") {
            #expect(try string.get() == old)
        } else if isAbsent {
            #expect(try string.get() == nil)
        } else {
            #expect(throws: InputError.self) { try string.get() }
        }
    }

    // MARK: Files

    /// The entry describes the JSON that the type writes, and the type reads the example of the entry.
    @Test func scenarioFile() throws {
        let steps = ScenarioFile.samples.map { ScenarioStep($0) }
        let entry = SimulatorDocument.scenario.entry
        for step in steps {
            let data = try JSONEncoder().encode(Scenario(name: "a", steps: [step]))
            let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            #expect(throws: Never.self, "\(step.action)") { try Arguments(object, for: entry) }
        }
        for example in entry.examples {
            _ = try JSONDecoder().decode(Scenario.self, from: Data(example.utf8))
        }
        // A key that the entry requires is one that the decoder requires.
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let spec = try encoder.encode(Scenario(name: "a", steps: [ScenarioStep(.gesture(GestureSpec(kind: .tap)))]))
        let text = String(decoding: spec, as: UTF8.self).replacingOccurrences(of: #""fingers":1,"#, with: "")
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(Scenario.self, from: Data(text.utf8)) }
        let object = try #require(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        #expect(throws: InputError.self) { try Arguments(object, for: entry) }
    }

    private static let timelines: [(String, Bool)] = [
        (#"{"version":1,"events":[{"offsetMs":0,"motion":{"steps":1}}]}"#, true),
        (#"{"version":1,"events":[{"offsetMs":0,"motion":{}}]}"#, false),
        (#"{"version":2,"events":[{"offsetMs":0,"motion":{"steps":1}}]}"#, false),
        (#"{"version":1,"events":[]}"#, false),
        (#"{"version":1,"events":[{"offsetMs":-1,"motion":{"steps":1}}]}"#, false),
        (#"{"version":1,"events":[{"offsetMs":0,"motion":{"steps":1},"workout":{"cadenceSPM":1}}]}"#, false),
        (#"{"version":1,"events":[{"offsetMs":0,"workout":{"phase":"paused"}}]}"#, true),
        (#"{"version":1,"events":[{"offsetMs":0,"workout":{"phase":"gone"}}]}"#, false),
        (#"{"version":1,"events":[{"offsetMs":0,"location":{"latitude":1,"longitude":2,"courseDegrees":null}}]}"#, true),
        (#"{"version":1,"events":[{"offsetMs":0,"location":{"latitude":91,"longitude":2}}]}"#, false),
        (#"{"version":1,"events":[{"offsetMs":0,"location":{"latitude":1,"longitude":2,"courseDegrees":360}}]}"#, false),
        (#"{"version":1,"events":[{"offsetMs":0,"microphone":{"sampleRate":8000,"pcmS16LE":"AAA="}}]}"#, true),
        (#"{"version":1,"events":[{"offsetMs":0,"microphone":{"sampleRate":100,"pcmS16LE":"AAA="}}]}"#, false),
        (#"{"version":1,"events":[{"offsetMs":0,"pulse":{}}]}"#, false)
    ]

    /// The entry and the code that stages the file agree.
    @Test(arguments: timelines)
    func sensorTimeline(_ json: String, _ isValid: Bool) throws {
        let entry = SimulatorDocument.sensorTimeline.entry
        let object = try #require(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        #expect(((try? Arguments(object, for: entry)) != nil) == isValid)
        #expect(((try? SensorReplayTimeline.validate(Data(json.utf8))) != nil) == isValid)
        for example in entry.examples { _ = try SensorReplayTimeline.validate(Data(example.utf8)) }
    }

    /// The old lists take the timeline as an object, as JSON text, as the path of a file in `timeline` or in `path`. What was
    /// checked is what the function of before reads.
    @Test func formsOfATimeline() throws {
        let text = #" {"version":1,"events":[{"offsetMs":0,"motion":{"steps":1}}]}"#
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("timeline-\(UUID().uuidString).json")
        try Data(text.utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        func read(_ key: String, _ value: Any, _ list: ToolList = .simulator) throws -> Data {
            let input = ["action": "sensor_replay", "token": "T", "bundle_id": "a.b", key: value]
            let (entry, name) = try catalog.resolve("app", "sensor_replay", on: list)
            return try catalog.arguments(input, for: entry, as: name, on: list).document("timeline").data
        }
        func plain(_ data: Data) throws -> String { try OldCallRun.json(JSONSerialization.jsonObject(with: data)) }
        let object = try JSONSerialization.jsonObject(with: Data(text.utf8))
        for (key, value) in [("timeline", object), ("timeline", text), ("timeline", file.path), ("path", file.path)] {
            let old = try GestureMCPServer.timeline([key: value])
            #expect(try plain(read(key, value)) == plain(old), "\(key) \(value)")
        }
        #expect(throws: InputError.self) { try read("timeline", #"{"version":1,"events":[]}"#) }
        // The new list has an object or a file.
        #expect(throws: InputError.self) { try read("timeline", text, .new) }
    }

    /// What was checked is what runs. A pipe gives its content only once, so a second read of the file finds nothing.
    @Test(arguments: [("simulator", "app"), ("new", "app"), ("legacy", "run_scenario"), ("gesturectl", "run"),
                      ("gesturectl", "run --all-devices"), ("gesturectl", "export-xctest")])
    func aScenarioIsReadOnce(_ list: String, _ name: String) throws {
        let pipe = Pipe()
        pipe.fileHandleForWriting.write(try JSONEncoder().encode(Scenario(name: "Once", steps: [ScenarioStep(.shake, pauseAfter: 0)])))
        try pipe.fileHandleForWriting.close()
        let path = "/dev/fd/\(pipe.fileHandleForReading.fileDescriptor)"
        let call = if list == "gesturectl" {
            try AuditCall(command: "\(name) \(path)")
        } else {
            try AuditCall(list, name, name == "app" ? #"{"action":"scenario","path":"\#(path)"}"# : #"{"path":"\#(path)"}"#)
        }
        #expect(!call.isError, "\(call.text)")
        let isExport = name == "export-xctest"
        #expect(isExport ? call.text.contains("XCTestCase") : call.effects.contains { $0.hasSuffix("SimulatorShake") }, "\(call)")
        withExtendedLifetime(pipe) {}
    }

    /// On the new list enroll and unenroll take no sensor, so the call must run without one.
    @Test func enrollWithoutASensor() throws {
        for event in ["enroll", "unenroll"] {
            let call = try AuditCall("new", "input", #"{"action":"biometric","event":"\#(event)"}"#)
            #expect(!call.isError && call.text.contains("Biometric \(event)") && !call.effects.isEmpty, "\(call)")
        }
    }

    // MARK: Looking things up

    /// The first line of the answer names the entry. The words are those of the audit questions and of the rows sim-H*.
    @Test(arguments: [
        ("wait until element gone", "inspect wait_gone"), ("spinner gone", "inspect wait_gone"),
        ("fold hinge angle", "input control"), ("mock network response 503", "app net"),
        ("hover mouse pointer", "input pointer_hover"), ("press button by label", "gesture tap"),
        ("move viewpoint forward", "gesture vision_camera"), ("launch with arguments", "app launch_arguments"),
        ("reject fingerprint", "input biometric"), ("face id", "input biometric"),
        ("reset keychain", "app env"), ("time zone", "app date_time"), ("compare screen with baseline", "inspect compare"),
        ("drag and drop", "gesture drag"), ("pinch and rotate together", "gesture pinch_rotate"),
        ("scenario file format", "scenario_file"), ("record video", "gesturectl record"),
        ("screenshot of both screens foldable", "inspect screenshot"), ("cpu profile", "inspect profile"),
        ("list processes by memory", "inspect ps"),
        ("remove one mock", "app mock_remove"), ("graphics quality", "app fidelity"),
        ("double tap watch", "input control"), ("spinner gone away", "inspect wait_gone"),
        ("fold device to 60 degrees", "input control"), ("press button and show what changed", "gesture tap"),
        ("mock api response 503 with body", "app net"), ("rest mouse pointer without clicking", "input pointer_hover"),
        ("look 30 degrees left", "gesture vision_camera"), ("start app with launch argument", "app launch_arguments"),
        ("touch id prompt reject fingerprint", "input biometric"), ("text recognition", "inspect ocr"), ("dark mode", "app ui_appearance")
    ])
    func findsTheEntry(_ query: String, _ name: String) {
        let answer = catalog.help(query: query)
        #expect(answer.hasPrefix(name + ":") || answer.hasPrefix(name + " ("), "\(answer.prefix(400))")
    }

    @Test func oldNamesLeadToTheNewOnes() {
        func refused(_ tool: String, _ json: String) -> String {
            let input = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] ?? [:]
            do {
                let (entry, name) = try catalog.resolve(tool, input["action"], on: .new)
                _ = try catalog.arguments(input, for: entry, as: name, on: .new)
                return "accepted"
            } catch {
                return error.localizedDescription
            }
        }
        #expect(refused("input", #"{"action":"biometric","token":"T","mode":"match"}"#).contains("calls it event"))
        #expect(refused("gesture", #"{"action":"tap","token":"T","x":200,"y":0.5}"#).contains("not pixels"))
        #expect(refused("input", #"{"action":"pointer","token":"T"}"#).contains("not in this list"))
        #expect(refused("app", #"{"action":"net","token":"T","op":"capture","bundle_id":"a","enabled":true}"#)
            .contains("enabled: needs relaunch = true"))
        #expect(refused("gesture", #"{"action":"tap","token":"T","target":{"lable":"a"}}"#).contains("Nearest: label"))
    }

    // MARK: Commands

    /// Forms of `gesturectl` that people and scripts use today.
    @Test(arguments: [
        "tap 0.5 0.5 --fingers 2 --taps 2 --spacing 0.1", "longpress 0.5 0.5 --duration 2", "drag 0 0 1 1 --hold 0.5",
        "swipe left --at 0.5 0.5 --duration 0.2 --easing linear", "pinch 0.5 0.5", "rotate 0.5 0.5 --radius 0.2",
        "edge left --at 0.3", "touch ended 0.1,0.2", "button volumeUp", "hid 12 48", "type --keys a", "keyboard",
        "keyboard hardware", "keyboard next", "orientation portrait", "hinge book", "hinge 0.3 --duration 1", "crown",
        "crown-press --hold 1", "remote playPause", "ui", "ui contrast off", "shake", "run a.json --artifacts b --update-baselines",
        "ax", "ax --full", "ax tap --text a --exact", "ax action --index 3", "logs com.a --seconds 60 --debug", "console com.a",
        "photos a b", "app launch com.a --scheme S --build-root a --build-root b", "sensor-replay com.a t.json --device D",
        "benchmark --freeze-test", "ps", "profile", "profile --app com.a", "ocr", "ocr tap Sign in", "net", "net capture com.a off",
        "net log --app com.a", "net mock-add https://a/* --fail dns", "app-cache install a.app", "compare a.png --threshold 10",
        "env --location 37.5,-127 --grant photos=com.a --grant camera=com.a --restart", "fidelity", "pointer scroll --dy -100",
        "trackpad OFF", "biometric nomatch", "biometric MATCH --kind Touch", "vision camera", "vision camera set 0 0 1",
        "vision zoom 0.5 0.5 2 45", "record a.mov --codec h264", "monkey --app com.a", "selftest", "example a.json",
        "export-xctest a.json", "screenshot a.jpg", "screenshot --out a.png --dual --settle 2"
    ])
    func commands(_ line: String) throws {
        _ = try catalog.command(line.split(separator: " ").map(String.init), on: .command, files: .examples)
    }

    /// `scripts/check-dispatch.py` looks here for the commands that left the code of `gesturectl`.
    @Test func commandsAreThoseOfTheList() throws {
        let file = OldCall.file.deletingLastPathComponent().appendingPathComponent("3b-commands.txt")
        let listed = try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map(String.init)
        let commands = SimulatorCatalog.simulatorEntries.flatMap { entry in
            entry.commands.filter { $0.list == .command }.flatMap { use -> [String] in
                let path = use.words.joined(separator: " "), shape = entry.shape.limited(to: use.oldName(entry.tool))
                let isSwitch = shape.everything.contains { field in
                    field.command.contains { if case .onOff = $0 { true } else { false } }
                }
                return [path] + (isSwitch ? ["\(path) on", "\(path) off"] : [])
            }
        }
        #expect(commands.sorted() == listed)
    }

    @Test func helpOfTheCommandsIsComplete() {
        let help = catalog.commandHelp()
        for option in ["--spacing", "--easing", "--edge-raw", "--build-root", "--junit", "--if-changed", "--settle"] {
            #expect(help.contains(option), "\(option)")
        }
    }
}
