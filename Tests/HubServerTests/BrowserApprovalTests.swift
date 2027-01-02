import ABCore
@testable import BrowserKit
import Foundation
import HubCatalog
import HubDaemon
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
        defer { peer.close() }
        for engine in ["apple_events", "devtools", "extension"] {
            let reply = try fixture.call(peer, ["engine": engine, "action": "tabs"])
            #expect(reply.contains("isError") && reply.contains("engine"), "\(engine) \(reply)")
        }
        #expect(broker.calls.withLock { $0.isEmpty })
        let help = try fixture.call(peer, ["query": "browser read"], tool: "help")
        #expect(help.contains("browser read"))
    }

    @Test func unavailableAndLostHostsRefuse() throws {
        let fixture = try JoinedFixture()
        let peer = try fixture.peer()
        defer { peer.close() }
        let response = try fixture.call(peer, ["engine": "extension", "action": "tabs"])
        #expect(response.contains("isError") && response.contains("unknown key"))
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
        let fixture = try JoinedFixture()
        defer { fixture.listener.shutdown() }
        let peer = try fixture.peer()
        defer { peer.close() }
        let generation = try #require(
            try fixture.listener.browser.open(starts: true, home: fixture.home.path, pid: getpid()))
        let identity = SessionIdentity(agent: "other", session: "s", project: "p", pid: getpid(), processStart: nil)
        _ = try generation.host.area.queue.acquire(
            "browser:automated_chrome/default", by: BrowserCaller(identity, owner: "other"),
            purpose: "hold", seconds: 0)
        try peer.write(Data(
            #"{"method":"tools/call","id":2,"params":{"name":"browser","arguments":{"action":"click","target":"@e1"}}}"#
                .utf8))
        let limit = ContinuousClock.now + .seconds(5)
        while generation.host.area.queue.waiting(behind: "other").isEmpty, ContinuousClock.now < limit {
            Thread.sleep(forTimeInterval: 0.01)
        }
        try fixture.stop()
        let frame = try #require(try peer.read(deadline: .now() + 5))
        let data = try JSONDecoder().decode(HubReply.self, from: frame).response
        #expect(String(data: data, encoding: .utf8)?.contains("isError") == true)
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
        let fixture = try JoinedFixture()
        defer { fixture.listener.shutdown() }
        let peer = try fixture.peer()
        defer { peer.close() }
        let generation = try #require(
            try fixture.listener.browser.open(starts: true, home: fixture.home.path, pid: getpid()))
        let identity = SessionIdentity(agent: "other", session: "s", project: "p", pid: getpid(), processStart: nil)
        _ = try generation.host.area.queue.acquire(
            "browser:automated_chrome/default", by: BrowserCaller(identity, owner: "other"),
            purpose: "hold", seconds: 0)
        let limit = Hello.Browser.maxOutstanding
        func read() throws -> [String: Any] {
            let frame = try #require(try peer.read(deadline: .now() + 4))
            let data = try JSONDecoder().decode(HubReply.self, from: frame).response
            return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        }
        for id in 0...limit + 1 {
            try peer.write(Data("""
            {"method":"tools/call","id":\(id),"params":{"name":"browser","arguments":{"action":"click","target":"@e1"}}}
            """.utf8))
            if id == 0 {
                let end = ContinuousClock.now + .seconds(5)
                while generation.host.area.queue.waiting(behind: "other").isEmpty, ContinuousClock.now < end {
                    Thread.sleep(forTimeInterval: 0.01)
                }
            }
        }
        let overflow = try read()
        #expect(overflow["id"] as? Int == limit + 1)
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
    }
}
