import Foundation
import HubCore
@testable import MacControl
import Testing

struct OrderingTests {
    private let queue = CoordinationCoordinator()
    private let sections = CoordinationSections()
    private let first = AgentSession()
    private let other = AgentSession()

    @Test func boundTutorWait() throws {
        let now = DispatchTime.now()
        var interrupted = false
        let bound = FocusWait(deadline: now + .seconds(4)) { interrupted }
        #expect(bound.limit(120, now: now) == 4)
        #expect(bound.limit(120, now: now + .seconds(5)) == 0)
        let holder = first.coordinationHolder(tool: "tutor")
        _ = queue.acquire(resource: .tutor, holder: holder, waitSeconds: 0)
        let args: [String: Any] = ["action": "start", "wait": 10]
        let turn = MacTurn(other, tool: "tutor", args: args, coordinator: queue, sections: sections)
        defer { turn.finish() }
        turn.focusWait = FocusWait(deadline: nil) { interrupted }
        turn.queued = { position in
            if position == 1 {
                interrupted = true
                queue.wakeWaiters()
                queue.release(resource: .tutor, sessionID: holder.sessionID)
            }
        }
        do {
            try turn.acquire(args)
            Issue.record("Interrupted focus waited for another walkthrough")
        } catch let error as ToolError {
            #expect(error.reason == .cancelled)
        }
    }

