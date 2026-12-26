import ABCore
import ABProtocol
import Testing

@testable import ABPortal

@Suite struct PortalModelsTests {
    private let session = SessionID.default
    private let viewport = PortalSize(width: 1280, height: 800)
    private let gate = ViewportRect(x: 400, y: 200, width: 400, height: 300)
    private var gateCrop: ViewportRect { ViewportRect(x: 376, y: 176, width: 448, height: 348) }

    // MARK: - View state

    @Test func nothingIsShownBeforeTheViewportIsKnown() {
        var view = PortalViewState(explicitCrop: nil, showsFull: false)
        view.observe(region: gate, navigated: false)
        #expect(view.crop == nil)
        view.setViewport(PortalSize(width: 0, height: 0))
        #expect(view.crop == nil)
        view.setViewport(viewport)
        #expect(view.crop == gateCrop)
    }

    @Test func oneSwitchGoesFromTheRegionToTheWholePageAndBack() {
        var view = PortalViewState(explicitCrop: nil, showsFull: false)
        view.setViewport(viewport)
        view.observe(region: gate, navigated: false)
        #expect(view.toggleTitle == "전체 보기")
        view.toggleFull()
        #expect(view.crop == viewport.full)
        #expect(view.toggleTitle == "영역만 보기")
        view.toggleFull()
        #expect(view.crop == gateCrop)
    }

    @Test func fullAndCropOptionsSetWhatIsShownFirst() {
        var full = PortalViewState(explicitCrop: nil, showsFull: true)
        full.setViewport(viewport)
        full.observe(region: gate, navigated: false)
        #expect(full.crop == viewport.full)
        full.toggleFull()
        #expect(full.crop == gateCrop)

        let explicit = ViewportRect(x: 10, y: 20, width: 500, height: 300)
        var cropped = PortalViewState(explicitCrop: explicit, showsFull: false)
        cropped.setViewport(viewport)
        cropped.observe(region: gate, navigated: false)
        #expect(cropped.crop == explicit)
        cropped.toggleFull()
        #expect(cropped.crop == viewport.full)
    }

    @Test func theViewStaysStillUnderAHeldButton() {
        var view = PortalViewState(explicitCrop: nil, showsFull: false)
        view.setViewport(viewport)
        view.observe(region: gate, navigated: false)
        view.setButtonHeld(true)
        view.observe(region: ViewportRect(x: 0, y: 0, width: 900, height: 700), navigated: false)
        view.toggleFull()
        #expect(view.crop == gateCrop)
        #expect(!view.showsFull)
        view.setButtonHeld(false)
        view.toggleFull()
        #expect(view.showsFull)
    }

    @Test func aNavigationUnderAHeldButtonTakesEffectAfterTheRelease() {
        var view = PortalViewState(explicitCrop: nil, showsFull: false)
        view.setViewport(viewport)
        view.observe(region: gate, navigated: false)
        view.setButtonHeld(true)
        view.observe(region: nil, navigated: true)
        #expect(view.crop == gateCrop)
        view.setButtonHeld(false)
        // The next read brings no gate: without the remembered navigation the old region would stay.
        view.observe(region: nil, navigated: false)
        #expect(view.region == nil)
        #expect(view.crop == viewport.full)
    }

    @Test func theRegionNeverShrinksBetweenNavigations() {
        var view = PortalViewState(explicitCrop: nil, showsFull: false)
        view.setViewport(viewport)
        view.observe(region: gate, navigated: false)
        view.observe(region: ViewportRect(x: 500, y: 300, width: 50, height: 50), navigated: false)
        view.observe(region: nil, navigated: false)
        #expect(view.region == gate)
        view.observe(region: ViewportRect(x: 500, y: 300, width: 50, height: 50), navigated: true)
        #expect(view.region == ViewportRect(x: 500, y: 300, width: 50, height: 50))
    }

    // MARK: - Labels, endings and text

    @Test func theStripNamesTheGate() {
        var progress = GateProgress(initialGate: GateInfo(kind: .captcha, marker: "m"))
        #expect(PortalGateLabel(progress: progress).title == "보안 확인 필요")
        progress = GateProgress(initialGate: GateInfo(kind: .auth, marker: "m"))
        #expect(PortalGateLabel(progress: progress).title == "로그인 필요")
        progress.liveGate = nil
        progress.gateCleared = true
        #expect(PortalGateLabel(progress: progress).title == "인증 통과됨")
        #expect(PortalGateLabel(progress: GateProgress()).title == "페이지 창")
    }

