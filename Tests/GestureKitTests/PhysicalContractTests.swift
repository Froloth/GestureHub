import CoreGraphics
import CoreText
import Foundation
import GestureCore
import HubCatalog
import ImageIO
import SimulatorCoordination
import SimulatorTurbo
import Testing
@testable import GestureAutomationServer
@testable import PhysicalDeviceKit

/// The contract of `docs/INTEGRATION.md`: programs read fields and codes, never sentences.
struct PhysicalContractTests {
    private let id = UUID()
    private var device: String { id.uuidString }
    private let app = "org.example.one"

    /// The fields of a result, or the code of its error.
    private func physical(_ server: GestureMCPServer, _ action: String, _ fields: [String: Any] = [:]) -> (data: [String: Any], code: String?) {
        let reply = connectionCall(server, fields.merging(["action": action]) { $1 }, tool: "physical")
        let data = reply["structuredContent"] as? [String: Any] ?? [:]
        let error = data["error"] as? [String: Any]
        #expect((reply["isError"] as? Bool == true) == (error != nil), "\(action): \(reply)")
        #expect(error == nil || (error?["message"] as? String)?.isEmpty == false)
        return (data, error?["code"] as? String)
    }

    /// Vision works on the threads that run the tests. A test that waited on one of them could stop it when many tests run.
    private func reading(_ server: GestureMCPServer, _ action: String, _ fields: [String: Any] = [:]) async
        -> (data: [String: Any], code: String?) {
        let message: [String: Any] = ["id": 1, "method": "tools/call",
                                      "params": ["name": "physical", "arguments": fields.merging(["action": action]) { $1 }]]
        let request = GestureMCPServer.encode(message)
        let reply = await withCheckedContinuation { (done: CheckedContinuation<Data, Never>) in
            Thread.detachNewThread {
                let message = (try? JSONSerialization.jsonObject(with: request)) as? [String: Any] ?? [:]
                done.resume(returning: GestureMCPServer.encode(server.handleRequest(message) ?? [:]))
            }
        }
        let result = ((try? JSONSerialization.jsonObject(with: reply)) as? [String: Any])?["result"] as? [String: Any]
        let data = result?["structuredContent"] as? [String: Any] ?? [:]
        return (data, (data["error"] as? [String: Any])?["code"] as? String)
    }

    private func start(_ server: GestureMCPServer, reuseOnly: Bool) -> (data: [String: Any], code: String?) {
        physical(server, "xctest_start", ["bundle_id": app, "reuse_only": reuseOnly])
    }

    @Test func theConnectionNamesTheContract() throws {
        let fixture = PhysicalFixture(device: id)
        func capabilities(_ list: ToolList) throws -> [String: Any] {
            let reply = fixture.connect(list: list).handleRequest(["id": 1, "method": "initialize", "params": [:]])
            return try #require((reply?["result"] as? [String: Any])?["capabilities"] as? [String: Any])
        }
        let experimental = try capabilities(.new)["experimental"] as? [String: Any]
        #expect((experimental?["gesturehub"] as? [String: Any])?["contract"] as? Int == 1)
        #expect(try capabilities(.simulator)["experimental"] == nil)
    }

    @Test func reuseOnlyNeverLaunchesARunner() {
        let fixture = PhysicalFixture(device: id)
        let script = fixture.connect()
        #expect(physical(script, "allow", ["device": device]).code == nil)
        #expect(start(script, reuseOnly: true).code == "no_runner")
        #expect(fixture.launches.isEmpty)
        // Without the option the same call launches one, so the refusal above came from the option.
        #expect(start(script, reuseOnly: false).data["reused"] as? Bool == false)
        #expect(fixture.launches.count == 1)
        #expect(physical(script, "xctest_stop").data["stopped"] as? Bool == true)
        #expect(start(script, reuseOnly: true).code == "no_runner")
        #expect(fixture.launches.count == 1)
    }

    @Test func agentToScriptToAgentKeepsOneRunner() {
        let fixture = PhysicalFixture(device: id)
        let agent = fixture.connect(), script = fixture.connect()
        for (server, reuseOnly) in [(agent, false), (script, true), (agent, true)] {
            #expect(physical(server, "allow", ["device": device]).code == nil)
            let started = start(server, reuseOnly: reuseOnly)
            #expect(started.data["reused"] as? Bool == reuseOnly)
            #expect(physical(server, "xctest_status").data["state"] as? String == "ready")
            #expect(physical(server, "xctest_tap", ["x": 0.5, "y": 0.5]).data["acknowledged"] as? Bool == true)
            #expect(physical(server, "release").data["released"] as? Bool == true)
        }
        #expect(fixture.launches.count == 1)
        #expect(fixture.launches.first?.closed == false)
    }

    @Test func errorsHaveCodes() {
        let fixture = PhysicalFixture(device: id)
        let server = fixture.connect()
        #expect(physical(server, "screenshot").code == "not_allowed")
        #expect(physical(server, "allow", ["device": "My iPad"]).code == "invalid_arguments")
        #expect(physical(server, "allow", ["device": UUID().uuidString]).code == "no_such_device")
        #expect(physical(server, "tap", ["x": "left"]).code == "invalid_arguments")
        #expect(physical(server, "allow", ["device": device]).code == nil)
        #expect(physical(server, "xctest_ping").code == "no_session")
        #expect(physical(server, "tap", ["x": 1, "y": 1]).code == "unsupported")
        #expect(start(server, reuseOnly: false).code == nil)
        #expect(physical(server, "xctest_status").code == nil)
        fixture.locked = true
        #expect(physical(server, "xctest_tap", ["x": 0.5, "y": 0.5]).code == "locked")
        fixture.locked = false
        fixture.launches.first?.beforeReply = { _ in throw PhysicalXCTestError.transport("unplugged") }
        #expect(physical(server, "xctest_tap", ["x": 0.5, "y": 0.5]).code == "unconfirmed")
    }

