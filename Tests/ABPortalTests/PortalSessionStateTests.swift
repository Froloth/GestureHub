import ABCore
import ABProtocol
import Testing

@testable import ABPortal

@Suite struct PortalSessionStateTests {
    private let session = SessionID.default
    private let tab = TabID.first
    private let now = ContinuousClock.now

    private func owner() throws -> ControlOwner { try ControlOwner("portal-1") }

    private func control(
        gate: GateKind? = nil, region: ViewportRect? = nil, checked: Bool? = true
    ) throws -> ControlStatusResult {
        var result = ControlStatusResult(
            session: session, state: .humanControl(owner: try owner(), preTakeoverURL: ""), heldBy: try owner(),
            liveGate: gate.map { GateInfo(kind: $0, marker: "test") }, liveGateChecked: checked)
        result.liveGateRegion = region
        return result
    }

    private func answer(
        navigated: Bool = false, opened: TabID? = nil, dialog: PendingDialog? = nil
    ) -> HumanInputResult {
        HumanInputResult(
            tab: "t1", url: "https://example.com/", generation: 1, navigated: navigated, summary: "",
            openedTab: opened, dialog: dialog)
    }

    private func tabs(_ url: String, id: TabID = .first) -> [TabInfo] {
        [TabInfo(id: id, url: url, title: "", active: true)]
    }

    // MARK: - Input

    @Test func anInputThatCanChangeThePageAsksForTheStatusAtOnce() {
        var state = PortalSessionState()
        for input in [PortalInput.hover(x: 1, y: 1), .mouseDown(x: 1, y: 1, tab: tab), .scroll(x: 1, y: 1, deltaY: 1)] {
            state.enqueue(input, at: now)
            _ = state.queue.next()
            #expect(state.finish(input, result: answer()) == nil)
            #expect(!state.isStatusDue(sinceLast: .zero), "\(input)")
        }
        // The button is down now: even a request waits for the release.
        state.enqueue(.key("a"), at: now)
        _ = state.queue.next()
        _ = state.finish(.key("a"), result: answer())
        #expect(!state.isStatusDue(sinceLast: .seconds(4)))
        #expect(state.isStatusDue(sinceLast: .seconds(5)))
        state.enqueue(.mouseUp(x: 1, y: 1, tab: tab), at: now)
        _ = state.queue.next()
        _ = state.finish(.mouseUp(x: 1, y: 1, tab: tab), result: answer())
        #expect(state.isStatusDue(sinceLast: .zero))
    }

    @Test(arguments: [PortalInput.key("Enter"), .insertText(Redacted("한")), .dialogAccept(nil), .dialogDismiss])
    func keysTextAndDialogAnswersAskForTheStatus(input: PortalInput) {
        var state = PortalSessionState()
        state.enqueue(input, at: now)
        _ = state.queue.next()
        _ = state.finish(input, result: answer())
        #expect(state.isStatusDue(sinceLast: .zero))
        let navigated = state.beginStatusRead()
        #expect(!navigated)
        #expect(!state.isStatusDue(sinceLast: .zero))
    }

    @Test func aRefusedInputAsksForTheStatus() {
        var state = PortalSessionState()
        state.enqueue(.hover(x: 1, y: 1), at: now)
        _ = state.queue.next()
        #expect(state.finish(.hover(x: 1, y: 1), result: nil) == nil)
        #expect(state.isStatusDue(sinceLast: .zero))
    }

    @Test func aNavigationIsToldToTheNextStatusReadOnce() {
        var state = PortalSessionState()
        state.enqueue(.key("Enter"), at: now)
        _ = state.queue.next()
        _ = state.finish(.key("Enter"), result: answer(navigated: true))
        let first = state.beginStatusRead()
        let second = state.beginStatusRead()
        #expect(first && !second)
    }

    @Test func aPopupIsReturnedAndRestartsTheStream() throws {
        var state = PortalSessionState()
        let popup = try TabID(number: 2)
        state.enqueue(.mouseUp(x: 1, y: 1, tab: tab), at: now)
        _ = state.queue.next()
        #expect(state.finish(.mouseUp(x: 1, y: 1, tab: tab), result: answer(opened: popup)) == popup)
        let restart = state.takeRestartRequest()
        let again = state.takeRestartRequest()
        #expect(restart && !again)
        let navigated = state.beginStatusRead()
        #expect(navigated)
    }

