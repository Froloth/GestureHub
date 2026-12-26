import ABCore
@testable import BrowserKit
import Darwin
import Foundation
import HubCatalog
import HubCore
import HubDaemon
import HubIPC
import HubMCP
@testable import HubServer
import Synchronization
import Testing

private let agent = SessionIdentity(agent: "Codex", session: "thread-1", project: "app", pid: getpid(),
                                    processStart: nil)

/// What reached the desktop of the host and the page, in order.
private final class Record: Sendable {
    private let lines = Mutex<[String]>([])
    var all: [String] { lines.withLock { $0 } }
    func note(_ line: String) { lines.withLock { $0.append(line) } }
}

/// An Apple Events engine that tries to post an event for every action, as a faulty path would.
private final class EventEngine: HostedEngine {
    let record: Record
    init(_ record: Record) { self.record = record }
    func resource(_: [String: Any]) -> String { "browser:fixture" }
    func engine(action: String, args _: [String: Any]) throws -> any BrowserEngine {
        record.note("script " + action)
        try DesktopInput.confirm()
        record.note("event " + action)
        throw BrowserError(.browser, "The fixture has no browser.")
    }
    func finished(action _: String, args _: [String: Any]) {}
    func label(_: [String: Any]) -> String? { nil }
    func quitText(_: [String: Any]) -> String { "" }
}

struct BrowserDesktopTests {
    private static let ref = "apple_events/1"
    private static var events: [[String: Any]] {
        [
            ["action": "click", "element": 1], ["action": "fill", "element": 1, "text": "Ada"],
            ["action": "key", "key": "Enter"]
        ]
    }

    private func call(_ words: [String: Any], on list: ToolList, isolated: Bool, notice: String? = nil,
                      record: Record) -> [String: Any] {
        let desktop = BrowserDesktop(isolated: isolated) { turn, call, _, _ in
            record.note("\(turn) \(call)")
            if case .foreground = turn { return BrowserGrant(check: {}, release: {}, notice: notice) }
            return BrowserGrant(check: {}, release: {})
        }
        let context = BrowserContext(owner: "connection-1", list: list, policy: .permissive, enter: { turn, limit in
            try desktop.enter(turn, call: 7, seconds: limit) { false }
        }, cancelled: { false })
        let tool = BrowserTool(home: BrowserHome(folder: URL(fileURLWithPath: "/nonexistent")),
                               hosted: ["apple_events": EventEngine(record)], list: list)
        let session = BrowserSession(identity: agent, tool: tool, coordination: AreaCoordination(), context: context)
        var arguments = words.merging(["engine": "apple_events", "browser": "chrome"]) { $1 }
        if !list.isOld, words["element"] != nil { arguments["ref"] = Self.ref }
        return session.call(arguments)
    }

    private func text(_ result: [String: Any]) -> String {
        ((result["content"] as? [[String: Any]])?.first?["text"] as? String) ?? ""
    }

    @Test(arguments: [true, false]) func customStateLetsNoRealEventOut(old: Bool) {
        let list: ToolList = old ? .browserHub : .new
        for words in Self.events {
            let record = Record()
            let result = call(words, on: list, isolated: true, record: record)
            #expect(result["isError"] as? Bool == true)
            #expect(text(result) == "Real input requires production paths.")
            #expect(record.all.isEmpty, "\(words)")
        }
    }

    @Test(arguments: [true, false]) func productionPathsGiveTheForegroundToAnEvent(old: Bool) {
        for words in Self.events {
            let record = Record(), action = words["action"] as? String ?? ""
            _ = call(words, on: old ? .browserHub : .new, isolated: false, record: record)
            #expect(record.all.first == "foreground 7")
            #expect(record.all.last == "event " + action)
        }
    }

    /// The choice in a menu is a script. It runs, and an event on its way is still refused. The old list has no
    /// `option`, so nothing runs there.
    @Test(arguments: [true, false], [true, false]) func aMenuChoiceRunsWithoutAnEvent(old: Bool, isolated: Bool) {
        let record = Record()
        let result = call(["action": "fill", "element": 1, "option": "Two"], on: old ? .browserHub : .new,
                          isolated: isolated, record: record)
        #expect(record.all.contains("script fill") == !old, "\(text(result))")
        #expect(text(result).hasPrefix("option: unknown key.") == old)
        #expect(!record.all.contains("event fill"))
        #expect(!record.all.contains("foreground 7"))
    }

