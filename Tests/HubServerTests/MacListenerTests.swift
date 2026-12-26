import Foundation
import HubCore
import HubIPC
import HubMCP
@testable import HubServer
@testable import MacControl
import Synchronization
import Testing

private final class EngineProbe: Sendable {
    let calls = Mutex(0)
    let script = DispatchGroup()
    let waiting = DispatchSemaphore(value: 0)
    let acting = DispatchSemaphore(value: 0)
    let stopped = DispatchSemaphore(value: 0)

    func start(_ config: MacConfiguration) throws -> HostedMac {
        let engine = MacEngine(run: { [self] message, call in
            guard message["method"] as? String == "tools/call" else { return handle(message, call: call) }
            calls.withLock { $0 += 1 }
            if message["id"] as? Int == 8 {
                let scripts = call.client.scripts
                scripts.enter()
                script.notify(queue: .global()) { scripts.leave() }
                block(acting, call)
            }
            if message["id"] as? Int == 9 || message["id"] as? String == "held" { block(acting, call) }
            return ["id": message["id"] ?? 0, "result": ["label": call.label]]
        }, wait: { [self] _, call in
            block(waiting, call)
            return ["cancelled": call.isCancelled()]
        })
        return try HostedMac(config, engine: engine)
    }

    private func block(_ gate: DispatchSemaphore, _ call: MacCall) {
        let done = DispatchSemaphore(value: 0)
        call.approvalCancellation.setHandler { done.signal() }
        gate.signal()
        #expect(done.wait(timeout: .now() + 10) == .success)
        stopped.signal()
    }
}

private struct Peer {
    let channel: FrameChannel
    let welcome: Welcome

    init(_ path: String, _ name: String, simulatorOnly: Bool = false) throws {
        let link = try FramedChannels.connect(unixDomainSocketPath: path)
        var hello = Hello(versions: Versions(app: "3"), owner: "test")
        hello.identity = AgentIdentity(agentName: "test", provider: "test", sessionID: "probe")
        hello.startedAs = name
        if simulatorOnly { hello.areas = "simulator" }
        try link.write(JSONEncoder().encode(hello), deadline: .now() + 10)
        let frame = try #require(try link.read(deadline: .now() + 10))
        welcome = try JSONDecoder().decode(Welcome.self, from: frame)
        channel = link
    }

    func send(_ msg: [String: Any]) throws {
        try channel.write(JSONSerialization.data(withJSONObject: msg), deadline: .now() + 10)
    }

    func call(_ tool: String, id: Any, action: String = "") throws {
        // The catalog refuses a call without its fields before it gets to the engine.
        var arguments: [String: Any] = ["action": action]
        if tool == "act" { arguments = ["app": "Example", "actions": [["type": "wait"]]] }
        let params: [String: Any] = ["name": tool, "arguments": arguments]
        try send(["id": id, "method": "tools/call", "params": params])
    }

    func read() throws -> Data {
        let frame = try #require(try channel.read(deadline: .now() + 10))
        return try JSONDecoder().decode(HubReply.self, from: frame).response
    }

    func reply() throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: read()) as? [String: Any])
    }

    func result() throws -> [String: Any] { try #require(try reply()["result"] as? [String: Any]) }

    func list() throws -> [String] {
        try send(["id": 10, "method": "tools/list"])
        let tools = try #require(try result()["tools"] as? [[String: Any]])
        return tools.compactMap { $0["name"] as? String }
    }
}

@Suite(.serialized)
struct MacListenerTests {
    static let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("m" + UUID().uuidString.prefix(7))
    var config: MacConfiguration {
        let folder = Self.root
        return MacConfiguration(application: folder, resources: folder, executable: folder, helper: folder,
                                identifier: "test.fixture", support: folder)
    }
    private var path: String { Self.root.appendingPathComponent("hub.sock").path }
    private let probe = EngineProbe()

    private func listen() throws -> HubListener {
        try FileManager.default.createDirectory(at: Self.root, withIntermediateDirectories: true)
        let host = MacHost { [config, probe] in try probe.start(config) }
        let verify: @Sendable (FrameChannel) -> Int32 = { _ in getpid() }
        return try HubListener(path: path, versions: Versions(app: "3"), mac: host, verify: verify) { hello, client in
            [try SimulatorArea(hello: hello, connection: client, helper: nil)]
        }
    }

