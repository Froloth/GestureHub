import ABCore
import ABFixtureServer
import Darwin
import Foundation
import Testing

@testable import ABCDP

/// `WebSocketTransport` and endpoint discovery against a loopback fake of a browser's DevTools server.
@Suite struct WebSocketTransportTests {
    private static func withServer(
        _ behavior: FakeDevToolsBehavior = .init(),
        _ body: (FakeDevToolsServer) async throws -> Void
    ) async throws {
        let server = try await FakeDevToolsServer.start(behavior: behavior)
        do {
            try await body(server)
            await server.stop()
        } catch {
            await server.stop()
            throw error
        }
    }

    private static func connect(_ endpoint: String) async throws -> CDPConnection {
        let url = try await DevToolsEndpointResolver.resolve(try DevToolsEndpoint.parse(endpoint))
        let connection = CDPConnection(transport: try await WebSocketTransport.connect(to: url))
        await connection.start()
        return connection
    }

    /// Polls `condition` until it holds or five seconds pass.
    private static func eventually(_ condition: @Sendable () -> Bool) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(5)
        while !condition(), clock.now < deadline {
            try await clock.sleep(for: .milliseconds(10))
        }
    }

    @Test func commandsRoundTripOverTheWebSocketAndCloseReleasesTheSocket() async throws {
        try await Self.withServer { server in
            let connection = try await Self.connect(server.browserURL)
            let version = try await connection.send("Browser.getVersion")
            #expect(version["product"]?.stringValue == "FakeChrome/1.0")
            _ = try await connection.send("Target.getTargets")
            #expect(server.log.methods == ["Browser.getVersion", "Target.getTargets"])
            await connection.close()
            try await Self.eventually { server.log.openConnections == 0 }
            #expect(server.log.openConnections == 0)
            await #expect(throws: CDPError.connectionClosed) { try await connection.send("Browser.getVersion") }
        }
    }

    @Test func discoveryReadsTheVersionEndpointThenUpgrades() async throws {
        try await Self.withServer { server in
            let resolved = try await DevToolsEndpointResolver.resolve(
                .discovery(host: "127.0.0.1", port: server.port))
            #expect(resolved == WebSocketURL(host: "localhost", port: server.port, path: "/devtools/browser/fake"))
            let connection = try await Self.connect("http://127.0.0.1:\(server.port)")
            _ = try await connection.send("Browser.getVersion")
            #expect(server.log.versionRequests == 2)
            #expect(server.log.upgrades == 1)
            await connection.close()
        }
    }

    @Test func pingsAreAnsweredAndFragmentedRepliesReassembled() async throws {
        let behavior = FakeDevToolsBehavior(pingAfterHandshake: [9, 8, 7], fragmentReplies: true)
        try await Self.withServer(behavior) { server in
            let connection = try await Self.connect("127.0.0.1:\(server.port)")
            let version = try await connection.send("Browser.getVersion")
            #expect(version["protocolVersion"]?.stringValue == "1.3")
            try await Self.eventually { server.log.pongs.count >= 2 }
            #expect(server.log.pongs.first == [9, 8, 7])
            #expect(server.log.pongs.dropFirst().first == [7])
            await connection.close()
        }
    }

    @Test func aCloseFrameFromTheBrowserEndsTheConnection() async throws {
        try await Self.withServer(FakeDevToolsBehavior(closeOnVersion: true)) { server in
            let connection = try await Self.connect(server.browserURL)
            await #expect(throws: CDPError.connectionClosed) { try await connection.send("Browser.getVersion") }
            await connection.waitUntilClosed()
            try await Self.eventually { !server.log.closeCodes.isEmpty }
            #expect(server.log.closeCodes == [1001])
        }
    }

    @Test func droppedConnectionsEndWaitUntilClosed() async throws {
        try await Self.withServer { server in
            let connection = try await Self.connect(server.browserURL)
            _ = try await connection.send("Browser.getVersion")
            server.dropConnections()
            try await withDeadline(.seconds(5), clock: ContinuousClock(), what: "disconnect") {
                await connection.waitUntilClosed()
            }
        }
    }

    @Test func aRefusedUpgradeFailsConnect() async throws {
        try await Self.withServer(FakeDevToolsBehavior(rejectUpgrade: true)) { server in
            let url = WebSocketURL(host: "127.0.0.1", port: server.port, path: "/devtools/browser/fake")
            do throws(ABError) {
                _ = try await WebSocketTransport.connect(to: url)
                Issue.record("the upgrade was accepted")
            } catch {
                #expect(error.code == .engineError)
                #expect(error.message.contains("HTTP 403"))
            }
        }
    }

    @Test func discoveryAllowsTheAttachDeadline() throws {
        let url = try #require(URL(string: "http://127.0.0.1:9222/json/version"))
        #expect(DevToolsEndpointResolver.versionRequest(url).timeoutInterval == 15)
    }

    @Test func nothingListeningIsAClearError() async throws {
        let server = try await FakeDevToolsServer.start()
        let port = server.port
        await server.stop()
        let address = WebSocketURL(host: "127.0.0.1", port: port, path: "/")
        do throws(ABError) {
            _ = try await WebSocketTransport.connect(to: address)
            Issue.record("a closed port accepted the WebSocket")
        } catch {
            #expect(error.message.contains("errno \(ECONNREFUSED)"))
        }
        do throws(ABError) {
            _ = try await DevToolsEndpointResolver.resolve(.discovery(host: "127.0.0.1", port: port))
            Issue.record("a closed port answered")
        } catch {
            #expect(error.message.contains("cannot reach the DevTools endpoint at 127.0.0.1:\(port)"))
            #expect(!error.message.contains("UserInfo"))
            #expect(error.hint?.contains("--remote-debugging-port=\(port)") == true)
        }
    }
}
