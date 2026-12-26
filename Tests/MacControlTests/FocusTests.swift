import AppKit
import HubCore
@testable import MacControl
import os
import Testing

struct FocusTests {
    @Test func focusWaiter() throws {
        let slot = FocusSlot<AgentSession>()
        let first = AgentSession()
        var owner = first.coordinationHolder(tool: "act")
        owner.pid = -7
        let waiter = AgentSession().coordinationHolder(tool: "act")
        let queue = CoordinationCoordinator(isAlive: { pid, _ in pid != -7 }, focusIsHeld: { slot.current != nil })
        try slot.install(first)
        _ = queue.acquire(resource: .desktopFocus, holder: owner, waitSeconds: 0)
        let sessionID = owner.sessionID
        // A release callback runs synchronously, even if the waiter has not been scheduled yet.
        queue.onChange = {
            if queue.holder(for: .desktopFocus)?.sessionID != sessionID {
                #expect(slot.current == nil)
            }
        }
        defer { queue.onChange = nil }
        let queued = DispatchSemaphore(value: 0)
        let finished = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            defer { finished.signal() }
            let report: (Int) -> Void = { position in
                if position > 0 { queued.signal() }
            }
            let result = queue.acquire(
                resource: .desktopFocus, holder: waiter, waitSeconds: 10, onQueuePosition: report
            )
            guard case .acquired = result else {
                Issue.record("Waiter did not acquire focus")
                return
            }
            #expect(slot.current == nil)
        }
        try #require(queued.wait(timeout: .now() + 10) == .success)
        let restored = slot.close(first, owner: sessionID, coordinator: queue) {
            #expect(slot.current === first)
            #expect(queue.holder(for: .desktopFocus)?.sessionID == sessionID)
            return false
        }
        #expect(!restored)
        #expect(finished.wait(timeout: .now() + 15) == .success)
        #expect(queue.holder(for: .desktopFocus)?.sessionID == waiter.sessionID)
    }

    /// The app that reports a window may be busy when it is asked about it. The thread of the report, which is the main
    /// thread, does not wait for the answer, and the end of the focus counts the report.
    @Test func reportedWindowIsLookedAtElsewhere() throws {
        try MacConfigurationSlot.process.install(hostedConfiguration(AreaTests.areaURL))
        let mac = FakeMac { _ in }, app = try #require(mac.app("com.example.app"))
        let reported = AXUIElementCreateApplication(2_000_000)
        let isHandedOver = DispatchSemaphore(value: 0)
        var desktop = mac.desktop
        let copy = desktop.copy
        desktop.copy = { node, name in
            if node == reported, isHandedOver.wait(timeout: .now() + 10) == .success { isHandedOver.signal() }
            return copy(node, name)
        }
        try MacDesktop.$current.withValue(desktop) {
            let session = Session(app: app, pid: app.processIdentifier)
            let held = try DesktopFocus(owner: AgentSession(), session: session, begin: true, action: nil)
            held.windowReported(reported)
            // Asked here, this would be the answer already.
            #expect(!held.hasInterrupted)
            // The app answers when the focus already ends. An end that does not wait restores the old focus.
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { isHandedOver.signal() }
            #expect(!held.finish(restore: true))
            #expect(held.hasInterrupted)
        }
    }

    /// A window that the app reported and that nobody has looked at yet.
    private struct Held {
        let focus: DesktopFocus
        let reported = AXUIElementCreateApplication(2_000_001)
        let later = AXUIElementCreateApplication(2_000_002)
        let desktop: MacDesktop
        let answers: DispatchSemaphore
        let asked: OSAllocatedUnfairLock<Int>
    }

    private func held() throws -> Held {
        try MacConfigurationSlot.process.install(hostedConfiguration(AreaTests.areaURL))
        let mac = FakeMac { _ in }, app = try #require(mac.app("com.example.app"))
        let answers = DispatchSemaphore(value: 0), asked = OSAllocatedUnfairLock(initialState: 0)
        var desktop = mac.desktop
        let copy = desktop.copy
        let reported = AXUIElementCreateApplication(2_000_001), later = AXUIElementCreateApplication(2_000_002)
        desktop.copy = { node, name in
            if node == reported, answers.wait(timeout: .now() + 10) == .success { answers.signal() }
            if node == later { asked.withLock { $0 += 1 } }
            return copy(node, name)
        }
        desktop.activate(app)
        let focus = try MacDesktop.$current.withValue(desktop) {
            let session = Session(app: app, pid: app.processIdentifier)
            return try DesktopFocus(owner: AgentSession(), session: session, begin: true, action: nil)
        }
        return Held(focus: focus, desktop: desktop, answers: answers, asked: asked)
    }

    /// The app is slow to say what window it reported, and the next key is ready. It must not reach that window.
    @Test func aPressWaitsForTheReports() throws {
        let held = try held(), call = MacCall(held.focus.owner)
        func send(_ isDown: Bool) throws -> Bool {
            let event = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: isDown))
            var isSent = false
            try MacDesktop.$current.withValue(held.desktop) {
                try held.focus.withPermission(for: event, call: call) { isSent = true }
            }
            return isSent
        }
        #expect(try send(true))
        held.focus.windowReported(held.reported)
        #expect(try send(false), "A lift waits for nobody")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { held.answers.signal() }
        #expect(throws: ToolError.self) { try send(true) }
        #expect(held.focus.hasInterrupted)
    }

    /// The first report ends the focus. The second one can change nothing, so nobody asks the app about it.
    @Test func anInterruptedFocusAsksNoMore() throws {
        let held = try held()
        held.focus.windowReported(held.reported)
        held.focus.windowReported(held.later)
        held.answers.signal()
        MacDesktop.$current.withValue(held.desktop) { #expect(!held.focus.finish(restore: true)) }
        Thread.sleep(forTimeInterval: 0.2)
        #expect(held.focus.hasInterrupted && held.asked.withLock { $0 } == 0)
    }
}

