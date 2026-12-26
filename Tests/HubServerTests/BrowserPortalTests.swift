import ABCore
@testable import ABPortal
import Darwin
import Foundation
import HubIPC
import HubMCP
@testable import HubServer
import Synchronization
import Testing

/// `browserctl portal` over the real socket of the app. Only the window is a fake.
@Suite(.serialized) struct BrowserPortalTests {
    private final class Host: Sendable {
        let folder = URL(fileURLWithPath: "/tmp/hp-" + UUID().uuidString.prefix(12))
        let listener: HubListener
        /// Holds the browser area, as an agent does.
        private let agent: FrameChannel?

        init(isTrusting: Bool = true, runsArea: Bool = true) throws {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let path = folder.appendingPathComponent("hub.sock").path
            let isOpen = Mutex(true)
            listener = try HubListener(path: path, versions: Versions(app: "5"), verify: { _ in
                guard isTrusting || isOpen.withLock({ value in defer { value = false }; return value }) else {
                    throw ChannelError.ended
                }
                return getppid()
            }, factory: { _, _ in [] })
            agent = runsArea ? try Self.dial(path, starts: true) : nil
        }

        deinit {
            agent?.close()
            listener.shutdown()
            try? FileManager.default.removeItem(at: folder)
        }

        static func dial(_ path: String, starts: Bool, isPortal: Bool = false) throws -> FrameChannel? {
            let link = try FramedChannels.connect(unixDomainSocketPath: path)
            var hello = Hello(versions: Versions(app: "5"), owner: "fixture")
            hello.startedAs = "browserctl"
            hello.browser = Hello.Browser(starts: starts)
            hello.browserHome = URL(fileURLWithPath: path).deletingLastPathComponent().path + "/BrowserHub"
            if isPortal { hello.browser?.portal = true }
            try link.write(JSONEncoder().encode(hello), deadline: .now() + 5)
            guard let frame = try link.read(deadline: .now() + 15) else { return nil }
            return try JSONDecoder().decode(Welcome.self, from: frame).refusal == nil ? link : nil
        }

        func dial(isPortal: Bool = true) throws -> FrameChannel? {
            try Self.dial(folder.appendingPathComponent("hub.sock").path, starts: false, isPortal: isPortal)
        }
    }

    /// The window of the app: what it was asked, and the end that the test gives it.
    @MainActor
    private final class Window {
        private(set) var asked: [(options: PortalOptions, isFromPerson: Bool)] = []
        private(set) var ends = 0
        private var ended: (@MainActor (PortalEnding) -> Void)?

        func open(_ options: PortalOptions, _ isFromPerson: Bool,
                  _ ended: @escaping @MainActor (PortalEnding) -> Void) -> @MainActor () -> Void {
            asked.append((options, isFromPerson))
            self.ended = ended
            return { [self] in
                ends += 1
                finish(.closed)
            }
        }

        func finish(_ ending: PortalEnding) {
            defer { ended = nil }
            ended?(ending)
        }
    }

    @MainActor
    private func serve(_ window: Window, on host: Host) {
        host.listener.openPortals { request, answer in
            request.open(answer: answer) { window.open($0, $1, $2) }
        }
    }

    private func options(_ words: String...) throws -> PortalOptions {
        let line = ["--session", "work", "--owner", "portal-7"] + words
        guard case .open(let options) = try PortalOptions.parse(line, environment: [:], pid: 1) else {
            throw PortalUsageError(message: "no options")
        }
        return options
    }

    /// The command: it blocks its thread until the answer.
    private func ask(_ options: PortalOptions, isFromPerson: Bool = false,
                     dial: @escaping @Sendable () throws -> FrameChannel?) -> Task<PortalAnswer?, Never> {
        Task.detached {
            await withCheckedContinuation { result in
                Thread.detachNewThread {
                    let leaving = PortalLeaving(withParent: false)
                    result.resume(returning: PortalAsk(dial: dial).answer(
                        options, isFromPerson: isFromPerson, leaving: leaving))
                }
            }
        }
    }