    @Test func thePersonCountsAsActingForAShortWhile() {
        var state = PortalSessionState()
        #expect(!state.isInteracting(at: now))
        state.enqueue(.hover(x: 1, y: 1), at: now)
        #expect(state.isInteracting(at: now))
        _ = state.queue.next()
        _ = state.finish(.hover(x: 1, y: 1), result: answer())
        #expect(state.isInteracting(at: now + .milliseconds(400)))
        #expect(!state.isInteracting(at: now + .milliseconds(600)))
        state.enqueue(.mouseDown(x: 1, y: 1, tab: tab), at: now)
        #expect(state.isInteracting(at: now + .seconds(30)))
    }

    // MARK: - Stream

    @Test func aStreamOnAnotherTabLeavesTheOldOneToStop() throws {
        var state = PortalSessionState()
        #expect(state.noteStreamStarted(on: tab) == nil)
        #expect(state.startedStream && state.streamTab == tab)
        #expect(state.noteStreamStarted(on: tab) == nil)
        let popup = try TabID(number: 2)
        #expect(state.noteStreamStarted(on: popup) == tab)
        #expect(state.streamTab == popup)
    }

    // MARK: - Status

    @Test func theFirstReadSeedsTheGateAndItsRegion() throws {
        var state = PortalSessionState()
        let region = ViewportRect(x: 100, y: 200, width: 300, height: 65)
        let status = state.status(
            control: try control(gate: .captcha, region: region), tabs: tabs("https://shop.example/login"),
            dialog: DialogStatusResult(tab: tab, dialog: nil), navigated: false)
        #expect(status.label == .captcha)
        #expect(status.region == region)
        #expect(status.host == "shop.example")
        #expect(!status.navigated)
        #expect(status.isDialogKnown && status.dialog == nil)
        #expect(state.progress.sawGate)
    }

    @Test func theGateIsConfirmedClearedAfterTwoReadableReads() throws {
        var state = PortalSessionState()
        _ = state.status(control: try control(gate: .auth), tabs: nil, dialog: nil, navigated: false)
        // The page could not be read: nothing is known, the gate stays.
        let unread = state.status(control: try control(checked: false), tabs: nil, dialog: nil, navigated: false)
        #expect(unread.label == .auth)
        let once = state.status(control: try control(), tabs: nil, dialog: nil, navigated: false)
        #expect(once.label == .cleared && once.region == nil)
        #expect(!state.progress.isConfirmedCleared)
        _ = state.status(control: try control(), tabs: nil, dialog: nil, navigated: false)
        #expect(state.progress.isConfirmedCleared)
    }

    @Test func aPageWithoutAGateNeverCountsAsCleared() throws {
        var state = PortalSessionState()
        for _ in 0..<3 {
            let status = state.status(control: try control(), tabs: nil, dialog: nil, navigated: false)
            #expect(status.label == .page)
        }
        #expect(!state.progress.isConfirmedCleared)
    }

    @Test func anotherHostOrTabIsANavigation() throws {
        var state = PortalSessionState()
        let plain = try control()
        let first = state.status(control: plain, tabs: tabs("https://a.example/x"), dialog: nil, navigated: false)
        #expect(!first.navigated)
        let samePage = state.status(control: plain, tabs: tabs("https://a.example/y"), dialog: nil, navigated: false)
        #expect(!samePage.navigated)
        let moved = state.status(control: plain, tabs: tabs("https://b.example/"), dialog: nil, navigated: false)
        #expect(moved.navigated && moved.host == "b.example")
        let popup = try TabID(number: 2)
        let inPopup = state.status(
            control: plain, tabs: tabs("https://b.example/", id: popup), dialog: nil, navigated: false)
        #expect(inPopup.navigated)
        // A failed tab read keeps the host and says nothing new.
        let kept = state.status(control: plain, tabs: nil, dialog: nil, navigated: false)
        #expect(!kept.navigated && kept.host == "b.example")
        let told = state.status(control: plain, tabs: nil, dialog: nil, navigated: true)
        #expect(told.navigated)
    }

