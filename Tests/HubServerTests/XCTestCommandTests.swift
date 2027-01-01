import Foundation
@testable import GestureAutomationServer
import GestureCore
@testable import gesturectl
import HubCatalog
import HubIPC
import HubMCP
@testable import HubServer
@testable import PhysicalDeviceKit
import SimulatorCoordination
import Synchronization
import Testing

struct XCTestCommandTests {
    private final class Runner: PhysicalXCTestTransport {
        let kind = PhysicalXCTestTransportKind.usbLoopback
        var codec: EncryptedRunnerFrame
        var requests = [RunnerRequest]()

        init(_ codec: EncryptedRunnerFrame) { self.codec = codec }
        func connectIfReady() -> Bool { true }
        func close() {}

        func send(_ frame: Data, sequence _: UInt64, deadline _: Double) throws {
            let data = try codec.open(frame)
            requests.append(try JSONDecoder().decode(RunnerRequest.self, from: data))
        }

        func receive(sequence _: UInt64, deadline _: Double) throws -> Data? {
            let reply: String
            switch requests.last?.action {
            case "activate", "retarget": reply = #"{"state":"foreground"}"#
            case nil: reply = #"{"state":"ready"}"#
            default: reply = #"{"frame":{"width":1180,"height":820}}"#
            }
            return try codec.seal(Data(reply.utf8))
        }
    }

    @Test func terminationCleansUpXCTest() async throws {
        let id = UUID()
        let path = "/tmp/gh-xctest-\(geteuid())/\(id.uuidString)"
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("GestureHub-\(id).xctestrun")
        defer {
            try? FileManager.default.removeItem(atPath: path)
            try? FileManager.default.removeItem(at: file)
        }
        await #expect(processExitsWith: .exitCode(0)) { [id = id as UUID, path = path as String, file = file as URL] in
            Interrupt.installXCTest()
            let key = EncryptedRunnerFrame.makeKey()
            let runner = try Runner(EncryptedRunnerFrame(key: key, session: id, sending: .serverToClient))
            let device = PhysicalDeviceInfo(identifier: UUID(), name: "Fixture", platform: .iPad)
            try Data().write(to: file, options: .withoutOverwriting)
            let session = try PhysicalXCTestSession(device: device, sessionID: id, key: key, target: "org.example",
                                                    transport: runner, accessCheck: {}, configuration: file)
            try XCTestCommand.serve(session, cancel: Interrupt.cancel) { _ in
                guard FileManager.default.fileExists(atPath: path + "/input") else { throw CocoaError(.fileNoSuchFile) }
                alarm(8)
                kill(getpid(), SIGTERM)
            }
            guard Interrupt.cancel.isCancelled, session.state == .stopped, runner.requests.last?.action == "stop",
                  !FileManager.default.fileExists(atPath: path), !FileManager.default.fileExists(atPath: file.path)
            else { throw CocoaError(.fileWriteUnknown) }
        }
    }

    @Test func unsafeXCTestParentIsRejected() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: base) }
        let root = base.appendingPathComponent("parent")
        let link = base.appendingPathComponent("link")
        let id = UUID()
        _ = try XCTestCommand.createDirectory(id, in: root.path)
        #expect(throws: POSIXError.self) { try XCTestCommand.createDirectory(id, in: root.path) }
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: root)
        #expect(throws: CLIError.self) { try XCTestCommand.createDirectory(UUID(), in: link.path) }
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
        #expect(throws: CLIError.self) { try XCTestCommand.createDirectory(UUID(), in: root.path) }
    }

    @Test func normalizedXCTestCLI() throws {
        let key = EncryptedRunnerFrame.makeKey(), id = UUID()
        let runner = try Runner(EncryptedRunnerFrame(key: key, session: id, sending: .serverToClient))
        let device = PhysicalDeviceInfo(identifier: UUID(), name: "Fixture", platform: .iPad)
        let session = try PhysicalXCTestSession(device: device, sessionID: id, key: key, target: "org.example",
                                                transport: runner) {}
        let cancel = CancellationFlag()
        let words = ["physical", "xctest_start", device.identifier.uuidString, "org.example"]
        let start = try GestureMCPServer.catalog.command(words)
        #expect(try start.arguments.require("bundle_id", as: String.self) == "org.example")
        try XCTestCommand.serve(session, cancel: cancel) { token throws in
            defer { cancel.cancel() }
            let root = "/tmp/gh-xctest-\(geteuid())"
            let path = root + "/" + token
            #expect((path + "/input").utf8.count < MemoryLayout.size(ofValue: sockaddr_un().sun_path))
            for folder in [root, path] {
                var info = stat()
                try #require(lstat(folder, &info) == 0)
                #expect(info.st_uid == geteuid())
                #expect(info.st_mode & 0o777 == 0o700)
            }
            let tap = ["physical", "xctest_tap", token]
            let swipe = ["physical", "xctest_swipe", token, "0.4", "0.9", "0.4", "0.1"]
            #expect(try XCTestCommand.request(tap + ["0.1", "1"], session: token).contains("(0.1, 1.0)"))
            #expect(try XCTestCommand.request(tap + ["--identifier", "ok"], session: token) == "Tapped")
            #expect(try XCTestCommand.request(swipe, session: token).contains("1180.0 x 820.0"))
            #expect(throws: CLIError.self) {
                try XCTestCommand.request(tap + ["0", "1", "--label", "bad"], session: token)
            }
            #expect(throws: CLIError.self) { try XCTestCommand.request(swipe + ["--seconds", "-1"], session: token) }
            let other = ["physical", "xctest_tap", UUID().uuidString, "0", "1"]
            #expect(throws: CLIError.self) { try XCTestCommand.request(other, session: token) }
        }
        let expected = [
            RunnerRequest(action: "tap", x: 0.1, y: 1), RunnerRequest(action: "tap", target: "ok"),
            RunnerRequest(action: "swipe", seconds: 0.05, x: 0.4, y: 0.9, x2: 0.4, y2: 0.1),
            RunnerRequest(action: "stop")
        ]
        #expect(runner.requests == expected)
    }
}