    private func clean(_ server: HubListener) {
        server.shutdown()
        try? FileManager.default.removeItem(at: Self.root)
    }

    @Test func joinedHelpAndSimulatorBypassBlockedMac() throws {
        let server = try listen()
        defer { clean(server) }
        let peer = try Peer(path, "gesturectl")
        let names = try peer.list()
        #expect(names.contains("act") && names.contains("device"))
        try peer.call("act", id: "held")
        try #require(probe.acting.wait(timeout: .now() + 10) == .success)
        try peer.call("device", id: "held", action: "sessions")
        let duplicate = try peer.reply()
        #expect((duplicate["error"] as? [String: Any])?["code"] as? Int == -32600)
        try peer.send(["id": 1, "method": "tools/call", "params": ["name": "help"]])
        #expect(try peer.reply()["id"] as? Int == 1)
        try peer.call("device", id: 2, action: "lease_status")
        #expect(try peer.reply()["id"] as? Int == 2)
        try peer.send(["method": "notifications/cancelled", "params": ["requestId": "held"]])
        #expect(try peer.reply()["id"] as? String == "held")
        #expect(probe.calls.withLock { $0 } == 1)
    }

    @Test func namedSessions() throws {
        let initial = PermissionGate.shared.promptCount
        let server = try listen()
        defer { clean(server) }
        let sim = try Peer(path, "gesturectl", simulatorOnly: true)
        let names = try sim.list()
        #expect(names.contains("gesture") && !names.contains("act"))
        #expect(PermissionGate.shared.promptCount == initial)
        let mac = try Peer(path, "mac-cu")
        #expect(mac.welcome.refusal == nil)
        #expect(try mac.list() == ["get_app_state", "act", "browser", "tutor", "help"])
        try mac.send(["method": "initialize", "id": 1])
        let result = try mac.result()
        let info = try #require(result["serverInfo"] as? [String: String])
        #expect(info["name"] == "mac-cu" && info["version"] == MacConfiguration.contractVersion)
        #expect((result["instructions"] as? String)?.contains("\nRead with get_app_state") == true)
        try mac.call("gesture", id: 4)
        #expect(try mac.result()["isError"] as? Bool == true)
        try sim.call("act", id: 5)
        #expect(try sim.result()["isError"] as? Bool == true)
        #expect(probe.calls.withLock { $0 } == 0 && PermissionGate.shared.promptCount == initial)
    }

    @Test func simulatorRefusesControl() throws {
        let server = try listen()
        defer { clean(server) }
        let sim = try Peer(path, "gesturectl", simulatorOnly: true)
        let mac = try Peer(path, "mac-cu")
        let cmd = try #require(MacCommand(["--mode", "show=off"]))
        try sim.send(cmd.request)
        let rejected = try #require(String(data: sim.read(), encoding: .utf8))
        var invented = cmd.request
        invented["method"] = "mac-cu/unknown"
        try sim.send(invented)
        let ordinary = try #require(String(data: sim.read(), encoding: .utf8))
        #expect(ordinary.contains("-32601"))
        #expect(rejected == ordinary.replacingOccurrences(of: "mac-cu/unknown", with: MacCommand.method))
        #expect(probe.calls.withLock { $0 } == 0)
        #expect(server.macArea?.snapshot().modes["show"] == "glow")
        try mac.send(cmd.request)
        #expect(try mac.result()["exit"] as? Int == 0)
        #expect(server.macArea?.snapshot().modes["show"] == "off")
    }

    @Test func independentWaitAndCancel() throws {
        let server = try listen()
        defer { clean(server) }
        let first = try Peer(path, "mac-cu")
        let second = try Peer(path, "mac-cu")
        try first.call("tutor", id: 1, action: "wait")
        try #require(probe.waiting.wait(timeout: .now() + 10) == .success)
        try first.call("act", id: 2)
        #expect(try first.result()["label"] as? String == "test")
        try first.call("act", id: 9)
        try #require(probe.acting.wait(timeout: .now() + 10) == .success)
        try second.send(["method": "ping", "id": 3])
        #expect(try second.reply()["id"] as? Int == 3)
        for id in [9, 1] {
            try first.send(["method": "notifications/cancelled", "params": ["requestId": id]])
            let reply = try first.reply()
            #expect(reply["id"] as? Int == id)
            if id == 1 {
                let result = try #require(reply["result"] as? [String: Any])
                #expect(result["cancelled"] as? Bool == true)
            }
        }
    }

