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

    @Test func theListNamesTheOtherUsers() throws {
        let fixture = PhysicalFixture(device: id)
        let agent = fixture.connect(owner: "agent"), script = fixture.connect(owner: "nightly")
        func row(_ server: GestureMCPServer) throws -> [String: Any] {
            let rows = try #require(physical(server, "list").data["devices"] as? [[String: Any]])
            return try #require(rows.first { $0["identifier"] as? String == device })
        }
        #expect(try row(agent)["selected_by"] == nil)
        #expect(physical(script, "allow", ["device": device]).code == nil)
        #expect(try row(agent)["selected_by"] as? [String] == ["nightly"])
        #expect(try row(script)["selected_by"] == nil)
        #expect(try row(agent)["in_use"] == nil)
        let end = try script.beginDeviceWrite(id, action: "xctest_tap")
        let use = try #require(row(agent)["in_use"] as? [String: Any])
        #expect(use["by"] as? String == "nightly" && use["action"] as? String == "xctest_tap" && use["waiting"] as? Int == 0)
        #expect(physical(agent, "allow", ["device": device]).code == nil)
        agent.deviceWait = 0
        #expect(start(agent, reuseOnly: true).code == "busy")
        end()
        #expect(physical(script, "release").data["released"] as? Bool == true)
        #expect(try row(agent)["selected_by"] == nil)
    }

    /// The words of `reply` and their middle points.
    private func words(_ data: [String: Any]) -> [String: CGPoint] {
        (data["items"] as? [[String: Any]] ?? []).reduce(into: [:]) { all, item in
            guard let text = item["text"] as? String, let x = item["center_x"] as? Double, let y = item["center_y"] as? Double else { return }
            all[text] = CGPoint(x: x, y: y)
        }
    }

    @Test func ocrReadsTheScreenAndTheApp() throws {
        let fixture = PhysicalFixture(device: id)
        // The app fills the right half of the screen, so the same text has other fractions in each picture.
        fixture.picture = try Self.picture("START", centerX: 0.75, centerY: 0.5)
        fixture.appPicture = try Self.picture("START", centerX: 0.5, centerY: 0.5)
        let server = fixture.connect()
        #expect(physical(server, "ocr").code == "not_allowed")
        #expect(physical(server, "allow", ["device": device]).code == nil)
        let screen = physical(server, "ocr").data
        #expect(abs(try #require(words(screen)["START"], "\(screen)").x - 0.75) < 0.02)
        #expect(screen["image_width"] as? Int == 1000 && screen["image_height"] as? Int == 800)
        #expect(physical(server, "xctest_ocr").code == "no_session")
        #expect(start(server, reuseOnly: false).code == nil)
        #expect(physical(server, "xctest_status").code == nil)
        let app = physical(server, "xctest_ocr").data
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
    @Test func languagesAreDetectedOrGiven() throws {
        let fixture = PhysicalFixture(device: id)
        fixture.picture = try Self.picture("Начать игру", centerX: 0.5, centerY: 0.5)
        let server = fixture.connect()
        #expect(physical(server, "allow", ["device": device]).code == nil)
        for fields in [[:], ["languages": ["ru"]], ["languages": ["ru-RU", "en"]]] as [[String: Any]] {
            let data = physical(server, "ocr", fields).data
            // Vision writes the first letter small.
            #expect(words(data).keys.map { $0.lowercased() } == ["начать игру"], "\(fields): \(data)")
        }
        let wrong = physical(server, "ocr", ["languages": ["en", "xx"]])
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

    // MARK: Examples

    private static let examples = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Examples/PhysicalLoop")

    @Test(arguments: ["python", "swift"]) func examplesRun(_ language: String) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("loop-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var command: [String]
        if language == "python" {
            command = ["/usr/bin/python3", "-B", Self.examples.appendingPathComponent("physical_loop.py").path, device, app, "start",
                       "--rounds", "2", "--pause", "0", "--server"]
        } else {
            let binary = folder.appendingPathComponent("physical-loop").path
            let build = try Self.run(["/usr/bin/xcrun", "swiftc", "-parse-as-library", "-module-cache-path", folder.path,
                                      Self.examples.appendingPathComponent("PhysicalLoop.swift").path, "-o", binary])
            try #require(build.status == 0, "\(build.output)")
            command = [binary, device, app, "start", "2"]
        }
        let fixture = PhysicalFixture(device: id)
        // The text has other fractions on the whole screen, so a tap shows which picture the example read.
        fixture.picture = try Self.picture("START", centerX: 0.6, centerY: 0.4)
        fixture.appPicture = try Self.picture("START", centerX: 0.25, centerY: 0.75)

        // Nobody approved the device.
        #expect(try Self.loop(command, fixture.connect(), folder).status != 0)
        #expect(fixture.launches.isEmpty)

        // Approved, but no runner is alive.
        let agent = fixture.connect()
        #expect(physical(agent, "allow", ["device": device]).code == nil)
        let refused = try Self.loop(command, fixture.connect(), folder)
        #expect(refused.status == 2 && refused.output.contains("refused no_runner:"), "\(refused)")
        #expect(fixture.launches.isEmpty)

        #expect(start(agent, reuseOnly: false).code == nil)
        #expect(physical(agent, "xctest_status").data["state"] as? String == "ready")
        #expect(physical(agent, "release").code == nil)
        let done = try Self.loop(command, fixture.connect(), folder)
        #expect(done.status == 0, "\(done)")
        #expect(done.output.lowercased().contains("reused true"))
        #expect(done.output.components(separatedBy: "tapped START").count == 3)
        let runner = try #require(fixture.launches.first)
        #expect(fixture.launches.count == 1 && !runner.closed)
        let taps = runner.requests.filter { $0.action == "tap" }
        #expect(taps.count == 2)
        #expect(taps.allSatisfy { abs(($0.x ?? 0) - 0.25) < 0.02 && abs(($0.y ?? 0) - 0.75) < 0.02 })
    }

    /// Runs an example whose server is this process: a relay copies its input and output through two named pipes.
    private static func loop(_ command: [String], _ server: GestureMCPServer, _ folder: URL) throws -> (status: Int32, output: String) {
        let pipes = ["in", "out"].map { folder.appendingPathComponent("\($0)-\(UUID().uuidString)").path }
        for pipe in pipes { try #require(mkfifo(pipe, 0o600) == 0) }
        let ended = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            defer { ended.signal() }
            guard let input = fopen(pipes[0], "r"), let output = fopen(pipes[1], "w") else { return }
            defer { fclose(input); fclose(output) }
            while let line = readLine(from: input) {
                guard let message = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                      let reply = server.handleRequest(message) else { continue }
                fputs(GestureMCPServer.compactJSON(reply) + "\n", output)
                fflush(output)
            }
        }
        let result = try run(command + ["/bin/sh", "-c", #"cat "$2" & exec cat > "$1""#, "relay"] + pipes)
        // The relay may have failed before it opened the pipes. Opening both ends lets the thread go.
        let rescue = pipes.map { open($0, O_RDWR | O_NONBLOCK) }
        rescue.forEach { close($0) }
        #expect(ended.wait(timeout: .now() + 10) == .success)
        return result
    }

    private static func readLine(from file: UnsafeMutablePointer<FILE>) -> String? {
        var line: UnsafeMutablePointer<CChar>?, size = 0
        defer { free(line) }
        guard getline(&line, &size, file) > 0, let line else { return nil }
        return String(cString: line)
    }

    private static func run(_ command: [String]) throws -> (status: Int32, output: String) {
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: command[0])
        process.arguments = Array(command.dropFirst())
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    private static func picture(_ text: String, centerX: Double, centerY: Double) throws -> Data {
        let width = 1000, height = 800
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, 60, nil)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1)
        ]))
        let box = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        context.textPosition = CGPoint(x: Double(width) * centerX - box.midX, y: Double(height) * (1 - centerY) - box.midY)
        CTLineDraw(line, context)
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        try #require(CGImageDestinationFinalize(destination))
        return data as Data
    }
}
