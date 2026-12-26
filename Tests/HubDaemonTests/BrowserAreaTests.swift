import ABCore
import ABProtocol
import BrowserKit
import Darwin
import Foundation
import HubIPC
import Synchronization
import Testing

@testable import ABChromium
@testable import ABDaemon
@testable import HubDaemon

private final class AreaBundleToken {}

struct BrowserAreaTests {
    @Test func reusableHostedStop() async throws {
        try await withCheckedThrowingContinuation { (result: CheckedContinuation<Void, any Error>) in
            Thread.detachNewThread { result.resume(with: Result { try Self.exercise() }) }
        }
    }

    private static func exercise() throws {
        let url = URL(fileURLWithPath: "/tmp/area-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: url) }
        let fake = Bundle(for: AreaBundleToken.self).bundleURL.deletingLastPathComponent()
            .appendingPathComponent("ab-fake-browser").path
        try #require(FileManager.default.isExecutableFile(atPath: fake))
        let paths = try AppPaths.resolve(environment: ["BROWSERHUB_HOME": url.path], userHome: url.path)
        let config = try DaemonConfiguration(
            paths: paths, buildID: "fixture", environment: ["BROWSERHUB_AUTOMATED_CHROME": fake])
        let home = BrowserHome(folder: url)
        try Data().write(to: url)
        #expect(throws: ABError.self) {
            _ = try BrowserArea(home: home, service: AutomatedChromeExtension(configuration: config))
        }
        try FileManager.default.removeItem(at: url)
        let service = AutomatedChromeExtension(configuration: config)
        let area = try BrowserArea(home: home, service: service)
        defer { area.stop() }
        try connections(area)
        var pair = [Int32](repeating: -1, count: 2)
        try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0)
        let done = DispatchSemaphore(value: 0)
        let client = FramedChannels.adopt(input: pair[0], output: pair[0])
        Thread.detachNewThread { [server = pair[1]] in
            area.serve(server)
            done.signal()
        }
        defer {
            client.close()
            #expect(done.wait(timeout: .now() + 10) == .success)
        }
        try exerciseRPC(area, service, client, url)
    }

    private static func connections(_ area: BrowserArea) throws {
        let first = SessionIdentity.detect(environment: ["CODEX_THREAD_ID": "one"])
        let second = SessionIdentity.detect(environment: ["CODEX_THREAD_ID": "two"])
        let other = area.makeSession(identity: second)
        defer { withExtendedLifetime(other) {} }
        _ = try area.activity.queue.acquire("b", by: second, purpose: "read", seconds: 0)
        try withExtendedLifetime(area.makeSession(identity: first)) {
            _ = try area.activity.queue.acquire("a", by: first, purpose: "write", seconds: 0)
            #expect(area.activity.sessions.count == 2)
        }
        #expect(area.activity.sessions == [second])
        #expect(area.activity.queue.snapshot().holders == ["b": second])
    }

    private static func exerciseRPC(
        _ area: BrowserArea, _ service: AutomatedChromeExtension, _ client: FrameChannel, _ url: URL
    ) throws {
        func call(_ method: RPCMethod, _ params: JSONValue = [:]) throws -> JSONValue {
            let request = RPCRequest(id: 1, method: method.rawValue, params: params)
            let data = Data(try RPCCodec.encode(request))
            try #require(area.claims(data))
            try client.write(data, deadline: .now() + 10)
            let reply = try #require(try client.read(deadline: .now() + 30))
            return try RPCCodec.decodeResponse(Array(reply)).get()
        }
        _ = try call(.hello, ["protocolVersion": .number(Double(ProtocolVersion.current)), "clientBuild": "fixture"])
        for pass in 0...2 {
            _ = try call(.sessionOpen, ["session": "default"])
            #expect(try call(.daemonStatus)["sessions"]?.arrayValue?.count == 1)
            #if DEBUG
            if pass == 0 {
                let engine = try #require(service.hostedEngines["automated_chrome"] as? AutomatedChromeEngine)
                let daemon = try #require(try engine.currentBackend() as? HostedDaemon)
                try blockedConnections(area, daemon, url) {
                    let status = try call(.daemonStatus)
                    #expect(status["sessions"]?.arrayValue?.count == 1)
                }
            }
            #endif
            let recording = try call(.recordStart, ["session": "default"])
            #expect(recording["started"] == .bool(true))
            if pass == 2 { break }
            if pass == 1 {
                let engine = try #require(service.hostedEngines["automated_chrome"] as? AutomatedChromeEngine)
                let daemon = try #require(try engine.currentBackend() as? HostedDaemon)
                try closeDuringDownload(daemon) { _ = try call(.sessionClose, ["session": "default"]) }
            }
            _ = try call(.daemonStop)
            #expect(try call(.daemonStatus)["sessions"]?.arrayValue?.isEmpty == true)
        }
    }
}

