import ABCore
@testable import ABPortal
@testable import BrowserPanel
import Foundation
import Testing

/// Handing a session to a person: `browserctl portal` and the request of an agent.
@MainActor
@Suite struct BrowserHandoffTests {
    private let sessions = FakeSessions()
    private let windows: BrowserWindows
    private let log = Log()

    @MainActor
    private final class Log {
        var opened: [(place: BrowserPlace, isActivating: Bool)] = []
        var closed: [UUID] = []
        var endings: [PortalEnding] = []
        var canOpen = true
    }

    init() {
        windows = sessions.windows()
        windows.open = { [log] place, activates in
            guard log.canOpen else { return false }
            log.opened.append((place, activates))
            return true
        }
        windows.close = { [log] in log.closed.append($0) }
    }

    private func options(_ words: String...) throws -> PortalOptions {
        let line = ["--session", "default", "--owner", "portal-7"] + words
        guard case .open(let options) = try PortalOptions.parse(line, environment: [:], pid: 1) else {
            throw PortalUsageError(message: "no options")
        }
        return options
    }

    private func handOver(_ options: PortalOptions, isFromPerson: Bool = true) {
        windows.handOver(options, isFromPerson: isFromPerson) { [log] in log.endings.append($0) }
    }

    /// A window that shows the session and looks at it through link 0.
    private func openWindow() async throws -> UUID {
        let window = UUID()
        windows.show(.session(.main), in: window)
        windows.page(for: .main).setShown(true)
        try await sessions.open(0)
        return window
    }

    @Test func theWindowOpensOnlyWithTheControl() async throws {
        let wanted = try options("--crop", "1,2,300,200")
        handOver(wanted)
        #expect(await eventually { sessions.links.map(\.options) == [wanted] })
        #expect(log.opened.isEmpty)
        try await sessions.open(0, .holder)
        #expect(log.opened.map(\.place) == [.session(.main)] && log.opened.first?.isActivating == true)
        #expect(windows.page(for: .main).hasControl && log.endings.isEmpty)
    }

    @Test func anAgentDoesNotTakeTheFocus() async throws {
        handOver(try options(), isFromPerson: false)
        try await sessions.open(0, .holder)
        #expect(log.opened.count == 1 && log.opened.first?.isActivating == false)
    }

    /// The list says "this app", also when the command has a name of its own in the daemon.
    @Test func theListKnowsTheHoldOfThisApp() async throws {
        var state = BrowserPanelState()
        state.sessions = [BrowserSession(id: .main, detail: "", controller: .person("portal-7"))]
        sessions.state = state
        await sessions.panel.refresh()
        #expect(sessions.panel.state?.session(.main)?.controller == .person("portal-7"))
        handOver(try options())
        try await sessions.open(0, .holder)
        #expect(sessions.panel.state?.session(.main)?.controller == .person(BrowserSession.person))
        try await sessions.settle(0, .returned)
        #expect(await eventually { sessions.panel.state?.session(.main)?.controller == .person("portal-7") })
    }

    @Test(arguments: [PortalEnding.returned, .gateCleared, .controlLost, .gone])
    func everyEndGivesOneAnswerAndClosesItsWindow(ending: PortalEnding) async throws {
        let window = UUID()
        handOver(try options())
        try await sessions.open(0, .holder)
        windows.show(.session(.main), in: window)
        try await sessions.settle(0, ending)
        #expect(log.endings == [ending] && log.closed == [window])
        windows.windowClosed(window)
        await quiet()
        #expect(log.endings.count == 1)
    }

    /// The handoff opened a window that is not on the screen yet.
    @Test func aWindowThatComesTooLateIsClosed() async throws {
        handOver(try options())
        try await sessions.open(0, .holder)
        try await sessions.settle(0, .returned)
        #expect(log.endings == [.returned] && log.closed.isEmpty)
        let window = UUID()
        windows.show(.session(.main), in: window)
        #expect(await eventually { log.closed == [window] })
        windows.windowClosed(window)
        // A window that a person opens later stays.
        windows.show(.session(.main), in: UUID())
        await quiet()
        #expect(log.closed.count == 1)
    }

