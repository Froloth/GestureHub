@testable import BrowserKit
import Foundation
import HubCatalog
import HubIPC
import HubMCP
@testable import HubServer
@testable import MacControl
import Synchronization
import Testing

private final class BrowserBroker: Sendable {
    let calls = Mutex<[String]>([])
    let asking = DispatchSemaphore(value: 0)
    let ended = DispatchSemaphore(value: 0)
    let hold = Mutex(false)

    func open(_ config: MacConfiguration) throws -> HostedMac {
        var engine = MacEngine()
        engine.ask = { [self] name, bundle, call in
            calls.withLock { $0.append(name + "/" + bundle + "/" + call.client.activityID.uuidString) }
            if hold.withLock({ $0 }) {
                asking.signal()
                let deadline = Date(timeIntervalSinceNow: 5)
                while !call.isCancelled(), Date() < deadline { Thread.sleep(forTimeInterval: 0.01) }
                #expect(call.isCancelled())
                ended.signal()
            }
            throw BrowserError(.refused, "Fixture denied")
        }
        return try HostedMac(config, engine: engine)
    }
}

// MacControl installs one immutable configuration per process. Join the same serial
// suite and fixture as the Mac listener, even when the runner runs suites in parallel.
extension MacListenerTests {
    @Test func onlyTheResolvedAppIsAsked() throws {
        let root = Self.root
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let broker = BrowserBroker()
        let fixture = try JoinedFixture(mac: MacHost { [config] in try broker.open(config) })
        defer { fixture.listener.shutdown() }
        let peer = try fixture.peer()
        let other = try fixture.peer()
        defer { peer.close(); other.close() }
        func denied(_ link: FrameChannel, _ engine: String, _ browser: String? = nil) throws {
            var args = ["engine": engine, "action": "tabs"]
            args["browser"] = browser
            let response = try fixture.call(link, args)
            #expect(response.contains("Fixture denied") && !response.contains("effect"), "\(response)")
        }
        let keyboard = try fixture.call(peer, ["engine": "apple_events", "action": "key", "browser": "safari",
                                               "key": "Enter"])
        #expect(keyboard.contains("Real input requires production paths"), "\(keyboard)")
        try denied(peer, "apple_events", "safari")
        try denied(peer, "devtools")
        try denied(peer, "extension")
        try denied(other, "extension")
        _ = try fixture.call(peer, ["action": "page", "engine": "chromium"])
        let calls = broker.calls.withLock { $0 }
        try #require(calls.count == 4)
        let session = try #require(calls[0].split(separator: "/").last)
        #expect(calls[0] == "Safari/com.apple.Safari/" + session)
        #expect(calls[1] == "Google Chrome (devtools)/mac-cu.devtools/" + session)
        #expect(calls[2] == "Google Chrome/com.google.Chrome/" + session)
        #expect(calls[3] != calls[2])
        broker.hold.withLock { $0 = true }
        try peer.write(Data("""
        {"method":"tools/call","id":2,"params":{"name":"browser","arguments":\
        {"engine":"extension","action":"tabs"}}}
        """.utf8))
        try #require(broker.asking.wait(timeout: .now() + 5) == .success)
        try whileWaiting(peer, fixture)
        peer.close()
        #expect(broker.ended.wait(timeout: .now() + 5) == .success)
    }

    private func whileWaiting(_ peer: FrameChannel, _ fixture: JoinedFixture) throws {
        try peer.write(Data("""
        {"method":"tools/call","id":3,"params":{"name":"browser","arguments":{"engine":"extension","action":"tabs"}}}
        """.utf8))
        try peer.write(Data(#"{"method":"notifications/cancelled","params":{"requestId":3}}"#.utf8))
        let frame = try #require(try peer.read(deadline: .now() + 3))
        let data = try JSONDecoder().decode(HubReply.self, from: frame).response
        let answer = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(answer["id"] as? Int == 3)
        #expect((answer["error"] as? [String: Any])?["code"] as? Int == -32800)
        #expect(try fixture.call(peer, ["query": "browser page"], tool: "help").contains("browser page"))
        let text = try fixture.call(peer, ["action": "sessions"], tool: "device")
        let message = try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        let result = try #require(message["result"] as? [String: Any])
        #expect(result["isError"] as? Bool == false)
    }

    @Test func unavailableAndLostHostsRefuse() throws {
        let fixture = try JoinedFixture()
        let peer = try fixture.peer()
        defer { peer.close() }
        let response = try fixture.call(peer, ["engine": "extension", "action": "tabs"])
        #expect(response.contains("Mac control is not running"))
        let cancelled = Mutex(false)
        let host = BrowserApproval(ask: { _, _, _ in cancelled.withLock { $0 = true } },
                                   cancelled: { cancelled.withLock { $0 } })
        #expect(throws: BrowserError.connectionEnded) {
            try host.approve(engine: "devtools", bundleID: "mac-cu.devtools")
        }
    }
}

extension MacListenerTests {
    @Test func quitDuringAQuestion() throws {
        try FileManager.default.createDirectory(at: Self.root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: Self.root) }
        for quit in [false, true] {
            let broker = BrowserBroker()
            broker.hold.withLock { $0 = true }
            let fixture = try JoinedFixture(mac: MacHost { [config] in try broker.open(config) })
            defer { fixture.listener.shutdown() }
            let peer = try fixture.peer()
            defer { peer.close() }
            try peer.write(Data("""
            {"method":"tools/call","id":2,"params":{"name":"browser","arguments":\
            {"engine":"extension","action":"tabs"}}}
            """.utf8))
            try #require(broker.asking.wait(timeout: .now() + 5) == .success)
            if quit {
                fixture.listener.shutdown()
            } else {
                try fixture.stop()
                let frame = try #require(try peer.read(deadline: .now() + 3))
                let data = try JSONDecoder().decode(HubReply.self, from: frame).response
                #expect(String(data: data, encoding: .utf8)?.contains("isError") == true)
                #expect(try fixture.call(peer, ["action": "sessions"], tool: "device").contains("result"))
            }
            #expect(broker.ended.wait(timeout: .now() + 5) == .success)
        }
    }

