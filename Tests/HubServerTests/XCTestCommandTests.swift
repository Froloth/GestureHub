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
        #expect(try isApproved(second) == false)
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
        let late = try call(first, allow)
        #expect(late["approval_saved"] as? Bool == false && late["warning"] != nil, "\(late)")
        #expect(try JSONDecoder().decode([[String: String]].self, from: Data(contentsOf: file)).isEmpty)
        #expect(try call(second, allow)["approval_saved"] as? Bool == true)
        old.shutdown()
        #expect(try JSONDecoder().decode([[String: String]].self, from: Data(contentsOf: file)).count == 1)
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

    @Test func hostedCLIEOFAndNewAppConnectionShareOneRunner() throws {
        let path = "/tmp/gh-\(UUID()).sock"
        defer { unlink(path + ".lock") }
        let versions = Versions(app: "3")
        let uuid = UUID().uuidString
        let physical = makeHost(uuid)
        let launches = Mutex<[PhysicalXCTestSession]>([])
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
                launches.withLock { $0.append(session) }
                return session
            }
            return [area]
        }
        defer { listener.shutdown() }
        for target in ["org.example.first", "org.example.second"] {
            let channel = try FramedChannels.connect(unixDomainSocketPath: path)
            defer { channel.close() }
            var hello = Hello(versions: versions, owner: "test")
            hello.areas = "simulator"
            try channel.write(JSONEncoder().encode(hello), deadline: .now() + 5)
            let frame = try #require(try channel.read(deadline: .now() + 5))
            #expect(try JSONDecoder().decode(Welcome.self, from: frame).refusal == nil)
            let cancel = CancellationFlag()
            try XCTestCommand.serveHosted(channel: channel, device: uuid, target: target, cancel: cancel) { id, kind in
                defer { cancel.cancel() }
                #expect(kind == "usbLoopback")
                let session = try #require(launches.withLock { $0.first })
                #expect(session.targetBundleID == target)
                #expect(id != session.sessionID.uuidString)
                let words = ["physical", "xctest_tap", id, "0.4", "0.8"]
                #expect(try XCTestCommand.request(words, session: id).contains("1180.0 x 820.0"))
            }
        }
        #expect(launches.withLock { $0.count } == 1)
        #expect(listener.needsDrain)
        listener.shutdown()
        #expect(launches.withLock { $0.first?.state } == .stopped)
    }
}