    @Test func quitAndDrain() throws {
        let server = try listen()
        defer { try? FileManager.default.removeItem(at: Self.root) }
        let sim = try Peer(path, "gesturectl")
        #expect(!server.hasMacSessions)
        try sim.call("act", id: 9)
        try #require(probe.acting.wait(timeout: .now() + 5) == .success)
        let first = try Peer(path, "mac-cu")
        let quitter = try Peer(path, "mac-cu")
        let quit = try #require(MacCommand(["--quit-daemon"]))
        try quitter.send(quit.request)
        #expect(try quitter.result()["exit"] as? Int == 0)
        #expect(try first.channel.read(deadline: .now() + 5) == nil)
        #expect(try sim.reply()["id"] as? Int == 9)
        #expect(try sim.list().contains("gesture"))
        try sim.call("act", id: 77)
        #expect(try sim.reply()["id"] as? Int == 77)
        let next = try Peer(path, "mac-cu")
        try next.call("act", id: 9)
        try #require(probe.acting.wait(timeout: .now() + 10) == .success)
        #expect(server.hasMacSessions)
        server.shutdown()
        #expect(probe.stopped.wait(timeout: .now()) == .success)
        #expect(!server.hasMacSessions)
        #expect(try next.channel.read(deadline: .now() + 5) == nil)
        #expect(!FileManager.default.fileExists(atPath: config.socket.path))
    }

    @Test func reopeningDrain() throws {
        let server = try listen()
        defer { clean(server) }
        let stuck = try Peer(path, "mac-cu")
        let first = try Peer(path, "mac-cu")
        let second = try Peer(path, "mac-cu")
        probe.script.enter()
        defer { probe.script.leave() }
        try stuck.call("act", id: 8)
        try #require(probe.acting.wait(timeout: .now() + 10) == .success)
        let quit = try #require(MacCommand(["--quit-daemon"]))
        try first.send(quit.request)
        try #require(probe.stopped.wait(timeout: .now() + 10) == .success)
        try second.send(quit.request)
        let next = try Peer(path, "mac-cu")
        #expect(next.welcome.refusal == nil)
        #expect(try first.result()["exit"] as? Int == 0)
        #expect(try second.result()["exit"] as? Int == 0)
        #expect(try stuck.channel.read(deadline: .now() + 2) == nil)
        let rows = server.macArea?.snapshot().status["sessions"] as? [[String: Any]]
        #expect(rows?.contains { $0["alive"] as? Bool == false } == true)
        #expect(try next.list().contains("act"))
    }

    @Test func oldDaemonIsolatesMac() throws {
        try FileManager.default.createDirectory(at: Self.root, withIntermediateDirectories: true)
        let old = try FramedChannels.listen(unixDomainSocketPath: config.socket.path) { link in
            _ = try? link.read(deadline: .now() + 5)
            try? link.write(Data("{}".utf8), deadline: .now() + 5)
        }
        let server = try listen()
        defer { old.close(); clean(server) }
        let mac = try Peer(path, "mac-cu")
        #expect(mac.welcome.refusal?.contains("PID \(getpid())") == true)
        #expect(server.macArea == nil)
        let joined = try Peer(path, "gesturectl")
        let names = try joined.list()
        #expect(names.contains("gesture") && names.contains("act"))
        try joined.call("act", id: 11)
        #expect(try joined.read().contains(Data("Mac control is not running".utf8)))
        let query = ["name": "help", "arguments": ["tool": "get_app_state"]] as [String: Any]
        try joined.send(["id": 12, "method": "tools/call", "params": query])
        #expect(try joined.read().contains(Data("Mac control is not running".utf8)))
        // FrameListener unlinks the socket asynchronously before dropping its file lock.
        let ended = DispatchSemaphore(value: 0)
        let pathLock = config.socket.path + ".lock"
        old.close()
        Thread.detachNewThread {
            let fd = open(pathLock, O_RDONLY | O_EXLOCK)
            if fd >= 0 { close(fd); ended.signal() }
        }
        try #require(ended.wait(timeout: .now() + 5) == .success)
        let next = try Peer(path, "mac-cu")
        #expect(next.welcome.refusal == nil)
        #expect(try next.list().contains("act"))
    }
}