    @MainActor
    private func eventually(_ condition: () -> Bool) async -> Bool {
        let end = ContinuousClock.now + .seconds(10)
        while !condition(), ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(5)) }
        return condition()
    }

    @MainActor
    @Test(arguments: [
        PortalEnding.closed, .returned, .gateCleared, .controlLost, .heldByAnother,
        .failed(ABError(.sessionNotFound, "no session work", hint: "open it"))
    ])
    func theCommandGetsTheOneAnswer(ending: PortalEnding) async throws {
        let host = try Host(), window = Window()
        serve(window, on: host)
        let wanted = try options("--crop", "1.5,2,300,200.25")
        let answer = ask(wanted, isFromPerson: ending == .closed) { try host.dial() }
        try #require(await eventually { window.asked.count == 1 })
        #expect(window.asked.first?.options == wanted && window.asked.first?.isFromPerson == (ending == .closed))
        window.finish(ending)
        #expect(await answer.value == PortalAnswer(status: ending.exitCode, message: ending.message))
        #expect(await eventually { window.ends == 1 })
        #expect(window.asked.count == 1)
    }

    /// The command was killed. Its socket closes, and the window must not keep the control.
    @MainActor
    @Test func aClosedConnectionEndsTheHandoff() async throws {
        let host = try Host(), window = Window()
        serve(window, on: host)
        let link = try #require(try host.dial())
        try link.write(try PortalRequest(words: options().line, isFromPerson: true).frame())
        try #require(await eventually { window.asked.count == 1 })
        #expect(window.ends == 0)
        link.close()
        #expect(await eventually { window.ends == 1 })
    }

    /// A command that must leave asks for the end, and still hears that the control is back.
    @MainActor
    @Test func aCommandThatLeavesWaitsForTheEnd() async throws {
        let host = try Host(), window = Window()
        serve(window, on: host)
        let link = try #require(try host.dial())
        defer { link.close() }
        try link.write(try PortalRequest(words: options().line, isFromPerson: true).frame())
        try #require(await eventually { window.asked.count == 1 })
        try link.write(Data(#"{"jsonrpc":"2.0","method":"notifications/cancelled"}"#.utf8))
        #expect(await eventually { window.ends == 1 })
        let reply = try #require(try link.read(deadline: .now() + 5))
        #expect(try PortalAnswer(reply) == PortalAnswer(status: 0, message: nil))
    }

    /// The app stops while the window is open: the command ends with a word, and opens no second window.
    @MainActor
    @Test func theEndOfTheAppIsSaid() async throws {
        let host = try Host(), window = Window()
        host.listener.openPortals { request, _ in request.open(answer: { _ in }, in: { window.open($0, $1, $2) }) }
        let answer = ask(try options()) { try host.dial() }
        try #require(await eventually { window.asked.count == 1 })
        host.listener.shutdown()
        let said = try #require(await answer.value)
        #expect(said.status == ExitCode.daemon.rawValue && said.message?.contains("GestureHub ended") == true)
        #expect(await eventually { window.ends == 1 })
    }

    /// Every other connection of the socket: an MCP relay, the bridge of a phone, a command with another word.
    @MainActor
    @Test func onlyTheCommandMayAsk() async throws {
        let host = try Host(), window = Window()
        serve(window, on: host)
        let request = try PortalRequest(words: options().line, isFromPerson: true).frame()
        let relay = try #require(try host.dial(isPortal: false))
        defer { relay.close() }
        try relay.write(request)
        #expect(try PortalAnswer(#require(try relay.read(deadline: .now() + 5))) == nil)
        let tool = #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":"#
            + #"{"name":"browser","arguments":{"action":"portal","session":"work"}}}"#
        try relay.write(Data(tool.utf8))
        let refused = try JSONDecoder().decode(HubReply.self, from: #require(try relay.read(deadline: .now() + 5)))
        #expect(String(bytes: refused.response, encoding: .utf8)?.contains(#""isError":true"#) == true)
        // The bridge of a phone speaks the protocol of the daemon.
        let phone = try #require(try host.dial(isPortal: false))
        defer { phone.close() }
        try phone.write(Data(
            #"{"jsonrpc":"2.0","id":1,"method":"hello","params":{"protocolVersion":1,"clientBuild":"5"}}"#.utf8))
        _ = try #require(try phone.read(deadline: .now() + 5))
        try phone.write(request)
        _ = try? phone.read(deadline: .now() + 1)
        try await Task.sleep(for: .milliseconds(50))
        #expect(window.asked.isEmpty)
    }

    /// The program of the signed app is checked before anything is read.
    @MainActor
    @Test func anUnknownPeerIsNotHeard() async throws {
        let host = try Host(isTrusting: false), window = Window()
        serve(window, on: host)
        #expect(await ask(try options()) { try host.dial() }.value == nil)
        #expect(window.asked.isEmpty)
    }

    /// Nothing has happened in these cases, so the command opens its own window: no app, no browser service, an app
    /// without this request, and an app whose windows are not there yet.
    @MainActor
    @Test func withoutAWindowOfTheAppTheCommandGoesOn() async throws {
        let wanted = try options()
        #expect(await ask(wanted) { throw ChannelError.ended }.value == nil)
        #expect(await ask(wanted) { nil }.value == nil)
        let idle = try Host(runsArea: false)
        #expect(await ask(wanted) { try idle.dial() }.value == nil)
        let bare = try Host()
        #expect(await ask(wanted) { try bare.dial() }.value == nil)
        let older = try Host(), window = Window()
        serve(window, on: older)
        #expect(await ask(wanted) { try older.dial(isPortal: false) }.value == nil)
        #expect(window.asked.isEmpty)
    }

    @Test func onlyAPersonAtTheTerminalIsAPerson() {
        #expect(PortalCaller.isPerson(environment: ["TERM": "xterm", "SSH_TTY": ""], isAtTerminal: true))
        #expect(!PortalCaller.isPerson(environment: ["TERM": "xterm"], isAtTerminal: false))
        for mark in ["CLAUDECODE", "CODEX_THREAD_ID", "ANTIGRAVITY_SESSION_ID", "PASEO_AGENT_ID", "ORCA_AGENT_ID",
                     "SSH_CONNECTION", "SSH_TTY"] {
            #expect(!PortalCaller.isPerson(environment: [mark: "1"], isAtTerminal: true), "\(mark)")
        }
    }
}
