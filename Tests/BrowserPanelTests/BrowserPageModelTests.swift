import ABCore
@testable import ABPortal
@testable import BrowserPanel
import Foundation
import Testing

@MainActor
@Suite struct BrowserPageModelTests {
    private let sessions = FakeSessions()

    /// A window that looks at its open session through link 0.
    private func looking() async throws -> BrowserPageModel {
        let page = sessions.page()
        page.setShown(true)
        try await sessions.open(0)
        return page
    }

    /// The same window with the control through link 1.
    private func controlling() async throws -> BrowserPageModel {
        let page = try await looking()
        page.takeControl()
        try await sessions.end(0, .closed)
        try await sessions.open(1, .holder)
        return page
    }

    @Test func lookingTakesNothing() async throws {
        let page = try await looking()
        #expect(sessions.links.map(\.options.isWatching) == [true] && sessions.links.first?.isStarted == true)
        #expect(page.phase == .live && !page.holdsControl && !page.page.takesInput)
        #expect(sessions.calls.isEmpty)
    }

    @Test func aHiddenWindowReadsNothingUntilItIsShownAgain() async throws {
        let page = try await looking()
        page.setShown(false)
        #expect(await eventually { sessions.endings(0) == [.closed] })
        // Shown again before the first link settled: the next one waits for it.
        page.setShown(true)
        await quiet()
        #expect(sessions.links.count == 1)
        try await sessions.settle(0, .closed)
        try await sessions.open(1)
        #expect(sessions.isWatching(1) == true)
        page.setShown(false)
        try await sessions.end(1, .closed)
        #expect(await eventually { page.phase == .idle })
        #expect(sessions.links.count == 2)
    }

    @Test func onlyTheExplicitButtonTakesControl() async throws {
        let page = try await looking()
        page.takeControl()
        await quiet()
        #expect(sessions.links.count == 1 && page.holdsControl && !page.hasControl)
        try await sessions.end(0, .closed)
        try #require(await eventually { sessions.links.count == 2 })
        #expect(sessions.isWatching(1) == false)
        #expect(sessions.links.last?.options.ownerName == BrowserSession.person)
        #expect(!page.page.takesInput)
        try await sessions.open(1, .holder)
        #expect(page.page.takesInput && page.control == .holder && page.hasControl)
        // The control does not end because another window covers this one.
        page.setShown(false)
        await quiet()
        #expect(sessions.endings(1).isEmpty && page.holdsControl)
    }

    @Test func returningGoesBackToLooking() async throws {
        let page = try await controlling()
        page.returnControl()
        page.returnControl()
        try await sessions.end(1, .returned)
        try await sessions.open(2)
        #expect(sessions.isWatching(2) == true && sessions.calls.isEmpty)
        #expect(!page.holdsControl && !page.page.takesInput && page.refusal == nil)
    }

    @Test func aControlLeftBehindCanBeReturned() async throws {
        let page = try await looking()
        sessions.links[0].display.portalDidRead(FakeSessions.status(.holder))
        #expect(page.control == .holder && !page.holdsControl)
        page.returnControl()
        #expect(await eventually { sessions.operations == ["release"] })
        #expect(sessions.endings(0).isEmpty)
    }

    @Test func closingWaitsUntilTheControlIsBack() async throws {
        let page = try await controlling()
        var isClosed = false
        let closing = Task {
            await page.close()
            isClosed = true
        }
        #expect(await eventually { sessions.endings(1) == [.closed] })
        await quiet()
        #expect(!isClosed)
        try await sessions.settle(1, .closed)
        await closing.value
        #expect(isClosed && !page.holdsControl && sessions.links.count == 2)
    }

    @Test func aSessionThatEndedIsNotOpenedAgain() async throws {
        let page = try await controlling()
        try await sessions.settle(1, .gone)
        await quiet()
        #expect(page.phase == .ended && !page.holdsControl && sessions.links.count == 2)
        // A new session of the same name is another matter.
        page.retry()
        try await sessions.open(2)
        #expect(sessions.isWatching(2) == true && page.phase == .live)
    }

    @Test func aLostControlIsNotTakenBack() async throws {
        let page = try await controlling()
        try await sessions.settle(1, .controlLost)
        try await sessions.open(2)
        #expect(!page.holdsControl && sessions.isWatching(2) == true)
    }

    @Test func aRefusedTakeoverSaysWhyAndGoesOnLooking() async throws {
        let page = try await looking()
        page.takeControl()
        try await sessions.end(0, .closed)
        try await sessions.settle(1, .refused)
        try await sessions.open(2)
        #expect(page.refusal == "another person controls session default")
        #expect(sessions.isWatching(2) == true && !page.holdsControl)
    }

    @Test func aBrokenConnectionIsShownAndNotRepeated() async throws {
        let page = try await looking()
        try await sessions.settle(0, .failed(message: "lost the connection"))
        await quiet()
        #expect(page.phase == .failed("lost the connection") && sessions.links.count == 1)
    }

    @Test func aLinkThatEndedChangesNothingLater() async throws {
        let page = try await looking()
        page.takeControl()
        try await sessions.end(0, .closed)
        try #require(await eventually { sessions.links.count == 2 })
        sessions.links[0].display.portalDidRead(FakeSessions.status(.otherPerson))
        sessions.links[0].display.portalDidEnd(.gone)
        #expect(page.phase != .ended && page.control != .otherPerson && page.holdsControl)
    }
}
