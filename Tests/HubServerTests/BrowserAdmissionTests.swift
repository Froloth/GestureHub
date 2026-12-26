import BrowserKit
import Darwin
import Foundation
import HubCore
import HubIPC
import HubMCP
@testable import HubServer
import Testing

struct BrowserAdmissionTests {
    @Test func overflowRefusesOnlyItsOwnID() throws {
        let folder = URL(fileURLWithPath: "/tmp/ba-" + UUID().uuidString.prefix(10))
        defer { try? FileManager.default.removeItem(at: folder) }
        let service = BrowserService(build: "5") { try BrowserSettings(state: folder, isolated: true) }
        defer { service.shutdown(until: .now() + 5) }
        let host = try #require(try service.open(starts: true, home: nil, pid: getpid()))
        var pair = [Int32](repeating: 0, count: 2)
        try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0)
        let input = FramedChannels.adopt(input: pair[0], output: pair[0])
        let output = FramedChannels.adopt(input: pair[1], output: pair[1])
        let hello = Hello(versions: Versions(app: "5"), owner: "fixture")
        let client = ClientConnection(pid: getpid(), identity: hello.identity)
        let connection = BrowserConnection(channel: input, client: client, hello: hello,
                                           service: service, generation: host)
        // Hold the worker off the queue until the reader has handled the whole burst.
        let count = Hello.Browser.maxOutstanding
        for index in 0...count {
            _ = try connection.prepare(Data(#"{"jsonrpc":"2.0","method":"tools/list","id":\#(index)}"#.utf8))
        }
        let overflow = try decoded(output)
        #expect(overflow["id"] as? Int == count)
        #expect((overflow["error"] as? [String: Any])?["code"] as? Int == -32000)
        Thread.detachNewThread { try? connection.run {} }
        defer { output.close(); connection.close() }
        try output.write(Data(#"{"method":"notifications/initialized"}"#.utf8))
        for expected in 0..<count {
            let reply = try decoded(output)
            #expect(reply["id"] as? Int == expected)
            #expect(reply["result"] != nil)
        }
        try output.write(Data(#"{"id":101,"method":"tools/list"}"#.utf8))
        #expect(try decoded(output)["id"] as? Int == 101)
    }

    @Test func startWaitsForTheClosingGeneration() throws {
        let folder = URL(fileURLWithPath: "/tmp/ba-" + UUID().uuidString.prefix(10))
        defer { try? FileManager.default.removeItem(at: folder) }
        let service = BrowserService(build: "5") { try BrowserSettings(state: folder, isolated: true) }
        defer { service.shutdown(until: .now() + 5) }
        let old = try #require(try service.open(starts: true, home: nil, pid: getpid()))
        let client = ConnectionID()
        let closing = DispatchSemaphore(value: 0)
        try old.attach(client) { closing.signal() }
        Thread.detachNewThread { _ = service.stop(old, until: .now() + 5) }
        #expect(closing.wait(timeout: .now() + 2) == .success)
        #expect(try service.open(starts: false, home: nil, pid: getpid()) == nil)
        let release = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            _ = release.wait(timeout: .now() + 0.2)
            old.detach(client)
        }
        let next = try #require(try service.open(starts: true, home: nil, pid: getpid()))
        #expect(next !== old)
        #expect(old.ended.wait(timeout: .now() + 1) == .success)
        #expect(service.stop(old, until: .now() + 1))
        #expect(try service.open(starts: false, home: nil, pid: getpid()) === next)
    }

    private func decoded(_ channel: FrameChannel) throws -> [String: Any] {
        let frame = try #require(try channel.read(deadline: .now() + 3))
        let data = try JSONDecoder().decode(HubReply.self, from: frame).response
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}
