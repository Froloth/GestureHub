import Darwin
import Foundation
import GestureKit
import HubIPC

/// A CLI session has a single owner. It never attaches to an MCP connection or exports the runner key.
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
            guard let data = try channel.read(deadline: .now() + 65) else { throw ChannelError.ended }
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
        let id = session.sessionID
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
                reply = Reply(message: try input.send(to: session), failed: false)
            } catch {
                reply = Reply(message: error.localizedDescription, failed: true)
            }
            try? channel.write(JSONEncoder().encode(reply), deadline: .now() + 5)
        }
        defer { listener.close() }
        try ready(id.uuidString)
        while !cancel.isCancelled {
            Thread.sleep(forTimeInterval: 0.5)
            _ = try session.status()
        }
    }
}