    /// `browserctl` and `browserhub` never watched for a click of a person, so they keep their answers.
    @Test(arguments: [true, false]) func onlyTheNewListSaysWhatTheGrantSays(old: Bool) {
        let result = call(["action": "key", "key": "Enter"], on: old ? .browserHub : .new, isolated: false,
                          notice: "Allow Input Monitoring.", record: Record())
        #expect(text(result).contains("The fixture has no browser."))
        #expect(text(result).hasSuffix("\n\nAllow Input Monitoring.") == !old)
    }

    /// The error of the Mac area is not visible here. Its user info names the reason.
    @Test func anErrorOfTheMacAreaKeepsItsMeaning() {
        func refusal(_ reason: String, cancelled: Bool = false) -> BrowserError? {
            let desktop = BrowserDesktop(isolated: false) { _, _, _, _ in
                throw NSError(domain: "fixture", code: 1,
                              userInfo: [NSLocalizedDescriptionKey: "Held by act.", "reason": reason])
            }
            return #expect(throws: BrowserError.self) {
                _ = try desktop.enter(.app("com.google.Chrome"), call: 1, seconds: 0) { cancelled }
            }
        }
        #expect(refusal("resource_busy") == BrowserError(.busy, "Held by act.", code: "resourceBusy"))
        #expect(refusal("unknown") == BrowserError(.refused, "Held by act."))
        #expect(refusal("cancelled", cancelled: true) == .connectionEnded)
    }

    /// Two calls of one connection wait for each other in the real queues, and the parts of one call do not.
    @Test func eachCallIsAHolderOfItsOwn() throws {
        let client = ClientConnection(pid: getpid(), identity: AgentIdentity(agentName: "test", provider: "test",
                                                                             sessionID: "probe"))
        let desktop = BrowserDesktop(isolated: true, client: client), app = "test.gesturehub.fixture"
        let write = try desktop.enter(.app(app), call: 1, seconds: 0) { false }
        defer { write.release() }
        let section = try desktop.enter(.appSection(app), call: 1, seconds: 0) { false }
        section.release()
        let error = #expect(throws: BrowserError.self) {
            _ = try desktop.enter(.app(app), call: 2, seconds: 0) { false }
        }
        #expect(error?.kind == .busy)
    }
}

/// A call of a real connection that waits behind another holder of the browser turn.
@Suite(.serialized) struct BrowserWakeTests {
    private final class Fixture {
        let folder: URL
        let service: BrowserService
        let generation: BrowserService.Generation
        let connection: BrowserConnection
        let client: FrameChannel
        let ended = DispatchSemaphore(value: 0)

        init() throws {
            // The pin names no browser, so a fault of a test starts none.
            let state = URL(fileURLWithPath: "/tmp/bw-" + UUID().uuidString.prefix(10))
            folder = state
            try FileManager.default.createDirectory(at: state, withIntermediateDirectories: true)
            let settings = state.appendingPathComponent("browser.json")
            try Data(#"{"pin":"/nonexistent"}"#.utf8).write(to: settings)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: settings.path)
            service = BrowserService(build: "5") { try BrowserSettings(state: state, isolated: true) }
            generation = try #require(try service.open(starts: true, home: nil, pid: getpid()))
            var pair = [Int32](repeating: 0, count: 2)
            try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0)
            let hello = Hello(versions: Versions(app: "5"), owner: "fixture")
            client = FramedChannels.adopt(input: pair[1], output: pair[1])
            connection = BrowserConnection(
                channel: FramedChannels.adopt(input: pair[0], output: pair[0]),
                client: ClientConnection(pid: getpid(), identity: hello.identity), hello: hello, service: service,
                generation: generation)
            Thread.detachNewThread { [connection, ended] in
                try? connection.run {}
                ended.signal()
            }
        }

        deinit {
            client.close()
            connection.close()
            service.shutdown(until: .now() + 5)
            try? FileManager.default.removeItem(at: folder)
        }

