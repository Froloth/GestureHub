import Foundation
import GestureCore
@testable import SimulatorEngine
@testable import SimulatorTurbo
import Testing
@testable import GestureAutomationServer
@testable import HubCatalog

/// The rows of KNOWLEDGE.md with the test "result": the audited state comes from the fake device, and the answer says what
/// the decision of the row says. Each test has the id of its row.
@Suite(.watchdog) struct AuditResultTests {
    private func expect(_ call: AuditCall, _ parts: String..., without: [String] = [], at place: SourceLocation = #_sourceLocation) {
        #expect(!call.isError, "\(call.text)", sourceLocation: place)
        for part in parts { #expect(call.text.contains(part), "\(part) is not in \(call.text)", sourceLocation: place) }
        for part in without { #expect(!call.text.contains(part), "\(part) is in \(call.text)", sourceLocation: place) }
    }

    @Test("sim-H6 result") func landscape() throws {
        let tap = #"{"action":"tap","x":0.5,"y":0.5}"#
        for list in ["new", "simulator"] {
            let turned = try AuditCall(list, "gesture", tap, before: #"{"action":"orientation","orientation":"landscapeLeft"}"#,
                                       beforeTool: "input")
            expect(turned, "turned to landscapeLeft", "portrait screen")
            expect(try AuditCall(list, "gesture", tap), without: ["portrait"])
        }
    }

    @Test("sim-H13 result") func bothScreens() throws {
        let call = #"{"action":"screenshot","dual":true,"path":"$TMP/out/a.png","settle_seconds":0.2}"#
        expect(try AuditCall("new", "inspect", call, screens: 2), #""hinge_degrees":180"#, #""source":"last_command""#)
    }

    @Test("sim-H14 result") func profileWithoutPath() {
        let server = GestureMCPServer(hub: nil, owner: "audit", list: .new)
        let call = SimulatorCall(server: server, cancel: nil)
        func answer(_ path: String?) -> String {
            let report = SimulatorProfileReport(udid: "U", pid: 1, processName: "Demo", seconds: 1, totalSamples: 1, format: .speedscope,
                                                outputPath: path, hotSymbols: [], renderedOutput: "")
            return InspectAction.result(report, call).data?["note"] as? String ?? ""
        }
        #expect(answer(nil) == "No trace was kept. Give path to write one.")
        #expect(answer("/tmp/a.json").isEmpty)
    }

    @Test("sim-S6 result") func trackpad() throws {
        for (list, key) in [("new", "enabled"), ("simulator", "connected")] {
            for value in [true, false] {
                let call = #"{"action":"trackpad","\#(key)":\#(value)}"#
                let failed = try AuditCall(list, "input", call, isBroken: true)
                #expect(failed.isError && failed.text.contains("could not change"), "\(failed.text)")
                // `false` is what an empty device answers with, so the fake must know the value that was written.
                expect(try AuditCall(list, "input", call), "Trackpad \(value ? "on" : "off")")
            }
        }
        #expect(try AuditCall(command: "trackpad on", isBroken: true).isError)
    }

    @Test("sim-S14 result") func timeZone() throws {
        let call = #"{"action":"env","language":"ko-KR","timezone":"Asia/Seoul"}"#
        for list in ["new", "simulator"] {
            expect(try AuditCall(list, "app", call), "language", "timezone=Asia/Seoul")
            expect(try AuditCall(list, "app", call, isBroken: true), "language", without: ["timezone=Asia/Seoul"])
        }
        expect(try AuditCall("new", "app", call, isBroken: true), #""effect":"partial""#, "did not keep the time zone")
        expect(try AuditCall("new", "app", call), "Apps do not read the time zone from this setting")
    }

    /// Without a restart only the saved list changes, so no answer says that the recording has stopped.
    @Test("sim-F4 result") func captureOff() throws {
        let off = #"{"action":"net","op":"capture","bundle_id":"com.example.demo","enabled":false"#
        expect(try AuditCall("new", "app", off + "}"), "off from its next start", "goes on recording until it ends", "relaunch true")
        expect(try AuditCall("new", "app", off + #","relaunch":true}"#), "Started com.example.demo again without capture",
               without: ["goes on recording"])
        expect(try AuditCall("simulator", "app", off + "}"), "off from its next start", "goes on recording until it ends", "grant:true")
        expect(try AuditCall(command: "net capture com.example.demo off"), "다음 실행부터", "종료될 때까지 계속 기록합니다", "--relaunch",
               without: ["해제됨"])
        expect(try AuditCall(command: "net capture com.example.demo off --relaunch"), "재실행 완료", without: ["계속 기록합니다"])
    }

    @Test("sim-S16 result") func mockWithoutCapture() throws {
        let mock = #"{"action":"net","op":"mock_add","url":"/a","body":{"error":"down"},"latency_ms":20}"#
        let capture = #"{"action":"net","op":"capture","bundle_id":"com.example.demo","enabled":true,"relaunch":true}"#
        let note = "no effect yet"
        let alone = try AuditCall("new", "app", mock)
        expect(alone, note, #"{\"error\":\"down\"}"#)
        #expect(alone.effects.contains { $0.hasPrefix("file mocks.json") })
        expect(try AuditCall("new", "app", mock, before: capture), without: [note])
    }

    @Test("sim-S18 result") func graphics() throws {
        for (list, key) in [("new", "graphics"), ("simulator", "mode")] {
            for value in ["fast", "high"] {
                let call = #"{"action":"fidelity","\#(key)":"\#(value)"}"#
                expect(try AuditCall(list, "app", call), value)
                let failed = try AuditCall(list, "app", call, isBroken: true)
                #expect(failed.isError && failed.text.contains("could not change"), "\(failed.text)")
            }
        }
        #expect(try AuditCall(command: "fidelity fast", isBroken: true).isError)
    }

    @Test("sim-R7 result") func graphicsOverride() throws {
        func deletes(_ call: AuditCall) -> Int { call.effects.filter { $0.contains("defaults delete") }.count }
        let high = #"{"action":"fidelity","mode":"high"}"#
        let without = try AuditCall("simulator", "app", high)
        expect(without, "high")
        #expect(deletes(without) == 0 && without.effects.contains("run defaults export com.apple.iphonesimulator -"))
        #expect(!without.effects.contains { $0.contains("read com.apple.iphonesimulator") })
        let with = try AuditCall("simulator", "app", high, before: #"{"action":"fidelity","mode":"fast"}"#)
        expect(with, "high")
        #expect(deletes(with) == 1)
    }

    /// The fake device does not tell its orientation.
    @Test("sim-S23 result") func orientation() throws {
        let call = #"{"action":"orientation","orientation":"landscapeLeft"}"#
        for list in ["new", "simulator"] {
            expect(try AuditCall(list, "input", call), "Sent, not checked", without: ["verified"])
        }
        // A foldable gets its orientation through CoreSimulator, which the fake does not have. The read-back is the same.
        let session = OldCallSession(udid: "FOLD", family: "iPhone", screens: 2, folder: FileManager.default.temporaryDirectory)
        let device = DeviceController(session: session, developerDir: "", sink: session)
        device.gate.beforeStart = session.replace
        #expect(device.isFoldable && device.confirms(.landscapeLeft) == nil)
        expect(try AuditCall("legacy", "set_orientation", #"{"orientation":"landscapeLeft"}"#), "Sent, not checked")
    }

    @Test("sim-F3 result") func pointer() throws {
        for mode in ["at", "move", "remove"] {
            let call = try AuditCall("simulator", "input", #"{"action":"pointer","mode":"\#(mode)"}"#)
            expect(call, "Nothing was sent to the device")
            #expect(!call.effects.contains { $0.hasPrefix("touch") })
        }
        for mode in ["click", "down", "up", "scroll"] {
            let call = try AuditCall("simulator", "input", #"{"action":"pointer","mode":"\#(mode)"}"#)
            expect(call, "Sent as a touch")
            #expect(call.effects.contains { $0.hasPrefix("touch") })
        }
        expect(try AuditCall(command: "pointer move --dx 5"), "Nothing was sent to the device")
    }

    @Test("sim-F5 result") func hingeSource() throws {
        for (list, key, value) in [("new", "angle_degrees", 90.0), ("simulator", "value", 0.5)] {
            let fold = #"{"action":"control","control":"hinge","\#(key)":\#(value)}"#
            let note = "The angle was not read"
            expect(try AuditCall(list, "input", fold, screens: 2), #""source":"last_command""#, note, #""hinge_degrees":90"#)
            expect(try AuditCall(list, "input", #"{"action":"control","control":"hinge"}"#, screens: 2, before: fold),
                   #""source":"last_command""#)
            // Without a hinge and a command before there is no angle to tell.
            #expect(try AuditCall(list, "input", #"{"action":"control","control":"hinge"}"#).isError)
        }
    }

    @Test("sim-F6 text result") func sameCode() throws {
        let install = #"{"action":"app_cache","op":"install","path":"$TMP/Demo.app"}"#
        let diff = #"{"action":"app_cache","op":"diff","path":"$TMP/Demo.app"}"#
        for list in ["new", "simulator"] {
            expect(try AuditCall(list, "app", install, before: install), #""skipped":true"#, "Resources were not compared")
            expect(try AuditCall(list, "app", diff, before: install), "Resources were not compared")
            expect(try AuditCall(list, "app", install), #""skipped":false"#, without: ["Resources"])
        }
        let command = "app-cache install $TMP/Demo.app --if-changed"
        expect(try AuditCall(command: command, before: command), "리소스는 비교하지 않았습니다")
        expect(try AuditCall(command: "app-cache diff $TMP/Demo.app", before: command), "리소스는 비교하지 않았습니다", without: ["100%"])
    }

    // MARK: Texts

    @Test("sim-F7 text") func graphicsAreForAllDevices() throws {
        for list in ["new", "simulator"] {
            expect(try AuditCall(list, "app", #"{"action":"fidelity"}"#), "every simulator on this Mac")
        }
        expect(try AuditCall(command: "fidelity"), "모든 시뮬레이터")
        #expect(GestureMCPServer.catalog.help(tool: "app", action: "fidelity").contains("all simulators on this Mac"))
    }

    @Test("sim-F1 text") func commandOfEachEntry() {
        for entry in SimulatorCatalog.simulatorEntries where entry.kind == .action {
            let page = GestureMCPServer.catalog.help(tool: entry.tool, action: entry.action)
            #expect((entry.commands.isEmpty && entry.relatedCommand.isEmpty) == page.contains("MCP only"), "\(entry.name)")
        }
        #expect(!GestureMCPServer.newInstructions.contains("gesturectl"))
    }

    @Test("sim-F8 text") func noNeuralEngine() throws {
        let folder = OldCall.file.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for part in ["gesturectl", "GestureAutomationServer", "SimulatorTurbo"] {
            let sources = folder.appendingPathComponent("Sources/\(part)")
            let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
            for case let file as URL in files where file.pathExtension == "swift" {
                let text = try String(contentsOf: file, encoding: .utf8)
                for claim in ["Neural Engine", "100% 동일", "Instruments급"] { #expect(!text.contains(claim), "\(file.lastPathComponent)") }
            }
        }
    }

    @Test("sim-F9 text") func portraitScreen() throws {
        for list in [ToolList.new, .simulator, .legacy] {
            #expect(GestureMCPServer.instructions(on: list).contains(list == .legacy ? "세로 화면" : "of the portrait screen"))
        }
        for list in [ToolList.new, .simulator] {
            for name in list == .new ? ["gesture", "input"] : ["gesture"] {
                let tool = try #require(GestureMCPServer.tools(on: list).first { $0["name"] as? String == name })
                #expect(GestureMCPServer.compactJSON(tool).contains("portrait screen"), "\(list) \(name)")
            }
        }
    }

    @Test("sim-F3 text") func pointerText() {
        let help = GestureMCPServer.catalog.help(tool: "input", action: "pointer", on: .simulator) + SimulatorCommandLine.help(for: "pointer")
        #expect(help.contains("moves no pointer") && help.contains("Sends nothing") && !help.contains("simulates"))
    }

    @Test("sim-H25 find") func everyOptionIsInTheHelp() {
        let help = SimulatorCommandLine.help()
        for option in ["--spacing", "--easing", "--edge-raw", "--build-root", "--ocr", "--artifacts", "--scroll", "--exact", "--dual"] {
            #expect(help.contains(option), "\(option)")
        }
        #expect(SimulatorCommandLine.help(for: "tap").hasPrefix("gesturectl tap ") && !SimulatorCommandLine.help(for: "tap").contains("swipe"))
    }
}
