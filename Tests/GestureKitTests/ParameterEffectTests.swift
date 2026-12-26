import Foundation
import Testing
@testable import GestureAutomationServer
@testable import HubCatalog

/// Two calls that differ in one value. What reaches the device or the files must differ too: a parameter that a handler reads
/// and then forgets, or only repeats in its answer, is found here.
struct ParameterChange: Sendable, CustomTestStringConvertible {
    let before: OldCall
    let after: OldCall

    var testDescription: String { "\(before.list): \(before.arguments) and \(after.arguments)" }

    /// `changes` are keys that replace those of `base`. `family` and `screens` describe the device, `first` is an earlier call.
    private static func mcp(_ tool: String, _ base: String, _ changes: [String], on list: String = "new", family: String? = nil,
                            screens: Int = 1, seconds: Double? = nil, first: String? = nil, state: Bool = false) -> [Self] {
        func object(_ text: String) -> [String: Any] {
            (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] ?? [:]
        }
        func call(_ arguments: [String: Any]) -> OldCall {
            var call = OldCall(id: tool, list: list, tool: tool, arguments: OldCallRun.json(arguments))
            (call.family, call.screens, call.before, call.state) = (family, screens, first, state)
            return call
        }
        return changes.map { change in
            var after = call(object(base).merging(object(change)) { $1 })
            after.seconds = seconds
            return Self(before: call(object(base)), after: after)
        }
    }

    /// Commands, with one space between two words.
    private static func command(_ base: String, _ changes: [String], family: String? = nil, screens: Int = 1, seconds: Double? = nil,
                                first: String? = nil, state: Bool = false) -> [Self] {
        func call(_ line: String) -> OldCall {
            var call = OldCall(id: line, list: "gesturectl", tool: "gesturectl", arguments: lines(line))
            (call.family, call.screens, call.before, call.state) = (family, screens, first.map(lines), state)
            return call
        }
        return changes.map { change in
            var after = call(change)
            after.seconds = seconds
            return Self(before: call(base), after: after)
        }
    }

    private static func lines(_ words: String) -> String { words.replacingOccurrences(of: " ", with: "\n") }

    private static let vision = "Apple Vision"

