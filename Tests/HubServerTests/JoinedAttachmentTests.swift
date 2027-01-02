import BrowserKit
import Foundation
import HubCatalog
import HubCore
import HubDaemon
import HubIPC
import HubMCP
@testable import HubServer
@testable import MacControl
import Synchronization
import Testing

extension MacListenerTests {
    /// The fake says yes. Stop at the first shared section before an engine can reach a browser.
    @Test func joinedApprovalAndTurnHaveOneOwner() throws {
        let fixture = try JoinedFixture()
        try FileManager.default.createDirectory(at: Self.root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: Self.root) }
        let owner = Mutex<String?>(nil)
        let host = MacHost { [config] in
            var engine = MacEngine()
            engine.ask = { _, _, call in owner.withLock { $0 = call.client.activityID.uuidString } }
            return try HostedMac(config, engine: engine)
        }
        defer {
            let done = DispatchSemaphore(value: 0)
            host.stop { done.signal() }
            #expect(done.wait(timeout: .now() + 5) == .success)
        }
        let service = BrowserService(build: "5") { [folder = fixture.folder] in
            try BrowserSettings(state: folder, isolated: true)
        }
        defer { service.shutdown(until: .now() + 5) }
        var hello = Hello(versions: Versions(app: "5"), owner: "test")
        hello.browserHome = fixture.home.path
        let client = ClientConnection(pid: getpid(), identity: hello.identity)
        var pair = [Int32](repeating: 0, count: 2)
        try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0)
        let channel = FramedChannels.adopt(input: pair[0], output: pair[0])
        let peer = FramedChannels.adopt(input: pair[1], output: pair[1])
        defer { channel.close(); peer.close() }
        let calls = JoinedCalls(channel)
        let mac = JoinedMac(host, client: client, calls: calls)
        defer { mac.close() }
        let web = JoinedBrowser(peer: (client, hello), service: service, channel: channel,
                                mac: mac, answers: calls) { isolated, caller, session in
            #expect(isolated && caller.id == client.id)
            #expect(session != nil && session == owner.withLock { $0 })
            return BrowserDesktop(isolated: isolated) { _, number, _, _ in
                throw BrowserError(.busy, "Recorded turn \(number)")
            }
        }
        defer { web.close() }
        for _ in 1...2 {
            try #require(calls.begin(1, in: .browser) != nil)
            try #require(try web.prepare(Data("""
            {"id":1,"params":{"name":"browser","arguments":{"engine":"extension","action":"tabs"}}}
            """.utf8)) == nil)
            let frame = try #require(try peer.read(deadline: .now() + 5))
            let response = try JSONDecoder().decode(HubReply.self, from: frame).response
            let text = try #require(String(data: response, encoding: .utf8))
            #expect(text.contains("isError") && text.contains("unknown key"))
        }
        #expect(owner.withLock { $0 } == nil)
    }
}
