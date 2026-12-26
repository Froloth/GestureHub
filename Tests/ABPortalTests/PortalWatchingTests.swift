import ABCore
@testable import ABPortal
import ABProtocol
import Foundation
import Testing

struct PortalWatchingTests {
    /// The end comes while the request for the control is on its way: the portal waits for the answer and its return.
    @Test func anEndDuringTheTakeoverWaitsForIt() throws {
        var state = PortalSessionState()
        state.isTakingOver = true
        let ended = state.begin(ending: .closed)
        let plan = try #require(ended)
        #expect(plan.awaitsTakeover && !plan.isEmpty && !plan.handBack)
        var settled = PortalSessionState()
        let nothing = settled.begin(ending: .closed)
        #expect(nothing?.isEmpty == true)
    }

    @Test func onlyAWatcherMarksItsReads() throws {
        let params = ScreencastParams(session: .default, action: .frame)
        let marked = try JSONValue(encoding: PortalRead(params: params, isWatching: true))
        #expect(marked["watching"] == true && marked["session"] == "default")
        #expect(try JSONValue(encoding: PortalRead(params: params, isWatching: false)) == JSONValue(encoding: params))
    }

    @Test func aWindowShowsTheReasonWithoutTheWordOfATerminal() {
        let ending = PortalEnding(ABError(.sessionNotFound, "no session named x", hint: "open one"))
        #expect(ending.reason == "no session named x (open one)" && ending.isSessionGone)
        #expect(ending.message == "error: no session named x (open one)")
        #expect(PortalEnding(CocoaError(.fileNoSuchFile)).reason?.isEmpty == false)
    }
}
