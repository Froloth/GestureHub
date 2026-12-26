import Foundation
import HubCore
import HubIPC
import HubMCP
@testable import HubServer
import Testing

final class JoinedFixture {
    let folder = URL(fileURLWithPath: "/tmp/jb-" + UUID().uuidString.prefix(12))
    let listener: HubListener
    var path: String { folder.appendingPathComponent("hub.sock").path }
    var home: URL { folder.appendingPathComponent("BrowserHub") }

    init(mac: MacHost? = nil, pin: String? = nil) throws {
        let fake = Bundle(for: JoinedFixture.self).bundleURL.deletingLastPathComponent()
            .appendingPathComponent("ab-fake-browser").path
        try #require(FileManager.default.isExecutableFile(atPath: fake))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("browser.json")
        try JSONEncoder().encode(["pin": pin ?? fake]).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        listener = try HubListener(path: folder.appendingPathComponent("hub.sock").path, versions: Versions(app: "5"),
                                   mac: mac, verify: { _ in getpid() }, factory: { hello, client in
            [try SimulatorArea(hello: hello, connection: client, helper: nil)]
        })
    }

    deinit {
        listener.shutdown()
        try? FileManager.default.removeItem(at: folder)
    }

    /// The limits only end a hang: at the start of a parallel run the listener can wait seconds for a thread.
    func peer(_ configure: (inout Hello) -> Void = { _ in }) throws -> FrameChannel {
        let link = try FramedChannels.connect(unixDomainSocketPath: path)
        var hello = Hello(versions: Versions(app: "5"), owner: "fixture")
        hello.browserHome = home.path
        hello.identity = AgentIdentity(agentName: "test", provider: "test", sessionID: "same")
        hello.browser = Hello.Browser(starts: nil)
        configure(&hello)
        try link.write(JSONEncoder().encode(hello), deadline: .now() + 30)
        let frame = try #require(try link.read(deadline: .now() + 30))
        let welcome = try JSONDecoder().decode(Welcome.self, from: frame)
        try #require(welcome.refusal == nil)
        return link
    }

    func stop() throws {
        let control = try peer { $0.startedAs = "browserctl"; $0.browser?.starts = false }
        defer { control.close() }
        for (method, params) in [("hello", ["protocolVersion": 1, "clientBuild": "other"] as [String: Any]),
                                 ("daemon.stop", [:])] {
            try control.write(JSONSerialization.data(withJSONObject: [
                "jsonrpc": "2.0", "id": 1, "method": method, "params": params
            ]))
            let frame = try #require(try control.read(deadline: .now() + 30))
            let reply = try #require(try JSONSerialization.jsonObject(with: frame) as? [String: Any])
            try #require(reply["result"] != nil, "\(reply)")
        }
    }

    func call(_ peer: FrameChannel, _ args: [String: Any], tool: String = "browser") throws -> String {
        try peer.write(JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["name": tool, "arguments": args]
        ]))
        let frame = try #require(try peer.read(deadline: .now() + 30))
        let data = try JSONDecoder().decode(HubReply.self, from: frame).response
        return try #require(String(data: data, encoding: .utf8))
    }
}

struct CombinedBrowserTests {
    private let page = ["action": "page", "engine": "chromium", "session": "joined"]

    @Test func metadataAndInvalidCallsStayLazy() throws {
        let host = try JoinedFixture()
        let peer = try host.peer { $0.browser?.pin = "/wrong-pin" }
        defer { peer.close() }
        #expect(try host.call(peer, ["query": "browser page"], tool: "help").contains("browser page"))
        #expect(try host.call(peer, ["action": "page"]).contains("isError"))
        #expect(!FileManager.default.fileExists(atPath: host.home.path))
        let refusal = try host.call(peer, page)
        #expect(refusal.contains("wrong-pin") && !refusal.contains("effect"))
        let write = try host.call(peer, ["action": "open", "engine": "chromium", "url": "https://example.test"])
        #expect(write.contains("wrong-pin") && write.contains("refused"))
        let other = try host.peer { $0.browserHome = "/wrong-home" }
        defer { other.close() }
        #expect(try host.call(other, page).contains("wrong-home"))
    }

    @Test func sameLabelDoesNotMergeCallerLimits() throws {
        let host = try JoinedFixture()
        let first = try host.peer { $0.browser?.allow = ["a.test", "b.test"]; $0.browser?.noEval = true }
        let second = try host.peer { $0.browser?.allow = ["a.test"] }
        let equal = try host.peer { $0.browser?.allow = ["b.test", "a.test", "a.test"] }
        defer { first.close(); second.close(); equal.close() }
        // The fake has no page. Policy is decided before a page is needed.
        #expect(try !host.call(first, page).contains("policy_blocked"))
        #expect(try host.call(second, page).contains("policy_blocked"))
        #expect(try !host.call(equal, page).contains("policy_blocked"))
        try host.stop()
        #expect(try host.call(first, ["action": "lease_status"], tool: "device").contains("result"))
        #expect(try !host.call(second, page).contains("policy_blocked"))
        #expect(try host.call(first, page).contains("policy_blocked"))
    }
}