    private static let gestures: [Self] =
        mcp("gesture", #"{"action":"tap","x":0.25,"y":0.75}"#, [#"{"x":0.4}"#, #"{"y":0.4}"#])
        + mcp("gesture", #"{"action":"long_press","x":0.25,"y":0.75,"seconds":0.1}"#,
              [#"{"x":0.4}"#, #"{"y":0.4}"#, #"{"seconds":0.3}"#, #"{"fingers":2}"#])
        + mcp("gesture", #"{"action":"drag","x":0.2,"y":0.3,"x2":0.8,"y2":0.4,"seconds":0.1}"#,
              [#"{"x":0.3}"#, #"{"y":0.5}"#, #"{"x2":0.7}"#, #"{"y2":0.6}"#, #"{"hold_before_move":0.3}"#])
        + mcp("gesture", #"{"action":"swipe","direction":"up","x":0.5,"y":0.5}"#, [#"{"x":0.4}"#, #"{"y":0.4}"#])
        + mcp("gesture", #"{"action":"edge_swipe","edge":"top"}"#, [#"{"at":0.3}"#, #"{"distance":0.3}"#])
        + mcp("gesture", #"{"action":"pinch","x":0.5,"y":0.5,"from":0.1,"to":0.2}"#,
              [#"{"x":0.4}"#, #"{"y":0.4}"#, #"{"from":0.05}"#, #"{"to":0.25}"#, #"{"fingers":4}"#])
        + mcp("gesture", #"{"action":"rotate","x":0.5,"y":0.5,"degrees":45}"#,
              [#"{"x":0.4}"#, #"{"y":0.4}"#, #"{"degrees":-45}"#, #"{"fingers":3}"#])
        + mcp("gesture", #"{"action":"touch","phase":"began","points":[{"x":0.1,"y":0.2}]}"#,
              [#"{"points":[{"x":0.3,"y":0.2}]}"#, #"{"points":[{"x":0.1,"y":0.4}]}"#])

    private static let visionGestures: [Self] =
        mcp("gesture", #"{"action":"vision_tap","x":0.25,"y":0.75}"#, [#"{"x":0.4}"#, #"{"y":0.4}"#], family: vision, state: true)
        + mcp("gesture", #"{"action":"vision_drag","x":0.2,"y":0.3,"x2":0.8,"y2":0.4,"seconds":0.1}"#,
              [#"{"x":0.3}"#, #"{"y":0.5}"#, #"{"x2":0.7}"#, #"{"y2":0.6}"#], family: vision, state: true)
        + mcp("gesture", #"{"action":"vision_zoom","x":0.5,"y":0.5,"scale":2,"seconds":0.1}"#,
              [#"{"x":0.4}"#, #"{"y":0.4}"#, #"{"scale":0.5}"#, #"{"degrees":30}"#, #"{"seconds":0.3}"#], family: vision, state: true)
        + mcp("gesture", #"{"action":"vision_hover","x":0.25,"y":0.75}"#, [#"{"x":0.4}"#, #"{"y":0.4}"#], family: vision, state: true)
        + mcp("gesture", #"{"action":"vision_camera","op":"set","right_m":0,"up_m":0,"forward_m":0,"degrees":0,"pitch":0}"#,
              [#"{"right_m":1}"#, #"{"up_m":1}"#, #"{"forward_m":1}"#, #"{"degrees":20}"#, #"{"pitch":20}"#], family: vision, state: true)
        + mcp("gesture", #"{"action":"vision_camera","op":"move","right_m":0.1,"up_m":0.1,"forward_m":0.1}"#,
              [#"{"right_m":1}"#, #"{"up_m":1}"#, #"{"forward_m":1}"#], family: vision, state: true)
        + mcp("gesture", #"{"action":"vision_camera","op":"turn","degrees":10,"pitch":10}"#,
              [#"{"degrees":20}"#, #"{"pitch":20}"#], family: vision, state: true)
        + mcp("gesture", #"{"action":"vision_camera","op":"orbit","degrees":10,"pitch":10,"distance":2}"#,
              [#"{"degrees":20}"#, #"{"pitch":20}"#, #"{"distance":3}"#], family: vision, state: true)
        + mcp("gesture", #"{"action":"vision_camera"}"#, [#"{"describe":true}"#], family: vision, state: true)
        + command("vision camera set 0 0 0.5 20 0", [
            "vision camera set 1 0 0.5 20 0", "vision camera set 0 1 0.5 20 0", "vision camera set 0 0 1 20 0",
            "vision camera set 0 0 0.5 40 0", "vision camera set 0 0 0.5 20 10"
        ], family: vision, state: true)

    private static let inputs: [Self] =
        mcp("input", #"{"action":"type","text":"가"}"#, [#"{"method":"keys"}"#, #"{"text":"나"}"#])
        + mcp("input", #"{"action":"input_language","language":"ko"}"#, [#"{"language":"en"}"#])
        + mcp("input", #"{"action":"add_keyboard","keyboard":"ja_JP-Romaji"}"#, [#"{"keyboard":"fr_FR"}"#])
        + mcp("input", #"{"action":"control","control":"hinge","angle_degrees":45}"#, [#"{"angle_degrees":90}"#], screens: 2)
        + mcp("input", #"{"action":"control","control":"hinge","posture":"book"}"#, [#"{"posture":"open"}"#], screens: 2)
        + command("hinge 45deg --duration 0.1", ["hinge 90deg --duration 0.1"], screens: 2)
        + command("hinge 45deg --duration 0.1", ["hinge 45deg --duration 1"], screens: 2, seconds: 1)
        + mcp("input", #"{"action":"biometric","event":"match","sensor":"face"}"#,
              [#"{"event":"nomatch"}"#, #"{"sensor":"touch"}"#, #"{"describe":true}"#])
        + command("biometric match --kind face", ["biometric match --kind touch"])
        + mcp("input", #"{"action":"control","control":"crown","steps":2}"#, [#"{"steps":3}"#], family: "Apple Watch")
        + mcp("input", #"{"action":"control","control":"crown_press"}"#, [#"{"describe":true}"#], family: "Apple Watch")
        + mcp("input", #"{"action":"hardware_keyboard","connected":true}"#, [#"{"connected":false}"#])
        + mcp("input", #"{"action":"trackpad","enabled":true}"#, [#"{"enabled":false}"#])
        + command("trackpad on", ["trackpad off"])
        + mcp("input", #"{"action":"pointer","mode":"at","x":0.2,"y":0.2}"#, [#"{"x":0.4}"#, #"{"y":0.4}"#], on: "simulator")
        + mcp("input", #"{"action":"pointer","mode":"move","dx":10,"dy":10}"#, [#"{"dx":50}"#, #"{"dy":50}"#], on: "simulator")
        + mcp("input", #"{"action":"pointer","mode":"click","x":0.2,"y":0.2}"#, [#"{"x":0.4}"#, #"{"y":0.4}"#], on: "simulator")
        + mcp("input", #"{"action":"pointer","mode":"down","x":0.2,"y":0.2}"#, [#"{"x":0.4}"#, #"{"y":0.4}"#], on: "simulator")
        + mcp("input", #"{"action":"pointer","mode":"scroll","dx":100,"dy":300}"#, [#"{"dx":50}"#, #"{"dy":100}"#], on: "simulator")
        + mcp("input", #"{"action":"pointer","mode":"remove"}"#, [#"{"describe":true}"#], on: "simulator")

    private static let pictures: [Self] =
        mcp("inspect", #"{"action":"screenshot","dual":true,"path":"$TMP/out/a.png","settle_seconds":0.3}"#,
            [#"{"path":"$TMP/out/b.png"}"#], screens: 2)
        + mcp("inspect", #"{"action":"screenshot","dual":true,"path":"$TMP/out/a.png","settle_seconds":0.3}"#,
              [#"{"settle_seconds":0.9}"#], screens: 2, seconds: 1.8)
        + command("screenshot $TMP/out/a.png --dual --settle 0.3", ["screenshot $TMP/out/a.png --dual --settle 0.9"], screens: 2, seconds: 1.8)
        + command("screenshot $TMP/out/a.png", ["screenshot $TMP/out/b.png", "screenshot $TMP/out/a.png --dual"], screens: 2)
        + mcp("inspect", #"{"action":"compare","baseline_path":"$TMP/out/a.png","record_baseline":true}"#,
              [#"{"baseline_path":"$TMP/out/b.png"}"#, #"{"record_baseline":false}"#])
        // The screen is 0xC0 and this picture 0xB0.
        + command("compare $TMP/near.png", ["compare $TMP/near.png --threshold 5", "compare $TMP/near.png --diff $TMP/out/d.png"])
        + mcp("inspect", #"{"action":"logs","bundle_id":"com.example.demo"}"#, [#"{"bundle_id":"com.other"}"#])
        + command("logs com.example.demo --seconds 0.5", ["console com.example.demo --seconds 0.5"])
        + mcp("inspect", #"{"action":"benchmark","samples":1}"#, [#"{"samples":2}"#])

    private static let apps: [Self] =
        ["launch", "terminate"].flatMap { action in
            mcp("app", #"{"action":"\#(action)","bundle_id":"com.example.demo"}"#, [#"{"bundle_id":"com.other"}"#])
        }
        + mcp("app", #"{"action":"install","path":"$TMP/Demo.app"}"#, [#"{"path":"$TMP/Other.app"}"#])
        + mcp("app", #"{"action":"open_url","url":"https://example.com/a"}"#, [#"{"url":"https://example.com/b"}"#])
        + mcp("app", #"{"action":"location","latitude":37.5,"longitude":127}"#, [#"{"latitude":38}"#, #"{"longitude":128}"#])
        + mcp("app", #"{"action":"push","bundle_id":"com.example.demo","payload":"{\"aps\":{\"alert\":\"Hi\"}}"}"#,
              [#"{"bundle_id":"com.other"}"#, #"{"payload":"{\"aps\":{\"alert\":\"No\"}}"}"#])
        + mcp("app", #"{"action":"privacy","bundle_id":"com.example.demo","service":"photos"}"#,
              [#"{"bundle_id":"com.other"}"#, #"{"service":"camera"}"#])
        + mcp("app", #"{"action":"ui_content_size","size":"large"}"#, [#"{"size":"extra-large"}"#])
        + mcp("app", #"{"action":"photos","paths":["$TMP/a.png"]}"#, [#"{"paths":["$TMP/b.png"]}"#])
        + mcp("app", #"{"action":"scenario","path":"$TMP/demo.json"}"#, [#"{"path":"$TMP/screen.json"}"#])
        + command("run $TMP/screen.json", ["run $TMP/screen.json --junit $TMP/out/r.xml", "run $TMP/screen.json --artifacts $TMP/out/a",
                                           "run $TMP/screen.json --all-devices"])
        + command("run $TMP/other.json", ["run $TMP/other.json --update-baselines"])
        + mcp("app", #"{"action":"net","op":"capture","bundle_id":"com.example.demo","enabled":true,"relaunch":true}"#,
              [#"{"bundle_id":"com.other"}"#, #"{"enabled":false}"#])
        + mcp("app", #"{"action":"net","op":"mock_add","url":"/a"}"#, [#"{"url":"/b"}"#, #"{"latency_ms":200}"#])
        + ["inspect", "diff", "install"].flatMap { operation in
            mcp("app", #"{"action":"app_cache","op":"\#(operation)","path":"$TMP/Demo.app"}"#, [#"{"path":"$TMP/Other.app"}"#], state: true)
        }
        + mcp("app", #"{"action":"app_cache","op":"install","path":"$TMP/Demo.app"}"#, [#"{"force":true}"#],
              first: #"{"action":"app_cache","op":"install","path":"$TMP/Demo.app"}"#, state: true)
        + command("app-cache install $TMP/Demo.app", ["app-cache install $TMP/Demo.app --if-changed"],
                  first: "app-cache install $TMP/Demo.app", state: true)

    private static let settings: [Self] =
        mcp("app", #"{"action":"ui_contrast","enabled":true}"#, [#"{"enabled":false}"#]) +
        mcp("app", #"{"action":"env","language":"ko-KR"}"#, [
            #"{"language":"en-US"}"#, #"{"appearance":"dark"}"#, #"{"locale":"ko_KR"}"#, #"{"timezone":"Asia/Seoul"}"#,
            #"{"reset_keychain":true}"#, #"{"reboot":true}"#
        ])
        + mcp("app", #"{"action":"env","latitude":37.5,"longitude":127}"#, [#"{"latitude":38}"#, #"{"longitude":128}"#], on: "simulator")
        + mcp("app", #"{"action":"env","service":"photos","bundle_id":"com.example.demo"}"#,
              [#"{"service":"camera"}"#, #"{"bundle_id":"com.other"}"#], on: "simulator")
        + command("env --location 37.5,127", ["env --location 38,127", "env --location 37.5,128"])
        + command("env --grant photos=com.a", ["env --grant camera=com.a", "env --grant photos=com.b"])

    /// What only the commands take.
    private static let commands: [Self] =
        command("tap 0.5 0.5 --fingers 2 --spacing 0.05", ["tap 0.5 0.5 --fingers 2 --spacing 0.2"])
        + command("ax tap --label Missing", ["ax tap --label Missing --timeout 0.25"], seconds: 0.25)
        + command("longpress 0.5 0.5 --duration 0.1 --fingers 2 --spacing 0.05", ["longpress 0.5 0.5 --duration 0.1 --fingers 2 --spacing 0.2"])
        + command("drag 0.2 0.3 0.8 0.4 --duration 0.1 --fingers 2 --spacing 0.05 --easing linear", [
            "drag 0.2 0.3 0.8 0.4 --duration 0.1 --fingers 2 --spacing 0.2 --easing linear",
            "drag 0.2 0.3 0.8 0.4 --duration 0.1 --fingers 2 --spacing 0.05 --easing easeIn"
        ])
        + command("swipe up --duration 0.1 --fingers 2 --spacing 0.05 --easing linear", [
            "swipe up --duration 0.3 --fingers 2 --spacing 0.05 --easing linear",
            "swipe up --duration 0.1 --fingers 2 --spacing 0.2 --easing linear",
            "swipe up --duration 0.1 --fingers 2 --spacing 0.05 --easing easeIn"
        ])
        + ["edge top", "pinch 0.5 0.5", "rotate 0.5 0.5"].flatMap { words in
            command("\(words) --duration 0.1 --easing linear",
                    ["\(words) --duration 0.3 --easing linear", "\(words) --duration 0.1 --easing easeIn"])
        }
        + command("rotate 0.5 0.5 --radius 0.1", ["rotate 0.5 0.5 --radius 0.2"])
        + command("touch began 0.1,0.2 --edge-raw 1", ["touch began 0.1,0.2 --edge-raw 2"])
        + command("hid 12 48 --hold 0.1", ["hid 7 48 --hold 0.1", "hid 12 49 --hold 0.1"])
        + command("hid 12 48 --hold 0.1", ["hid 12 48 --hold 0.5"], seconds: 0.5)
        + command("keyboard remove ko_KR", ["keyboard remove emoji"])
        + command("example $TMP/out/a.json", ["example $TMP/out/b.json"])
        + command("export-xctest $TMP/demo.json", [
            "export-xctest $TMP/screen.json", "export-xctest $TMP/demo.json --bundle com.a", "export-xctest $TMP/demo.json --out $TMP/out/a.swift"
        ])

    static let all = gestures + visionGestures + inputs + pictures + apps + settings + commands

    /// What only the caller sees, so that the answers of two calls must differ. `describe` is one of every action.
    static let onlyOutput: Set<String> = [
        "describe", "inspect describe full", "inspect describe ocr", "inspect screenshot format", "inspect screenshot max_size",
        "inspect logs filter", "inspect compare tolerance", "inspect compare threshold", "app net log.bundle_id", "app net log.filter",
        "app app_cache inspect.path", "app app_cache diff.path", "gesturectl export-xctest scenario", "gesturectl export-xctest bundle_id"
    ]

    /// Without the value the call is refused, which is what it is for.
    static let refusals: Set<String> = ["inspect compare record_baseline"]

    /// Values that no fake device can show, each with what checks it instead. A name before a colon is the only list for
    /// which it counts.
    static let unproved = [
        "token": "the lease gate: ConnectionOwnershipTests, CommandLeaseTests",
        "gesture tap target": elements, "inspect wait target": elements, "inspect ax_action target": elements,
        "inspect wait seconds": elements, "inspect ax_action ax": elements, "inspect ax_action describe": elements,
        "inspect screenshot guides": elements, "inspect screenshot grid_step": elements,
        "inspect screenshot quality": "the fake screen has one color, so every quality gives the same picture",
        "inspect logs seconds": "the fake program ends at once",
        "gesturectl: inspect describe full": elements, "gesturectl: inspect describe ocr": elements,
        "new: inspect screenshot dual": together, "simulator: inspect screenshot dual": together,
        "inspect benchmark samples": "each sample is a picture of the screen, which changes nothing",
        "inspect ps": processes, "inspect profile": processes, "inspect benchmark freeze_test": processes,
        "simulator: app env reset_keychain": "true is refused there: AuditRefusalTests, sim-H2",
        "app env grant": "only true is taken, which is also what the call without it does",
        "app sensor_replay": "the folder of the app comes from a booted simulator: WebInspectorSensorReplayTests",
        "gesturectl ocr tap": "the fake screen has no text",
        "gesturectl app launch": outside, "gesturectl record": outside, "gesturectl monkey": outside, "gesturectl selftest": outside
    ]
    private static let elements = "the elements come from a booted simulator: SimulatorAccessibilityTests"
    private static let processes = "the processes come from a booted simulator"
    private static let together = "dual and path go only together: AuditResultTests, sim-H13"
    private static let outside = "simctl runs outside the controller, so the fake does not see it"

    /// `key`: an entry, or a parameter of it, or a parameter that every entry has.
    static func covers(_ key: String, _ path: String, on list: String) -> Bool {
        let parts = key.components(separatedBy: ": ")
        guard parts.count == 1 || parts[0] == list, let name = parts.last else { return false }
        return path == name || [" ", "."].contains { path.hasPrefix(name + $0) } || !name.contains(" ") && path.hasSuffix(" " + name)
    }
}

/// The entry and the values of a call.
struct ReadCall {
    let entry: Entry
    let arguments: Arguments
    private(set) var all: [String: String] = [:]
    private let selected: String
    /// The parameters of the selected variant.
    private let own: Set<String>

    static let lists = ["legacy": ToolList.legacy, "simulator": .simulator, "new": .new, "gesturectl": .command]
    private static let catalog = SimulatorCatalog.fixtureCatalog

    init(_ call: OldCall) throws {
        if call.list == "gesturectl" {
            let words = call.arguments.split(separator: "\n").map(String.init)
            let found = try Self.catalog.command(words, on: .command, files: .examples)
            (entry, arguments) = (found.entry, found.arguments)
        } else {
            let list = try #require(Self.lists[call.list])
            var input = try #require(JSONSerialization.jsonObject(with: Data(call.arguments.utf8)) as? [String: Any])
            input["token"] = "T"
            let (found, name) = try Self.catalog.resolve(call.tool, input["action"], on: list)
            entry = found
            arguments = try Self.catalog.arguments(input, for: found, as: name, on: list, files: .examples)
        }
        let shape = entry.shape
        let values = arguments.values, name = shape.selector.flatMap { values[$0.name] as? String } ?? ""
        selected = name
        own = Set(shape.variants.first { $0.value.name == name }?.fields.map(\.name) ?? [])
        for (key, value) in values where key != "token" {
            add(value, own.contains(key) ? "\(selected).\(key)" : key)
        }
    }

    private mutating func add(_ value: Any, _ path: String) {
        if let object = value as? Arguments {
            for (key, value) in object.values { add(value, "\(path).\(key)") }
        } else if let objects = value as? [Arguments] {
            for (key, value) in objects.flatMap(\.values) { all["\(path).\(key)", default: ""] += OldCallRun.json(value) + " " }
        } else {
            all[path] = OldCallRun.json(value)
        }
    }

    /// The paths of what the caller gave, without the defaults.
    var sent: Set<String> {
        func paths(_ arguments: Arguments, _ prefix: String) -> [String] {
            arguments.sent.flatMap { key -> [String] in
                let path = prefix + (prefix.isEmpty && own.contains(key) ? "\(selected).\(key)" : key), value = arguments.values[key]
                let inner = (value as? Arguments).map { [$0] } ?? value as? [Arguments] ?? []
                return [path] + inner.flatMap { paths($0, path + ".") }
            }
        }
        return Set(paths(arguments, ""))
    }

    /// The only value that differs, after the name of the entry. Two variants have fields of their own, so there only the
    /// common ones count.
    func change(to other: Self) -> String? {
        guard entry.name == other.entry.name else { return nil }
        let isOther = selected != other.selected
        let paths = Set(all.keys).union(other.all.keys).filter { path in
            all[path] != other.all[path] && !(isOther && [selected, other.selected].contains { path.hasPrefix($0 + ".") })
        }
        return paths.count == 1 ? paths.first.map { "\(entry.name) \($0)" } : nil
    }

    // MARK: The same call on another list

    /// The words of the other list for this call. nil when it cannot say it.
    func words(on list: ToolList) -> (tool: String, arguments: String)? {
        if list != .command {
            let translation = Translation(catalog: Self.catalog, list: list)
            return entry.names(on: list).lazy.compactMap { translation.call(arguments, of: entry, as: $0) }.first
                .map { ($0.tool, $0.arguments) }
        }
        for use in entry.commands where use.list == .command {
            guard let words = command(use), let found = try? Self.catalog.command(words, on: .command, files: .examples),
                  found.entry.name == entry.name else { continue }
            func text(_ key: String, _ values: Arguments) -> String {
                let value = values.values[key] ?? "nothing"
                let plain = (value as? Arguments).map(\.json) ?? (value as? [Arguments]).map { $0.map(\.json) } ?? value
                return OldCallRun.json(plain)
            }
            let isSame = arguments.sent.subtracting(["token"]).allSatisfy { text($0, arguments) == text($0, found.arguments) }
            if isSame { return ("gesturectl", words.joined(separator: "\n")) }
        }
        return nil
    }

    private func command(_ use: CommandUse) -> [String]? {
        var operands: [String] = [], options: [String] = []
        func add(_ arguments: Arguments, _ shape: Shape) -> Bool {
            let selected = shape.selector.flatMap { arguments.values[$0.name] as? String }
            let own = shape.variants.first { $0.value.name == selected }?.fields ?? []
            let fields = [shape.selecting(on: .command)].compactMap(\.self) + shape.fields + own
            for field in fields where arguments.sent.contains(field.name) && field.name != "token" {
                guard let value = arguments.values[field.name] else { return false }
                if let preset = use.preset[field.name] {
                    guard preset.equals(value) else { return false }
                    continue
                }
                if let items = value as? [Arguments], let separator = field.separator {
                    let names = field.type.shapes.flatMap(\.fields).map(\.name)
                    operands += items.map { item in
                        names.compactMap { item.values[$0].map(OldCallRun.json) }.joined(separator: String(separator))
                    }
                    continue
                }
                guard let form = field.command.first, let shown = Shown(field, on: .command).value(value) else { return false }
                let word = shown as? String ?? (shown is Arguments ? "" : OldCallRun.json(shown))
                switch form {
                case .inside:
                    guard let object = value as? Arguments, let shape = field.type.shapes.first else { return false }
                    guard add(object, shape) else { return false }
                case .option(let name): options += [name, word]
                case let .part(name, index): options += index == 0 ? [name, word] : [word]
                case .flag:
                    for case let .flag(name, expected, _) in field.command where expected.equals(value) { options.append(name) }
                case .argument, .text: operands.append(word)
                case .onOff: operands.append(value as? Bool == true ? "on" : "off")
                case .rest: operands += value as? [String] ?? []
                }
            }
            return true
        }
        return add(arguments, entry.as(use).shape) ? use.words + operands + options : nil
    }
}

/// A call that ran on a fake device, or that was recorded there.
private struct DoneCall {
    let call: OldCall
    let read: ReadCall
    let effects: [String]
    let answer: [String]
    private let isRecorded: Bool
    private let isSlowEnough: Bool
    private var isError: Bool { answer.first?.hasPrefix("error") == true }

    /// Without `elapsed` it is a recorded call. `sameAsBefore` runs those and compares them.
    init(_ call: OldCall, _ read: ReadCall, done: OldCall, elapsed: Double? = nil) {
        (self.call, self.read, isRecorded) = (call, read, elapsed == nil)
        effects = done.effects ?? []
        answer = [done.result ?? "", done.answer ?? ""]
        isSlowEnough = call.seconds.map { elapsed ?? .infinity >= $0 } ?? true
    }

    init(running call: OldCall) throws {
        let (done, elapsed) = try OldCallRun(call).recorded()
        self.init(call, try ReadCall(call), done: done, elapsed: elapsed)
    }

    /// The device and the earlier call are the same, so only the values of the call itself can make a difference.
    var circumstances: [String] {
        [read.entry.name, call.family ?? "iPhone", "\(call.screens ?? 1)", call.before ?? "", "\(call.isBroken ?? false)", "\(isRecorded)"]
    }

    /// Whether the operation differs, not only what the caller is told about it. A time to hold shows only in the time of the call.
    func differs(from other: Self, in path: String) -> Bool {
        // No element appears on this device. Only the timed call should poll, and neither may send a touch.
        if path == "gesture tap timeout" {
            let (timed, immediate) = call.seconds == nil ? (other, self) : (self, other)
            guard let seconds = timed.call.seconds, immediate.call.seconds == nil else { return false }
            return timed.isError && immediate.isError && timed.isSlowEnough && timed.effects.isEmpty && immediate.effects.isEmpty
                && timed.answer[0].contains("appeared within \(seconds)s") && !immediate.answer[0].contains("appeared within")
        }
        if ParameterChange.refusals.contains(path) { return isError != other.isError }
        guard !isError, !other.isError else { return false }
        return effects != other.effects || call.seconds != other.call.seconds && isSlowEnough && other.isSlowEnough
    }

    func answers(otherThan other: Self) -> Bool { !isError && !other.isError && answer != other.answer }
}

@Suite(.watchdog) struct ParameterEffectTests {
    private static let catalog = SimulatorCatalog.fixtureCatalog
    private static let hasState = OldCallTests.environment["GESTUREHUB_STATE_DIR"] != nil

    /// Every call that is written down here or in the recording, in the words of each list that can say it.
    private static let calls: [String: [OldCall]] = {
        let written = ParameterChange.all.flatMap { [$0.before, $0.after] }
        let recorded = OldCall.all.filter { !OldCall.refused.contains($0.id) }
        var out = Dictionary(grouping: written, by: \.list)
        for call in written + recorded {
            guard let read = try? ReadCall(call) else { continue }
            for (name, list) in ReadCall.lists where name != call.list {
                guard let words = read.words(on: list) else { continue }
                var other = OldCall(id: call.id, list: name, tool: words.tool, arguments: words.arguments)
                (other.family, other.screens, other.seconds) = (call.family, call.screens, call.seconds)
                (other.isBroken, other.state) = (call.isBroken, call.state)
                if let before = call.before {
                    let first = OldCall(id: call.id, list: call.list, tool: call.beforeTool ?? call.tool, arguments: before)
                    guard let words = (try? ReadCall(first))?.words(on: list) else { continue }
                    (other.before, other.beforeTool) = (words.arguments, words.tool)
                }
                out[name, default: []].append(other)
            }
        }
        return out.mapValues { calls in
            var known: Set<String> = []
            return calls.filter { call in
                let device = "\(call.family ?? "") \(call.screens ?? 1) \(call.seconds ?? 0) \(call.isBroken ?? false)"
                return known.insert([call.tool, call.arguments, call.before ?? "", device].joined(separator: "|")).inserted
            }
        }
    }()

    private static func run(_ calls: [OldCall]) -> [DoneCall] {
        let lock = NSLock()
        nonisolated(unsafe) var done = [DoneCall?](repeating: nil, count: calls.count)
        // Most of the time of a call is a gesture that waits.
        DispatchQueue.concurrentPerform(iterations: 6) { lane in
            for index in stride(from: lane, to: calls.count, by: 6) {
                do {
                    let one = try DoneCall(running: calls[index])
                    lock.withLock { done[index] = one }
                } catch {
                    Issue.record("\(calls[index].arguments): \(error.localizedDescription)")
                }
            }
        }
        return done.compactMap(\.self)
    }

    /// The paths with two calls that differ only there and do something else, and those where the answer differs.
    private static func proofs(_ calls: [DoneCall]) -> (operation: Set<String>, answer: Set<String>) {
        var operation: Set<String> = [], answer: Set<String> = []
        for group in Dictionary(grouping: calls, by: \.circumstances).values {
            for (index, first) in group.enumerated() {
                for second in group[(index + 1)...] {
                    guard let path = first.read.change(to: second.read), !operation.contains(path) else { continue }
                    if first.differs(from: second, in: path) { operation.insert(path) }
                    if first.answers(otherThan: second) { answer.insert(path) }
                }
            }
        }
        return (operation, answer)
    }

    /// Each list has its own names, defaults and branches in the handlers, so a proof on one list is none for another.
    @Test(.enabled(if: !OldCallTests.records && hasState), arguments: ["new", "simulator", "legacy", "gesturectl"])
    func everyParameterChangesTheOperation(_ name: String) throws {
        let list = try #require(ReadCall.lists[name])
        let recorded = try OldCall.all.filter { $0.list == name && !OldCall.refused.contains($0.id) }
            .map { DoneCall($0, try ReadCall($0), done: $0) }
        let done = Self.run(Self.calls[name] ?? [])
        let (operation, answer) = Self.proofs(recorded + done)
        func isIn(_ proved: Set<String>, _ path: String) -> Bool { proved.contains { $0 == path || $0.hasPrefix(path + ".") } }
        let declared = SimulatorCatalog.simulatorEntries.filter(\.runs).flatMap { entry in entry.paths(on: list).map { "\(entry.name) \($0)" } }
        let open = declared.filter { !isIn(operation, $0) }
        let outputs = ParameterChange.onlyOutput, reasons = ParameterChange.unproved.keys
        let missing = open.filter { path in
            !(isIn(answer, path) && outputs.contains { ParameterChange.covers($0, path, on: name) })
                && !reasons.contains { ParameterChange.covers($0, path, on: name) }
        }
        #expect(missing.sorted() == [], "\(name)")
        let useless = (outputs.sorted() + reasons.sorted()).filter { key in
            let own = declared.filter { ParameterChange.covers(key, $0, on: name) }
            return !own.isEmpty && Set(own).isDisjoint(with: open)
        }
        #expect(useless == [], "\(name): the operation of these differs")
        // What differs on every run would prove anything.
        for change in ParameterChange.all where change.before.list == name {
            let again = try DoneCall(running: change.before)
            let first = done.first { $0.call.arguments == change.before.arguments && $0.circumstances == again.circumstances }
            #expect(first?.effects == again.effects && first?.answer == again.answer, "\(change.before.arguments)")
        }
    }

    /// The pairs that are written here change one value each, so that a wrong one does not pass unseen.
    @Test func everyPairChangesOneValue() throws {
        for change in ParameterChange.all {
            #expect(try ReadCall(change.before).change(to: ReadCall(change.after)) != nil, "\(change)")
        }
    }
}