    /// The person chooses the session in a window of their own while the one of the handoff is on its way.
    @Test func theLateWindowIsClosedAndNotThatOfThePerson() async throws {
        let own = UUID(), late = UUID()
        windows.show(nil, in: own)
        handOver(try options())
        try await sessions.open(0, .holder)
        try await sessions.settle(0, .returned)
        windows.show(.session(.main), in: own)
        await quiet()
        #expect(log.closed.isEmpty)
        windows.show(.session(.main), in: late)
        #expect(await eventually { log.closed == [late] })
    }

    /// The window comes after its handoff ended, and the next handoff starts before the window is closed.
    @Test func aLateWindowServesTheNextHandoff() async throws {
        let window = UUID()
        handOver(try options())
        try await sessions.open(0, .holder)
        try await sessions.settle(0, .returned)
        windows.show(.session(.main), in: window)
        handOver(try options())
        await quiet()
        #expect(log.closed.isEmpty && log.endings == [.returned])
        try await sessions.open(1, .holder)
        try await sessions.settle(1, .gateCleared)
        #expect(log.closed == [window] && log.endings == [.returned, .gateCleared])
    }

    /// The caller starts the next handoff while it hears of the end of the first.
    @Test(arguments: [false, true])
    func aWindowOfAHandoffClosesWithTheLastOne(isTakenByThePerson: Bool) async throws {
        let window = UUID(), next = try options()
        windows.handOver(next, isFromPerson: true) { [log, windows] ending in
            log.endings.append(ending)
            windows.handOver(next, isFromPerson: true) { log.endings.append($0) }
        }
        try await sessions.open(0, .holder)
        windows.show(.session(.main), in: window)
        try await sessions.settle(0, .returned)
        #expect(log.closed.isEmpty)
        if isTakenByThePerson {
            // The person looks at something else in it and comes back: it is theirs now.
            windows.show(.ownBrowser, in: window)
            windows.show(.session(.main), in: window)
            handOver(next)
        }
        try await sessions.open(1, .holder)
        try await sessions.settle(1, .returned)
        #expect(log.endings.last == .returned && log.closed == (isTakenByThePerson ? [] : [window]))
    }

    @Test func closingTheWindowAnswersAndReturnsTheControl() async throws {
        let window = UUID()
        handOver(try options())
        try await sessions.open(0, .holder)
        windows.show(.session(.main), in: window)
        windows.windowClosed(window)
        try await sessions.end(0, .closed)
        #expect(log.endings == [.closed] && log.closed.isEmpty)
    }

    @Test func aRefusalOpensNoWindow() async throws {
        handOver(try options())
        try await sessions.settle(0, .refused)
        #expect(log.endings == [.refused] && log.opened.isEmpty && log.closed.isEmpty)
        #expect(log.endings.first?.exitCode == PortalEnding.refused.exitCode && log.endings.first?.exitCode != 0)
    }