    @Test func everyXCTestResultHasFields() throws {
        let fixture = PhysicalFixture(device: id)
        let server = fixture.connect()
        #expect(physical(server, "allow", ["device": device]).code == nil)
        #expect(start(server, reuseOnly: false).data["state"] as? String == "starting")
        #expect(physical(server, "xctest_status").data["state"] as? String == "ready")
        fixture.launches.first?.elements = [.init(depth: 1, type: 9, identifier: "next", label: "Next", value: nil, enabled: true)]
        #expect(physical(server, "xctest_ping").data["state"] as? String == "pong")
        for (action, fields) in [("xctest_activate", [:]), ("xctest_type", ["identifier": "field", "text": "a"]),
                                 ("xctest_swipe", ["x": 0.5, "y": 0.8, "x2": 0.5, "y2": 0.2])] as [(String, [String: Any])] {
            let data = physical(server, action, fields).data
            #expect(data["acknowledged"] as? Bool == true && data["action"] as? String == action, "\(action): \(data)")
        }
        // An agent gets the short text. A program asks for the fields.
        #expect(physical(server, "xctest_describe").data["elements"] == nil)
        let tree = physical(server, "xctest_describe", ["structured": true]).data
        let element = try #require((tree["elements"] as? [[String: Any]])?.first)
        #expect(element["identifier"] as? String == "next" && element["type"] as? Int == 9 && element["enabled"] as? Bool == true)
        #expect(tree["count"] as? Int == 1 && tree["truncated"] as? Bool == false)
    }

    private func row(_ server: GestureMCPServer) throws -> [String: Any] {
        let rows = try #require(physical(server, "list").data["devices"] as? [[String: Any]])
        return try #require(rows.first { $0["identifier"] as? String == device })
    }

    /// The script of a handoff: it saw the approval, and then somebody ended it.
    @Test func approvedOnlyNeverApproves() throws {
        try withApprovals { (file: URL) throws in
            let fixture = PhysicalFixture(approvals: file, device: id)
            let agent = fixture.connect(), script = fixture.connect()
            let handoff: [String: Any] = ["device": device, "approved_only": true]
            func isApproved() throws -> Bool? { try row(script)["approved"] as? Bool }
            #expect(physical(script, "allow", handoff).code == "not_approved")
            #expect(try isApproved() == false)
            #expect(!FileManager.default.fileExists(atPath: file.path))

            #expect(physical(agent, "allow", ["device": device]).code == nil)
            #expect(try isApproved() == true)
            #expect(physical(agent, "release", ["device": device, "revoke": true]).data["revoked"] as? Bool == true)
            #expect(physical(script, "allow", handoff).code == "approval_revoked")
            #expect(physical(script, "screenshot").code == "not_allowed")
            #expect(try isApproved() == false)

            // With an approval the same call selects the device. A runner that does not start changes no approval.
            let undo: [String: Any] = ["device": device, "undo_revoke": true]
            #expect(physical(agent, "allow", undo).code == nil)
            let before = try Data(contentsOf: file)
            script.startXCTest = { _, _, _, _ in throw PhysicalXCTestError.transport("no runner") }
            #expect(physical(script, "allow", handoff).data["approval_saved"] as? Bool == true)
            #expect(start(script, reuseOnly: true).code == "no_runner")
            #expect(start(script, reuseOnly: false).code != nil)
            #expect(try Data(contentsOf: file) == before)
            #expect(physical(agent, "release", ["device": device, "revoke": true]).code == nil)
            #expect(start(script, reuseOnly: false).code == "approval_revoked")
            #expect(try isApproved() == false)

            // The approval is for the hardware that the person saw.
            #expect(physical(agent, "allow", undo).code == nil)
            fixture.hardware = "00008000-OTHER"
            #expect(physical(script, "allow", handoff).code == "not_approved")
            #expect(try isApproved() == false)
        }
    }

