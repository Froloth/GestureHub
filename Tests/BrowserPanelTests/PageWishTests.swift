@testable import ABPortal
@testable import BrowserPanel
import Foundation
import Testing

/// Every event changes only the wish of the page. One task brings the connection to it, step by step.
@MainActor
@Suite struct PageWishTests {
    private let sessions = FakeSessions()

    enum GivingUp: CaseIterable, Sendable {
        case returned, closed, replaced, sessionEnded

        var ending: PortalEnding {
            switch self {
            case .returned: .returned
            case .closed: .closed
            case .replaced: .failed(message: "Another request for session default took its place.")
            case .sessionEnded: .gone
            }
        }
        /// Whether what runs afterwards only looks. Nothing runs after a close or the end of the session.
        var following: [Bool] {
            switch self {
            case .returned: [true]
            case .replaced: [false]
            case .closed, .sessionEnded: []
            }
        }
    }
    enum Progress: Int, CaseIterable, Sendable { case waitingForTheOldLink, takingOver }

    @MainActor
    private final class Handoff {
        var endings: [PortalEnding] = []
        var opened = 0
    }

    private var options: PortalOptions {
        get throws { try PortalOptions(session: "default", owner: "portal-7", isWatching: false) }
    }

    private func handOver(_ page: BrowserPageModel) throws -> Handoff {
        let handoff = Handoff()
        page.handOver(try options) {
            handoff.opened += 1
            return true
        } ended: { ending in handoff.endings.append(ending) }
        return handoff
    }

    private func looking() async throws -> BrowserPageModel {
        let page = sessions.page()
        page.setShown(true)
        try await sessions.open(0)
        return page
    }

    private func controlling() async throws -> BrowserPageModel {
        let page = try await looking()
        page.takeControl()
        try await sessions.end(0, .closed)
        try await sessions.open(1, .holder)
        return page
    }

    private func giveUp(_ way: GivingUp, _ page: BrowserPageModel, link: Int) async throws -> Task<Void, Never>? {
        switch way {
        case .returned: page.returnControl()
        case .closed: return Task { await page.close() }
        case .replaced: _ = try handOver(page)
        case .sessionEnded: try await sessions.settle(link, .gone)
        }
        return nil
    }

    /// A wish for control that is given up before it is reached ends its handoff once, and no control comes later.
    @Test(arguments: GivingUp.allCases, Progress.allCases)
    func anUnreachedWishEndsOnce(_ way: GivingUp, at progress: Progress) async throws {
        let page = try await looking(), handoff = try handOver(page), link = progress.rawValue
        try #require(await eventually { sessions.endings(0) == [.closed] })
        if progress == .takingOver {
            try await sessions.settle(0, .closed)
            try #require(await eventually { sessions.links.count == 2 })
        }
        let closing = try await giveUp(way, page, link: link)
        await quiet()
        if way != .sessionEnded {
            #expect(sessions.links.count == link + 1, "the old link is not settled")
            // The takeover that is on its way answers late, and with a success.
            if progress == .takingOver {
                #expect(handoff.endings.isEmpty, "the control is not back yet")
                sessions.links[link].display.portalDidOpen(FakeSessions.status(.holder))
                #expect(!page.page.takesInput && !page.hasControl)
            }
            try await sessions.settle(link, try #require(sessions.endings(link).first))
        }
        await closing?.value
        await quiet()
        #expect(handoff.endings == [way.ending] && handoff.opened == 0)
        #expect(sessions.links.dropFirst(link + 1).map(\.options.isWatching) == way.following)
    }

    /// Making the link takes time, because the settings of the area are read. A link nobody wants now never starts.
    @Test(arguments: [GivingUp.returned, .closed, .replaced])
    func aLinkThatComesTooLateNeverStarts(_ way: GivingUp) async throws {
        let page = try await looking(), handoff = try handOver(page)
        sessions.makesLinksLate = true
        try await sessions.end(0, .closed)
        await quiet()
        let closing = try await giveUp(way, page, link: 0)
        #expect(await eventually { handoff.endings == [way.ending] })
        sessions.makesLinksLate = false
        await closing?.value
        await quiet()
        #expect(sessions.links.dropFirst().filter(\.isStarted).map(\.options.isWatching) == way.following)
        #expect(handoff.endings.count == 1 && handoff.opened == 0)
    }

    /// Given up at once, the link that looks goes on without a break.
    @Test func aWishOfAMomentDisturbsNothing() async throws {
        let page = try await looking(), handoff = try handOver(page)
        page.returnControl()
        await quiet()
        #expect(handoff.endings == [.returned] && sessions.links.count == 1 && sessions.endings(0).isEmpty)
    }

    @Test func hidingIsNotGivingUp() async throws {
        let page = try await looking()
        page.takeControl()
        page.setShown(false)
        try await sessions.end(0, .closed)
        page.setShown(true)
        page.setShown(false)
        try await sessions.open(1, .holder)
        #expect(page.hasControl && sessions.isWatching(1) == false && sessions.endings(1).isEmpty)
        // Hidden, nobody looks after the return.
        page.returnControl()
        try await sessions.end(1, .returned)
        await quiet()
        #expect(sessions.links.count == 2 && page.phase == .idle)
    }

    @Test func aClosedPageAcceptsNoWish() async throws {
        let page = try await controlling()
        let closing = Task { await page.close() }
        #expect(await eventually { sessions.endings(1) == [.closed] })
        var ending: PortalEnding?
        page.takeControl()
        page.setShown(true)
        page.retry()
        page.handOver(try options) { true } ended: { ended in
            ending = ended
        }
        #expect(ending == .closed)
        try await sessions.settle(1, .closed)
        await closing.value
        await quiet()
        #expect(sessions.links.count == 2 && !page.holdsControl)
    }
}