        /// Holds the turn of devtools for somebody else and sends a click that waits 30 seconds for it.
        func blockedClick() throws {
            try hold("browser:devtools")
            let click = #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"browser","arguments":"#
                + #"{"engine":"devtools","action":"click","element":1,"wait":30}}}"#
            try client.write(Data(click.utf8))
            try waitForWaiter()
        }

        func hold(_ resource: String) throws {
            _ = try generation.host.area.queue.acquire(resource, by: BrowserCaller(agent, owner: "other"),
                                                       purpose: "click", seconds: 0)
        }

        func waitForWaiter() throws {
            let queue = generation.host.area.queue, limit = ContinuousClock.now + .seconds(10)
            while queue.waiting(behind: "other").isEmpty, ContinuousClock.now < limit { usleep(5_000) }
            try #require(queue.waiting(behind: "other").count == 1)
        }

        /// The queue looks at a flag only when somebody wakes it, so an empty queue proves the wake.
        func waitsEnded() -> Bool {
            let queue = generation.host.area.queue, limit = ContinuousClock.now + .seconds(10)
            while !queue.waiting(behind: "other").isEmpty, ContinuousClock.now < limit { usleep(5_000) }
            return queue.waiting(behind: "other").isEmpty
        }
    }

    @Test func aCancelledCallLeavesTheQueue() throws {
        let fixture = try Fixture()
        try fixture.blockedClick()
        try fixture.client.write(Data(#"{"method":"notifications/cancelled","params":{"requestId":1}}"#.utf8))
        #expect(fixture.waitsEnded())
        // The connection lives on and answers the next request.
        try fixture.client.write(Data(#"{"jsonrpc":"2.0","id":2,"method":"ping"}"#.utf8))
        let frame = try #require(try fixture.client.read(deadline: .now() + 5))
        let reply = try JSONDecoder().decode(HubReply.self, from: frame).response
        #expect((try JSONSerialization.jsonObject(with: reply) as? [String: Any])?["id"] as? Int == 2)
    }

    /// `help` and its live state wait for no call, also not for one of the same connection.
    @Test func helpPassesACallThatWaits() throws {
        let fixture = try Fixture()
        try fixture.blockedClick()
        let help = #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"help","arguments":"#
            + #"{"tool":"browser","action":"click"}}}"#
        let clock = ContinuousClock(), began = clock.now
        try fixture.client.write(Data(help.utf8))
        let frame = try #require(try fixture.client.read(deadline: .now() + 5))
        #expect(clock.now - began < .seconds(3))
        let reply = try JSONDecoder().decode(HubReply.self, from: frame).response
        let object = try #require(try JSONSerialization.jsonObject(with: reply) as? [String: Any])
        #expect(object["id"] as? Int == 2)
        #expect("\(object)".contains("Now, engine"))
        #expect(!fixture.generation.host.area.queue.waiting(behind: "other").isEmpty)
    }

    @Test func aClosedConnectionLeavesTheQueue() throws {
        let fixture = try Fixture()
        try fixture.blockedClick()
        fixture.client.close()
        #expect(fixture.waitsEnded())
        #expect(fixture.ended.wait(timeout: .now() + 5) == .success)
    }

    /// The commands of `browserctl` wait in the queue of the tool, and the end of their connection wakes it too.
    @Test func aClosedCommandConnectionLeavesTheSameQueue() throws {
        let fixture = try Fixture()
        try fixture.hold("browser:automated_chrome/default")
        let hello = #"{"jsonrpc":"2.0","id":1,"method":"hello","params":{"protocolVersion":1,"clientBuild":"other"}}"#
        try fixture.client.write(Data(hello.utf8))
        #expect(try fixture.client.read(deadline: .now() + 5) != nil)
        let open = #"{"jsonrpc":"2.0","id":2,"method":"session.open","params":{"session":"default"}}"#
        try fixture.client.write(Data(open.utf8))
        try fixture.waitForWaiter()
        fixture.client.close()
        #expect(fixture.waitsEnded())
        #expect(fixture.ended.wait(timeout: .now() + 5) == .success)
    }
}
