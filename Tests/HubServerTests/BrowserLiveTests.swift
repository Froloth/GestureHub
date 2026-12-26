import ABCore
@testable import AutomatedChromeCLI
@testable import BrowserKit
import Foundation
import HubCatalog
import HubCore
import HubIPC
import HubMCP
@testable import HubServer
import MacControl
import Synchronization
import Testing

/// `help` of the running listener: on the list of `browserctl mcp` and on the new one.
@Suite(.serialized) struct BrowserLiveTests {
    private static let pin = "BROWSERHUB_AUTOMATED_CHROME"

    private func page(_ action: String) -> [String: Any] { ["tool": "browser", "action": action] }

    private func text(_ reply: String) throws -> String {
        let object = try JSONSerialization.jsonObject(with: Data(reply.utf8)) as? [String: Any]
        let result = try #require(object?["result"] as? [String: Any], "\(reply)")
        #expect(result["isError"] == nil)
        return try #require((result["content"] as? [[String: Any]])?.first?["text"] as? String)
    }

    @Test("browser-hidden-capabilities find") func helpKnowsTheStateAndStartsNothing() throws {
        let host = try JoinedFixture()
        let peer = try host.peer(), wrong = try host.peer { $0.browser?.pin = "/wrong-pin" }
        defer { peer.close(); wrong.close() }
        let found = try text(host.call(peer, page("page"), tool: "help"))
        #expect(found.contains("Now, engine chromium") && found.contains(": available"), "\(found)")
        let other = try text(host.call(wrong, page("page"), tool: "help"))
        #expect(other.contains("the browser pin /wrong-pin of this client differs"))
        #expect(!FileManager.default.fileExists(atPath: host.home.path))
        // The words of the refusal that the call then gives.
        #expect(try host.call(wrong, ["action": "page", "engine": "chromium"]).contains("wrong-pin"))
    }

    @Test func anOpenSessionIsNamedOnBothLists() throws {
        let host = try JoinedFixture()
        let peer = try host.peer(), old = try host.peer { $0.startedAs = "browserctl"; $0.browser?.starts = true }
        defer { peer.close(); old.close() }
        #expect(try text(host.call(peer, page("quit"), tool: "help")).contains("no chromium session is open"))
        _ = try host.call(peer, ["action": "page", "engine": "chromium", "session": "shop"])
        #expect(try text(host.call(peer, page("quit"), tool: "help")).contains("only for an open session: shop"))
        let mine = try text(host.call(old, page("quit"), tool: "help"))
        #expect(mine.contains("only for an open session: shop") && mine.contains("backend chromium"), "\(mine)")
        #expect(try text(host.call(old, page("page"), tool: "help")).contains("no BrowserHub extension is connected"))
        try host.stop()
        #expect(try text(host.call(peer, page("quit"), tool: "help")).contains("no chromium session is open"))
    }

    /// Each call of that client is refused, so `help` names no session of the service.
    @Test func anotherHomeHasNoState() throws {
        let host = try JoinedFixture()
        let peer = try host.peer(), other = try host.peer { $0.browserHome = "/wrong-home" }
        defer { peer.close(); other.close() }
        _ = try host.call(peer, ["action": "page", "engine": "chromium", "session": "shop"])
        #expect(try text(host.call(peer, page("quit"), tool: "help")).contains("only for an open session: shop"))
        let found = try text(host.call(other, page("quit"), tool: "help"))
        #expect(!found.contains("shop"))
        #expect(found.contains("not now: Browser home /wrong-home differs from GestureHub's"), "\(found)")
        #expect(found.contains("Start the client with the same BROWSERHUB_HOME, or without it"))
        let quit = ["action": "quit", "engine": "chromium", "session": "shop"]
        #expect(try host.call(other, quit).contains("/wrong-home"))
    }

    /// Two connections ask what never answers. One thread waits for it, and the second one is not held up.
    @Test func aHungQuestionHoldsOneThread() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let service = BrowserService(build: "test") { try BrowserSettings(state: folder, isolated: true) }
        let asked = Mutex(0), release = DispatchSemaphore(value: 0)
        defer { release.signal(); release.signal() }
        let needs = [Requirement.engine(["extension"])] + BrowserNeed.approvals.filter { $0.key == "extension" }.values
        for _ in 0..<2 {
            let state = BrowserLive(service: service, pin: nil).state { _ in
                asked.withLock { $0 += 1 }
                release.wait()
                return .available
            }
            #expect(state.live(needs) != .available)
        }
        #expect(asked.withLock { $0 } == 1)
    }

    @Test func theRefusalOfAPinIsTheOneOfTheCall() {
        let own = BrowserHelp.start(environment: [Self.pin: "/usr/bin/true"], home: "/nonexistent",
                                    pin: "/usr/bin/false")
        guard case .failure(let refusal) = own else { Issue.record("The pin was accepted"); return }
        #expect(refusal.reason
            == "the browser pin /usr/bin/false of this client differs from GestureHub's /usr/bin/true")
        let same = BrowserHelp.start(environment: [Self.pin: "/usr/bin/true"], home: "/nonexistent",
                                     pin: "/usr/bin/true")
        #expect(throws: Never.self) { try same.get() }
    }

    /// The Mac tools ask for the same browser with the same words, so one answer of the person serves both.
    @Test func theApprovalsAreThoseOfTheMac() {
        let entries = MacCatalog.entries.filter { $0.name.hasPrefix("mac-cu browser") || $0.tool == "browser" }
        var found: Set<String> = []
        for need in entries.flatMap({ $0.needs + $0.shape.variants.flatMap(\.needs) }) {
            if case .approval(let text) = need { found.insert(text) }
        }
        for (engine, need) in BrowserNeed.approvals {
            guard case .approval(let text) = need else { continue }
            #expect(found.contains(text), "\(engine): \(found)")
        }
    }
}
