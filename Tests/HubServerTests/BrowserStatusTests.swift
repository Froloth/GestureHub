import ABCore
@testable import ABPortal
import BrowserKit
import Darwin
import Foundation
import HubIPC
import HubMCP
@testable import HubServer
import Synchronization
import Testing

/// The connection of the browser window: the person at this Mac, not an agent.
@Suite(.serialized) struct BrowserStatusTests {
    private final class Host: Sendable {
        let folder = URL(fileURLWithPath: "/tmp/hw-" + UUID().uuidString.prefix(12))
        var home: URL { folder.appendingPathComponent("BrowserHub") }
        let listener: HubListener

        init() throws {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            // The agents of these tests are another process than the app.
            let path = folder.appendingPathComponent("hub.sock").path
            listener = try HubListener(path: path, versions: Versions(app: "5"),
                                       verify: { _ in getppid() }, factory: { _, _ in [] })
        }

        deinit {
            listener.shutdown()
            try? FileManager.default.removeItem(at: folder)
        }

        /// Starts the area, as the first call of an agent does.
        func agent() throws -> FrameChannel {
            let link = try FramedChannels.connect(unixDomainSocketPath: folder.appendingPathComponent("hub.sock").path)
            var hello = Hello(versions: Versions(app: "5"), owner: "fixture")
            hello.startedAs = "browserctl"
            hello.browser = Hello.Browser(starts: true)
            hello.browserHome = home.path
            try link.write(JSONEncoder().encode(hello), deadline: .now() + 5)
            let frame = try #require(try link.read(deadline: .now() + 15))
            let refusal = try JSONDecoder().decode(Welcome.self, from: frame).refusal
            try #require(refusal == nil, "\(refusal ?? "")")
            let ask = #"{"jsonrpc":"2.0","id":2,"method":"browserctl/control","params":{"word":"status"}}"#
            try link.write(Data(ask.utf8))
            _ = try #require(try link.read(deadline: .now() + 5))
            return link
        }

        /// A call of the person that still runs, such as `control take`.
        func call() throws -> FrameChannel {
            let link = try #require(try listener.dialBrowser())
            let ask = #"{"jsonrpc":"2.0","id":2,"method":"browserctl/control","params":{"word":"status"}}"#
            try link.write(Data(ask.utf8))
            _ = try #require(try link.read(deadline: .now() + 5))
            return link
        }

        /// A window that looks at a session: it has said hello and stays connected.
        func window() throws -> FrameChannel? {
            guard let link = try listener.dialBrowser() else { return nil }
            let hello = #"{"jsonrpc":"2.0","id":1,"method":"hello","params":{"protocolVersion":1,"clientBuild":"5"}}"#
            try link.write(Data(hello.utf8))
            _ = try #require(try link.read(deadline: .now() + 5))
            return link
        }
    }

    @MainActor
    private final class Display: PortalDisplay {
        var ended: PortalEnding?
        func portalDidOpen(_: PortalStatus) { Issue.record("There is no session to open") }
        func portalDidReceive(_: PortalFrame) {}
        func portalDidRead(_: PortalStatus) {}
        func portalDidEnd(_ ending: PortalEnding) { ended = ending }
    }

    private func missing(_ listener: HubListener) throws -> Bool { try listener.dialBrowser() == nil }

    @Test func readingStartsNoAreaAndHoldsNoQuit() async throws {
        let host = try Host()
        #expect(try await host.listener.browserStatus() == nil)
        #expect(try missing(host.listener))
        await #expect(throws: (any Error).self) { try await host.listener.browserCall(["action": "sessions"]) }
        #expect(try host.listener.browserHome().path == host.home.path)
        #expect(!host.listener.needsDrain && !FileManager.default.fileExists(atPath: host.home.path))
    }

    @Test func aWindowIsNotAnAgentSession() async throws {
        let host = try Host()
        let agent = try host.agent()
        defer { agent.close() }
        let open = try window(of: host)
        defer { open.close() }
        let call = try running(on: host)
        defer { call.close() }
        let release = ["action": "control", "backend": "webkit", "session": "none", "op": "release",
                       "owner": "GestureHub"]
        await #expect(throws: (any Error).self) { try await host.listener.browserCall(release) }
        let status = try #require(try await host.listener.browserStatus())
        #expect(status.sessions.map(\.pid) == [getppid()])
        #expect(status.rows.isEmpty && status.holders.isEmpty && status.queues.isEmpty)
        #expect(status.home.path == host.home.path)
    }

    @Test func anOpenWindowDoesNotHoldAQuit() throws {
        let host = try Host()
        let agent = try host.agent()
        agent.close()
        let open = try window(of: host)
        defer { open.close() }
        let start = ContinuousClock.now
        host.listener.shutdown()
        #expect(ContinuousClock.now - start < .seconds(2))
        #expect(!host.listener.needsDrain)
        #expect((try? open.read(deadline: .now() + 1)) == nil)
        #expect(throws: (any Error).self) { try host.listener.dialBrowser() }
    }

    /// The real link of the window over the real connection. No browser runs, so the answer is "no such session".
    @MainActor
    @Test func thePortalLinkReachesTheArea() async throws {
        let host = try Host()
        let agent = try host.agent()
        defer { agent.close() }
        let listener = host.listener
        for isWatching in [true, false] {
            let display = Display()
            let options = try PortalOptions(session: "none", owner: "GestureHub", isWatching: isWatching)
            let link = try PortalSession.hosted(options: options, home: host.home.path,
                                                dial: { try listener.dialBrowser() }, display: display)
            link.start()
            for _ in 0..<200 where display.ended == nil { try await Task.sleep(for: .milliseconds(20)) }
            #expect(display.ended?.isSessionGone == true, "\(String(describing: display.ended))")
        }
    }

    private func running(on host: Host) throws -> FrameChannel { try host.call() }
    private func window(of host: Host) throws -> FrameChannel { try #require(try host.window()) }

    /// A call of the window can hold a resource or wait behind an agent. Neither is an agent.
    @Test func theCallsOfThePersonAreNoAgent() {
        let status = BrowserStatus(
            home: URL(fileURLWithPath: "/x"), sessions: [], rows: [],
            holders: ["a": BrowserStatus.person, "b": "Codex"],
            queues: ["a": ["Codex", BrowserStatus.person], "b": [BrowserStatus.person]]
        ).withoutPerson
        #expect(status.holders == ["b": "Codex"] && status.queues == ["a": ["Codex"]])
    }
}
