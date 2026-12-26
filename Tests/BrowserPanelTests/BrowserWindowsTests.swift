@testable import ABPortal
import AppKit
@testable import BrowserPanel
import Testing

@MainActor
@Suite struct BrowserWindowsTests {
    private let sessions = FakeSessions()

    @Test func oneSessionHasOneWindow() {
        let windows = sessions.windows()
        let first = UUID(), second = UUID()
        var opened: [BrowserPlace] = []
        windows.open = { place, _ in
            opened.append(place)
            return true
        }
        windows.show(.session(.main), in: first)
        windows.show(nil, in: second)
        #expect(!windows.canShow(.session(.main), in: second) && opened == [.session(.main)])
        #expect(windows.canShow(.session(.web), in: second) && windows.canShow(.session(.main), in: first))
        #expect(windows.window(showing: .session(.main)) == first)
    }

    /// A window that has the control of the session through link 1.
    private func controlling(_ windows: BrowserWindows, in window: UUID) async throws -> BrowserPageModel {
        windows.show(.session(.main), in: window)
        let page = windows.page(for: .main)
        page.setShown(true)
        try await sessions.open(0)
        page.takeControl()
        try await sessions.end(0, .closed)
        try await sessions.open(1, .holder)
        return page
    }

    /// Going to another session of the list counts as closing the window for the one before.
    @Test func leavingASessionReturnsItsControl() async throws {
        let windows = sessions.windows(), window = UUID()
        let page = try await controlling(windows, in: window)
        windows.show(.session(.main), in: window)
        await quiet()
        #expect(sessions.endings(1).isEmpty)
        windows.show(.ownBrowser, in: window)
        #expect(await eventually { sessions.endings(1) == [.closed] })
        #expect(windows.page(for: .main) !== page)
    }

    /// The same session chosen again waits until the old page is settled.
    @Test func comingBackWaitsForTheOldPage() async throws {
        let windows = sessions.windows(), window = UUID()
        _ = try await controlling(windows, in: window)
        windows.show(.ownBrowser, in: window)
        windows.show(.session(.main), in: window)
        let next = windows.page(for: .main)
        next.setShown(true)
        next.takeControl()
        #expect(await eventually { sessions.endings(1) == [.closed] })
        await quiet()
        #expect(sessions.links.count == 2, "the old control is not back yet")
        try await sessions.settle(1, .closed)
        try await sessions.open(2, .holder)
        #expect(sessions.isWatching(2) == false && next.hasControl)
    }

    @Test func quittingWaitsOnlyForControl() async throws {
        let windows = sessions.windows(), window = UUID()
        windows.show(.session(.main), in: window)
        windows.page(for: .main).setShown(true)
        try await sessions.open(0)
        #expect(windows.returnControl() == nil)
        windows.page(for: .main).takeControl()
        try await sessions.end(0, .closed)
        try await sessions.open(1, .holder)
        let returning = try #require(windows.returnControl())
        try await sessions.end(1, .appEnded)
        await returning.value
        #expect(windows.returnControl() == nil)
    }

    /// Every page starts its return at once, also the one whose window closed a moment ago.
    @Test func quittingReturnsAllTogether() async throws {
        let windows = sessions.windows(), window = UUID()
        _ = try await controlling(windows, in: window)
        windows.windowClosed(window)
        let other = windows.page(for: .init(backend: .chromium, name: "other"))
        other.takeControl()
        try await sessions.open(2, .holder)
        let returning = try #require(windows.returnControl())
        // Neither link has settled. The person closed the first window, and the end of the app closes the second.
        #expect(await eventually { sessions.endings(1) == [.closed] && sessions.endings(2) == [.appEnded] })
        var isDone = false
        let waiting = Task {
            await returning.value
            isDone = true
        }
        try await sessions.settle(2, .appEnded)
        await quiet()
        #expect(!isDone, "the page that closes counts too")
        try await sessions.settle(1, .closed)
        await waiting.value
    }

    @Test func aWebKitWindowIsFoundBeforeItIsOrderedIn() {
        let window = NSWindow(contentRect: NSRect(x: -6000, y: -6000, width: 200, height: 200), styleMask: [.titled],
                              backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.identifier = NSUserInterfaceItemIdentifier("GestureHub.WebKit.never-shown")
        #expect(!window.isVisible && WebKitWindow.find("never-shown") === window)
        #expect(WebKitWindow.find("other") == nil)
        window.close()
    }
}
