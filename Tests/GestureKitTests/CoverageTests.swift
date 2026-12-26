import Foundation
import GestureCore
import SimulatorEngine
import Testing
@testable import GestureAutomationServer
@testable import HubCatalog

/// What the entries declare, the handlers use: a parameter that no handler reads, or an error that none gives, would be
/// a promise that the program does not keep.
@Suite(.watchdog) struct CoverageTests {
    private static let everyCondition = #""target":{"label":"a","identifier":"b","value":"c","role":"d","text":"e","index":1,"exact":true}"#
    private static let everyOption = "--label a --identifier b --value c --role d --text e --index 1 --exact"

    /// Calls beside the examples, the recorded ones and those of `ParameterChange`, for parameters that a fake device cannot show.
    private static let more: [(String, String, String)] = ["new", "simulator"].flatMap { list in
        [
            (list, "gesture", #"{"action":"tap",\#(everyCondition),"describe":true}"#),
            (list, "inspect", #"{"action":"wait",\#(everyCondition),"seconds":0}"#),
            (list, "inspect", #"{"action":"ax_action",\#(everyCondition),"ax":"press","describe":true}"#),
            (list, "inspect", #"{"action":"ps","sort":"rss","filter":"Demo"}"#),
            (list, "inspect", #"{"action":"screenshot","guides":true,"grid_step":50}"#),
            (list, "inspect", #"{"action":"screenshot","quality":0.5}"#),
            (list, "inspect", #"{"action":"logs","bundle_id":"com.example.demo","seconds":0.5}"#),
            (list, "app", #"{"action":"sensor_replay","bundle_id":"com.example.demo","timeline":"$TMP/run.json"}"#)
        ]
    } + [
        ("new", "inspect", #"{"action":"profile","process":"Demo","seconds":1,"format":"text","path":"$TMP/out/p.txt"}"#),
        ("simulator", "inspect", #"{"action":"profile","bundle_id":"Demo","seconds":1,"format":"text","path":"$TMP/out/p.txt"}"#),
        ("simulator", "inspect", #"{"action":"audit"}"#),
        ("simulator", "app", #"{"action":"env","mode":"dark","enabled":false}"#),
        ("legacy", "device_control", #"{"control":"side_button","hold":0.1}"#),
        ("legacy", "device_control", #"{"control":"action_button","hold":0.1}"#),
        ("new", "gesture", #"{"action":"tap","x":0.5,"y":0.5,"fingers":2,"taps":2,"seconds":0.1,"describe":true}"#),
        ("new", "gesture", #"{"action":"drag","x":0.2,"y":0.3,"x2":0.8,"y2":0.4,"seconds":0.1,"fingers":2}"#),
        ("new", "gesture", #"{"action":"swipe","direction":"up","distance":0.3,"fingers":2}"#),
        ("new", "gesture", #"{"action":"vision_tap","x":0.5,"y":0.5,"seconds":0.1}"#),
        ("new", "input", #"{"action":"button","button":"home","hold":0.1}"#),
        ("new", "input", #"{"action":"control","control":"action_button","hold":0.1}"#),
        ("new", "input", #"{"action":"control","control":"crown_press","hold":0.1}"#),
        ("new", "inspect", #"{"action":"screenshot","format":"png","max_size":100}"#),
        ("new", "inspect", #"{"action":"describe","ocr":true}"#),
        ("new", "inspect", #"{"action":"logs","bundle_id":"com.example.demo","seconds":0.5,"filter":"a","debug":true}"#),
        ("new", "inspect", #"{"action":"compare","baseline_path":"$TMP/near.png","tolerance":0.1}"#),
        ("new", "app", #"{"action":"net","op":"log","bundle_id":"com.example.demo"}"#)
    ] + [
        "ax tap \(everyOption) --timeout 0", "ax wait \(everyOption) --timeout 0", "ax action press \(everyOption)", "ps --sort rss --filter Demo",
        "profile Demo --secs 1 --format text --out $TMP/out/p.txt", "logs com.example.demo --seconds 0.5 --filter a --debug",
        "console com.example.demo --seconds 0.5 --filter a", "ocr tap Continue --exact", "ax --full --ocr", "ax describe --ocr",
        "sensor-replay com.example.demo $TMP/run.json", "app launch com.example.demo --scheme Demo --build-root $TMP --reinstall",
        "record $TMP/out/a.mov --seconds 0.5 --codec h264 --display 1", "monkey --app com.example.demo --count 1 --seed 1 --out $TMP/out/m.json",
        "selftest --only nothing", "keyboard language ko", "keyboard add ja_JP-Romaji", "keyboard hardware off", "trackpad off",
        "button home --hold 0.1", "biometric match --kind touch", "type 가 --keys", "orientation portrait", "crown 2", "crown-press --hold 0.1",
        "side-button --hold 0.1", "action-button --hold 0.1", "remote select", "tap 0.5 0.5 --fingers 1 --taps 1", "app install $TMP/Demo.app",
        "vision tap 0.5 0.5 --hold 0.1", "vision drag 0.5 0.5 0.6 0.6 --scroll --duration 0.1", "vision zoom 0.5 0.5 2 30 --duration 0.1",
        "vision camera move 0 0 0.5", "vision camera turn 10 10", "vision camera orbit 10 10 --distance 2", "pointer at --nx 0.5 --ny 0.5",
        "pointer move --dx 1 --dy 1", "pointer down --nx 0.5 --ny 0.5", "pointer scroll --dx 1 --dy 1", "screenshot $TMP/out/a.png --dual --settle 0.3",
        "compare $TMP/near.png --tolerance 0.1 --threshold 5 --diff $TMP/out/d.png --record-missing", "net log --app com.a --filter /a",
        "net capture com.a off --relaunch", "net mock-add /a --status 503 --body {} --latency 1", "net mock-add /a --fail dns",
        "app-cache install $TMP/Demo.app --if-changed", "env --appearance dark --language ko --locale ko_KR --timezone Asia/Seoul --keychain-reset --restart",
        "swipe up --at 0.5 0.5 --distance 0.3", "edge top --at 0.3 --distance 0.3", "drag 0 0 1 1 --hold 0.1 --duration 0.1",
        "pinch 0.5 0.5 --from 0.1 --to 0.2 --fingers 2", "rotate 0.5 0.5 --degrees 30 --fingers 2", "benchmark --samples 1 --freeze-test",
        "ui appearance dark", "ui content-size large", "ui contrast on", "photos $TMP/a.png", "fidelity fast"
    ].map { ("gesturectl", "gesturectl", $0.replacingOccurrences(of: " ", with: "\n")) }

    /// A handler reads these after a step that no fake device can do.
    private static let unreachable: [String: Set<String>] = [
        "inspect ax_action": ["describe"], // The action needs an element. The reader is the one of all other actions.
        "app sensor_replay": ["device"] // A physical device. SimulatorCommandLine.runOnFiles reads it.
    ]

    private static let names = ["new": ToolList.new, "simulator": .simulator, "legacy": .legacy, "gesturectl": .command]

    private static func calls(_ list: String) -> [OldCall] {
        let catalog = SimulatorCatalog.fixtureCatalog
        func call(_ tool: String, _ arguments: String) -> OldCall {
            // The files of an example go to the folder of the test. Nothing appears on the fake device, so no call waits for it.
            let text = [("/tmp/demo.json", "$TMP/demo.json"), ("/tmp/run.json", "$TMP/run.json"), ("/tmp/", "$TMP/out/"), (#""seconds":20"#, #""seconds":0"#), ("--timeout\n20", "--timeout\n0")]
                .reduce(arguments) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
            var call = OldCall(id: arguments, list: list, tool: tool, arguments: text)
            call.screens = arguments.contains("hinge") || arguments.contains("dual") ? 2 : 1
            call.family = arguments.contains("vision") ? "Apple Vision" : "iPhone"
            call.state = arguments.contains("vision") || arguments.contains("app_cache") || arguments.contains("app-cache")
            return call
        }
        let own = more.filter { $0.0 == list }.map { call($0.1, $0.2) }
            + ParameterChange.all.flatMap { [$0.before, $0.after] }.filter { $0.list == list }
        switch list {
        case "new":
            return own + catalog.entries.filter { $0.kind == .action }.flatMap { entry in
                let more = entry.paths(on: .new).contains("describe") ? entry.examples.prefix(1).filter { !$0.contains(#""describe""#) } : []
                return (entry.examples + more.map { String($0.dropLast()) + #","describe":true}"# }).map { call(entry.tool, $0) }
            }
        case "gesturectl":
            let uses = catalog.entries.flatMap(\.commands).filter { $0.list == .command }
            return own + uses.map { use in
                // Without a file, `monkey` writes its report into the current folder.
                let more = use.words == ["monkey"] && !use.example.contains("--out") ? ["--out", "/tmp/monkey.json"] : []
                return call("gesturectl", (use.words + use.example + more).joined(separator: "\n"))
            }
        default: return own + OldCall.all.filter { $0.list == list && !OldCall.refused.contains($0.id) }
        }
    }

    /// Some calls write a state file, so the test needs a state folder of its own. `scripts/check.sh` sets it.
    @Test(.enabled(if: OldCallTests.environment["GESTUREHUB_STATE_DIR"] != nil), arguments: ["new", "simulator", "legacy", "gesturectl"])
    func everyParameterIsRead(_ name: String) throws {
        let list = try #require(Self.names[name]), catalog = SimulatorCatalog.fixtureCatalog
        let calls = Self.calls(name), lock = NSLock()
        nonisolated(unsafe) var coverage: [String: Coverage] = [:]
        nonisolated(unsafe) var failures: [String] = []
        // Four at a time: most of the time of a call is a gesture that waits.
        DispatchQueue.concurrentPerform(iterations: 4) { lane in
            for index in stride(from: lane, to: calls.count, by: 4) {
                func note(_ error: any Error) { lock.withLock { failures.append("\(calls[index].arguments): \(error.localizedDescription)") } }
                var run = OldCallRun(calls[index])
                run.observe = { entry, arguments in
                    do {
                        try lock.withLock { try coverage[entry.name, default: Coverage(entry, on: list)].add(arguments) }
                    } catch {
                        note(error)
                    }
                }
                // Some calls fail on the fake device. Their arguments were read before.
                do { _ = try run.recorded() } catch { note(error) }
            }
        }
        #expect(failures == [])
        let entries = list == .command ? catalog.entries.filter { !$0.commands.isEmpty } : catalog.served(on: list).map(\.0)
        for entry in entries where entry.runs {
            let unread = (coverage[entry.name] ?? Coverage(entry, on: list)).unread
            #expect(Set(unread).subtracting(Self.unreachable[entry.name] ?? []) == [], "\(entry.name)")
        }
    }

    /// Both declared errors, each from the state that it names.
    @Test func everyDeclaredErrorIsGiven() throws {
        let declared = SimulatorCatalog.fixtureCatalog.entries.flatMap { entry in entry.errors.map { "\(entry.name) \($0.code)" } }
        #expect(declared.sorted() == ["inspect compare no_baseline", "inspect wait timeout"])
        let compare = try AuditCall("new", "inspect", #"{"action":"compare","baseline_path":"$TMP/none.png"}"#)
        #expect(compare.isError && compare.text.contains("no_baseline"), "\(compare.text)")
        // The fake device has no tree of elements. FreezeRepairTests has the call that keeps the reason of that.
        let call = SimulatorCall(server: GestureMCPServer(hub: nil, owner: "test", heartbeat: false), cancel: nil)
        #expect(throws: GestureHubError.self) {
            do { _ = try InspectAction.wait.waited(call) { throw SimulatorAXWaitFailure(message: "none", unread: nil) } } catch {
                #expect(error.localizedDescription.hasPrefix("timeout: none"), "\(error)")
                throw error
            }
        }
    }
}

extension SimulatorCatalog {
    /// The original four tools use a controller fake. The device tests use an isolated inventory and registry.
    static let fixtureCatalog = Catalog(simulatorEntries, appVersion: "test", summaries: summaries, common: [.command: commonOptions])
}