    @Test func anApprovalThatCannotBeSavedSaysSo() throws {
        try withApprovals { (file: URL) throws in
            let folder = file.deletingLastPathComponent().path
            try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder)
            for list in [ToolList.new, .simulator] {
                let fixture = PhysicalFixture(approvals: file, device: id)
                let agent = fixture.connect(list: list)
                let reply = connectionCall(agent, ["action": "allow", "device": device], tool: "physical")
                let data = try #require(reply["structuredContent"] as? [String: Any])
                let warning = try #require(data["warning"] as? String, "\(reply)")
                #expect(warning.contains("could not be saved"))
                #expect((reply["content"] as? [[String: Any]])?.contains { ($0["text"] as? String)?.contains(warning) == true } == true)
                // The device can be used in this run all the same.
                #expect(reply["isError"] as? Bool != true && agent.physicalAllowance.isAllowed(id))
                #expect(data["approval_saved"] as? Bool == (list == .new ? false : nil))
            }
            let fixture = PhysicalFixture(approvals: file, device: id)
            let agent = fixture.connect()
            #expect(physical(agent, "allow", ["device": device]).data["approval_saved"] as? Bool == false)
            // A later allow tries again.
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder)
            let again = physical(agent, "allow", ["device": device]).data
            #expect(again["approval_saved"] as? Bool == true && again["warning"] == nil, "\(again)")
        }
    }

    /// Without the app a connection has approvals of its own, and a program must see that.
    @Test func theListSaysWhoseApprovalsItHas() throws {
        try withApprovals { (file: URL) throws in
            let fixture = PhysicalFixture(approvals: file, device: id)
            let shared = fixture.connect(), alone = fixture.connect(isShared: false)
            #expect(physical(shared, "allow", ["device": device]).code == nil)
            #expect(physical(shared, "list").data["approvals_shared"] as? Bool == true)
            #expect(physical(alone, "list").data["approvals_shared"] as? Bool == false)
            #expect(try row(alone)["approved"] as? Bool == false)
            #expect(physical(alone, "allow", ["device": device]).data["approval_saved"] as? Bool == false)
            let revoked = physical(alone, "release", ["device": device, "revoke": true]).data
            #expect(revoked["revoked"] as? Bool == true && revoked["approvals_shared"] as? Bool == false)
            #expect(try row(shared)["approved"] as? Bool == true)
            #expect(physical(shared, "release", ["device": device, "revoke": true]).data["approvals_shared"] as? Bool == true)
        }
    }

    @Test(arguments: ["xctest_tap", "xctest_swipe", "xctest_type", "xctest_activate", "xctest_describe"])
    func aLateCancellationDoesNotHideAnInput(_ action: String) throws {
        let fixture = PhysicalFixture(device: id)
        let server = fixture.connect()
        #expect(physical(server, "allow", ["device": device]).code == nil)
        #expect(start(server, reuseOnly: false).code == nil)
        #expect(physical(server, "xctest_status").code == nil)
        let runner = try #require(fixture.launches.first)
        let fields: [String: Any] = switch action {
        case "xctest_tap": ["x": 0.5, "y": 0.5]
        case "xctest_swipe": ["x": 0.5, "y": 0.8, "x2": 0.5, "y2": 0.2]
        case "xctest_type": ["identifier": "field", "text": "a"]
        default: [:]
        }
        // The runner has the request, and the client cancels before the answer.
        let sent = runner.requests.count
        runner.beforeReply = { _ in
            _ = server.handleRequest(["method": "notifications/cancelled", "params": ["requestId": 1]])
        }
        let reply = physical(server, action, fields)
        #expect(runner.requests.count > sent)
        if action == "xctest_describe" {
            #expect(reply.code == "cancelled")
        } else {
            #expect(reply.code == nil && reply.data["acknowledged"] as? Bool == true, "\(reply)")
        }
        guard action == "xctest_tap" else { return }
        runner.beforeReply = { _ in
            _ = server.handleRequest(["method": "notifications/cancelled", "params": ["requestId": 1]])
            throw PhysicalXCTestError.transport("unplugged")
        }
        #expect(physical(server, action, fields).code == "unconfirmed")
    }

    @Test func aSelectionOfOtherHardwareIsNotNamed() throws {
        let fixture = PhysicalFixture(device: id)
        let agent = fixture.connect(owner: "agent"), script = fixture.connect(owner: "nightly")
        #expect(physical(script, "allow", ["device": device]).code == nil)
        #expect(try users(agent) == ["nightly"])
        fixture.hardware = "00008000-OTHER"
        let end = try script.beginDeviceWrite(id, action: "xctest_tap")
        defer { end() }
        let other = try row(agent)
        #expect(other["selected_by"] == nil && other["approved"] as? Bool == false)
        // The turns belong to the UUID, so this one is there, and the help says whose turns they are.
        #expect((other["in_use"] as? [String: Any])?["by"] as? String == "nightly")
        #expect(PhysicalAction.list.entry.notes[.new]?.contains("in_use is the turn queue of this UUID") == true)
    }

    /// The names in `selected_by`.
    private func users(_ server: GestureMCPServer) throws -> [String] {
        try (row(server)["selected_by"] as? [[String: Any]] ?? []).map { user in
            #expect(user["ends_at"] is String)
            return try #require(user["name"] as? String) + (user["this_connection"] as? Bool == true ? " (own)" : "")
        }
    }

    @Test func theListNamesTheUsers() throws {
        let fixture = PhysicalFixture(device: id)
        let agent = fixture.connect(owner: "agent"), script = fixture.connect(owner: "nightly")
        #expect(try row(agent)["selected_by"] == nil)
        #expect(physical(script, "allow", ["device": device]).code == nil)
        #expect(try users(agent) == ["nightly"])
        #expect(try users(script) == ["nightly (own)"])
        #expect(try row(agent)["in_use"] == nil)
        let end = try script.beginDeviceWrite(id, action: "xctest_tap")
        let use = try #require(row(agent)["in_use"] as? [String: Any])
        #expect(use["by"] as? String == "nightly" && use["action"] as? String == "xctest_tap" && use["waiting"] as? Int == 0)
        #expect(physical(agent, "allow", ["device": device]).code == nil)
        agent.deviceWait = 0
        #expect(start(agent, reuseOnly: true).code == "busy")
        end()
        #expect(physical(script, "release").data["released"] as? Bool == true)
        #expect(try users(agent) == ["agent (own)"])
    }

    /// The words of `reply` and their middle points.
    private func words(_ data: [String: Any]) -> [String: CGPoint] {
        (data["items"] as? [[String: Any]] ?? []).reduce(into: [:]) { all, item in
            guard let text = item["text"] as? String, let x = item["center_x"] as? Double, let y = item["center_y"] as? Double else { return }
            all[text] = CGPoint(x: x, y: y)
        }
    }

    @Test func ocrReadsTheScreenAndTheApp() async throws {
        let fixture = PhysicalFixture(device: id)
        // The app fills the right half of the screen, so the same text has other fractions in each picture.
        fixture.picture = try Self.picture("START", centerX: 0.75, centerY: 0.5)
        fixture.appPicture = try Self.picture("START", centerX: 0.5, centerY: 0.5)
        let server = fixture.connect()
        #expect(physical(server, "ocr").code == "not_allowed")
        #expect(physical(server, "allow", ["device": device]).code == nil)
        let screen = await reading(server, "ocr").data
        #expect(abs(try #require(words(screen)["START"], "\(screen)").x - 0.75) < 0.02)
        #expect(screen["image_width"] as? Int == 1000 && screen["image_height"] as? Int == 800)
        #expect(physical(server, "xctest_ocr").code == "no_session")
        #expect(start(server, reuseOnly: false).code == nil)
        #expect(physical(server, "xctest_status").code == nil)
        let app = await reading(server, "xctest_ocr").data
        let point = try #require(words(app)["START"], "\(app)")
        #expect(abs(point.x - 0.5) < 0.02 && abs(point.y - 0.5) < 0.02)
        #expect(fixture.launches.first?.requests.last?.action == "picture")
    }

    @Test func anOldRunnerIsNamed() {
        let fixture = PhysicalFixture(device: id)
        let server = fixture.connect()
        #expect(physical(server, "allow", ["device": device]).code == nil)
        #expect(start(server, reuseOnly: false).code == nil)
        #expect(physical(server, "xctest_status").code == nil)
        let old = physical(server, "xctest_ocr")
        #expect(old.code == "runner_error")
        #expect(((old.data["error"] as? [String: Any])?["message"] as? String)?.contains("Rebuild the runner with PhysicalRunner/prepare.py.") == true)
        #expect(physical(server, "xctest_ping").code == nil)
    }

    /// Vision reads nothing, without an error, when it does not know a language. The fixed three languages miss most others.
    @Test func languagesAreDetectedOrGiven() async throws {
        let fixture = PhysicalFixture(device: id)
        fixture.picture = try Self.picture("Начать игру", centerX: 0.5, centerY: 0.5)
        let server = fixture.connect()
        #expect(physical(server, "allow", ["device": device]).code == nil)
        for fields in [[:], ["languages": ["ru"]], ["languages": ["ru-RU", "en"]]] as [[String: Any]] {
            let data = await reading(server, "ocr", fields).data
            // Vision writes the first letter small.
            #expect(words(data).keys.map { $0.lowercased() } == ["начать игру"], "\(fields): \(data)")
        }
        let wrong = await reading(server, "ocr", ["languages": ["en", "xx"]])
        #expect(wrong.code == "invalid_arguments")
        #expect(((wrong.data["error"] as? [String: Any])?["message"] as? String)?.contains("de-DE") == true)
        #expect(physical(server, "ocr", ["languages": [String]()]).code == "invalid_arguments")
        #expect(try SimulatorOCR.languages(for: ["zh"])?.isEmpty == false)
        #expect(try SimulatorOCR.languages(for: ["d"]) == nil)
        // The simulator tools take the same names, and only the joined list has them.
        for (list, tool, action) in [(ToolList.new, "inspect", "ocr"), (.new, "physical", "xctest_ocr")] {
            let served = ServedList(GestureMCPServer.catalog, on: list)
            let call: [String: Any] = ["action": action, "languages": ["de"]]
            #expect(try served.check(tool, tool == "inspect" ? call.merging(["token": "T"]) { $1 } : call).entry.action == action)
        }
        #expect(throws: InputError.self) {
            try ServedList(GestureMCPServer.catalog, on: .simulator).check("inspect", ["action": "ocr", "token": "T", "languages": ["de"]])
        }
    }

    // MARK: Simulators

    /// The simulator tools name their errors with the same codes. No device is needed for these.
    @Test func simulatorErrorsHaveCodes() {
        let fixture = PhysicalFixture(device: id)
        func server(_ list: ToolList) -> GestureMCPServer { fixture.connect(list: list) }
        func code(_ list: ToolList, _ tool: String, _ fields: [String: Any]) -> Any? {
            let reply = connectionCall(server(list), fields, tool: tool)
            #expect(reply["isError"] as? Bool == true)
            return ((reply["structuredContent"] as? [String: Any])?["error"] as? [String: Any])?["code"]
        }
        #expect(code(.new, "gesture", ["action": "tap", "token": "none", "x": 0.5, "y": 0.5]) as? String == "not_allowed")
        #expect(code(.new, "gesture", ["action": "tap", "token": "none", "x": 7]) as? String == "invalid_arguments")
        #expect(code(.new, "gesture", ["action": "poke"]) as? String == "invalid_arguments")
        #expect(code(.simulator, "gesture", ["action": "tap", "token": "none", "x": 0.5, "y": 0.5]) == nil)
        for (error, name) in [(GestureHubError("sent", code: "unconfirmed"), "unconfirmed"), (GestureHubError("other"), "failed"),
                              (CancellationError(), "cancelled"), (LeaseError.budgetExceeded(booted: 1, limit: 1, detail: ""), "busy")] as [(any Error, String)] {
            #expect(GestureMCPServer.code(of: error) == name)
        }
    }

    @Test func anInputThatRunsOutOfTimeIsUnconfirmed() {
        let gate = PhysicalCallGate(queue: DispatchQueue(label: "contract-gate"), limit: 0.05)
        for (action, code) in [("xctest_tap", "unconfirmed"), ("list", "unreachable")] {
            let hold = DispatchSemaphore(value: 0)
            let error = #expect(throws: PhysicalDeviceError.self) { try gate.run(action) { hold.wait() } }
            #expect(error?.code == code)
            hold.signal()
            gate.queue.sync {}
        }
    }

    /// Both options decide whose approvals and runner the command uses.
    @Test func theTerminalHelpOfAStartHasItsOptions() {
        let help = GestureMCPServer.catalog.commandHelp(startingWith: "physical")
        #expect(help.contains("--undo-revoke") && help.contains("--no-app: flag"))
    }

    // MARK: Examples

    private static let examples = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Examples/PhysicalLoop")

    /// The Swift example, built once for all tests of this process. Each build costs seconds of all cores.
    private static let swiftExample = Task { () throws -> String in
        try FileManager.default.createDirectory(at: buildFolder, withIntermediateDirectories: true)
        atexit { try? FileManager.default.removeItem(at: PhysicalContractTests.buildFolder) }
        let binary = buildFolder.appendingPathComponent("physical-loop").path
        let build = try await run(["/usr/bin/xcrun", "swiftc", "-parse-as-library", "-module-cache-path", buildFolder.path,
                                   examples.appendingPathComponent("PhysicalLoop.swift").path, "-o", binary], in: buildFolder)
        try #require(build.status == 0, "\(build.output)")
        return binary
    }
    private static let buildFolder = FileManager.default.temporaryDirectory.appendingPathComponent("loop-build-\(UUID().uuidString)")

    /// Gives `body` the command of the example of a language up to the one of the server.
    private func withExample(_ language: String, text: String = "start", seconds: Double = 60,
                             _ body: ([String], URL) async throws -> Void) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("loop-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer {
            // An example that fails can leave its server behind, and one of them ignores SIGTERM. Their commands name the folder.
            let end = try? Process.run(URL(fileURLWithPath: "/usr/bin/pkill"), arguments: ["-9", "-f", folder.lastPathComponent])
            end?.waitUntilExit()
            try? FileManager.default.removeItem(at: folder)
        }
        guard language == "swift" else {
            return try await body(["/usr/bin/python3", "-B", Self.examples.appendingPathComponent("physical_loop.py").path, device, app, text,
                                   "--rounds", "2", "--pause", "0", "--seconds", "\(seconds)", "--server"], folder)
        }
        try await body([Self.swiftExample.value, device, app, text, "2", "\(seconds)"], folder)
    }

    /// A server that is a script. Its command names the folder, so `withExample` finds it.
    private static func script(_ text: String, _ folder: URL) -> [String] { ["/bin/sh", "-c", text, folder.path] }

    /// A fixture with a ready runner whose device and app show other pictures.
    private func ready(_ screen: Data, _ appPicture: Data) -> PhysicalFixture {
        let fixture = PhysicalFixture(device: id)
        (fixture.picture, fixture.appPicture) = (screen, appPicture)
        let agent = fixture.connect()
        #expect(physical(agent, "allow", ["device": device]).code == nil)
        #expect(start(agent, reuseOnly: false).code == nil)
        #expect(physical(agent, "xctest_status").data["state"] as? String == "ready")
        #expect(physical(agent, "release").code == nil)
        return fixture
    }

    @Test(arguments: ["python", "swift"]) func examplesRun(_ language: String) async throws {
        // The text has other fractions on the whole screen, so a tap shows which picture the example read.
        let screen = try Self.picture("START", centerX: 0.6, centerY: 0.4)
        let app = try Self.picture("START", centerX: 0.25, centerY: 0.75)
        try await withExample(language) { command, folder in
            let fixture = PhysicalFixture(device: id)
            // Nobody approved the device. The example must not do it.
            let alone = try await Self.loop(command, fixture.connect(), folder)
            #expect(alone.status == 2 && alone.output.contains("refused not_approved:"), "\(alone)")
            let agent = fixture.connect()
            #expect(try row(agent)["approved"] as? Bool == false)

            // Approved, but no runner is alive.
            #expect(physical(agent, "allow", ["device": device]).code == nil)
            let refused = try await Self.loop(command, fixture.connect(), folder)
            #expect(refused.status == 2 && refused.output.contains("refused no_runner:"), "\(refused)")
            #expect(fixture.launches.isEmpty)

            // Without GestureHub.app the approvals are not the ones of the person.
            let own = try await Self.loop(command, fixture.connect(isShared: false), folder)
            #expect(own.status != 0 && own.output.contains("GestureHub.app does not run"), "\(own)")
            #expect(fixture.launches.isEmpty)

            let live = ready(screen, app)
            let done = try await Self.loop(command, live.connect(), folder)
            #expect(done.status == 0, "\(done)")
            #expect(done.output.lowercased().contains("reused true"))
            #expect(done.output.components(separatedBy: "tapped START").count == 3)
            let runner = try #require(live.launches.first)
            #expect(live.launches.count == 1 && !runner.closed)
            let taps = runner.requests.filter { $0.action == "tap" }
            #expect(taps.count == 2)
            #expect(taps.allSatisfy { abs(($0.x ?? 0) - 0.25) < 0.02 && abs(($0.y ?? 0) - 0.75) < 0.02 })
        }
    }

    /// The first list is what the app shows, from the top. Only one of its rows may be tapped.
    @Test(arguments: ["python", "swift"]) func examplesTapOnlyTheWantedText(_ language: String) async throws {
        try await withExample(language, text: "Continue") { command, folder in
            for (rows, y, status) in [(["Discontinue", "Continue"], 0.75, 0), (["Discontinue"], nil, 0),
                                      (["Continue", "Continue"], nil, 2)] as [([String], Double?, Int32)] {
                let picture = try Self.picture(rows.enumerated().map { ($1, 0.5, rows.count == 1 ? 0.5 : 0.25 + 0.5 * Double($0)) })
                let fixture = ready(picture, picture)
                let result = try await Self.loop(command, fixture.connect(), folder)
                #expect(result.status == status, "\(rows) \(result)")
                #expect(status == 0 || result.output.contains("refused ambiguous:"), "\(result)")
                let taps = fixture.launches.first?.requests.filter { $0.action == "tap" } ?? []
                #expect(taps.count == (y == nil ? 0 : 2), "\(rows) \(result)")
                #expect(taps.allSatisfy { abs(($0.y ?? 0) - (y ?? 0)) < 0.02 })
            }
        }
    }

    /// Every wait of the examples ends, and no child stays behind.
    @Test(arguments: ["python", "swift"]) func examplesEndWhenTheServerStalls(_ language: String) async throws {
        try await withExample(language, seconds: 1) { command, folder in
            let pid = folder.appendingPathComponent("pid").path
            // It stops in the middle of a line, or ends there. The last one also ignores the end of its input and SIGTERM.
            // It ends by itself, so it does not stay when this process is killed.
            for (script, code) in [(#"printf '{"id":1'; exec sleep 30"#, "no_answer"), (#"printf '{"id":1'"#, "closed"),
                                   (#"trap '' TERM; printf '{"id":1'; for i in $(jot 150); do sleep 0.2; done"#, "no_answer")] {
                let result = try await Self.run(command + Self.script("echo $$ > '\(pid)'; " + script, folder), in: folder, limit: 15)
                #expect(result.status == 2 && result.output.contains("refused \(code):"), "\(script) \(result)")
                let child = try #require(Int32(String(contentsOfFile: pid, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)))
                #expect(kill(child, 0) == -1 && errno == ESRCH, "\(script)")
            }
            // A runner that never gets ready.
            let picture = try Self.picture("START", centerX: 0.5, centerY: 0.5)
            let fixture = ready(picture, picture)
            let result = try await Self.loop(command, fixture.connect(), folder, limit: 15) { action, reply in
                action == "xctest_status" ? Self.starting(reply) : reply
            }
            #expect(result.status == 2 && result.output.contains("refused not_ready:"), "\(result)")
            #expect(fixture.launches.count == 1)
        }
    }

    private static func starting(_ reply: [String: Any]) -> [String: Any] { answer(reply, ["state": "starting"]) }

    /// `reply` with other fields.
    private static func answer(_ reply: [String: Any], _ fields: [String: Any]) -> [String: Any] {
        var reply = reply, result = reply["result"] as? [String: Any] ?? [:]
        result["structuredContent"] = fields
        reply["result"] = result
        return reply
    }

    /// A server that never stops talking does not keep the examples, and an answer after the end of the wait does not count.
    @Test(arguments: ["python", "swift"]) func examplesHaveOneDeadline(_ language: String) async throws {
        try await withExample(language, seconds: 2) { command, folder in
            for (script, code) in [(#"while :; do echo '{"jsonrpc":"2.0","method":"notifications/progress"}'; done"#, "no_answer"),
                                   (#"exec tr '\0' ' ' < /dev/zero"#, "too_long")] {
                let result = try await Self.run(command + Self.script(script, folder), in: folder, limit: 8)
                #expect(result.status == 2 && result.output.contains("refused \(code):"), "\(script) \(result)")
            }
            // Each status comes in time for itself. The runner is ready after 2.3 s, and the wait has 2 s.
            let picture = try Self.picture("START", centerX: 0.5, centerY: 0.5)
            let fixture = ready(picture, picture)
            var statuses = 0
            let result = try await Self.loop(command, fixture.connect(), folder, limit: 15) { action, reply in
                guard action == "xctest_status" else { return reply }
                statuses += 1
                guard statuses > 1 else { return Self.starting(reply) }
                Thread.sleep(forTimeInterval: 1.8)
                return reply
            }
            #expect(result.status == 2 && result.output.contains("refused not_ready:"), "\(result)")
            #expect(fixture.launches.first?.requests.contains { $0.action == "tap" } == false)
        }
    }

    /// The first answers of a script server: contract 1, and a list of a shared app. Their IDs are 1 and 2.
    private static let hello = #"{"id":1,"result":{"capabilities":{"experimental":{"gesturehub":{"contract":1}}}"#
    private static let list = #"{"id":2,"result":{"structuredContent":{"approvals_shared":true,"devices":[]}}}"#

    /// A server that stops reading fills the pipe. The deadline also ends the write of a request.
    @Test(arguments: ["python", "swift"]) func examplesDoNotHangInAWrite(_ language: String) async throws {
        try await withExample(language, seconds: 2) { command, folder in
            let long = command.map { $0 == device ? String(repeating: "1", count: 300_000) : $0 }
            let server = "read -r a; echo '\(Self.hello)}}'; read -r b; read -r c; echo '\(Self.list)'; exec sleep 30"
            let result = try await Self.run(long + Self.script(server, folder), in: folder, limit: 12)
            #expect(result.status == 2 && result.output.contains("refused no_answer:"), "\(result.output.prefix(500))")
        }
    }

    /// The last piece of a line can bring both the end and the byte that is too much.
    @Test(arguments: ["python", "swift"]) func examplesCountALineBeforeTheyTakeIt(_ language: String) async throws {
        try await withExample(language, seconds: 20) { command, folder in
            for (spaces, code) in [(0, "closed"), (1, "too_long")] {
                let start = Self.hello + "}}"
                // One write has the last space and the end, so the example gets them together.
                let server = "printf '%s' '\(start)'; head -c \((4 << 20) - start.utf8.count) /dev/zero | tr '\\0' ' '; "
                    + "sleep 0.5; printf '%\(spaces)s\\n' ''"
                let result = try await Self.run(command + Self.script(server, folder), in: folder, limit: 60)
                #expect(result.status == 2 && result.output.contains("refused \(code):"), "\(spaces) \(result)")
            }
        }
    }

    /// The deadline passes while the example decodes a long line: the server stops it for that time. The answer does not count,
    /// and nothing goes out after that.
    @Test(arguments: ["python", "swift"]) func examplesCheckTheTimeAfterDecoding(_ language: String) async throws {
        try await withExample(language, seconds: 2) { command, folder in
            let line = folder.appendingPathComponent("line"), more = folder.appendingPathComponent("more")
            let inTime = folder.appendingPathComponent("in-time")
            let start = Self.hello + #"},"pad":["#, item = "[[[[]]]],"
            let pad = String(repeating: item, count: ((4 << 20) - start.utf8.count - 10) / item.utf8.count)
            try Data((start + pad + "0]}").utf8).write(to: line)
            // A fast example has decoded the line before it is stopped. What it sent until then was in time.
            let server = "exec 3<&0; read -r a; cat '\(line.path)'; echo; sleep 0.05; kill -STOP $PPID; cat <&3 > '\(more.path)' & "
                + "sleep 2.5; cp '\(more.path)' '\(inTime.path)'; kill -CONT $PPID; wait"
            let result = try await Self.run(command + Self.script(server, folder), in: folder, limit: 20)
            #expect(result.status == 2 && result.output.contains("refused no_answer:"), "\(result)")
            #expect(try Data(contentsOf: more) == Data(contentsOf: inTime), "It sent more after the deadline.")
        }
    }

    /// The pause between two questions can use up the time. Then there is no further question.
    @Test(arguments: ["python", "swift"]) func examplesAskNothingAfterTheDeadline(_ language: String) async throws {
        try await withExample(language, seconds: 2) { command, folder in
            let picture = try Self.picture("START", centerX: 0.5, centerY: 0.5), fixture = ready(picture, picture)
            var statuses = 0
            let result = try await Self.loop(command, fixture.connect(), folder, limit: 15) { action, reply in
                guard action == "xctest_status" else { return reply }
                statuses += 1
                Thread.sleep(forTimeInterval: 1.7)
                return Self.starting(reply)
            }
            #expect(result.status == 2 && result.output.contains("refused not_ready:"), "\(result)")
            #expect(statuses == 1)
        }
    }

    /// An agent can hand over a runner that is still starting. That start has not brought the app forward.
    @Test(arguments: ["python", "swift"]) func examplesBringTheAppForwardFirst(_ language: String) async throws {
        let picture = try Self.picture("START", centerX: 0.5, centerY: 0.5)
        try await withExample(language) { command, folder in
            let fixture = PhysicalFixture(device: id), agent = fixture.connect()
            fixture.appPicture = picture
            #expect(physical(agent, "allow", ["device": device]).code == nil)
            #expect(start(agent, reuseOnly: false).data["state"] as? String == "starting")
            #expect(physical(agent, "release").code == nil)
            let result = try await Self.loop(command, fixture.connect(), folder)
            #expect(result.status == 0, "\(result)")
            #expect(fixture.launches.first?.requests.prefix(2).map(\.action) == ["activate", "picture"])
        }
    }

    @Test(arguments: ["python", "swift"]) func examplesRefuseAWrongWait(_ language: String) async throws {
        try await withExample(language) { command, folder in
            for wrong in ["nan", "inf", "-1", "0", "3000000", "soon"] {
                let words = command.map { $0 == "60.0" ? wrong : $0 }
                #expect(words != command)
                let started = folder.appendingPathComponent("started")
                let result = try await Self.run(words + ["/usr/bin/touch", started.path], in: folder, limit: 8)
                #expect(result.status == (language == "swift" ? 64 : 2) && result.output.contains("usage"), "\(wrong) \(result)")
                #expect(!FileManager.default.fileExists(atPath: started.path), "\(wrong)")
            }
        }
    }

    /// Both languages compare lower case in NFC. "Maße" is not "Masse", and one word in two forms is there twice.
    @Test(arguments: ["python", "swift"]) func examplesCompareTextInOneWay(_ language: String) async throws {
        let word = "계속", picture = try Self.picture("START", centerX: 0.5, centerY: 0.5)
        for (text, texts, output, taps) in [("Masse", ["Maße"], "not there", 0),
                                            (word, [word.precomposedStringWithCanonicalMapping, word.decomposedStringWithCanonicalMapping],
                                             "refused ambiguous:", 0),
                                            ("école", ["ÉCOLE".decomposedStringWithCanonicalMapping + " "], "tapped", 2)] as [(String, [String], String, Int)] {
            try await withExample(language, text: text) { command, folder in
                let fixture = ready(picture, picture)
                let result = try await Self.loop(command, fixture.connect(), folder) { action, reply in
                    action == "xctest_ocr" ? Self.answer(reply, ["items": texts.map { ["text": $0, "center_x": 0.5, "center_y": 0.5] }]) : reply
                }
                #expect(result.output.contains(output), "\(text) \(result)")
                #expect(fixture.launches.first?.requests.filter { $0.action == "tap" }.count == taps, "\(text) \(result)")
            }
        }
    }

    /// Runs an example whose server is this process: a relay copies its input and output through two named pipes.
    private static func loop(_ command: [String], _ server: GestureMCPServer, _ folder: URL, limit: Double = 90,
                             changing: @escaping (String?, [String: Any]) -> [String: Any] = { $1 }) async throws -> (status: Int32, output: String) {
        let pipes = ["in", "out"].map { folder.appendingPathComponent("\($0)-\(UUID().uuidString)").path }
        for pipe in pipes { try #require(mkfifo(pipe, 0o600) == 0) }
        let (ended, end) = AsyncStream.makeStream(of: Void.self)
        Thread.detachNewThread {
            defer { end.finish() }
            guard let input = fopen(pipes[0], "r"), let output = fopen(pipes[1], "w") else { return }
            defer { fclose(input); fclose(output) }
            while let line = readLine(from: input) {
                guard let message = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                      let reply = server.handleRequest(message) else { continue }
                let arguments = (message["params"] as? [String: Any])?["arguments"] as? [String: Any]
                fputs(GestureMCPServer.compactJSON(changing(arguments?["action"] as? String, reply)) + "\n", output)
                fflush(output)
            }
        }
        let result = try await run(command + ["/bin/sh", "-c", #"cat "$2" & exec cat > "$1""#, "relay"] + pipes, in: folder, limit: limit)
        // The relay may have failed before it opened the pipes. Opening both ends lets the thread go.
        let rescue = pipes.map { open($0, O_RDWR | O_NONBLOCK) }
        rescue.forEach { close($0) }
        for await _ in ended {}
        return result
    }

    private static func readLine(from file: UnsafeMutablePointer<FILE>) -> String? {
        var line: UnsafeMutablePointer<CChar>?, size = 0
        defer { free(line) }
        guard getline(&line, &size, file) > 0, let line else { return nil }
        return String(cString: line)
    }

    /// A process that does not end in `limit` seconds is killed. The output goes to a file: a pipe stays open
    /// as long as any child of the process has it. No thread of the tests waits here, because Vision needs one.
    private static func run(_ command: [String], in folder: URL, limit: Double = 90) async throws -> (status: Int32, output: String) {
        let log = folder.appendingPathComponent("output-\(UUID().uuidString)")
        try Data().write(to: log)
        let process = Process(), output = try FileHandle(forWritingTo: log)
        defer { try? output.close() }
        process.executableURL = URL(fileURLWithPath: command[0])
        process.arguments = Array(command.dropFirst())
        process.standardOutput = output
        process.standardError = output
        let late = DispatchWorkItem { kill(process.processIdentifier, SIGKILL) }
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
            process.terminationHandler = { _ in done.resume() }
            do { try process.run() } catch { return done.resume(throwing: error) }
            DispatchQueue.global().asyncAfter(deadline: .now() + limit, execute: late)
        }
        late.cancel()
        #expect(process.terminationReason == .exit, "\(command[0]) crashed, or did not end in \(limit) seconds.")
        return (process.terminationStatus, String(decoding: try Data(contentsOf: log), as: UTF8.self))
    }

    private static func picture(_ text: String, centerX: Double, centerY: Double) throws -> Data {
        try picture([(text, centerX, centerY)])
    }

    private static func picture(_ texts: [(text: String, x: Double, y: Double)]) throws -> Data {
        let width = 1000, height = 800
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, 60, nil)
        for row in texts {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: row.text, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1)
            ]))
            let box = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
            context.textPosition = CGPoint(x: Double(width) * row.x - box.midX, y: Double(height) * (1 - row.y) - box.midY)
            CTLineDraw(line, context)
        }
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        try #require(CGImageDestinationFinalize(destination))
        return data as Data
    }
}
