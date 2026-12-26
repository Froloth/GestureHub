import ABCore
@testable import ABWebKit
import AppKit
import BrowserKit
import Foundation
@testable import HubDaemon
import HubIPC
@testable import HubServer
import Testing

/// The way of an agent on the joined list: the socket of the app, the browser service, a real WebKit session. A person
/// takes the session and gives it back. The control changes in the session itself, because a real takeover brings the
/// app to the front.
@Suite(.serialized)
struct JoinedWebKitTests {
    private static let person = "GestureHub"
    /// The page counts the changes itself: a world of the agent, and what listens there, ends with its control.
    private static let choice = """
        Object.assign(document.body.dataset, {changes: 0, runs: 0}); document.body.innerHTML = \
        `<select onchange="document.body.dataset.changes++"><option>Red<option value="b">Blue</select>`; 'made'
        """
    private static let state = "document.querySelector('select').value + document.body.dataset.changes"

    private struct Answer {
        let text: String
        let isError: Bool
        let info: JSONValue?
    }

    private struct Agent {
        let host: JoinedFixture
        let peer: FrameChannel
        let session = "s" + String(UUID().uuidString.prefix(8))

        func call(_ action: String, _ fields: [String: Any] = [:]) throws -> Answer {
            let own: [String: Any] = ["action": action, "engine": "webkit", "session": session]
            let raw = try host.call(peer, own.merging(fields) { $1 })
            let reply = try JSONDecoder().decode(JSONValue.self, from: Data(raw.utf8))
            let result = try #require(reply["result"], "\(raw)")
            return Answer(
                text: result["content"]?.arrayValue?.first?["text"]?.stringValue ?? "",
                isError: result["isError"] == .bool(true), info: result["structuredContent"])
        }

        /// The number of the menu and the ref of a page read that must succeed.
        func read() throws -> (element: Int, ref: String) {
            let page = try call("page", ["tree": "full"])
            try #require(!page.isError, "\(page.text)")
            let ref = try #require(page.text.split(separator: "\n").last { $0.hasPrefix("ref: ") }?.dropFirst(5))
            let number = try #require(page.text.firstMatch(of: /\[?(\d+)\]?[^\n]*select/)?.1, "\(page.text)")
            return (try #require(Int(number)), String(ref))
        }

        func value(_ code: String) throws -> String {
            let answer = try call("js", ["code": code])
            try #require(!answer.isError, "\(answer.text)")
            return String(answer.text.split(separator: "\n").last ?? "")
        }
    }

    @Test func anAgentWorksOnAfterTheReturn() async throws {
        try await FixtureThread.run { try Self.handOver() }
    }

    private static func handOver() throws {
        let host = try JoinedFixture()
        let agent = Agent(host: host, peer: try host.peer())
        defer { agent.peer.close() }
        let name = agent.session
        let opened = try agent.call("open", ["url": "about:blank", "profile": "private"])
        try #require(!opened.isError, "\(opened.text)")
        #expect(try agent.value(choice) == "made")
        let service = try #require(host.listener.browser.current?.host.service)
        let route = try #require(service.hostedEngines[backendEngineName("webkit")] as? WebKitBackendRoute)
        // A menu is chosen only in a shown window. This one is transparent and behind all others, which WebKit takes
        // for hidden unless it stops looking.
        try MainHop.sync { () throws(ABError) in
            let web = try route.host.session(name)
            try web.view().setValue(false, forKey: "windowOcclusionDetectionEnabled")
            web.window.alphaValue = 0
            web.window.orderBack(nil)
        }
        // The first call after a return is another one each time: each finds the world of before.
        var (element, ref) = try agent.read()
        for (round, first) in ["page", "js", "fill"].enumerated() {
            try MainHop.sync { () throws(ABError) in
                _ = try route.host.session(name).control.take(owner: person)
            }
            try refused(agent, element: element, ref: ref)
            _ = try route.perform(action: "control", args: [
                "op": "release", "owner": person, "session": agent.session, "_interface": "terminal"
            ])
            try MainHop.sync { () throws(ABError) in try route.host.session(name).window.orderBack(nil) }

            let (before, option) = [("Red0", "Blue"), ("b1", "Red"), ("Red2", "Blue")][round]
            if first == "page" { _ = try agent.read() }
            if first == "js" {
                #expect(try agent.value("++document.body.dataset.runs") == "1")
                #expect(try agent.value("document.body.dataset.runs") == "1", "it ran once")
            }
            let old: [String: Any] = ["element": element, "option": option]
            // Without a ref the latest read counts, and after a new page that is a good one.
            for call in [old.merging(["ref": ref]) { $1 }] + (first == "page" ? [] : [old]) {
                let stale = try agent.call("fill", call)
                #expect(stale.isError && stale.info?["code"] == "stale_ref", "\(first) \(stale.text)")
                #expect(stale.info?["effect"] == "refused")
            }
            #expect(try agent.value(state) == before, "the old number reached nothing")
            let earlier = ref
            (element, ref) = try agent.read()
            #expect(ref != earlier)
            let filled = try agent.call("fill", ["element": element, "ref": ref, "option": option])
            #expect(!filled.isError, "\(filled.text)")
            #expect(try agent.value(state) == (option == "Red" ? "Red" : "b") + String(round + 1))
        }
        #expect(try !agent.call("quit").isError)
    }

    /// Nobody reads or writes while the person has the session, and the agent learns what it can do.
    private static func refused(_ agent: Agent, element: Int, ref: String) throws {
        let calls: [(String, [String: Any])] = [
            ("page", [:]), ("js", ["code": "document.body.dataset.changes = 99"]), ("wait", [:]),
            ("fill", ["element": element, "ref": ref, "option": "Red"])
        ]
        for (action, fields) in calls {
            let answer = try agent.call(action, fields)
            #expect(answer.isError && answer.info?["code"] == "human_required", "\(action) \(answer.text)")
            #expect(answer.text.hasPrefix("\(person) controls session \(agent.session)"), "\(answer.text)")
            #expect(answer.text.contains(BackendControl.webKitHandback) && !answer.text.contains("browser command"))
        }
        // The call that the refusal names.
        let holder = try agent.call("control")
        #expect(!holder.isError && holder.text.contains("\(person) controls it"), "\(holder.text)")
    }
}
