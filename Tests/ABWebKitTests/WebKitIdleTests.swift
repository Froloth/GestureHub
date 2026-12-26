import ABCore
@testable import ABWebKit
import AppKit
import Synchronization
import Testing
import WebKit

@MainActor
@Suite(.serialized)
struct WebKitIdleTests {
    /// browser-R10: a webkit session has the idle time of the area. Control by a person stops it.
    @Test("browser-R10 result: webkit") func anUnusedSessionClosesButNeverUnderControl() throws {
        let closed = Mutex<[String]>([])
        let idle = WebKitHost(home: "", idleAfter: .seconds(1800)) { name in closed.withLock { $0.append(name) } }
        defer { idle.closeAll() }
        let limit = Duration.seconds(1800)
        let free = try idle.open("free", presentation: .offscreen, profile: .privateContext)
        let held = try idle.open("held", presentation: .offscreen, profile: .privateContext)
        try held.control.take(owner: "person")
        let start = ContinuousClock.now
        idle.closeIdle(after: limit, now: start + .seconds(1))
        #expect(idle.summaries().map(\.name) == ["free", "held"])
        idle.closeIdle(after: limit, now: start + limit * 2)
        #expect(idle.summaries().map(\.name) == ["held"])
        #expect(closed.withLock { $0 } == ["free"] && free.tabs.isEmpty)

        try held.control.release(owner: "person")
        idle.closeIdle(after: limit, now: start + limit * 2 + .seconds(1))
        #expect(idle.summaries().count == 1, "the time under control does not count")
        idle.closeIdle(after: limit, now: start + limit * 4)
        #expect(idle.summaries().isEmpty)
    }

    /// A read began before a takeover and ends after the close. The next session must not look like the first one.
    @Test func aGenerationNeverComesBack() throws {
        let host = WebKitHost(home: "")
        defer { host.closeAll() }
        #expect(host.generation(of: "again") == 0)
        let session = try host.open("again", presentation: .offscreen, profile: .privateContext)
        #expect(host.generation(of: "again") == 0, "a call that arrived before the open still fits")
        try session.control.take(owner: "person")
        try host.close("again")
        #expect(host.generation(of: "again") == 2)
        _ = try host.open("again", presentation: .offscreen, profile: .privateContext)
        #expect(host.generation(of: "again") == 2)
    }

    /// On the new list a quit that names another session of that name closes nothing. The old list closes it.
    @Test func aQuitNamesTheSessionThatItCloses() throws {
        let host = WebKitHost(home: "")
        defer { host.closeAll() }
        let first = try host.open("shop", presentation: .offscreen, profile: .privateContext)
        func admit(_ presentation: Presentation?, _ profile: ProfileChoice?, checksQuit: Bool = true) throws {
            _ = try host.admit("shop", action: "quit", presentation: presentation, profile: profile, arrival: nil,
                               checksQuit: checksQuit)
        }
        #expect(throws: ABError.self) { try admit(nil, .named("other")) }
        #expect(throws: ABError.self) { try admit(.visible, nil) }
        #expect(host.summaries().map(\.name) == ["shop"])
        #expect(throws: Never.self) { try admit(.offscreen, .privateContext) }
        #expect(throws: Never.self) { try admit(nil, nil) }
        #expect(throws: Never.self) { try admit(.visible, .named("other"), checksQuit: false) }
        let lifetime = try #require(host.summaries().first?.lifetime)
        #expect(lifetime == first.lifetime)
        try host.close("shop")
        _ = try host.open("shop", presentation: .offscreen, profile: .privateContext)
        #expect(host.summaries().first?.lifetime != lifetime, "the next session of that name is another one")
    }

    @Test func aDeadPageTakesTheControlAndNumbersOfItsSessionOnly() throws {
        let host = WebKitHost(home: "")
        let session = try host.open("dies", presentation: .offscreen, profile: .privateContext)
        let other = try host.open("stays", presentation: .offscreen, profile: .privateContext)
        defer { host.closeAll() }
        let first = try session.tab(), second = session.addTab()
        try session.control.take(owner: "person")
        try other.control.take(owner: "person")
        let generation = session.control.generation
        let background = session.selected == first.id ? second : first
        background.navigation.webViewWebContentProcessDidTerminate(background.view)
        #expect(session.control.isHuman && session.control.generation == generation)
        let shown = try session.tab()
        shown.navigation.webViewWebContentProcessDidTerminate(shown.view)
        #expect(!session.control.isHuman)
        #expect(session.control.generation == generation + 1, "a ref from before is refused")
        #expect(other.control.isHuman)
    }
}