extension XCTestCommandTests {
    private func makeHost(_ uuid: String, approvals: URL? = nil) -> PhysicalDeviceHost {
        PhysicalDeviceHost(approvals: approvals) { args, _ in
            #expect(args == ["list", "devices"])
            let row: [String: Any] = [
                "identifier": uuid, "deviceProperties": ["name": "Fixture"],
                "connectionProperties": ["tunnelState": "connected", "transportType": "wired"],
                "hardwareProperties": ["deviceType": "iPhone", "reality": "physical", "udid": "fixture"]
            ]
            return ["devices": [row]]
        }
    }

    /// Two copies of the app overlap: the second one starts before the first one has revoked an approval and quit.
    @Test func theNextOwnerOfTheSocketReadsTheLastRevoke() throws {
        let folder = URL(fileURLWithPath: "/tmp/gh-" + UUID().uuidString.prefix(10))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appendingPathComponent("hub.sock").path
        let file = folder.appendingPathComponent("approvals.json")
        let uuid = UUID().uuidString
        func listen(_ host: PhysicalDeviceHost) throws -> HubListener {
            try HubListener(path: path, versions: Versions(app: "3"), physical: host,
                            verify: { _ in getpid() }, factory: { _, _ in [] })
        }
        func call(_ host: PhysicalDeviceHost, _ fields: [String: Any]) throws -> [String: Any] {
            let store = LeaseStore(directory: folder.appendingPathComponent("leases"))
            let server = GestureMCPServer(hub: nil, owner: "test", list: .new, store: store,
                                          physicalHost: host, heartbeat: false)
            defer { server.closeConnection() }
            let params: [String: Any] = ["name": "physical", "arguments": fields]
            let request: [String: Any] = ["id": 1, "method": "tools/call", "params": params]
            let result = try #require(server.handleRequest(request)?["result"] as? [String: Any])
            return try #require(result["structuredContent"] as? [String: Any])
        }
        func isApproved(_ host: PhysicalDeviceHost) throws -> Bool? {
            (try call(host, ["action": "list"])["devices"] as? [[String: Any]])?.first?["approved"] as? Bool
        }
        let allow = ["action": "allow", "device": uuid]
        let first = makeHost(uuid, approvals: file), old = try listen(first)
        #expect(try call(first, allow)["approval_saved"] as? Bool == true)
        let second = makeHost(uuid, approvals: file)
        // The lock of the socket keeps the second one out, and it must not read the file yet.
        #expect(throws: ChannelError.self) { try listen(second) }
        #expect(try isApproved(second) == nil)
        #expect(try call(first, ["action": "release", "device": uuid, "revoke": true])["revoked"] as? Bool == true)
        old.close()

        var next: HubListener?
        let deadline = Date(timeIntervalSinceNow: 5)
        while next == nil, Date() < deadline {
            next = try? listen(second)
            if next == nil { Thread.sleep(forTimeInterval: 0.01) }
        }
        defer { next?.shutdown() }
        try #require(next != nil)
        #expect(try isApproved(second) == false)

        // A late call to the first one must not write over the file of the new owner.
        let undo: [String: Any] = ["action": "allow", "device": uuid, "undo_revoke": true]
        let late = try call(first, undo)
        #expect(late["approval_saved"] as? Bool == false && late["warning"] != nil, "\(late)")
        #expect(try saved(file) == ["revoked"])
        #expect(try call(second, undo)["approval_saved"] as? Bool == true)
        old.shutdown()
        #expect(try saved(file) == ["approved"])
    }