    @Test func brokenLineEndsConnection() throws {
        var pair: [Int32] = [-1, -1]
        try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0)
        defer { for socket in pair { close(socket) } }
        var size: Int32 = 4096
        let length = socklen_t(MemoryLayout<Int32>.size)
        try #require(setsockopt(pair[0], SOL_SOCKET, SO_SNDBUF, &size, length) == 0)
        var enabled: Int32 = 1
        try #require(setsockopt(pair[0], SOL_SOCKET, SO_NOSIGPIPE, &enabled, length) == 0)
        for socket in pair {
            try #require(fcntl(socket, F_SETFL, O_NONBLOCK) == 0)
        }
        let client = AgentSession(writer: socketWriter(pair[0]))
        client.write(["reply": String(repeating: "a", count: 524_288)])
        var buffer = [UInt8](repeating: 0, count: 524_288)
        let received = read(pair[1], &buffer, buffer.count)
        try #require(received > 0)
        #expect(!buffer.prefix(received).contains(10))
        client.write(["reply": "another"])
        let end = read(pair[1], &buffer, buffer.count)
        #expect(end == 0)
    }

    @Test func backgroundRestoreOrder() {
        for firstEndsFirst in [true, false] {
            let table = BackgroundFront()
            #expect(table.begin(2, front: 1) == 1)
            #expect(table.begin(3, front: 2) == 1)
            #expect(table.begin(4, front: 9) == 9)
            table.end(4)
            table.end(firstEndsFirst ? 2 : 3)
            #expect(table.begin(5, front: firstEndsFirst ? 3 : 2) == 1)
            table.end(5)
            table.end(firstEndsFirst ? 3 : 2)
            #expect(table.begin(6, front: 2) == 2)
        }
    }

    @Test func browserNotice() throws {
        let args: [String: Any] = ["action": "click", "wait": 0]
        let active = MacTurn(first, tool: "browser", args: args, coordinator: queue, sections: sections)
        defer { active.finish() }
        let resolve: (String) -> String = { $0.lowercased() }
        try active.acquire(args, resolve: resolve)
        let rows = try #require(queue.statusJSON(sessions: [])["holders"] as? [[String: Any]])
        #expect(rows.contains { $0["resource"] as? String == "browser:apple_events" })
        let contender = MacTurn(other, tool: "browser", args: args, coordinator: queue, sections: sections)
        defer { contender.finish() }
        do {
            try contender.acquire(args, resolve: resolve)
            Issue.record("Two writers acquired the same browser")
        } catch let error as ToolError {
            #expect(error.message.hasPrefix("브라우저 · apple_events is held by "))
        }
    }

    /// An agent reads these names. The menus of the person and the old list keep the Korean ones.
    @Test func newListNamesResourcesInEnglish() throws {
        let names: [(CoordinationResource, String)] = [
            (.desktopFocus, "Desktop focus"), (.app("com.example.a"), "App com.example.a"), (.tutor, "Tutor"),
            (.browser("apple_events/com.apple.safari"), "Browser engine apple_events"),
            (.browser("devtools"), "Browser engine devtools")
        ]
        let holder = first.coordinationHolder(tool: "act")
        for (resource, name) in names {
            for (outcome, text) in [(CoordinationAcquireOutcome.cancelled, "Cancelled while waiting for \(name)."),
                                    (.timedOut(holder: holder, position: 1), "\(name) is held by ")] {
                let error = #expect(throws: ToolError.self) { try MacTurn.check(outcome, resource, on: .new) }
                #expect(error?.message.hasPrefix(text) == true)
            }
            #expect(CallerList.old.name(resource) == resource.label)
        }
    }

    @Test func newListTellsInEnglishWhoWaits() throws {
        let holder = first.coordinationHolder(tool: "act"), rival = other.coordinationHolder(tool: "act")
        let desktop = MacDesktop(), waits = DispatchSemaphore(value: 0), ended = DispatchSemaphore(value: 0)
        _ = desktop.coordinator.acquire(resource: .desktopFocus, holder: holder, waitSeconds: 0)
        Thread.detachNewThread {
            _ = desktop.coordinator.acquire(resource: .desktopFocus, holder: rival, waitSeconds: 15) { place in
                if place == 1 { waits.signal() }
            }
            ended.signal()
        }
        try #require(waits.wait(timeout: .now() + 10) == .success)
        MacDesktop.$current.withValue(desktop) {
            for (list, name) in [(CallerList.new, "Desktop focus"), (.old, "데스크톱 포커스")] {
                let answer = withCoordinationNotices(textResult(""), sessionID: holder.sessionID, on: list)
                #expect(OldMacCall.json(answer).contains("waiting for \(name)."))
                #expect(OldMacCall.json(answer).contains("\"resourceLabel\":\"\(name)\""))
            }
        }
        desktop.coordinator.release(resource: .desktopFocus, sessionID: holder.sessionID)
        try #require(ended.wait(timeout: .now() + 10) == .success)
    }

    @Test func extensionUsesChrome() throws {
        let args = ["action": "click", "engine": "extension"]
        let active = MacTurn(first, tool: "browser", args: args, coordinator: queue, sections: sections)
        defer { active.finish() }
        let resolve: (String) -> String = { $0.lowercased() }
        try active.acquire(args, resolve: resolve)
        let holder = other.coordinationHolder(tool: "get_app_state")
        let access = sections.enter(.app("com.google.chrome"), holder: holder, waitSeconds: 0) { false }
        if case .timedOut = access { return }
        Issue.record("Chrome was unprotected during extension input")
    }

    /// Also the order of `HostedMac.enter`. Another one would let two calls wait for each other.
    @Test func desktopThenBrowserThenApp() throws {
        var taken: [String] = []
        queue.onChange = { [weak queue, id = first.activityID.uuidString] in
            guard let queue else { return }
            let held = (queue.hasBackgroundGrant(id) ? ["desktop"] : []) + queue.snapshot().holders.keys.map(\.key)
            taken += held.filter { !taken.contains($0) }
        }
        let args = ["action": "click"]
        let turn = MacTurn(first, tool: "browser", args: args, coordinator: queue, sections: sections)
        try turn.acquire(args) { $0.lowercased() }
        #expect(taken == ["desktop", "browser:apple_events/com.google.chrome", "app:com.google.chrome"])
        queue.onChange = nil
        turn.finish()
    }

    @Test func upgradeOwnGrant() {
        let owner = first.coordinationHolder(tool: "act")
        _ = queue.beginBackground(owner, waitSeconds: 0) { false }
        let access = queue.acquire(resource: .desktopFocus, holder: owner, waitSeconds: 0)
        if case .acquired = access { return }
        Issue.record("The caller blocked its own exclusive grant")
    }
}
