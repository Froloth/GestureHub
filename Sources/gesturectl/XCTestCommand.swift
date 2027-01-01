import Darwin
import Foundation
import GestureKit
import HubIPC
import HubMCP

/// Each CLI has a private input socket. A bundled CLI uses its own verified app connection.
enum XCTestCommand {
    private static let framing = Framing.ndjson(maxFrameLength: 16_384)
    private static var parent: String { "/tmp/gh-xctest-\(geteuid())" }

    private static func checkParent(_ path: String) throws {
        var info = stat()
        guard Darwin.lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR,
              info.st_uid == geteuid(), info.st_mode & 0o777 == 0o700 else {
            throw CLIError(description: "Expected a private XCTest directory owned by the current user.")
        }
    }

    static func createDirectory(_ id: UUID, in root: String = parent) throws -> String {
        guard Darwin.mkdir(root, 0o700) == 0 || errno == EEXIST else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        try checkParent(root)
        let path = root + "/" + id.uuidString
        guard Darwin.mkdir(path, 0o700) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        return path
    }

    private struct Reply: Codable {
        let message: String
        let failed: Bool
    }

    private static func verify(_ channel: FrameChannel) throws {
        guard let executable = Bundle.main.executableURL else { throw ChannelError.refused }
        let fd = try channel.duplicateSocket()
        defer { close(fd) }
        _ = try FrameChannel.verifiedPeer(of: fd, allowing: [executable])
    }

    static func request(_ words: [String], session: String) throws -> String {
        guard let id = UUID(uuidString: session) else { throw CLIError(description: "Expected a CLI session UUID from physical xctest_start.") }
        let channel: FrameChannel
        do {
            try checkParent(parent)
            channel = try FramedChannels.connect(unixDomainSocketPath: parent + "/" + id.uuidString + "/input", framing: framing)
        } catch {
            throw CLIError(description: "No CLI session. Keep physical xctest_start running and use its session UUID.")
        }
        defer { channel.close() }
        try verify(channel)
        let reply: Reply
        do {
            try channel.write(JSONEncoder().encode(words), deadline: .now() + 5)
            guard let data = try channel.read(deadline: .now() + 130) else { throw ChannelError.ended }
            reply = try JSONDecoder().decode(Reply.self, from: data)
        } catch {
            throw PhysicalXCTestError.unconfirmed(error.localizedDescription)
        }
        if reply.failed { throw CLIError(description: reply.message) }
        return reply.message
    }

    static func serve(_ session: PhysicalXCTestSession, cancel: CancellationFlag, ready: (String) throws -> Void) throws {
        defer { session.stop() }
        while try session.status() == .starting {
            try cancel.check()
            Thread.sleep(forTimeInterval: 0.25)
        }
        try serve(id: session.sessionID, cancel: cancel, ready: ready,
                  check: { _ = try session.status() }, send: { try $0.send(to: session) })
    }

    /// What the person wants to start, and how to see that it can start.
    struct Hosted {
        let device: String
        let target: String
        /// The person typed `--undo-revoke`.
        var undoRevoke = false
        var warn: (String) -> Void = { FileHandle.standardError.write(Data(($0 + "\n").utf8)) }
        /// Throws when the runner cannot start. The app approves a device only after this, and only the hardware that it returns.
        let check: () throws -> String
    }

    static func serveHosted(_ wanted: Hosted, cancel: CancellationFlag, ready: (String, String) throws -> Void) throws -> Bool {
        let executable = try ClientImage.executable()
        let app = executable.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        guard app.pathExtension == "app", let bundle = Bundle(url: app), let version = ClientImage.version(at: app) else { return false }
        let hello = Hello(versions: Versions(app: version), owner: agentName(nil))
        guard let (channel, welcome) = try AppHost(bundle: bundle).connect(hello, wait: true) else {
            throw CLIError(description: "Open GestureHub.app to use the shared runner, or use --no-app for a private runner.")
        }
        defer { channel.close() }
        guard welcome.versions.catalog == hello.versions.catalog else {
            throw CLIError(description: "Reopen the matching GestureHub.app before starting XCTest.")
        }
        try serveHosted(channel: channel, wanted, cancel: cancel, ready: ready)
        return true
    }

    static func serveHosted(channel: FrameChannel, _ wanted: Hosted, cancel: CancellationFlag,
                            ready: (String, String) throws -> Void) throws {
        let host = HostedXCTest(channel)
        try select(wanted, on: host, cancel: cancel)
        try cancel.check()
        let start = try host.call(["action": "xctest_start", "bundle_id": wanted.target])
        guard let transport = start.data["transport"] as? String else { throw ChannelError.invalidFrame }
        while try host.call(["action": "xctest_status"]).data["state"] as? String != "ready" {
            try cancel.check()
            Thread.sleep(forTimeInterval: 0.25)
        }
        // This token names the CLI socket only. EOF detaches the app connection.
        try serve(id: UUID(), cancel: cancel, ready: { try ready($0, transport) }, check: {
            if channel.disconnected { throw ChannelError.ended }
        }, send: { input in
            // The lines after the first one are for agents: the effect and what was not checked.
            try host.call(input.arguments).text.components(separatedBy: "\n")[0]
        })
    }