    @Test func withoutAWindowTheControlGoesBack() async throws {
        log.canOpen = false
        handOver(try options())
        try await sessions.open(0, .holder)
        try #require(await eventually { sessions.endings(0).count == 1 })
        try await sessions.settle(0, try #require(sessions.endings(0).first))
        #expect(log.endings.count == 1 && log.endings.first?.exitCode != 0)
    }

    @Test func aSecondRequestIsRefusedAndTheFirstGoesOn() async throws {
        handOver(try options())
        try await sessions.open(0, .holder)
        handOver(try options())
        await quiet()
        #expect(sessions.links.count == 1 && log.endings == [.heldByAnother])
        try await sessions.settle(0, .returned)
        #expect(log.endings.last == .returned)
    }

    /// The second request takes the place of the first, which has no control yet. Its window is the one that opens.
    @Test func aRequestThatWaitsMakesRoomForTheNext() async throws {
        handOver(try options())
        try #require(await eventually { sessions.links.count == 1 })
        handOver(try options())
        try #require(await eventually { sessions.endings(0).count == 1 })
        try await sessions.settle(0, try #require(sessions.endings(0).first))
        #expect(log.endings.count == 1 && log.endings.first?.exitCode != 0)
        try await sessions.open(1, .holder)
        #expect(log.opened.count == 1 && windows.page(for: .main).hasControl && log.endings.count == 1)
    }

    @Test func anOpenWindowIsUsedAndStays() async throws {
        _ = try await openWindow()
        handOver(try options())
        try await sessions.end(0, .closed)
        try await sessions.open(1, .holder)
        #expect(log.opened.map(\.place) == [.session(.main)])
        try await sessions.settle(1, .gateCleared)
        #expect(log.endings == [.gateCleared] && log.closed.isEmpty)
        try await sessions.open(2)
        #expect(sessions.isWatching(2) == true)
    }

    /// The command was killed or closed. The control goes back, and only its own handoff ends.
    @Test func aCommandThatIsGoneEndsItsHandoff() async throws {
        let window = UUID(), wanted = try options()
        let first = windows.handOver(wanted, isFromPerson: true) { [log] in log.endings.append($0) }
        try await sessions.open(0, .holder)
        windows.show(.session(.main), in: window)
        first()
        first()
        try await sessions.end(0, .closed)
        #expect(log.endings == [.closed] && log.closed == [window])
        handOver(wanted)
        try await sessions.open(1, .holder)
        first()
        await quiet()
        #expect(sessions.endings(1).isEmpty && windows.page(for: .main).hasControl)
    }

    @Test func aCommandThatIsGoneBeforeTheTakeoverOpensNoWindow() async throws {
        let leave = windows.handOver(try options(), isFromPerson: true) { [log] in log.endings.append($0) }
        try #require(await eventually { sessions.links.count == 1 })
        leave()
        try await sessions.end(0, .closed)
        #expect(log.endings == [.closed] && log.opened.isEmpty)
    }

    /// The app quits while the window is open, or while the control is on its way. Nobody finished in it.
    @Test(arguments: [true, false]) func theEndOfTheAppIsNotTheWordOfThePerson(isOpen: Bool) async throws {
        handOver(try options())
        if isOpen {
            try await sessions.open(0, .holder)
        } else {
            try #require(await eventually { sessions.links.count == 1 })
        }
        let returning = try #require(windows.returnControl())
        #expect(await eventually { sessions.endings(0) == [.appEnded] })
        // A request that comes now opens no window: the control is not back yet, or the app is going.
        handOver(try options())
        try await sessions.settle(0, .appEnded)
        await returning.value
        #expect(log.endings == [isOpen ? .heldByAnother : .appEnded, .appEnded] && log.opened.count == (isOpen ? 1 : 0))
        #expect(PortalEnding.appEnded.exitCode == 10 && PortalEnding.appEnded.message?.isEmpty == false)
    }

    /// The person closed the window, and then the app quits before the control is back.
    @Test func aWindowThatThePersonClosedStaysClosedByThePerson() async throws {
        let window = UUID()
        handOver(try options())
        try await sessions.open(0, .holder)
        windows.show(.session(.main), in: window)
        windows.windowClosed(window)
        try #require(await eventually { sessions.endings(0) == [.closed] })
        let returning = try #require(windows.returnControl())
        try await sessions.settle(0, .closed)
        await returning.value
        #expect(log.endings == [.closed] && log.endings.first?.exitCode == 0)
    }

    @Test func closingBeforeTheTakeoverAnswersToo() async throws {
        let window = try await openWindow()
        handOver(try options())
        windows.windowClosed(window)
        #expect(await eventually { log.endings == [.closed] })
        try await sessions.settle(0, .closed)
        await quiet()
        #expect(sessions.links.count == 1 && log.endings.count == 1)
    }
}
