import ABCore
import BrowserKit
@testable import BrowserPanel
import Foundation
import Synchronization
import Testing

@Suite struct BrowserPanelStateTests {
    private let agent = SessionIdentity(agent: "Codex", session: "a", project: "shop", pid: 12, processStart: nil)

    private var state: BrowserPanelState {
        BrowserPanelState(
            agents: [agent],
            rows: [
                .init(backend: "chromium", session: "default", detail: "headless · default", person: nil),
                .init(backend: "chromium", session: "idle", detail: "headless · private", person: nil),
                .init(backend: "webkit", session: "docs", detail: "visible · docs", person: "terminal"),
                .init(backend: "other", session: "x", detail: "", person: nil)
            ],
            holders: [
                "browser:automated_chrome/default": "Codex · shop", "browser:apple_events": "Claude\nCode",
                "browser:backend/webkit/docs": "Codex · shop"
            ],
            queues: [
                "browser:automated_chrome/default": ["Claude", "Gemini"], "browser:extension": ["Gemini"]
            ])
    }

    @Test func everySessionSaysWhoControlsIt() {
        #expect(state.sessions.map(\.id.value) == ["chromium/default", "chromium/idle", "webkit/docs"])
        // A person comes before the agent that still holds the turn.
        #expect(state.sessions.map(\.controller) == [.agent("Codex · shop"), .nobody, .person("terminal")])
        #expect(state.sessions[0].waiters == ["Claude", "Gemini"])
        #expect(state.uses.map(\.id) == ["apple_events", "extension"])
        #expect(state.uses.map(\.holder) == ["Claude Code", nil])
        #expect(state.waiterCount == 3 && state.heldCount == 3)
    }

    /// The request does not stop the agent, so the turn may still be held.
    @Test func aSessionThatAskedForAPersonSaysSo() {
        var row = BackendSessionRow(backend: "chromium", session: "a", detail: "", person: nil)
        row.asksForPerson = true
        func state(_ holders: [String: String]) -> BrowserPanelState {
            BrowserPanelState(agents: [], rows: [row], holders: holders, queues: [:])
        }
        let quiet = state([:]), busy = state(["browser:automated_chrome/a": "Codex"])
        #expect(quiet.sessions[0].controller == .awaitsPerson(agent: nil) && quiet.heldCount == 0)
        #expect(busy.sessions[0].controller == .awaitsPerson(agent: "Codex") && busy.heldCount == 1)
        #expect(BrowserPanelText.controller(quiet.sessions[0].controller) != BrowserPanelText.controller(.nobody))
        row = BackendSessionRow(backend: "chromium", session: "a", detail: "", person: "terminal")
        row.asksForPerson = true
        #expect(state([:]).sessions[0].controller == .person("terminal"))
    }

