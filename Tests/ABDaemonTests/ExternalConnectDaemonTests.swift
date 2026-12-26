import ABCDP
import ABCore
import ABFixtureServer
import ABProtocol
import Darwin
import Foundation
import Testing

@testable import ABDaemon
@testable import HubIPC

/// `SessionManager.connect` against a loopback stand-in for an externally started browser.
@Suite struct ExternalConnectDaemonTests {
    private static func withManager(
        _ body: (SessionManager, FakeDevToolsServer, String) async throws -> Void
    ) async throws {
        let home = FileManager.default.temporaryDirectory
            .appendingPathComponent("abext-\(UUID().uuidString.prefix(8))")
        let paths = try AppPaths.resolve(environment: ["BROWSERHUB_HOME": home.path], userHome: home.path)
        let manager = SessionManager(paths: paths, environment: [:])
        let endpoint = try await FakeDevToolsServer.start()
        do {
            try await body(manager, endpoint, home.path)
        } catch {
            await manager.closeAll()
            await endpoint.stop()
            try? FileManager.default.removeItem(at: home)
            throw error
        }
        await manager.closeAll()
        await endpoint.stop()
        try? FileManager.default.removeItem(at: home)
    }

    private static func eventually(_ condition: () async -> Bool) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(5)
        while await !condition(), clock.now < deadline {
            try await clock.sleep(for: .milliseconds(10))
        }
    }

    @Test func connectAttachesWithoutAProcessAndCloseOnlyDisconnects() async throws {
        try await Self.withManager { manager, endpoint, home in
            let opened = try await manager.connect(SessionID("ext"), endpoint: "127.0.0.1:\(endpoint.port)")
            #expect(opened.created)
            #expect(opened.session.state == .running)
            #expect(opened.session.browser.pid == 0)
            #expect(opened.session.browser.product == "FakeChrome/1.0")
            #expect(opened.session.browser.headless)
            // The user's browser keeps its download settings: nothing but the version is asked for.
            #expect(endpoint.methods == ["Browser.getVersion"])
            // No pid file: the janitor of a later daemon must never signal a browser it did not start.
            #expect(!FileManager.default.fileExists(atPath: home + "/sessions/ext/browser.json"))
            #expect(await manager.list().map(\.id.rawValue) == ["ext"])

            let again = await #expect(throws: ABError.self) {
                try await manager.connect(SessionID("ext"), endpoint: "127.0.0.1:\(endpoint.port)")
            }
            #expect(again?.message == "session ext is already open")

            try await manager.close(try SessionID("ext"))
            try await Self.eventually { endpoint.openConnections == 0 }
            #expect(endpoint.openConnections == 0)
            #expect(!endpoint.methods.contains("Browser.close"))
        }
    }

    @Test func onlyTheLeaseHolderCanReadTheLiveGate() async throws {
        try await Self.withManager { manager, endpoint, _ in
            let session = try SessionID("ext")
            _ = try await manager.connect(session, endpoint: endpoint.browserURL)
            _ = try await manager.takeOver(session, owner: .cli, headed: false)
            let unattached = try await manager.controlStatus(of: session, owner: .cli)
            #expect(unattached.held == true && unattached.liveGate == nil)

            let router = Router(
                configuration: try DaemonConfiguration(paths: await manager.paths, buildID: "test", environment: [:]),
                sessions: manager, shutdown: ShutdownRequest())
            var move = HumanInputParams(session: session, owner: .cli, action: .mouseMove)
            move.x = 10
            move.y = 10
            _ = try await router.humanInput(move)
            let before = endpoint.methods
            let anonymous = try await manager.controlStatus(of: session, owner: nil)
            let other = try await manager.controlStatus(of: session, owner: ControlOwner("other"))
            #expect(anonymous.liveGate == nil && other.liveGate == nil)
            #expect(anonymous.liveGateRegion == nil && other.liveGateRegion == nil)
            #expect(endpoint.methods == before)
            let status = try await manager.controlStatus(of: session, owner: .cli)
            #expect(status.held == true && status.gate == nil)
            #expect(status.liveGateRegion == ViewportRect(x: 15, y: 20, width: 80, height: 60))
            #expect(status.liveGate == GateInfo(kind: .auth, marker: "url:login.taobao.com", tab: .first))
        }
    }

    @Test func hoverForwardsEveryMoveWithoutPageReads() async throws {
        try await Self.withManager { manager, endpoint, _ in
            let session = try SessionID("hover")
            _ = try await manager.connect(session, endpoint: endpoint.browserURL)
            _ = try await manager.takeOver(session, owner: .cli, headed: false)
            let router = Router(
                configuration: try DaemonConfiguration(paths: await manager.paths, buildID: "test", environment: [:]),
                sessions: manager, shutdown: ShutdownRequest())
            var move = HumanInputParams(session: session, owner: .cli, action: .mouseMove)
            (move.x, move.y) = (10, 10)
            _ = try await router.humanInput(move)
            let start = endpoint.methods.count
            move.x = 20
            _ = try await router.humanInput(move)
            #expect(Array(endpoint.methods.dropFirst(start)) == ["Input.dispatchMouseEvent"])
            let hub = await manager.eventHub(for: session)
            let events = await hub.events(SessionEventFilter(kinds: [.humanInput]), limit: nil)
            #expect(events.events.map(\.text) == ["human moved pointer"])
        }
    }

    @Test func relaunchIsRefusedForAnExternalBrowser() async throws {
        try await Self.withManager { manager, endpoint, _ in
            let params = SessionConnectParams(
                session: try SessionID("ext"), endpoint: endpoint.browserURL,
                policy: PolicyConfig(allowDomains: ["example.com"]))
            let opened = try await manager.connect(params)
            #expect(opened.session.policy?.allowDomains == ["example.com"])
            let refusal = await #expect(throws: ABError.self) {
                try await manager.relaunch(SessionID("ext"), headless: false)
            }
            #expect(refusal?.code == .invalidArguments)
            #expect(refusal?.message.contains("cannot be relaunched") == true)
            #expect(await manager.list().first?.state == .running)
            #expect(!endpoint.methods.contains("Browser.close"))
        }
    }

    @Test func aDroppedConnectionMarksTheSessionCrashedAndConnectReplacesIt() async throws {
        try await Self.withManager { manager, endpoint, _ in
            _ = try await manager.connect(SessionID("ext"), endpoint: endpoint.browserURL)
            endpoint.dropConnections()
            try await Self.eventually { await manager.list().first?.state == .crashed }
            #expect(await manager.list().first?.state == .crashed)

            let reopened = try await manager.connect(SessionID("ext"), endpoint: endpoint.browserURL)
            #expect(reopened.session.state == .running)
            #expect(await manager.list().count == 1)
        }
    }

    @Test func devToolsDisablesNagle() async throws {
        try await Self.withManager { _, endpoint, _ in
            let channel = try await FramedChannels.loopback(host: "127.0.0.1", port: endpoint.port)
            defer { channel.close() }
            var value: Int32 = 0
            var length = socklen_t(MemoryLayout<Int32>.size)
            let result = getsockopt(channel.input, IPPROTO_TCP, TCP_NODELAY, &value, &length)
            #expect(result == 0)
            #expect(value != 0)
        }
    }

    @Test func badEndpointsFailBeforeAnySessionExists() async throws {
        try await Self.withManager { manager, endpoint, _ in
            let tls = await #expect(throws: ABError.self) {
                try await manager.connect(SessionID("ext"), endpoint: "wss://127.0.0.1:\(endpoint.port)/x")
            }
            #expect(tls?.code == .invalidArguments)
            let remote = await #expect(throws: ABError.self) {
                try await manager.connect(SessionID("ext"), endpoint: "ws://198.51.100.7:9222/devtools/browser/x")
            }
            #expect(remote?.code == .invalidArguments)
            #expect(await manager.list().isEmpty)
            #expect(endpoint.methods.isEmpty)
        }
    }
}