    @Test func aDialogIsNotReportedWhileItsAnswerIsOnTheWay() throws {
        var state = PortalSessionState()
        let plain = try control()
        let dialog = PendingDialog(kind: .confirm, message: "Leave?", url: "https://a.example/")
        let open = DialogStatusResult(tab: tab, dialog: dialog)
        let shown = state.status(control: plain, tabs: nil, dialog: open, navigated: false)
        #expect(shown.isDialogKnown && shown.dialog == dialog)

        state.enqueue(.dialogAccept(nil), at: now)
        // The read may still see the dialog that was just answered: it must not open a second sheet.
        let answering = state.status(control: plain, tabs: nil, dialog: open, navigated: false)
        #expect(!answering.isDialogKnown)
        _ = state.queue.next()
        _ = state.finish(.dialogAccept(nil), result: answer())
        // Answered: a dialog read now is a new one, even with the same text.
        let again = state.status(control: plain, tabs: nil, dialog: open, navigated: false)
        #expect(again.isDialogKnown && again.dialog == dialog)
        // A failed dialog read says nothing.
        let unread = state.status(control: plain, tabs: nil, dialog: nil, navigated: false)
        #expect(!unread.isDialogKnown)
    }

    @Test func onlyTheHolderOfAHumanLeaseGoesOn() throws {
        #expect(PortalSessionState.holdsLease(try control()))
        var other = try control()
        other.held = false
        #expect(!PortalSessionState.holdsLease(other))
        other.held = nil
        #expect(!PortalSessionState.holdsLease(other))
        var agent = try control()
        agent.state = .agentControl
        #expect(!PortalSessionState.holdsLease(agent))
    }

    // MARK: - Leaving

    @Test func leavingHandsBackOnlyALeaseThisPortalTook() {
        var borrowed = PortalSessionState()
        #expect(borrowed.begin(ending: .closed) == PortalShutdownPlan(stopStream: false, handBack: false))
        #expect(borrowed.begin(ending: .closed) == nil)

        var taken = PortalSessionState()
        taken.acquiredLease = true
        _ = taken.noteStreamStarted(on: tab)
        #expect(
            taken.begin(ending: .gateCleared)
                == PortalShutdownPlan(stopStream: true, streamTab: tab, handBack: true))
        #expect(taken.isEnding && taken.queue.isClosed)
    }

    @Test func returningControlHandsBackALeaseTheOwnerAlreadyHeld() {
        var state = PortalSessionState()
        let plan = state.begin(ending: .returned)
        #expect(plan?.handBack == true)
        #expect(state.returnControlRequested)
    }

    @Test func leavingReleasesAHeldButton() {
        var state = PortalSessionState()
        state.acquiredLease = true
        state.enqueue(.mouseDown(x: 10, y: 20, tab: tab), at: now)
        _ = state.queue.next()
        _ = state.finish(.mouseDown(x: 10, y: 20, tab: tab), result: answer())
        state.enqueue(.dragMove(x: 30, y: 40, tab: tab), at: now)
        let plan = state.begin(ending: .signal(15))
        #expect(plan?.release == PortalHeldDrag(tab: tab, x: 30, y: 40))
        #expect(plan?.handBack == true)
        // Nothing is taken after the end.
        state.enqueue(.key("a"), at: now)
        #expect(state.queue.waiting.isEmpty)
    }

    @Test func aLostLeaseIsNeitherReleasedNorHandedBack() {
        var state = PortalSessionState()
        state.acquiredLease = true
        _ = state.noteStreamStarted(on: tab)
        state.enqueue(.mouseDown(x: 10, y: 20, tab: tab), at: now)
        _ = state.queue.next()
        #expect(
            state.begin(ending: .controlLost)
                == PortalShutdownPlan(stopStream: true, streamTab: tab, handBack: false))
    }

    @Test func anEmptyPlanNeedsNoConnection() {
        #expect(PortalShutdownPlan(stopStream: false, handBack: false).isEmpty)
        #expect(!PortalShutdownPlan(stopStream: true, handBack: false).isEmpty)
        #expect(!PortalShutdownPlan(stopStream: false, handBack: true).isEmpty)
        #expect(!PortalShutdownPlan(release: PortalHeldDrag(x: 1, y: 1), stopStream: false, handBack: false).isEmpty)
    }

    @Test(arguments: [ErrorCode.daemonUnreachable, .protocolMismatch, .sessionNotFound, .browserCrashed])
    func aGoneDaemonSessionOrBrowserEndsThePortal(code: ErrorCode) {
        #expect(PortalSessionState.isFatal(ABError(code, "gone")))
    }

    @Test(arguments: [ErrorCode.timeout, .actionFailed, .humanRequired, .policyBlocked, .targetNotFound, .busy])
    func anInputThatFailedDoesNotEndThePortal(code: ErrorCode) {
        #expect(!PortalSessionState.isFatal(ABError(code, "refused")))
    }
}