    /// The lists of the file that have a device.
    private func saved(_ file: URL) throws -> [String] {
        let lists = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: [Any]]
        return try #require(lists).filter { !$0.value.isEmpty }.map(\.key)
    }

    /// `gesturectl` reads a timeline in a protected folder itself, so the app never sees this mistake.
    @Test func aMissingLocalFileIsAWrongArgument() throws {
        let call: [String: Any] = ["action": "sensor_replay", "bundle_id": "org.example",
                                   "timeline": "/tmp/\(UUID().uuidString).json"]
        for list in [ToolList.new, .simulator] {
            let error = try #require(throws: InputError.self) {
                try GestureMCPServer.physicalFileArguments(call, on: list)
            }
            let reply = RelayCatalog.refusal(error, id: 7, on: list)
            #expect(reply["id"] as? Int == 7)
            guard list == .new else {
                #expect((reply["error"] as? [String: Any])?["code"] as? Int == -32000 && reply["result"] == nil)
                continue
            }
            let result = try #require(reply["result"] as? [String: Any], "\(reply)")
            #expect(result["isError"] as? Bool == true)
            let named = (result["structuredContent"] as? [String: Any])?["error"] as? [String: Any]
            #expect(named?["code"] as? String == "invalid_arguments")
        }
    }

    /// The app was needed and did not come. Nothing was sent, unlike in a call that ran when the app was lost.
    @Test func aMissingAppIsUnavailable() throws {
        let params: [String: Any] = ["name": "physical", "arguments": ["action": "list"]]
        let message: [String: Any] = ["jsonrpc": "2.0", "id": 7, "method": "tools/call", "params": params]
        let call = RelayCall(message: message, id: 7, key: Data("7".utf8), flag: CancellationFlag())
        let hello = Hello(versions: Versions(app: "5"), owner: "test"), host = AppHost(bundle: .main)
        #expect(try RelayCatalog.offline(call, hello: hello, host: host) == nil)
        let failure = HostFailure.unavailable("No app here")
        let data = try #require(try RelayCatalog.offline(call, hello: hello, host: host, failure: failure))
        let reply = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let result = try #require(reply["result"] as? [String: Any], "\(reply)")
        let named = (result["structuredContent"] as? [String: Any])?["error"] as? [String: Any]
        #expect(result["isError"] as? Bool == true && named?["code"] as? String == "unavailable")
        #expect((named?["message"] as? String)?.isEmpty == false)
    }

    private final class Launches: Sendable {
        let all = Mutex<[PhysicalXCTestSession]>([])
    }

    /// A listener of the app whose runners are fakes. `connect` opens a connection as the command does.
    private func withApp(_ physical: PhysicalDeviceHost,
                         _ body: (HubListener, Launches, _ connect: () throws -> FrameChannel) throws -> Void) throws {
        let path = "/tmp/gh-\(UUID()).sock"
        defer { unlink(path + ".lock") }
        let versions = Versions(app: "3"), launches = Launches()
        let verify: @Sendable (FrameChannel) -> Int32 = { _ in getpid() }
        let listener = try HubListener(path: path, versions: versions, physical: physical,
                                       verify: verify) { hello, client in
            let area = try SimulatorArea(hello: hello, connection: client, helper: nil, physical: physical)
            area.server.startXCTest = { device, manager, target, runners in
                let key = EncryptedRunnerFrame.makeKey(), id = UUID()
                let runner = try Runner(EncryptedRunnerFrame(key: key, session: id, sending: .serverToClient))
                let session = try PhysicalXCTestSession(
                    device: device, sessionID: id, key: key, target: target, transport: runner,
                    accessCheck: {}, runners: runners, allowance: manager.allowance
                )
                launches.all.withLock { $0.append(session) }
                return session
            }
            return [area]
        }
        defer { listener.shutdown() }
        try body(listener, launches) {
            let channel = try FramedChannels.connect(unixDomainSocketPath: path)
            try channel.write(JSONEncoder().encode(Hello(versions: versions, owner: "test")), deadline: .now() + 5)
            let frame = try #require(try channel.read(deadline: .now() + 5))
            #expect(try JSONDecoder().decode(Welcome.self, from: frame).refusal == nil)
            return channel
        }
    }

    @Test func hostedCLIEOFAndNewAppConnectionShareOneRunner() throws {
        let uuid = UUID().uuidString
        try withApp(makeHost(uuid)) { app, launches, connect in
            for target in ["org.example.first", "org.example.second"] {
                let channel = try connect()
                defer { channel.close() }
                let cancel = CancellationFlag()
                let wanted = XCTestCommand.Hosted(device: uuid, target: target) { "fixture" }
                try XCTestCommand.serveHosted(channel: channel, wanted, cancel: cancel) { id, kind in
                    defer { cancel.cancel() }
                    #expect(kind == "usbLoopback")
                    let session = try #require(launches.all.withLock { $0.first })
                    #expect(session.targetBundleID == target)
                    #expect(id != session.sessionID.uuidString)
                    let words = ["physical", "xctest_tap", id, "0.4", "0.8"]
                    let answer = try XCTestCommand.request(words, session: id)
                    #expect(answer.contains("1180.0 x 820.0") && !answer.contains("\n"))
                }
            }
            #expect(launches.all.withLock { $0.count } == 1)
            #expect(app.needsDrain)
            app.shutdown()
            #expect(launches.all.withLock { $0.first?.state } == .stopped)
        }
    }

    /// The UUID had other hardware when the command checked it. Nobody has checked the one that the app sees now.
    @Test func hostedStartApprovesOnlyTheHardwareThatItChecked() throws {
        let uuid = UUID().uuidString, id = try #require(UUID(uuidString: uuid)), physical = makeHost(uuid)
        let device = PhysicalDeviceInfo(identifier: id, name: "Fixture", platform: .iPhone, hardwareUDID: "fixture")
        try withApp(physical) { _, launches, connect in
            let channel = try connect(), cancel = CancellationFlag()
            defer { channel.close() }
            let wanted = XCTestCommand.Hosted(device: uuid, target: "org.example") { "other" }
            let refusal = #expect(throws: (any Error).self) {
                // A start that works must end too, or this test would wait forever instead of failing.
                try XCTestCommand.serveHosted(channel: channel, wanted, cancel: cancel) { _, _ in cancel.cancel() }
            }
            #expect(refusal?.localizedDescription.contains("with the hardware UDID other") == true)
            #expect(!physical.decided()(device).isApproved && launches.all.withLock { $0.isEmpty })
        }
    }

    /// The command can approve a device. It does so only when the runner can start, and never against a revoke.
    @Test func hostedStartApprovesOnlyWhatCanStart() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
            try? FileManager.default.removeItem(at: folder)
        }
        let uuid = UUID().uuidString, id = try #require(UUID(uuidString: uuid))
        let physical = makeHost(uuid, approvals: folder.appendingPathComponent("approvals.json"))
        let device = PhysicalDeviceInfo(identifier: id, name: "Fixture", platform: .iPhone, hardwareUDID: "fixture")
        try withApp(physical) { _, launches, connect in
            var checks = 0, warnings = [String]()
            func start(undoRevoke: Bool = false, canStart: Bool = true) throws {
                let channel = try connect(), cancel = CancellationFlag()
                defer { channel.close() }
                let wanted = XCTestCommand.Hosted(device: uuid, target: "org.example", undoRevoke: undoRevoke,
                                                  warn: { warnings.append($0) }, check: {
                    checks += 1
                    // The app has not approved the device at this point.
                    #expect(!physical.decided()(device).isApproved)
                    guard canStart else { throw PhysicalDeviceError.locked }
                    return "fixture"
                })
                try XCTestCommand.serveHosted(channel: channel, wanted, cancel: cancel) { _, _ in cancel.cancel() }
            }
            #expect(throws: PhysicalDeviceError.locked) { try start(canStart: false) }

            // The person who typed the command must learn that the approval ends with the app.
            try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
            try start()
            #expect(physical.decided()(device).isApproved && warnings.count == 1)
            #expect(warnings.first?.contains("could not be saved") == true)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
            try physical.saveApprovals()
            // An approved device needs no check, because this approves nothing.
            try start()
            #expect(checks == 2 && warnings.count == 1)

            #expect(try physical.revoke(id))
            let refusal = #expect(throws: (any Error).self) { try start() }
            #expect(refusal?.localizedDescription.contains("--undo-revoke") == true, "\(String(describing: refusal))")
            #expect(physical.decided()(device).isRevoked && checks == 2)
            #expect(throws: PhysicalDeviceError.locked) { try start(undoRevoke: true, canStart: false) }
            try start(undoRevoke: true)
            #expect(physical.decided()(device) == (true, false))
            #expect(launches.all.withLock { $0.count } == 2)
        }
        let words = ["physical", "xctest_start", uuid, "org.example"]
        #expect(try GestureMCPServer.catalog.command(words + ["--undo-revoke"]).arguments.value("undo_revoke") == true)
        #expect(try GestureMCPServer.catalog.command(words).arguments.value("undo_revoke", as: Bool.self) != true)
    }
}