#if DEBUG
extension BrowserAreaTests {
    private static func blockedConnections(
        _ area: BrowserArea, _ daemon: HostedDaemon, _ url: URL, probe: () throws -> Void
    ) throws {
        let queue = try #require(waitFor { await daemon.sessions.sessions[.default]?.queue })
        let (gate, release) = AsyncStream<Void>.makeStream()
        let held = DispatchSemaphore(value: 0)
        let retired = DispatchSemaphore(value: 0)
        Task {
            defer { retired.signal() }
            _ = try? await queue.enqueue {
                held.signal()
                for await _ in gate {}
            }
        }
        let queued = DispatchGroup()
        let finished = DispatchGroup()
        defer {
            queue.observer.withLock { $0 = nil }
            release.finish()
            #expect(retired.wait(timeout: .now() + 10) == .success)
            #expect(finished.wait(timeout: .now() + 30) == .success)
        }
        try #require(held.wait(timeout: .now() + 10) == .success)
        queue.observer.withLock { $0 = SessionCommandQueue.Observer { queued.leave() } }
        for index in 0..<64 {
            queued.enter()
            finished.enter()
            Thread.detachNewThread {
                defer { finished.leave() }
                let who = SessionIdentity.detect(environment: ["CODEX_THREAD_ID": "client-\(index)"])
                let session = area.makeSession(identity: who)
                _ = session.call(["engine": "automated_chrome", "action": "tabs"])
            }
        }
        try #require(queued.wait(timeout: .now() + 30) == .success)
        try #require(area.activity.sessions.count == 64)
        try echo(url.appendingPathComponent("echo.sock").path)
        try probe()
        print("64 engine calls queued, independent HubIPC echo and daemon.status replied")
    }

    private static func echo(_ path: String) throws {
        let listener = try FramedChannels.listen(unixDomainSocketPath: path) { socket in
            defer { socket.close() }
            if let frame = try? socket.read(deadline: .now() + 10) {
                try? socket.write(frame, deadline: .now() + 10)
            }
        }
        defer { listener.close() }
        let channel = try FramedChannels.connect(unixDomainSocketPath: path)
        defer { channel.close() }
        let message = Data("echo".utf8)
        try channel.write(message, deadline: .now() + 10)
        #expect(try channel.read(deadline: .now() + 10) == message)
    }
}
#endif

extension BrowserAreaTests {
    @MainActor @Test func webKitResetOnMainThread() {
        let route = WebKitBackendRoute(home: "/nonexistent")
        route.closeAll()
        let previous = route.host
        route.closeAll()
        #expect(route.host !== previous)
    }
}

extension BrowserAreaTests {
    private static func closeDuringDownload(_ daemon: HostedDaemon, close: () throws -> Void) throws {
        let started = DispatchSemaphore(value: 0)
        let finished = DispatchSemaphore(value: 0)
        Task {
            defer { finished.signal() }
            do throws(ABError) {
                _ = try await daemon.sessions.withPage(
                    of: .default, timeout: .seconds(65)
                ) { browser, _ async throws(ABError) in
                    await browser.tabs.skipTargetDiscoveryForDownloadTest()
                    started.signal()
                    return try await browser.tabs.waitForDownload(tab: nil, timeout: .seconds(60), saveAs: nil)
                }
                Issue.record("unexpected download")
            } catch {
                #expect(error.code == .sessionNotFound, "\(error.message)")
            }
        }
        try #require(started.wait(timeout: .now() + 10) == .success)
        let limit = DispatchTime.now() + 10
        try close()
        #expect(finished.wait(timeout: limit) == .success)
        #expect(DispatchTime.now() < limit)
    }
}

// ab-fake-browser answers Target.createTarget with an empty object. No page is needed for a
// session-wide download wait. The real download tracker, queue and browser pipe stay in use.
private extension BrowserTabs {
    func skipTargetDiscoveryForDownloadTest() {
        initialized = true
    }
}
