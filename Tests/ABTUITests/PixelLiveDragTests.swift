import ABCore
import ABProtocol
import ABTUI
import TerminalUI
import Testing

/// The left button on the pixel view, sent to the page as the hand works it: a press, the moves while it
/// is held, and a release. Nothing is clicked at the press and no line is drawn after the release.
@Suite struct PixelLiveDragTests {
    /// The picture of the fixture frame: 80 by 30 cells for a viewport of 800 by 600 CSS pixels.
    private static let rect = TerminalRect(x: 2, y: 3, width: 80, height: 30)

    private static func cell(_ column: Int, _ row: Int) -> TerminalPoint {
        TerminalPoint(x: rect.minX + column, y: rect.minY + row)
    }

    /// The viewport point under the middle of a cell of the picture: ten by twenty CSS pixels per cell.
    private static func point(_ column: Int, _ row: Int) -> ABTUI.ViewportPoint {
        ABTUI.ViewportPoint(x: Double(column) * 10 + 5, y: Double(row) * 20 + 10)
    }

    private static func down(_ location: TerminalPoint) -> MouseEvent {
        MouseEvent(kind: .down, button: .left, location: location)
    }

    private static func drag(_ location: TerminalPoint, _ button: TerminalUI.MouseButton? = .left) -> MouseEvent {
        MouseEvent(kind: .drag, button: button, location: location)
    }

    private static func up(_ location: TerminalPoint, _ button: TerminalUI.MouseButton? = .left) -> MouseEvent {
        MouseEvent(kind: .up, button: button, location: location)
    }

    private static func send(_ events: [MouseEvent], to state: inout BrowserTUIState) -> [BrowserTUIIntent] {
        events.flatMap { state.handlePixelMouse($0, imageRect: rect) }
    }

    /// The phases of a press made on the first tab, which is the active one of the fixture.
    private static func press(_ x: Double, _ y: Double) -> BrowserTUIIntent {
        .pointerDown(x: x, y: y, tab: .first)
    }

    private static func move(_ x: Double, _ y: Double) -> BrowserTUIIntent {
        .pointerDragMove(x: x, y: y, tab: .first)
    }

    private static func release(_ x: Double, _ y: Double) -> BrowserTUIIntent {
        .pointerUp(x: x, y: y, tab: .first)
    }

