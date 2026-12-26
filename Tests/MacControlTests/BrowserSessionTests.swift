import Foundation
import HubCatalog
import HubCore
@testable import MacControl
import Synchronization
import Testing

/// The Mac session of a connection, as its browser calls use it.
extension AreaTests {
    private final class Questions: Sendable {
        let count = Mutex(0)
        let shown = DispatchSemaphore(value: 0)

        /// The real way of an approval up to the panel. `Slow` has a person who does not answer.
        func ask(_ name: String, _ bundleID: String, _ call: MacCall) throws {
            #expect(String(cString: __dispatch_queue_get_label(nil)) == call.client.dispatchQueue.label)
            try approve(name, bundleID: bundleID, call: call, coordinator: CoordinationCoordinator()) { cancellation in
                self.count.withLock { $0 += 1 }
                self.shown.signal()
                guard name == "Slow" else { return .accept }
                let end = DispatchSemaphore(value: 0)
                cancellation.setHandler { end.signal() }
                _ = end.wait(timeout: .now() + 20)
                return nil
            }
        }
    }

    @Test func aBrowserSharesTheMacSession() throws {
        defer { try? FileManager.default.removeItem(at: Self.areaURL) }
        let questions = Questions(), replies = DispatchSemaphore(value: 0), lists = Mutex<[CallerList]>([])
        let engine = MacEngine(run: { message, call in
            lists.withLock { $0.append(call.list) }
            #expect(throws: Never.self) { try questions.ask("Example", "org.example", call) }
            return ["id": message["id"] ?? 0]
        }, ask: questions.ask)
        let mac = try HostedMac(hostedConfiguration(Self.areaURL), engine: engine)
        defer {
            let stopped = DispatchSemaphore(value: 0)
            mac.stop { stopped.signal() }
            #expect(stopped.wait(timeout: .now() + 10) == .success)
        }
        for list in [ToolList.new, .macCU] {
            questions.count.withLock { $0 = 0 }
            let reader = try #require(mac.open(connection(), list, {}, { _ in replies.signal() }))
            #expect(UUID(uuidString: reader.sessionID) != nil)
            try reader.approve("Example", "org.example") { false }
            try reader.approve("Example", "org.example") { false }
            let act: [String: Any] = ["app": "Example", "actions": [["type": "wait"]]]
            try reader.receive(JSONSerialization.data(withJSONObject: [
                "id": 1, "method": "tools/call", "params": ["name": "act", "arguments": act]
            ]))
            try #require(replies.wait(timeout: .now() + 10) == .success)
            #expect(questions.count.withLock { $0 } == 1, "act and the browser share a consent")
            #expect(lists.withLock { $0.last } == (list == .new ? .new : .old))

            try stopsOnlyWhatThePersonSaw(mac, reader)

            // The person does not answer, and the call ends.
            while questions.shown.wait(timeout: .now()) == .success {}
            let flag = Flag()
            DispatchQueue.global().async {
                #expect(questions.shown.wait(timeout: .now() + 10) == .success)
                flag.set()
            }
            let start = ContinuousClock.now
            #expect(reason { try reader.approve("Slow", "org.example.slow") { flag.isSet } } == .cancelled)
            #expect(ContinuousClock.now - start < .seconds(10))

            reader.end()
            #expect(reason { try reader.approve("Other", "org.example.other") { false } } == .cancelled)
            #expect(questions.count.withLock { $0 } == 2)
        }
    }

    /// The person opens the menu while act has the desktop, and clicks when the browser of the same connection has it.
    private func stopsOnlyWhatThePersonSaw(_ mac: HostedMac, _ reader: MacReader) throws {
        var desktop = MacDesktop()
        desktop.watchBrowserTurn = { _ in {} }
        try MacDesktop.$current.withValue(desktop) {
            let queue = desktop.coordinator
            func shown() throws -> String { try #require(queue.snapshot().holders[.desktopFocus]?.sessionID) }
            let act = CoordinationHolder(sessionID: reader.sessionID, label: "a", agent: "a", project: "", pid: 1,
                                         processStart: nil, tool: "act", acquiredAt: Date(), purpose: nil)
            guard case .acquired = queue.acquire(resource: .desktopFocus, holder: act, waitSeconds: 0) else {
                Issue.record("The desktop is not free")
                return
            }
            let old = try shown()
            queue.release(resource: .desktopFocus, sessionID: act.sessionID)
            let turn = try enter(.foreground, mac: reader.sessionID)
            defer { turn.release() }
            mac.releaseFocus(old)
            try turn.check()
            mac.releaseFocus(try shown())
            #expect(reason { try turn.check() } == .cancelled)
        }
    }
}
