import Foundation
@testable import GestureAutomationServer
import GestureCore
import HubCatalog
import Testing

/// What a call did on a device that is not there: every touch, key, command and file, and the answer.
struct AuditCall {
    let text: String
    let effects: [String]
    var isError: Bool { text.hasPrefix("error\n") }

    /// `before`: an earlier call that is not part of the result, of the same tool or of `beforeTool`.
    init(_ list: String, _ tool: String, _ arguments: String, family: String = "iPhone", screens: Int = 1,
         before: String? = nil, beforeTool: String? = nil, isBroken: Bool = false) throws {
        var call = OldCall(id: "\(tool) \(arguments)", list: list, tool: tool, arguments: arguments)
        call.family = family
        call.screens = screens
        call.before = before
        call.beforeTool = beforeTool
        call.isBroken = isBroken
        call = try OldCallRun(call).recorded().call
        // The answer has the same text twice when nothing is structured.
        let (result, answer) = (call.result ?? "", call.answer ?? "")
        text = result.hasSuffix(answer) ? result : result + "\n" + answer
        effects = call.effects ?? []
    }

    /// A command of `gesturectl`.
    init(command words: String, family: String = "iPhone", screens: Int = 1, before: String? = nil, isBroken: Bool = false) throws {
        func lines(_ words: String) -> String { words.split(separator: " ").joined(separator: "\n") }
        try self.init("gesturectl", "gesturectl", lines(words), family: family, screens: screens, before: before.map(lines),
                      isBroken: isBroken)
    }
}

/// The rows of KNOWLEDGE.md with the test "error". Each test has the id of its row. The audited call gives an error that
/// names what is wrong and what is right, and nothing reached the device: no touch, no command, no file.
@Suite(.watchdog) struct AuditRefusalTests {
    fileprivate func refused(_ list: String, _ tool: String, _ arguments: String, _ parts: String..., family: String = "iPhone",
                         screens: Int = 1, at place: SourceLocation = #_sourceLocation) throws {
        check(try AuditCall(list, tool, arguments, family: family, screens: screens), parts, place)
    }

    fileprivate func refused(command words: String, _ parts: String..., at place: SourceLocation = #_sourceLocation) throws {
        check(try AuditCall(command: words), parts, place)
    }