    @Test func aPressAndAReleaseAtOnePointAreOneTrueClick() {
        var state = TUIFixtures.state(.pixel)
        let sent = Self.send([Self.down(Self.cell(4, 5)), Self.up(Self.cell(4, 5))], to: &state)
        let at = Self.point(4, 5)
        #expect(sent == [Self.press(at.x, at.y), .pointerUpAsClick(x: at.x, y: at.y, tab: .first)])
        // The daemon answers a release; the person made a click, and the status line says so.
        #expect(sent.map { $0.status(forReply: "reply") } == ["reply", "human clicked viewport"])
        #expect(BrowserTUIIntent.pointerUp(x: 1, y: 1).status(forReply: "human released viewport")
            == "human released viewport")
        #expect(state.pixelDragStart == nil && state.pixelDragPoint == nil)
        #expect(state.pixelDragTab == nil && state.pixelImageRect == nil)
    }

    @Test func aDragStreamsEveryCellTheHandCrossesAndNoPointTwice() {
        var state = TUIFixtures.state(.pixel)
        let pressed = Self.send([Self.down(Self.cell(1, 2))], to: &state)
        #expect(pressed == [Self.press(15, 50)])
        #expect(state.pixelDragStart == Self.cell(1, 2) && state.pixelDragPoint == Self.point(1, 2))
        #expect(state.isDraggingPixel && state.pixelDragTab == .first && state.pixelImageRect == Self.rect)
        // A terminal may report a drag with or without its button, and repeats a cell while the hand rests.
        let moved = Self.send(
            [
                Self.drag(Self.cell(1, 2)), Self.drag(Self.cell(2, 2)), Self.drag(Self.cell(2, 2), nil),
                Self.drag(Self.cell(9, 3), nil), Self.drag(Self.cell(9, 3)), Self.drag(Self.cell(30, 3))
            ], to: &state)
        #expect(moved == [Self.move(25, 50), Self.move(95, 70), Self.move(305, 70)])
        #expect(state.pixelDragPoint == Self.point(30, 3))
        let released = Self.send([Self.up(Self.cell(30, 3))], to: &state)
        #expect(released == [Self.release(305, 70)])
        let all = pressed + moved + released
        #expect(!all.contains { intent in
            switch intent {
            case .pointerClick, .pointerDrag: true
            default: false
            }
        })
        #expect(state.pixelDragStart == nil && state.pixelDragPoint == nil)
    }

    @Test func aReleaseTheTerminalReportsWithoutMovesStillMovesThereFirst() {
        var state = TUIFixtures.state(.pixel)
        let sent = Self.send([Self.down(Self.cell(0, 0)), Self.up(Self.cell(40, 10), nil)], to: &state)
        #expect(sent == [Self.press(5, 10), Self.move(405, 210), Self.release(405, 210)])
    }

    @Test func aHeldPointerThatLeavesThePictureStaysAtItsEdge() {
        var state = TUIFixtures.state(.pixel)
        let outside = TerminalPoint(x: Self.rect.maxX + 7, y: Self.rect.minY - 4)
        let sent = Self.send(
            [Self.down(Self.cell(70, 5)), Self.drag(outside), Self.up(outside)], to: &state)
        #expect(sent == [Self.press(705, 110), Self.move(795, 10), Self.release(795, 10)])
        let frame = PixelViewTests.frame
        #expect(PixelGeometry.clampedViewportPoint(cell: outside, imageRect: Self.rect, frame: frame)
            == ABTUI.ViewportPoint(x: 795, y: 10))
        #expect(PixelGeometry.clampedViewportPoint(cell: .zero, imageRect: .zero, frame: frame) == nil)
    }

    @Test func aPressOutsideThePictureOrWithoutTheLeaseStartsNothing() {
        var state = TUIFixtures.state(.pixel)
        let outside = TerminalPoint(x: Self.rect.maxX + 1, y: Self.rect.minY)
        let missed = Self.send(
            [Self.down(outside), Self.drag(Self.cell(3, 3)), Self.up(Self.cell(3, 3))], to: &state)
        #expect(missed.isEmpty && state.pixelDragStart == nil)
        // A release of another button, or one with no press before it, releases nothing.
        #expect(Self.send([Self.up(Self.cell(3, 3), .right), Self.up(Self.cell(3, 3))], to: &state).isEmpty)

        state.apply(control: ControlStatusResult(session: .default, state: .agentControl))
        let refused = Self.send(
            [Self.down(Self.cell(3, 3)), Self.drag(Self.cell(8, 3)), Self.up(Self.cell(8, 3))],
            to: &state)
        #expect(refused.isEmpty)
        #expect(state.status == BrowserTUIState.takeoverHint)
        #expect(state.pixelDragStart == nil && state.pixelDragPoint == nil)
    }

    @Test func aPressAfterAReleaseThatNeverArrivedReleasesTheOldOneFirst() {
        var state = TUIFixtures.state(.pixel)
        let sent = Self.send(
            [Self.down(Self.cell(1, 1)), Self.drag(Self.cell(5, 1)), Self.down(Self.cell(20, 9))],
            to: &state)
        #expect(sent == [Self.press(15, 30), Self.move(55, 30), Self.release(55, 30), Self.press(205, 190)])
        #expect(state.pixelDragStart == Self.cell(20, 9))
    }

    @Test func theHeldPointerIntentsBecomeValidHumanInputThatNamesNoPoint() throws {
        let cases: [(BrowserTUIIntent, HumanAction)] = [
            (.pointerDown(x: 417, y: 233), .mouseDown), (.pointerDragMove(x: 417, y: 233), .mouseDragMove),
            (.pointerUp(x: 417, y: 233), .mouseUp), (.pointerUpAsClick(x: 417, y: 233), .mouseUp)
        ]
        let summaries: [HumanAction: String] = [
            .mouseDown: "human pressed viewport", .mouseDragMove: "human dragged viewport",
            .mouseUp: "human released viewport"
        ]
        for (intent, action) in cases {
            let params = try #require(intent.humanInput(session: .default, owner: TUIFixtures.owner))
            #expect(params.action == action && params.x == 417 && params.y == 233)
            #expect(params.toX == nil && params.button == nil && params.clickCount == nil)
            #expect(throws: Never.self) { try params.validated() }
            let encoded = try JSONValue(encoding: params)
            try CommandCatalog.validate(encoded, for: .controlHumanInput)
            #expect(try encoded.decode(HumanInputParams.self) == params)
            #expect(params.redactedSummary == summaries[action])
            #expect(intent.needsLease)
            // Only the move of a drag may be replaced by a newer one; only the release reads the page again.
            #expect(intent.isDragMove == (action == .mouseDragMove))
            #expect(intent.isMidPress == (action != .mouseUp))
        }
        #expect(!BrowserTUIIntent.pointerClick(x: 1, y: 1).isMidPress)
        // A held action takes a point inside the viewport and nothing of another action.
        var negative = HumanInputParams(session: .default, owner: .cli, action: .mouseDown)
        (negative.x, negative.y) = (-1, 4)
        #expect(#expect(throws: ABError.self) { try negative.validated() }?.message
            == "the human action mouseDown needs x of 0 or more")
        var foreign = HumanInputParams(session: .default, owner: .cli, action: .mouseDragMove)
        (foreign.x, foreign.y, foreign.toX) = (1, 4, 9)
        #expect(#expect(throws: ABError.self) { try foreign.validated() }?.message
            == "the human action mouseDragMove takes no toX")
        let pointless = HumanInputParams(session: .default, owner: .cli, action: .mouseUp)
        #expect(#expect(throws: ABError.self) { try pointless.validated() }?.message
            == "the human action mouseUp requires x")
    }

    /// When the daemon is slower than the hand, the page gets the newest position, never a stale queue of
    /// them. A press, a release and every other intent are sent, in order.
    @Test func onlyADragMoveWithANewerOneBehindItIsLeftOut() {
        let queued: [BrowserTUIIntent] = [
            .pointerDown(x: 1, y: 1), .pointerDragMove(x: 2, y: 1), .pointerDragMove(x: 3, y: 1),
            .pointerDragMove(x: 4, y: 1), .pointerUp(x: 4, y: 1), .pointerDragMove(x: 5, y: 1), .reload,
            .pointerDragMove(x: 6, y: 1)
        ]
        var backlog = IntentBacklog()
        for intent in queued { backlog.enqueue(intent) }
        #expect(backlog.count == queued.count)
        let sent = queued.filter { _ in !backlog.dequeueIsSuperseded() }
        #expect(sent == [
            .pointerDown(x: 1, y: 1), .pointerDragMove(x: 4, y: 1), .pointerUp(x: 4, y: 1),
            .pointerDragMove(x: 5, y: 1), .reload, .pointerDragMove(x: 6, y: 1)
        ])
        #expect(backlog.isEmpty)
        let emptyIsSuperseded = backlog.dequeueIsSuperseded()
        #expect(!emptyIsSuperseded)

        // Sent as fast as it is queued, every move goes through.
        var prompt = IntentBacklog()
        for intent in queued.prefix(4) {
            prompt.enqueue(intent)
            let superseded = prompt.dequeueIsSuperseded()
            #expect(!superseded)
        }
    }
}

