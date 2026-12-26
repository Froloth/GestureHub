@testable import BrowserPanel
import Foundation
import Testing

/// The control of a WebKit session goes through the tool. The answer belongs to the page that asked.
@MainActor
@Suite struct WebKitControlTests {
    private let sessions = FakeSessions()

    private func area(_ controller: BrowserSession.Controller?) async {
        var state = BrowserPanelState()
        state.sessions = controller.map { [BrowserSession(id: .web, detail: "", controller: $0)] } ?? []
        sessions.state = state
        await sessions.panel.refresh()
    }

    @Test func webKitControlGoesThroughTheToolAndComesBack() async {
        let page = sessions.page("docs", .webkit)
        page.takeControl()
        #expect(await eventually { page.hasControl })
        #expect(sessions.links.isEmpty)
        // The area is not asked whether there is something to return.
        await page.close()
        await page.close()
        let calls = sessions.calls.map { [$0["backend"], $0["op"], $0["owner"]] }
        #expect(calls == [["webkit", "take", "GestureHub"], ["webkit", "release", "GestureHub"]])
        #expect(!page.holdsControl)
    }

    @Test func aRefusedWebKitTakeoverIsNotReturned() async {
        sessions.isRefusing = true
        let page = sessions.page("docs", .webkit)
        page.takeControl()
        #expect(await eventually { sessions.panel.problem == "someone controls it" && !page.holdsControl })
        await page.close()
        #expect(sessions.operations == ["take"])
    }

    @Test(arguments: [true, false])
    func aLateWebKitAnswerIsReturnedOnce(isClosing: Bool) async {
        sessions.isHolding = true
        let page = sessions.page("docs", .webkit)
        page.takeControl()
        #expect(await eventually { sessions.operations == ["take"] })
        let closing = isClosing ? Task { await page.close() } : nil
        if !isClosing { page.returnControl() }
        await quiet()
        #expect(sessions.operations == ["take"] && page.holdsControl, "the answer is still on its way")
        sessions.isHolding = false
        await closing?.value
        #expect(await eventually { !page.holdsControl })
        #expect(sessions.operations == ["take", "release"])
    }

    /// The session ends, or opens again under its name, after the yes and before the list is read. Later reads bring
    /// nothing new, so nothing else would tell the page.
    @Test(arguments: [nil, BrowserSession.Controller.nobody])
    func aSessionThatEndsBesideTheYesIsNotHeld(controller: BrowserSession.Controller?) async {
        var state = BrowserPanelState()
        state.sessions = controller.map { [BrowserSession(id: .web, detail: "", controller: $0)] } ?? []
        sessions.stateAfterTake = .some(state)
        let page = sessions.page("docs", .webkit)
        page.takeControl()
        #expect(await eventually { sessions.operations == ["take"] && !page.holdsControl })
        await sessions.panel.refresh()
        await page.close()
        #expect(sessions.operations == ["take"], "the next session is not this window's to release")
    }

    @Test(arguments: [nil, BrowserSession.Controller.nobody])
    func theEndOfAWebKitSessionEndsItsControl(controller: BrowserSession.Controller?) async {
        let page = sessions.page("docs", .webkit)
        await area(.nobody)
        page.takeControl()
        #expect(await eventually { page.hasControl })
        await area(.person(BrowserSession.person))
        #expect(page.hasControl)
        // The session is gone, or another one has its name.
        await area(controller)
        #expect(!page.holdsControl)
        await page.close()
        #expect(sessions.operations == ["take"], "the next session is not this window's to release")
    }
}
