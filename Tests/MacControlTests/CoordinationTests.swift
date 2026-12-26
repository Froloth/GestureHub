import Foundation
import HubCore
@testable import MacControl
import Testing

struct CoordinationTests {
    private let queue = CoordinationCoordinator()
    private let sections = CoordinationSections()

    private func turn(_ name: String, args: [String: Any]) throws -> MacTurn {
        let client = AgentSession()
        let turn = MacTurn(client, tool: name, args: args, coordinator: queue, sections: sections)
        turn.environment = quietRead()
        turn.environment.localized = { _ in "Granted" }
        client.approvedApps = ["granted"]
        do {
            try turn.acquire(args, resolve: { $0.lowercased() }, inputMode: { "background" })
            return turn
        } catch {
            turn.finish()
            throw error
        }
    }

    @Test func foregroundExclusion() throws {
        let foreground = try turn("act", args: ["app": "one", "foreground": true, "wait": 0])
        let read = try turn("get_app_state", args: ["app": "two"])
        read.finish()
        let browser = try turn("browser", args: ["engine": "devtools", "action": "page"])
        browser.finish()
        #expect(throws: ToolError.self) { try turn("act", args: ["app": "two", "wait": 0]) }
        for engine in ["devtools", "extension", "apple_events"] {
            #expect(throws: ToolError.self) {
                try turn("browser", args: ["engine": engine, "action": "fill", "wait": 0])
            }
        }
        #expect(queue.holder(for: .desktopFocus)?.sessionID == foreground.client.activityID.uuidString)
        foreground.finish()
        let back = try turn("act", args: ["app": "two"])
        let parallel = try turn("act", args: ["app": "three"])
        #expect(throws: ToolError.self) { try turn("act", args: ["app": "one", "foreground": true, "wait": 0]) }
        parallel.finish()
        back.finish()
        #expect(queue.snapshot().holders.isEmpty)
    }

    @Test func panelCannotInterruptFocus() throws {
        let reader = AgentSession()
        let writer = AgentSession().coordinationHolder(tool: "act")
        try approve("Example", bundleID: nil, call: MacCall(reader), coordinator: queue) { _ in
            let outcome = queue.acquire(resource: .desktopFocus, holder: writer, waitSeconds: 0)
            if case .acquired = outcome { Issue.record("Focus acquired during a panel") }
            return .accept
        }
        #expect(!queue.hasBackgroundGrant(reader.activityID.uuidString))
        _ = queue.acquire(resource: .desktopFocus, holder: writer, waitSeconds: 0)
        #expect(throws: ToolError.self) {
            try approve("Another", bundleID: nil, call: MacCall(reader), coordinator: queue) { _ in .accept }
        }
    }

    @Test func sameAppSection() throws {
        let contender = AgentSession().coordinationHolder(tool: "act")
        for tool in ["act", "get_app_state", "browser"] {
            let args = ["app": "Example", "browser": "Example", "action": "fill"]
            let active = try turn(tool, args: args)
            let activeRequest = { false }
            let outcome = sections.enter(.app("example"), holder: contender, waitSeconds: 0, isCancelled: activeRequest)
            if case .timedOut(let busy, _) = outcome {
                #expect(busy.sessionID == active.client.activityID.uuidString)
            } else {
                sections.leave(.app("example"), sessionID: contender.sessionID)
                Issue.record("A second caller entered the same app section")
            }
            active.finish()
        }
    }

    @Test func wakeDuringReport() {
        let first = AgentSession().coordinationHolder(tool: "act")
        let next = AgentSession().coordinationHolder(tool: "act")
        _ = queue.acquire(resource: .device("one"), holder: first, waitSeconds: 0)
        var positions: [Int] = []
        let report: (Int) -> Void = { position in
            positions.append(position)
            if position == 1 {
                #expect(queue.waiters(for: first.sessionID).first?.waiters.first?.label == next.label)
                queue.release(resource: .device("one"), sessionID: first.sessionID)
            }
        }
        let result = queue.acquire(resource: .device("one"), holder: next, waitSeconds: 10, onQueuePosition: report)
        #expect(positions == [1, 0])
        if case .acquired = result { return }
        Issue.record("Lost the release during a queue callback")
    }
}