/// A held press belongs to the tab and the picture it began on. It is released there when the pointer
/// leaves the picture, when the person turns to another tab or view, and when control goes back.
@Suite struct PixelHeldPointerTests {
    private static let rect = TerminalRect(x: 2, y: 3, width: 80, height: 30)

    private static func mouse(_ kind: MouseEvent.Kind, _ column: Int, _ row: Int) -> MouseEvent {
        MouseEvent(
            kind: kind, button: .left, location: TerminalPoint(x: rect.minX + column, y: rect.minY + row))
    }

    /// A state with the left button held on the first tab, at the cell the last move reached.
    private static func held() -> BrowserTUIState {
        var state = TUIFixtures.state(.pixel)
        for event in [mouse(.down, 1, 2), mouse(.drag, 6, 2)] {
            _ = state.handlePixelMouse(event, imageRect: rect)
        }
        return state
    }

    /// The terminal host reports a mouse event only to the views under the pointer, so the picture never
    /// hears of a drag or a release beside it. The scene takes them: the pointer stays at the edge of the
    /// picture and the button comes up.
    @Test func aDragAndAReleaseBesideThePictureReachThePageThroughTheScene() async throws {
        let scene = await TUIScene.start(.pixel, size: TUIFixtures.sizes[0])
        let picture = try #require(await scene.renderer.buffer.kittyPlacements.first?.cellRect)
        let frame = try #require(scene.store.state.pixel)
        let inside = TerminalPoint(x: picture.minX + 4, y: picture.minY + 3)
        // The first row of the terminal: the header, above the pane of the picture.
        let outside = TerminalPoint(x: picture.minX + 9, y: 0)
        #expect(picture.contains(inside) && !picture.contains(outside))
        let start = try #require(PixelGeometry.viewportPoint(cell: inside, imageRect: picture, frame: frame))
        let edge = try #require(
            PixelGeometry.viewportPoint(
                cell: TerminalPoint(x: outside.x, y: picture.minY), imageRect: picture, frame: frame))
        await scene.renderer.send(
            .mouse(MouseEvent(kind: .down, button: .left, location: inside)),
            .mouse(MouseEvent(kind: .drag, button: .left, location: outside)))
        #expect(scene.store.state.isDraggingPixel && scene.store.state.pixelImageRect == picture)
        await scene.renderer.send(
            .mouse(MouseEvent(kind: .up, button: .left, location: outside)),
            // With no button held, the same events beside the picture are not the scene's to take.
            .mouse(MouseEvent(kind: .drag, button: .left, location: outside)),
            .mouse(MouseEvent(kind: .up, button: .left, location: outside)))
        await scene.renderer.shutdown()
        #expect(scene.recorder.intents.dropFirst() == [
            .pointerDown(x: start.x, y: start.y, tab: .first),
            .pointerDragMove(x: edge.x, y: edge.y, tab: .first),
            .pointerUp(x: edge.x, y: edge.y, tab: .first)
        ])
        #expect(edge.x > start.x && edge.y < start.y)
        let state = scene.store.state
        #expect(!state.isDraggingPixel && state.pixelDragPoint == nil && state.pixelImageRect == nil)
    }

    @Test func aReleaseBesideThePictureWithNoMoveBeforeItStillEndsThePress() async throws {
        let scene = await TUIScene.start(.pixel, size: TUIFixtures.sizes[1])
        let picture = try #require(await scene.renderer.buffer.kittyPlacements.first?.cellRect)
        let inside = TerminalPoint(x: picture.minX + 2, y: picture.minY + 1)
        await scene.renderer.send(
            .mouse(MouseEvent(kind: .down, button: .left, location: inside)),
            .mouse(MouseEvent(kind: .up, button: nil, location: TerminalPoint(x: picture.minX + 2, y: 0))))
        await scene.renderer.shutdown()
        let sent = Array(scene.recorder.intents.dropFirst())
        #expect(sent.count == 3 && sent.first?.isMidPress == true && sent.dropFirst().first?.isDragMove == true)
        guard case .pointerUp(_, _, tab: .first) = sent.last else {
            Issue.record("the press was not released: \(sent)")
            return
        }
        #expect(!scene.store.state.isDraggingPixel)
    }

    /// A popup can become the active tab while the button is held. The gesture stays with its own tab.
    @Test func everyPhaseOfADragNamesTheTabThePressBeganOn() throws {
        var state = Self.held()
        state.apply(tabs: [
            TabInfo(id: .first, url: TUIFixtures.loginURL, title: "Sign in", active: false),
            TabInfo(id: TUIFixtures.tab(2), url: "https://auth.example/popup", title: "Popup", active: true)
        ])
        #expect(state.activeTab?.id == TUIFixtures.tab(2) && state.pixelDragTab == .first)
        let rest = state.handlePixelMouse(Self.mouse(.drag, 9, 2), imageRect: Self.rect)
            + state.handlePixelMouse(Self.mouse(.up, 9, 2), imageRect: Self.rect)
        #expect(rest == [.pointerDragMove(x: 95, y: 50, tab: .first), .pointerUp(x: 95, y: 50, tab: .first)])
        let phases: [BrowserTUIIntent] = [.pointerDown(x: 15, y: 50, tab: .first)] + rest
        for intent in phases {
            let params = try #require(intent.humanInput(session: .default, owner: TUIFixtures.owner))
            #expect(params.tab == .first)
            #expect(throws: Never.self) { try params.validated() }
        }
        // A press made on the popup names the popup.
        #expect(state.handlePixelMouse(Self.mouse(.down, 1, 2), imageRect: Self.rect)
            == [.pointerDown(x: 15, y: 50, tab: TUIFixtures.tab(2))])
    }

    @Test func aTabSwitchInMidDragReleasesThePressOnItsOwnTabFirst() {
        var state = Self.held()
        let second = TUIFixtures.tab(2)
        let release = BrowserTUIIntent.pointerUp(x: 65, y: 50, tab: .first)
        #expect(state.handle(TerminalUI.KeyPress(key: .character("2"))) == .handled([release, .switchTab(second)]))
        #expect(!state.isDraggingPixel && state.pixelDragPoint == nil && state.pixelDragTab == nil)
        // The release the terminal reports afterwards has nothing left to release.
        #expect(state.handlePixelMouse(Self.mouse(.up, 6, 2), imageRect: Self.rect).isEmpty)

        let leaving: [BrowserTUIIntent] = [
            .closeTab(nil), .newTab(url: nil), .setMode(.reader), .handback, .portal, .switchTab(second)
        ]
        for intent in leaving {
            var held = Self.held()
            #expect(held.admit(intent) == [release, intent], "\(intent)")
            #expect(!held.isDraggingPixel && held.pixelImageRect == nil, "\(intent)")
            #expect(intent.endsHeldPointer)
        }
        // What stays on the page of the press leaves it held, and a view that is already shown is no change.
        for intent in [BrowserTUIIntent.reload, .refresh, .pixelZoom(2)] {
            var held = Self.held()
            #expect(held.admit(intent) == [intent] && held.isDraggingPixel, "\(intent)")
        }
        var same = Self.held()
        #expect(same.admit(.setMode(.pixel)).isEmpty && same.isDraggingPixel)
    }

    @Test func aPressHeldWhenTheLeaseGoesIsForgottenAndNothingIsSent() {
        var state = Self.held()
        state.apply(control: ControlStatusResult(session: .default, state: .agentControl))
        #expect(!state.isDraggingPixel && state.pixelDragPoint == nil && state.pixelDragTab == nil)
        #expect(state.handlePixelMouse(Self.mouse(.up, 6, 2), imageRect: Self.rect).isEmpty)
    }

    /// The daemon broadcasts the press. Reading the page for that event would put a snapshot in the queue
    /// ahead of the moves of the drag; the event of the release reads it.
    @Test func theEchoOfAPressInMidDragReadsNoPage() {
        var state = Self.held()
        let lines = state.actionLog.count
        let pressed = state.apply(event: TUIFixtures.event(.humanInput, seq: 7, text: "human pressed viewport"))
        #expect(pressed.isEmpty)
        #expect(state.actionLog.count == lines + 1)
        #expect(state.actionLog.last?.text.hasSuffix("human pressed viewport") == true)

        _ = state.handlePixelMouse(Self.mouse(.up, 6, 2), imageRect: Self.rect)
        let released = state.apply(event: TUIFixtures.event(.humanInput, seq: 8, text: "human released viewport"))
        #expect(released == .page)
    }
}