    @Test func macFailureKeepsItsReason() {
        let busy = BrowserApproval(ask: { _, _, _ in throw approvalFocusError() }, cancelled: { false })
        #expect(throws: BrowserError(.busy, "Desktop focus is held. Try again later.", code: "resource_busy")) {
            try busy.approve(engine: "extension", bundleID: "com.google.Chrome")
        }
        #expect(approvalFocusError().reason == .unknown)
        let cases: [(RecoveryReason, BrowserError.Kind)] = [(.approvalDenied, .refused), (.approvalTimeout, .timeout)]
        for (reason, kind) in cases {
            let host = BrowserApproval(ask: { _, _, _ in throw ToolError("Ask later", reason: reason) },
                                       cancelled: { false })
            #expect(throws: BrowserError(kind, "Ask later", code: reason.rawValue)) {
                try host.approve(engine: "extension", bundleID: "com.google.Chrome")
            }
        }
    }

    @Test func consentIsReusedOnlyForTheSameBundle() throws {
        let allowed = Mutex<[String]>([])
        let approval = BrowserApproval(ask: { _, bundle, _ in
            allowed.withLock { if !$0.contains(bundle) { $0.append(bundle) } }
        }, cancelled: { false })
        defer { withExtendedLifetime(approval) {} }
        let home = BrowserHome(folder: Self.root)
        let tool = BrowserTool(devTools: DevToolsEngines(home: home), extensions: ExtensionEngines(home: home),
                               host: approval, list: .new)
        for engine in ["devtools", "extension", "extension", "chromium", "webkit", "apple_events"] {
            _ = try tool.authorize(engine, args: ["action": "tabs", "browser": "safari"])
        }
        #expect(allowed.withLock { $0 } == ["mac-cu.devtools", "com.google.Chrome", "com.apple.Safari"])
    }
}

extension MacListenerTests {
    @Test func joinedQueueAndActiveCancellation() throws {
        try FileManager.default.createDirectory(at: Self.root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: Self.root) }
        let broker = BrowserBroker()
        broker.hold.withLock { $0 = true }
        let fixture = try JoinedFixture(mac: MacHost { [config] in try broker.open(config) })
        defer { fixture.listener.shutdown() }
        let peer = try fixture.peer()
        defer { peer.close() }
        let limit = Hello.Browser.maxOutstanding
        func read() throws -> [String: Any] {
            let frame = try #require(try peer.read(deadline: .now() + 4))
            let data = try JSONDecoder().decode(HubReply.self, from: frame).response
            return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        }
        for id in 0...limit + 1 {
            try peer.write(Data("""
            {"method":"tools/call","id":\(id),"params":{"name":"browser",
            "arguments":{"engine":"extension","action":"tabs"}}}
            """.replacingOccurrences(of: "\n", with: "").utf8))
            if id == 0 { try #require(broker.asking.wait(timeout: .now() + 5) == .success) }
        }
        let overflow = try read()
        #expect(overflow["id"] as? Int == limit + 1)
        // Nothing was sent, and a program must be able to see that.
        let refused = try #require(overflow["result"] as? [String: Any], "\(overflow)")
        #expect(refused["isError"] as? Bool == true)
        let named = (refused["structuredContent"] as? [String: Any])?["error"] as? [String: Any]
        #expect(named?["code"] as? String == "busy")
        for id in (0...limit).reversed() {
            try peer.write(Data("""
            {"method":"notifications/cancelled","params":{"requestId":\(id)}}
            """.utf8))
            let answer = try read()
            #expect(answer["id"] as? Int == id)
            if id > 0 { #expect((answer["error"] as? [String: Any])?["code"] as? Int == -32800) }
        }
        #expect(broker.ended.wait(timeout: .now() + 5) == .success)
        #expect(broker.calls.withLock { $0.count } == 1)
    }
}