extension FocusTests {
    /// A window that the app reports, and that is gone again when the act looks. One that does not say what it is
    /// proves nothing, and what the person does counts until the end.
    @Test func anOwnWindowIsNoTakeover() throws {
        try MacConfigurationSlot.process.install(hostedConfiguration(AreaTests.areaURL))
        for (isKnown, isPerson) in [(true, false), (true, true), (false, false)] {
            let mac = FakeMac { _ in }, app = try #require(mac.app("com.example.app")), desktop = mac.desktop
            try MacDesktop.$current.withValue(desktop) {
                let session = Session(app: app, pid: app.processIdentifier)
                let held = try DesktopFocus(owner: AgentSession(), session: session, begin: true, action: nil, on: .new)
                desktop.activate(app)
                try held.watch()
                let windows = try #require(attribute(session.root, kAXWindowsAttribute) as? [AXUIElement])
                held.windowReported(isKnown ? windows[1] : AXUIElementCreateApplication(2_000_003))
                let end = Date(timeIntervalSinceNow: 10)
                while !held.hasInterrupted, Date() < end { Thread.sleep(forTimeInterval: 0.01) }
                #expect(hasMoved(held) == isKnown)
                if isPerson { held.personActed(.userTakeover("Stopped: user clicked.")) }
                let error = #expect(throws: ToolError.self) { try held.validate() }
                #expect(error?.reason == (isKnown && !isPerson ? .targetChanged : .cancelled))
                #expect(held.finish(restore: true) == (isKnown && !isPerson))
            }
        }
    }

    private func hasMoved(_ held: DesktopFocus) -> Bool {
        if case .moved = held.conclude() { return true }
        return false
    }

    /// The app reports its own window first, and then something that does not say what it is. Not on the main thread,
    /// because that one never waits for a report.
    @Test func aLaterReportCounts() throws {
        try MacConfigurationSlot.process.install(hostedConfiguration(AreaTests.areaURL))
        for isKnown in [true, false] {
            let mac = FakeMac { _ in }, app = try #require(mac.app("com.example.app")), desktop = mac.desktop
            try MacDesktop.$current.withValue(desktop) {
                let session = Session(app: app, pid: app.processIdentifier)
                let held = try DesktopFocus(owner: AgentSession(), session: session, begin: true, action: nil, on: .new)
                desktop.activate(app)
                try held.watch()
                mac.openWindow("Untitled")
                let window = try #require(element(attribute(session.root, kAXFocusedWindowAttribute)))
                held.windowReported(window)
                mac.after(0.1) { held.windowReported(isKnown ? window : AXUIElementCreateApplication(2_000_003)) }
                #expect(!Thread.isMainThread && hasMoved(held) == isKnown)
                #expect(held.stop?.reason == (isKnown ? nil : .cancelled))
                #expect(held.finish(restore: true) == isKnown)
            }
        }
    }

    /// The end looks at the window once more before the front goes back.
    @Test func theLastWindowIsLookedAtBeforeTheReturn() throws {
        try MacConfigurationSlot.process.install(hostedConfiguration(AreaTests.areaURL))
        for isKnown in [true, false] {
            let mac = FakeMac { _ in }, app = try #require(mac.app("com.example.app")), desktop = mac.desktop
            try MacDesktop.$current.withValue(desktop) {
                let session = Session(app: app, pid: app.processIdentifier)
                let held = try DesktopFocus(owner: AgentSession(), session: session, begin: true, action: nil, on: .new)
                desktop.activate(app)
                try held.watch()
                mac.openWindow("Untitled")
                #expect(hasMoved(held))
                if isKnown { mac.openWindow("Untitled 2") } else { mac.focusPopover() }
                #expect(held.finish(restore: true) == isKnown)
                #expect(held.stop?.reason == (isKnown ? nil : .cancelled))
            }
        }
    }