    @Test func aPlaceKeepsItsValue() {
        for value in ["chromium/default", "webkit/a.b", "own"] { #expect(BrowserPlace(value)?.value == value) }
        for value in ["", "chromium/", "chromium", "safari/x"] { #expect(BrowserPlace(value) == nil) }
        #expect(BrowserPlace.session(.web).title == "docs")
    }

    @Test func theMenuListsEverySessionWithItsWaitingCalls() {
        let items = BrowserPanelModel.Area.running(state).menuItems
        let opened = items.compactMap { item in
            if case .open(_, let place) = item { place.value } else { nil }
        }
        #expect(opened == ["chromium/default", "chromium/idle", "webkit/docs"])
        let texts = items.compactMap { item in
            if case .text(let text) = item { text } else { nil }
        }
        #expect(texts.first == "Codex · shop" && texts.count { $0.hasPrefix("  ") } == 3)
        #expect(BrowserPanelModel.Area.running(.init()).menuItems.count == 1)
        #expect(BrowserPanelModel.Area.stopped.menuItems != BrowserPanelModel.Area.running(.init()).menuItems)
        #expect(BrowserPanelModel.Area.failed("no folder").menuItems != BrowserPanelModel.Area.stopped.menuItems)
    }

    @Test func theTabListIsRead() {
        let text = """
            Tabs (window.tab, * = shown in its window; window 1 is the front window):
            1.1 News — today — https://news.example.com/a?token=secret
            1.2 *  — about:blank
            broken line
            """
        let tabs = BrowserTab.list(text)
        #expect(tabs.map(\.id) == ["1.1", "1.2"] && tabs.map(\.isShown) == [false, true])
        #expect(tabs[0].title == "News — today" && tabs[0].site == "news.example.com")
        #expect(tabs[1].title.isEmpty && tabs[1].site == "about:blank")
        #expect(BrowserTab.list("No open tabs.").isEmpty)
    }

    /// The engine writes for agents, in English. The person reads what is wrong and what helps.
    @Test func theTabListSpeaksToThePerson() {
        let browser = OwnBrowser(id: "com.google.Chrome", name: "Google Chrome")
        func problem(_ kind: BrowserError.Kind, _ access: AppleBrowser.Access = .allowed, isOpen: Bool = true)
            -> OwnBrowserProblem {
            browser.problem(BrowserError(kind, "text for BrowserHub"), access: access, isOpen: isOpen)
        }
        for kind in [BrowserError.Kind.refused, .timeout, .browser] {
            let denied = problem(kind, .denied)
            #expect(denied.needsPermission && denied.text.contains("Google Chrome") && denied.detail == nil)
        }
        // The question closes with the request, so the text must not ask for an answer to it.
        let unanswered = problem(.timeout, .undecided)
        #expect(unanswered.text.contains("macOS") && !unanswered.needsPermission)
        #expect(!problem(.timeout).text.contains("macOS"))

        let known = [problem(.refused, .denied), unanswered, problem(.timeout), problem(.missingTab), problem(.busy),
                     problem(.browser, isOpen: false)]
        #expect(Set(known.map(\.text)).count == known.count)
        #expect(known.allSatisfy { $0.detail == nil && !$0.text.contains("BrowserHub") })
        for kind in [BrowserError.Kind.refused, .browser, .unsupported] {
            #expect(problem(kind).detail == "text for BrowserHub" && !problem(kind).text.contains("BrowserHub"))
        }
    }

    /// A read that was asked first and ends last says what was true before.
    @MainActor
    @Test func anOldReadChangesNothing() async {
        let reads = Mutex<[Int]>([])
        let panel = BrowserPanelModel(source: BrowserSource {
            let number = reads.withLock { $0.append($0.count); return $0.count }
            guard number == 1 else { return nil }
            while reads.withLock({ $0.count }) < 3 { try await Task.sleep(for: .milliseconds(2)) }
            return BrowserPanelState()
        } call: { _ in "" } home: { FileManager.default.temporaryDirectory })
        let slow = Task { await panel.refresh() }
        #expect(await eventually { reads.withLock { $0.count } == 1 })
        await panel.refresh()
        reads.withLock { $0.append(0) }
        await slow.value
        #expect(panel.area == .stopped)
    }

    /// The person has to repair the file, so the window needs every word of the reason.
    @MainActor
    @Test func anErrorOfTheSettingsKeepsItsText() async {
        let text = "/x/browser.json must be an owner-only settings file (chmod 600)"
        let panel = BrowserPanelModel(source: BrowserSource {
            throw ABError(.invalidArguments, text)
        } call: { _ in "" } home: { FileManager.default.temporaryDirectory })
        await panel.refresh()
        #expect(panel.area == .failed(text))
    }

    @Test func theReturnCommandNamesTheOwner() {
        #expect(BrowserPanelText.returnCommand(.main, person: "tui-3")
            == "browserctl browser --backend chromium --session default control release --owner tui-3")
    }

    @MainActor
    @Test func theModelShowsStoppedRunningAndFailed() async {
        let sessions = FakeSessions()
        await sessions.panel.refresh()
        #expect(sessions.panel.area == .running(BrowserPanelState()))
        sessions.state = nil
        await sessions.panel.refresh()
        #expect(sessions.panel.area == .stopped && sessions.panel.state == nil)
        let broken = BrowserPanelModel(source: BrowserSource {
            throw CocoaError(.fileReadNoPermission)
        } call: { _ in "" } home: { FileManager.default.temporaryDirectory })
        await broken.refresh()
        guard case .failed(let reason) = broken.area else {
            Issue.record("\(broken.area)")
            return
        }
        #expect(!reason.isEmpty)
    }
}