    private func check(_ call: AuditCall, _ parts: [String], _ place: SourceLocation) {
        #expect(call.isError, "\(call.text)", sourceLocation: place)
        for part in parts { #expect(call.text.contains(part), "\(call.text)", sourceLocation: place) }
        #expect(call.effects == [], sourceLocation: place)
    }

    /// F9: a call that did touch the device fails the statement, whichever way it came in.
    @Test func refusedLooksAtTheDevice() throws {
        final class Found: @unchecked Sendable { var issues: [String] = [] }
        let found = Found()
        try withKnownIssue {
            try refused("new", "gesture", #"{"action":"tap","x":0.5,"y":0.5}"#)
        } matching: { found.issues.append("\($0)"); return true }
        #expect(found.issues.contains { $0.contains("call.effects == []") }, "\(found.issues)")
        found.issues = []
        try withKnownIssue {
            try refused(command: "tap 0.5 0.5")
        } matching: { found.issues.append("\($0)"); return true }
        #expect(found.issues.contains { $0.contains("call.effects == []") }, "\(found.issues)")
    }

    @Test("sim-S1 error") func unknownKey() throws {
        for list in ["new", "simulator"] {
            try refused(list, "gesture", #"{"action":"tap","x":0.5,"y":0.5,"finger":3}"#, "finger", "Nearest: fingers", "Valid: ")
        }
        try refused("legacy", "tap", #"{"x":0.5,"y":0.5,"finger":3}"#, "finger", "Nearest: fingers", "Valid: ")
    }

    @Test("sim-S2 error") func unknownOption() throws {
        try refused(command: "tap 0.5 0.5 --finger 3", "--finger", "--fingers")
        try refused(command: "longpress 0.5 0.5 --seconds 3", "--seconds", "--duration")
        try refused(command: "tap 0.5 0.5 0.7", "0.7")
    }

    @Test("sim-S3 error") func appearance() throws {
        try refused("new", "app", #"{"action":"ui_appearance","appearance":"Dark"}"#, "Dark", "light, dark")
        try refused("simulator", "app", #"{"action":"ui_appearance","mode":"night"}"#, "night", "light, dark")
        try refused("legacy", "set_appearance", #"{"mode":"Dark"}"#, "Dark", "light, dark")
        try refused(command: "ui appearance Dark", "Dark", "light, dark")
    }

    @Test("sim-S4 error") func contrast() throws {
        for list in ["new", "simulator"] {
            try refused(list, "app", #"{"action":"ui_contrast"}"#, "enabled")
            try refused(list, "app", #"{"action":"ui_contrast","on":true}"#, "on: ", "enabled")
        }
        try refused("legacy", "set_increase_contrast", "{}", "enabled")
        try refused("legacy", "set_increase_contrast", #"{"on":true}"#, "on: ", "enabled")
    }

    @Test("sim-S5 error") func biometric() throws {
        let events = "enroll, unenroll, match, nomatch"
        try refused("simulator", "input", #"{"action":"biometric","mode":"fail"}"#, "fail", events)
        try refused("simulator", "input", #"{"action":"biometric","mode":"no_match"}"#, "Nearest: nomatch", events)
        try refused("simulator", "input", #"{"action":"biometric","mode":"match","keyboard":"iris"}"#, "iris", "face, touch, optic")
        try refused("simulator", "input", #"{"action":"biometric","mode":"match","kind":"touch"}"#, "kind: ")
        try refused("new", "input", #"{"action":"biometric","event":"match"}"#, "sensor")
        try refused("new", "input", #"{"action":"biometric","event":"enroll","sensor":"face"}"#, "sensor", "about the device")
        try refused(command: "biometric fail", "fail", events)
        try refused(command: "biometric match --kind iris", "iris", "face, touch, optic")
    }

    @Test("sim-S6 error") func trackpadKey() throws {
        try refused("simulator", "input", #"{"action":"trackpad","enabled":false}"#, "enabled", "connected")
    }

    @Test("sim-S7 error") func pathOfAPicture() throws {
        for list in ["new", "simulator"] {
            try refused(list, "inspect", #"{"action":"screenshot","path":"$TMP/out/a.png"}"#, "path: needs dual = true", screens: 2)
            try refused(list, "inspect", #"{"action":"screenshot","dual":true}"#, "dual: needs path", screens: 2)
        }
    }

    @Test("sim-S8 error") func unknownValues() throws {
        for format in ["PNG", "webp"] {
            try refused("simulator", "inspect", #"{"action":"screenshot","format":"\#(format)"}"#, format, "jpeg, png")
            try refused("new", "inspect", #"{"action":"screenshot","format":"\#(format)"}"#, format, "jpeg, png")
        }
        try refused("simulator", "inspect", #"{"action":"profile","format":"perfetto"}"#, "perfetto", "speedscope")
        try refused("simulator", "inspect", #"{"action":"ps","sort":"memory"}"#, "memory", "rss")
        try refused("simulator", "input", #"{"action":"type","text":"a","mode":"paste"}"#, "paste", "auto, keys")
        try refused(command: "profile --format perfetto", "perfetto", "speedscope")
        try refused(command: "ps --sort memory", "memory", "rss")
    }

    @Test("sim-S9 error") func pixels() throws {
        for list in ["new", "simulator"] {
            try refused(list, "gesture", #"{"action":"tap","x":200,"y":400}"#, "200", "0 to 1", "not pixels")
        }
        try refused("legacy", "tap", #"{"x":0.5,"y":-0.1}"#, "y: ", "0 to 1", "not pixels")
        try refused(command: "tap 200 400", "200", "0 to 1", "not pixels")
        for corner in ["0", "1"] {
            let tap = try AuditCall("new", "gesture", #"{"action":"tap","x":\#(corner),"y":\#(corner)}"#)
            #expect(!tap.isError && !tap.effects.isEmpty)
        }
    }

    @Test("sim-S10 error") func keyOfAnotherAction() throws {
        try refused("simulator", "gesture", #"{"action":"swipe","direction":"up","seconds":2}"#, "seconds: ")
        try refused("simulator", "gesture", #"{"action":"pinch","x":0.5,"y":0.5,"from":0.1,"to":0.3,"seconds":2}"#, "seconds: ")
        try refused("simulator", "gesture", #"{"action":"rotate","x":0.5,"y":0.5,"degrees":90,"seconds":2}"#, "seconds: ")
        for key in ["distance", "x", "y"] {
            try refused("simulator", "gesture", #"{"action":"edge_swipe","edge":"top","\#(key)":0.5}"#, "\(key): ")
        }
        try refused("simulator", "input", #"{"action":"control","control":"camera_control","hold":1}"#, "hold: ")
        try refused("simulator", "input", #"{"action":"control","control":"remote","button":"select","hold":1}"#, "hold: ",
                    family: "Apple TV")
    }

    @Test("sim-S11 error") func targetAndPoint() throws {
        for extra in [#""fingers":2"#, #""taps":2"#, #""seconds":1"#, #""x":0.5,"y":0.5"#] {
            for list in ["new", "simulator"] {
                try refused(list, "gesture", #"{"action":"tap","target":{"label":"Continue"},\#(extra)}"#, "target")
            }
        }
    }

    @Test("sim-S12 error") func unknownElementAction() throws {
        let valid = "press, increment, decrement, escape"
        for list in ["new", "simulator"] {
            try refused(list, "inspect", #"{"action":"ax_action","target":{"label":"Continue"},"ax":"scroll_down"}"#, "scroll_down", valid)
        }
        try refused(command: "ax action --label Continue scroll_down", "scroll_down", valid)
    }

    @Test("sim-S13 error") func hinge() throws {
        let old = #"{"action":"control","control":"hinge","value":90}"#
        try refused("simulator", "input", old, "value: ", "90", "0 to 1", screens: 2)
        try refused("legacy", "device_control", #"{"control":"hinge","value":90}"#, "value: ", "0 to 1", screens: 2)
        try refused("simulator", "input", #"{"action":"control","control":"hinge","posture":"half"}"#, "half", "closed, book, open", screens: 2)
        try refused("new", "input", #"{"action":"control","control":"hinge","angle_degrees":181}"#, "181", "0 to 180", screens: 2)
        try refused(command: "hinge half", "half", "closed, book, open")
    }

    @Test("sim-S14 error") func environment() throws {
        let app = #"{"action":"env","mode":"dark","#
        try refused("simulator", "app", app + #""service":"photos","bundle_id":"a.b","grant":false}"#, "grant: ", "privacy")
        try refused("simulator", "app", app + #""latitude":37}"#, "latitude: needs longitude")
        try refused("simulator", "app", app + #""longitude":37}"#, "longitude: needs latitude")
        try refused("simulator", "app", app + #""service":"photos"}"#, "service: needs bundle_id")
        try refused("simulator", "app", #"{"action":"env","mode":"auto","language":"ko-KR"}"#, "auto", "light, dark")
    }

    @Test("sim-S15 error") func relaunch() throws {
        let call = #"{"action":"net","op":"capture","bundle_id":"com.example.demo","enabled":true,"relaunch":true}"#
        try refused("simulator", "app", call, "relaunch: ", "grant")
        let new = try AuditCall("new", "app", call)
        #expect(!new.isError && new.effects.contains { $0.contains("terminate") }, "\(new)")
    }

    @Test("sim-S16 error") func mocks() throws {
        for status in [99, 600] {
            for list in ["new", "simulator"] {
                try refused(list, "app", #"{"action":"net","op":"mock_add","url":"/a","status":\#(status)}"#, "\(status)", "100 to 599")
            }
        }
        for list in ["new", "simulator"] {
            let answer = #"{"action":"net","op":"mock_add","url":"/a","fail":"timeout","status":500}"#
            try refused(list, "app", answer, "status", "there is no answer")
        }
        let latency = #"{"action":"net","op":"mock_add","url":"/a","latency_ms":200}"#
        try refused("simulator", "app", latency, "latency_ms: ")
        try refused("simulator", "app", #"{"action":"net","op":"mock_add","url":"/a","payload":{"a":1}}"#, "payload: expected text")
    }

    @Test("sim-S17 error") func pointer() throws {
        for mode in ["scroll", "up", "move"] {
            try refused("simulator", "input", #"{"action":"pointer","mode":"\#(mode)","x":0.5,"y":0.5}"#, "x: ")
        }
    }

    @Test("sim-S19 error") func crown() throws {
        for value in ["0", "0.5"] {
            try refused("simulator", "input", #"{"action":"control","control":"crown","value":\#(value)}"#, "value: ", family: "Apple Watch")
            try refused("new", "input", #"{"action":"control","control":"crown","steps":\#(value)}"#, "steps: ", family: "Apple Watch")
        }
        try refused(command: "crown 0", "0")
    }

    @Test("sim-S20 error") func headWithoutValues() throws {
        for op in ["turn", "orbit"] {
            for list in ["new", "simulator"] {
                try refused(list, "gesture", #"{"action":"vision_camera","op":"\#(op)"}"#, "degrees", "pitch", family: "Apple Vision")
            }
        }
        try refused("simulator", "gesture", #"{"action":"vision_camera","op":"set","x":0,"y":0}"#, "z", family: "Apple Vision")
        try refused("new", "gesture", #"{"action":"vision_camera","op":"set","right_m":0,"up_m":0,"forward_m":1}"#, "degrees",
                    family: "Apple Vision")
    }

    @Test("sim-S21 error") func describeWhereItDoesNothing() throws {
        let calls = [
            #"{"action":"ui_appearance","mode":"dark","describe":true}"#, #"{"action":"install","path":"$TMP/Demo.app","describe":true}"#,
            #"{"action":"location","latitude":1,"longitude":2,"describe":true}"#
        ]
        for call in calls { try refused("simulator", "app", call, "describe: ") }
        for list in ["new", "simulator"] {
            try refused(list, "inspect", #"{"action":"screenshot","describe":true}"#, "describe: ")
            try refused(list, "inspect", #"{"action":"screenshot","grid_step":50}"#, "grid_step: needs guides = true")
        }
    }

    @Test("sim-S22 error") func onAndOff() throws {
        for word in ["true", "enable"] {
            try refused(command: "net capture com.example.demo \(word)", word, "on")
        }
    }

    // MARK: Found by the reviews

    @Test("sim-R1 error") func numbersOutOfRange() throws {
        for (keys, range) in [(#""fingers":0"#, "1 to 10"), (#""taps":50"#, "1 to 20"), (#""fingers":2.7"#, "whole number")] {
            try refused("simulator", "gesture", #"{"action":"tap","x":0.5,"y":0.5,\#(keys)}"#, range)
            try refused("legacy", "tap", #"{"x":0.5,"y":0.5,\#(keys)}"#, range)
        }
        try refused("simulator", "inspect", #"{"action":"wait","target":{"label":"a"},"seconds":200}"#, "seconds: ", "0 to 60")
        try refused("simulator", "inspect", #"{"action":"screenshot","max_size":20}"#, "max_size: ", "64 to 8192")
    }

    @Test("sim-R2 error") func wrongTypes() throws {
        for keys in [#""fingers":"two""#, #""describe":"maybe""#, #""describe":"""#] {
            let key = keys.split(separator: "\"")[0]
            try refused("simulator", "gesture", #"{"action":"tap","x":0.5,"y":0.5,\#(keys)}"#, "\(key): ")
        }
        let text = try AuditCall("simulator", "gesture", #"{"action":"tap","x":"0.5","y":0.5,"fingers":"2","describe":"yes"}"#)
        #expect(!text.isError)
    }

    @Test("sim-R3 error") func twoSpellings() throws {
        let call = #"{"action":"drag","x1":0.5,"y1":0.7,"x":0.1,"y":0.1,"x2":0.5,"y2":0.3}"#
        try refused("simulator", "gesture", call, "x1", "x")
    }

    @Test("sim-R4 error") func valuesWithoutEffect() throws {
        try refused("simulator", "inspect", #"{"action":"screenshot","format":"png","quality":0.5}"#, "quality", "format")
        for keys in [#""format":"png""#, #""max_size":100"#] {
            let call = #"{"action":"screenshot","dual":true,"path":"$TMP/out/a.png",\#(keys)}"#
            try refused("simulator", "inspect", call, "dual", screens: 2)
        }
        for keys in [#""status":500"#, #""payload":"a""#] {
            let call = #"{"action":"net","op":"mock_add","url":"/a","fail":"timeout",\#(keys)}"#
            try refused("simulator", "app", call, "fail", "there is no answer")
        }
    }

    @Test("sim-R5 error") func unknownKeyInAFile() throws {
        try refused("simulator", "app", #"{"action":"scenario","path":"$TMP/typo.json"}"#, "steps[0].pause", "pauseAfter")
        try refused("legacy", "run_scenario", #"{"path":"$TMP/typo.json"}"#, "steps[0].pause", "pauseAfter")
        try refused(command: "run $TMP/typo.json", "steps[0].pause", "pauseAfter")
    }

    @Test("sim-R6 error") func optionWithoutValue() throws {
        try refused(command: "tap 0.5 0.5 --fingers", "--fingers")
        try refused(command: "tap 0.5 0.5 --fingers --taps 2", "--fingers")
    }

    // MARK: Rows that also have another test

    @Test("sim-H24 error") func oldSpellings() throws {
        try refused("new", "gesture", #"{"action":"drag","x1":0.5,"y1":0.7,"x2":0.5,"y2":0.3}"#, "x1", "x")
        try refused("new", "inspect", #"{"action":"describe","tree":"full"}"#, "tree", "full")
        try refused("new", "inspect", #"{"action":"wait","target":{"label":"a"},"timeout":3}"#, "timeout", "seconds")
        let old = try AuditCall("simulator", "gesture", #"{"action":"drag","x1":0.5,"y1":0.7,"x2":0.5,"y2":0.3}"#)
        #expect(!old.isError)
    }

    @Test("sim-F4 error text") func captureThatCapturesNothing() throws {
        let call = #"{"action":"net","op":"capture","bundle_id":"com.example.demo","enabled":true}"#
        try refused("new", "app", call, "enabled: needs relaunch = true")
        let old = try AuditCall("simulator", "app", call)
        #expect(!old.isError && old.text.contains("grant"), "\(old.text)")
        let command = try AuditCall(command: "net capture com.example.demo on")
        #expect(command.text.contains("--relaunch") && !command.text.contains("예약"), "\(command.text)")
    }

    @Test("sim-F10 error") func malformedTarget() throws {
        for list in ["new", "simulator"] {
            let call = try AuditCall(list, "gesture", #"{"action":"tap","target":"Continue"}"#)
            check(call, ["target: expected object"], #_sourceLocation)
            #expect(!call.text.contains("x is required"))
            try refused(list, "gesture", #"{"action":"tap","target":{"lable":"Continue"}}"#, "target.lable", "Nearest: label", "identifier")
        }
    }

    @Test("sim-F11 error text") func describeOfTheKeyboard() throws {
        for list in ["new", "simulator"] {
            try refused(list, "input", #"{"action":"keyboard_status","describe":true}"#, "describe: ")
        }
    }

    @Test("sim-H2 same") func keychainOfTheOldList() throws {
        try refused("simulator", "app", #"{"action":"env","enabled":true}"#, "enabled: ", "gesturectl env --keychain-reset")
        let new = try AuditCall("new", "app", #"{"action":"env","reset_keychain":true}"#)
        #expect(!new.isError && new.effects.contains { $0.contains("keychain") }, "\(new)")
    }
}

/// The rows about the repairs of the engine.
extension AuditRefusalTests {
    @Test("sim-R8 error") func inputWithoutEnd() throws {
        for list in ["new", "simulator"] {
            let press = #"{"action":"long_press","x":0.5,"y":0.5,"seconds":3601}"#
            try refused(list, "gesture", press, "seconds: ", "3600")
        }
        try refused("legacy", "long_press", #"{"x":0.5,"y":0.5,"seconds":3601}"#, "seconds: ", "3600")
        try refused("legacy", "device_control", #"{"control":"crown","value":120001}"#, "value: ", "120000", family: "Apple Watch")
        try refused(command: "crown -120001", "120000")
        try refused(command: "hinge open --duration 3601", "3600")
        try refused(command: "net mock-add /a --latency 3600001", "3600000")
        try withScenario([ScenarioStep(.wait(SimulatorLimits.longestStep), pauseAfter: 1)]) { path in
            let most = "\(Int(SimulatorLimits.longestStep))"
            try refused("simulator", "app", #"{"action":"scenario","path":"\#(path)"}"#, most)
            try refused(command: "run \(path)", most)
        }
    }

    @Test("sim-R9 error") func waitForever() throws {
        try refused(command: "tap 0.5 0.5 --wait 3601", "--wait", "0 to 3600")
    }

    @Test("sim-R11 error") func emptySelection() throws {
        try refused(command: "selftest --only pinch", "--only", "pinch")
    }

    @Test("sim-R12 error") func seed() throws {
        for seed in ["-1", "1.5", "1e308", "18446744073709551616", "abc"] {
            try refused(command: "monkey --app com.example.demo --seed \(seed)", "--seed", "18446744073709551615")
        }
    }

    @Test("sim-R13 error") func captureNeedsIOS() throws {
        for family in ["Apple Watch", "Apple TV", "Apple Vision"] {
            let call = #"{"action":"net","op":"capture","bundle_id":"com.example.demo","enabled":true}"#
            try refused("simulator", "app", call, "iOS", family: family)
        }
    }

    @Test("sim-R14 error") func environmentWithoutAnything() throws {
        for list in ["new", "simulator"] {
            try refused(list, "app", #"{"action":"env","language":", ,"}"#, "language needs at least one language")
        }
    }

    @Test("sim-R17 error") func largeFile() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("large-\(UUID().uuidString).json")
        try Data().write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: UInt64(ScenarioFile.entry.byteLimit) + 1)
        try handle.close()
        try refused("simulator", "app", #"{"action":"scenario","path":"\#(file.path)"}"#, "path: ")
        try refused(command: "run \(file.path)", "\(ScenarioFile.entry.byteLimit)")
    }

    private func withScenario(_ steps: [ScenarioStep], _ body: (String) throws -> Void) throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("steps-\(UUID().uuidString).json")
        try Scenario(name: "Steps", steps: steps).save(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        try body(file.path)
    }
}