    /// The report of a closed window can name the app, or a window that is gone and has no role any more.
    @Test func aReportWithoutAWindowIsNoTakeover() throws {
        try MacConfigurationSlot.process.install(hostedConfiguration(AreaTests.areaURL))
        for (rest, isApp) in [
            (FakeMac.Rest.nothing, true), (.nothing, false), (.unread, true), (.unfocused, false)
        ] {
            let mac = FakeMac { _ in }, app = try #require(mac.app("com.example.app")), desktop = mac.desktop
            try MacDesktop.$current.withValue(desktop) {
                let session = Session(app: app, pid: app.processIdentifier)
                let held = try DesktopFocus(owner: AgentSession(), session: session, begin: true, action: nil, on: .new)
                desktop.activate(app)
                try held.watch()
                mac.leaveWindows(rest)
                held.windowReported(isApp ? session.root : AXUIElementCreateApplication(2_000_003))
                #expect(hasMoved(held) == (rest == .nothing), "\(rest) \(isApp)")
                let error = #expect(throws: ToolError.self) { try held.validate() }
                #expect(error?.reason == (rest == .nothing ? .targetChanged : .cancelled))
                #expect(held.finish(restore: true) == (rest == .nothing))
            }
        }
    }
}

extension FocusTests {
    /// Another app comes to the front after the last look: while the target answers, or while the app before it does.
    @Test func aThirdAppKeepsTheFront() throws {
        try MacConfigurationSlot.process.install(hostedConfiguration(AreaTests.areaURL))
        for (bundle, list) in [
            ("com.example.app", CallerList.new), ("com.example.app", .old), ("com.example.editor", .new),
            ("com.example.editor", .old)
        ] {
            var lines: [String] = [], isEnding = false
            let mac = FakeMac { lines.append($0) }, app = try #require(mac.app("com.example.app"))
            let asked = try #require(mac.app(bundle).flatMap { mac.roots[$0.processIdentifier]?.element })
            var desktop = mac.desktop
            let copy = desktop.copy
            desktop.copy = { node, name in
                let answer = copy(node, name)
                if isEnding, node == asked, name as String == kAXFocusedWindowAttribute {
                    mac.comes("com.apple.Safari", byPerson: true)
                }
                return answer
            }
            try MacDesktop.$current.withValue(desktop) {
                let session = Session(app: app, pid: app.processIdentifier)
                let held = try DesktopFocus(owner: AgentSession(), session: session, begin: true, action: nil, on: list)
                desktop.activate(app)
                try held.watch()
                (lines, isEnding) = ([], true)
                #expect(!held.finish(restore: true))
                #expect(lines.last == "brings Safari to the front", "\(lines)")
                #expect(lines.contains { $0.contains("pointer") } == (bundle == "com.example.editor"))
                #expect(held.stop?.reason == (list == .new ? .cancelled : nil))
            }
        }
    }

    /// The popover of a status item can have the keys while no window has the focus. The app is asked once for the
    /// window, because a second answer can name another one.
    @Test func aKeyAsksOnceForTheWindow() throws {
        try MacConfigurationSlot.process.install(hostedConfiguration(AreaTests.areaURL))
        let mac = FakeMac { _ in }, app = try #require(mac.app("com.example.app"))
        let root = try #require(mac.roots[app.processIdentifier])
        let bar = mac.node("AXMenuBar"), item = mac.node("AXMenuBarItem", "Status")
        bar.add(item)
        root.values[kAXExtrasMenuBarAttribute] = bar.element
        var desktop = mac.desktop, looks: Int?
        let copy = desktop.copy
        desktop.copy = { node, name in
            guard name as String == kAXFocusedWindowAttribute, let number = looks else { return copy(node, name) }
            looks = number + 1
            return number == 0 ? nil : copy(node, name)
        }
        try MacDesktop.$current.withValue(desktop) {
            let session = Session(app: app, pid: app.processIdentifier), owner = AgentSession()
            session.elementByID[1] = item.element
            let held = try DesktopFocus(owner: owner, session: session, begin: false, action: ["element": 1], on: .new)
            desktop.activate(app)
            let event = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true))
            var isSent = false
            looks = 0
            let error = #expect(throws: ToolError.self) {
                try held.withPermission(for: event, call: MacCall(owner, on: .new)) { isSent = true }
            }
            #expect(!isSent && error?.message == "Cannot verify the focused keyboard destination.")
        }
    }
}