    @Test func theEndingSetsTheExitStatus() {
        for ending in [PortalEnding.closed, .returned, .gateCleared, .controlLost, .parentExited] {
            #expect(ending.exitCode == 0)
            // An ordinary end writes nothing to a terminal the TUI may own.
            #expect(ending.message == nil)
        }
        #expect(PortalEnding.signal(15).message == nil)
        #expect(PortalEnding.signal(15).exitCode == 143)
        #expect(PortalEnding.signal(2).exitCode == 130)
        #expect(PortalEnding.failed(ABError(.daemonUnreachable, "gone")).exitCode == 10)
        #expect(PortalEnding.failed(ABError(.sessionNotFound, "none")).exitCode == 8)
        #expect(PortalEnding.closed.message == nil)
        #expect(PortalEnding.failed(ABError(.sessionNotFound, "no session", hint: "open one")).message
            == "error: no session (open one)")
    }

    @Test func theTitleShowsTheHostOfThePage() {
        #expect(PortalText.host(ofURL: "https://accounts.example.com/login?next=1") == "accounts.example.com")
        #expect(PortalText.host(ofURL: "about:blank").isEmpty)
        #expect(PortalText.host(ofURL: "").isEmpty)
        #expect(PortalText.windowTitle(host: "accounts.example.com") == "BrowserHub · accounts.example.com")
        #expect(PortalText.windowTitle(host: "") == "BrowserHub")
    }

    // MARK: - Pacing

    @Test func framesAreReadFastWhileSomethingHappens() {
        var pacer = PortalFramePacer()
        #expect(pacer.interval(frameAdvanced: true, isInteracting: false) == .milliseconds(33))
        #expect(pacer.interval(frameAdvanced: false, isInteracting: true) == .milliseconds(33))
    }

    @Test func framesAreReadSlowlyOnceThePictureRests() {
        var pacer = PortalFramePacer()
        #expect(pacer.interval(frameAdvanced: false, isInteracting: false) == .milliseconds(33))
        #expect(pacer.interval(frameAdvanced: false, isInteracting: false) == .milliseconds(33))
        #expect(pacer.interval(frameAdvanced: false, isInteracting: false) == .milliseconds(180))
        #expect(pacer.interval(frameAdvanced: false, isInteracting: false) == .milliseconds(180))
        // One new frame or one input and it is fast again.
        #expect(pacer.interval(frameAdvanced: true, isInteracting: false) == .milliseconds(33))
        #expect(pacer.interval(frameAdvanced: false, isInteracting: false) == .milliseconds(33))
    }

    @Test func theStatusIsReadOnATimerOnRequestAndNotUnderAHeldButton() {
        #expect(!PortalStatusSchedule.isDue(sinceLast: .milliseconds(1199), isRequested: false, isButtonHeld: false))
        #expect(PortalStatusSchedule.isDue(sinceLast: .milliseconds(1200), isRequested: false, isButtonHeld: false))
        #expect(PortalStatusSchedule.isDue(sinceLast: .zero, isRequested: true, isButtonHeld: false))
        #expect(!PortalStatusSchedule.isDue(sinceLast: .seconds(4), isRequested: true, isButtonHeld: true))
        #expect(PortalStatusSchedule.isDue(sinceLast: .seconds(5), isRequested: false, isButtonHeld: true))
    }

    // MARK: - Requests

    @Test func theStreamIsAskedForAtTheSizeOfThePortal() throws {
        let params = PortalRequests.screencastStart(session: session)
        #expect(params.action == .start && params.maxWidth == 1280 && params.maxHeight == 800 && params.tab == nil)
        try params.validated()
    }

    @Test func everyInputBecomesOneHumanAction() throws {
        let owner = try ControlOwner("portal-1")
        let tab = TabID.first
        func params(_ input: PortalInput) -> HumanInputParams {
            PortalRequests.humanInput(for: input, session: session, owner: owner)
        }
        let hover = params(.hover(x: 1, y: 2))
        #expect(hover.action == .mouseMove && hover.x == 1 && hover.y == 2 && hover.tab == nil)
        let down = params(.mouseDown(x: 3, y: 4, tab: tab))
        #expect(down.action == .mouseDown && down.x == 3 && down.y == 4 && down.tab == tab)
        let move = params(.dragMove(x: 5, y: 6, tab: tab))
        #expect(move.action == .mouseDragMove && move.x == 5 && move.y == 6 && move.tab == tab)
        let release = params(.mouseUp(x: 7, y: 8, tab: tab))
        #expect(release.action == .mouseUp && release.x == 7 && release.y == 8 && release.tab == tab)
        let wheel = params(.scroll(x: 9, y: 10, deltaY: -120))
        #expect(wheel.action == .mouseScroll && wheel.x == 9 && wheel.y == 10 && wheel.deltaY == -120)
        let key = params(.key("Shift+Tab"))
        #expect(key.action == .press && key.key == "Shift+Tab" && key.text == nil)
        let text = params(.insertText(Redacted("한글")))
        #expect(text.action == .insertText && text.text?.expose() == "한글" && text.key == nil)
        let accept = params(.dialogAccept(Redacted("yes")))
        #expect(accept.action == .dialogAccept && accept.text?.expose() == "yes")
        #expect(params(.dialogAccept(nil)).text == nil)
        #expect(params(.dialogDismiss).action == .dialogDismiss)
        for request in [hover, down, text, accept] {
            #expect(request.session == session && request.owner == owner)
        }
    }

    @Test func pastedAndTypedTextStaysOutOfTheLoggedSummary() throws {
        let owner = try ControlOwner("portal-1")
        let params = PortalRequests.humanInput(for: .insertText(Redacted("hunter2")), session: session, owner: owner)
        #expect(!params.redactedSummary.contains("hunter2"))
        #expect(!String(describing: params).contains("hunter2"))
    }

    // MARK: - Control

    @Test func aReadSaysWhoControlsTheSession() throws {
        let holder = try ControlOwner("GestureHub")
        func control(_ state: ControlState, _ owner: ControlOwner?) -> PortalControl {
            PortalControl(ControlStatusResult(session: session, state: state, heldBy: owner))
        }
        #expect(control(.agentControl, holder) == .agent)
        #expect(control(.handoffRequested(.agentRequested("log in, please")), holder) == .requested("log in, please"))
        #expect(control(.humanControl(owner: holder, preTakeoverURL: ""), holder) == .holder)
        #expect(control(.humanControl(owner: .cli, preTakeoverURL: ""), holder) == .otherPerson)
    }

    @Test func onlyAMissingSessionCountsAsGone() {
        #expect(PortalEnding.failed(ABError(.sessionNotFound, "gone")).isSessionGone)
        #expect(!PortalEnding.failed(ABError(.humanRequired, "held")).isSessionGone)
        #expect(!PortalEnding.controlLost.isSessionGone && !PortalEnding.failed(message: "broken").isSessionGone)
    }
}