    /// Takes a device with an approval as it is. Approves another one only after the check, and a revoked one only with the flag.
    private static func select(_ wanted: Hosted, on host: HostedXCTest, cancel: CancellationFlag) throws {
        let allow: [String: Any] = ["action": "allow", "device": wanted.device]
        var answer: (data: [String: Any], text: String)
        do {
            answer = try host.call(allow.merging(["approved_only": true]) { $1 })
        } catch let refusal as HostedXCTest.Refusal where refusal.code == "not_approved"
            || refusal.code == "approval_revoked" && wanted.undoRevoke {
            var approve = allow
            approve["hardware_udid"] = try wanted.check()
            if wanted.undoRevoke { approve["undo_revoke"] = true }
            try cancel.check()
            answer = try host.call(approve)
        }
        if let warning = answer.data["warning"] as? String { wanted.warn(warning) }
    }

    private static func serve(id: UUID, cancel: CancellationFlag, ready: (String) throws -> Void,
                              check: () throws -> Void, send: @escaping (PhysicalXCTestInput) throws -> String) throws {
        try cancel.check()
        let path = try createDirectory(id)
        defer { try? FileManager.default.removeItem(atPath: path) }
        // Refuse concurrent submissions instead of letting input sit in a queue after a client times out.
        let turn = NSLock()
        let listener = try FramedChannels.listen(unixDomainSocketPath: path + "/input", framing: framing) { channel in
            defer { channel.close() }
            guard (try? verify(channel)) != nil else { return }
            let reply: Reply
            do {
                guard let data = try channel.read(deadline: .now() + 5) else { return }
                let words = try JSONDecoder().decode([String].self, from: data)
                let call = try GestureMCPServer.catalog.command(words)
                guard call.entry.tool == "physical", ["xctest_tap", "xctest_swipe"].contains(call.entry.action),
                      UUID(uuidString: try call.arguments.require("session")) == id else { throw ChannelError.refused }
                guard turn.try() else { throw CLIError(description: "Another CLI input is in progress.") }
                defer { turn.unlock() }
                try cancel.check()
                let input = try PhysicalXCTestInput(call.entry.action, call.arguments)
                reply = Reply(message: try send(input), failed: false)
            } catch {
                reply = Reply(message: error.localizedDescription, failed: true)
            }
            try? channel.write(JSONEncoder().encode(reply), deadline: .now() + 5)
        }
        defer { listener.close() }
        try ready(id.uuidString)
        while !cancel.isCancelled {
            Thread.sleep(forTimeInterval: 0.5)
            try check()
        }
    }
}

/// Synchronous calls are serialized by the CLI input turn. Never retry after losing a reply.
private struct HostedXCTest {
    let channel: FrameChannel
    init(_ channel: FrameChannel) { self.channel = channel }

    struct Refusal: Error, CustomStringConvertible, LocalizedError {
        let code: String?
        let description: String
        var errorDescription: String? { description }
    }

    func call(_ args: [String: Any]) throws -> (data: [String: Any], text: String) {
        let id = UUID().uuidString
        let frame = GestureMCPServer.encode(["jsonrpc": "2.0", "id": id, "method": "tools/call",
                                             "params": ["name": "physical", "arguments": args]])
        let result: [String: Any]
        do {
            try channel.write(frame, deadline: .now() + 5)
            guard let bytes = try channel.read(deadline: .now() + 125) else { throw ChannelError.ended }
            let reply = try JSONDecoder().decode(HubReply.self, from: bytes)
            guard let message = try JSONSerialization.jsonObject(with: reply.response) as? [String: Any],
                  message["id"] as? String == id, let body = message["result"] as? [String: Any] else {
                throw ChannelError.invalidFrame
            }
            result = body
        } catch {
            channel.close()
            throw PhysicalXCTestError.unconfirmed(error.localizedDescription)
        }
        let text = (result["content"] as? [[String: Any]])?.first?["text"] as? String ?? ""
        let data = result["structuredContent"] as? [String: Any] ?? [:]
        if result["isError"] as? Bool == true {
            throw Refusal(code: (data["error"] as? [String: Any])?["code"] as? String, description: text)
        }
        return (data, text)
    }
}

private extension PhysicalXCTestInput {
    var arguments: [String: Any] {
        switch self {
        case .element(.identifier(let id)): ["action": "xctest_tap", "identifier": id]
        case .element(.label(let label)): ["action": "xctest_tap", "label": label]
        case .tap(let x, let y): ["action": "xctest_tap", "x": x, "y": y]
        case .swipe(let x, let y, let x2, let y2, let seconds, let hold):
            ["action": "xctest_swipe", "x": x, "y": y, "x2": x2, "y2": y2, "seconds": seconds, "hold": hold]
        }
    }
}
