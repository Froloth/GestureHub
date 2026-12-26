import ABCore
import ABProtocol
import ABTUI
import TerminalUI
import Testing

/// Unit tests for terminal login ergonomics: pixel zoom/pan, Unicode & masked pixel prompts,
/// raw non-ASCII insert routing, live gate clearance, pixel URL sync, and JS dialog handling.
@Suite struct TerminalLoginTests {
    private static func key(
        _ key: KeyEquivalent, _ modifiers: EventModifiers = []
    ) -> TerminalUI.KeyPress {
        TerminalUI.KeyPress(key: key, modifiers: modifiers)
    }

    /// A 4x4 RGBA image whose four 2x2 quadrants are pure red, green, blue, and yellow.
    private static func quadrantFrame() -> PixelFrame {
        var bytes: [UInt8] = []
        let colors: [[UInt8]] = [
            [255, 0, 0, 255], [0, 255, 0, 255],
            [0, 0, 255, 255], [255, 255, 0, 255]
        ]
        for row in 0..<4 {
            for col in 0..<4 {
                let quadrant = (row >= 2 ? 2 : 0) + (col >= 2 ? 1 : 0)
                bytes += colors[quadrant]
            }
        }
        var frame = PixelFrame(
            sequence: 1,
            image: KittyImageData(
                contentHash: PixelGeometry.contentHash(bytes), bytes: bytes, format: .png,
                pixelSize: TerminalSize(width: 4, height: 4)),
            viewportWidth: 800,
            viewportHeight: 600)
        frame.rgba = RGBAImage(pixelSize: TerminalSize(width: 4, height: 4), rgba: bytes)
        return frame
    }

    @Test func pixelZoomCropsPixelsAndMapsCoordinatesAccurately() throws {
        var zoom = PixelZoom()
        #expect(!zoom.isZoomed && zoom.label == "1×")
        zoom.zoomIn()
        #expect(zoom.scale == 1.5 && zoom.label == "1.5×")
        zoom.zoomIn()
        #expect(zoom.scale == 2.0 && zoom.label == "2×")

        let frame = Self.quadrantFrame()
        let rect = TerminalRect(x: 2, y: 4, width: 40, height: 20)
        // Center 2x crop covers [0.25, 0.75] -> viewport [200..600, 150..450].
        let topLeftCell = try #require(zoom.viewportPoint(
            cell: TerminalPoint(x: 2, y: 4), imageRect: rect, frame: frame))
        #expect(abs(topLeftCell.x - 205) < 0.01 && abs(topLeftCell.y - 157.5) < 0.01)

        // Pan all the way to the top-left corner and verify clamping + quadrant pixel color (pure red).
        zoom.pan(dx: -5, dy: -5)
        #expect(zoom.normalizedCrop == NormalizedCrop(minX: 0, minY: 0, span: 0.5))
        let kittyCropped = zoom.kittyImage(for: frame)
        #expect(kittyCropped.format == .rgba32)
        #expect(kittyCropped.pixelSize == TerminalSize(width: 2, height: 2))
        #expect(Array(kittyCropped.bytes.prefix(4)) == [255, 0, 0, 255])

        // Pan to bottom-right quadrant and verify pure yellow pixels and half-block output.
        zoom.pan(dx: 5, dy: 5)
        #expect(zoom.normalizedCrop == NormalizedCrop(minX: 0.5, minY: 0.5, span: 0.5))
        let halfCropped = try #require(zoom.halfBlockImage(for: frame))
        #expect(Array(halfCropped.rgba.prefix(4)) == [255, 255, 0, 255])
        let clamped = try #require(zoom.clampedViewportPoint(
            cell: TerminalPoint(x: 100, y: 100), imageRect: rect, frame: frame))
        #expect(clamped.x > 790 && clamped.y > 580)

        zoom.reset()
        #expect(!zoom.isZoomed && zoom.kittyImage(for: frame).format == .png)

        let normalStart = TUIRequests.screencastStart(
            session: .default, cells: TerminalSize(width: 120, height: 34), graphics: .kitty, zoom: 1.0)
        let zoomedStart = TUIRequests.screencastStart(
            session: .default, cells: TerminalSize(width: 120, height: 34), graphics: .kitty, zoom: 2.5)
        #expect(normalStart.maxWidth == 1200 && zoomedStart.maxWidth == 2560 && zoomedStart.maxHeight == 1600)
    }

    @Test func pixelZoomKeysAndCommandsWorkWhileZRemainsIgnored() {
        var state = TUIFixtures.state(.pixel)
        #expect(state.handle(Self.key(.character("z"))) == .ignored)
        // Pan keys do nothing before zooming in.
        #expect(state.handle(Self.key(.character("H"))) == .ignored)

        #expect(state.handle(Self.key(.character("+"))) == .handled([.pixelZoom(1.5)]))
        #expect(state.handle(Self.key(.character("="))) == .handled([.pixelZoom(2.0)]))
        #expect(state.status.contains("2×"))
        #expect(state.handle(Self.key(.character("H"))) == .handled())
        #expect(state.pixelZoom.centerX < 0.5)
        #expect(state.handle(Self.key(.character("0"))) == .handled([.pixelZoom(1.0)]))
        #expect(!state.pixelZoom.isZoomed && state.status == "zoom 1×")

        #expect(TUICommandLine.parse("zoom 2.5x", rows: []) == .zoom(.scale(2.5)))
        #expect(TUICommandLine.parse("zoom reset", rows: []) == .zoom(.reset))
        #expect(TUICommandLine.parse("zoom 9", rows: []) == .failure(TUICommandLine.zoomUsage))
        #expect(TUIHelp.lines.allSatisfy { GraphemeWidth.width(of: $0) <= 76 })
    }

    @Test func pixelTextAndSecretPromptsSupportHangulPasteAndRedaction() async {
        var state = TUIFixtures.state(.pixel)
        #expect(state.handle(Self.key(.character("T"))) == .handled())
        #expect(state.prompt == .pixelText(isSecure: false))
        state.promptText = "한글 입력"
        #expect(state.submitPrompt() == [.insertText(Redacted("한글 입력"))])
        #expect(state.status == "sending text to page [redacted]")
        #expect(state.prompt == .idle && state.promptText.isEmpty)

        #expect(TUICommandLine.parse("send 테스트", rows: []) == .intent(.insertText(Redacted("테스트"))))
        #expect(TUICommandLine.parse("paste", rows: []) == .pixelText(isSecure: false))
        #expect(TUICommandLine.parse("secret", rows: []) == .pixelText(isSecure: true))
        guard case .failure = TUICommandLine.parse("secret mypass", rows: []) else {
            Issue.record("plaintext secret on command line was accepted")
            return
        }

        // Ctrl+Return submits Enter after inserting text.
        _ = state.handle(Self.key(.character("T")))
        state.promptText = "agent"
        #expect(
            state.handle(Self.key(.return, .control))
                == .handled([.insertText(Redacted("agent")), .press(key: "Enter", ref: nil)]))

        // Live scene test with SecureField secret redaction across every output surface.
        let scene = await TUIScene.start(.pixel, size: TUIFixtures.sizes[0])
        await scene.renderer.type("P")
        await scene.renderer.type(TUIFixtures.secret)
        await scene.renderer.press(.return)
        let cells = await scene.renderer.text
        let written = await scene.renderer.writtenText
        let tree = await scene.renderer.debugTree
        await scene.renderer.shutdown()
        #expect(scene.recorder.intents.contains(.insertText(Redacted(TUIFixtures.secret))))
        for surface in [cells, written, tree, scene.store.state.status, scene.store.state.promptText] {
            #expect(!surface.contains(TUIFixtures.secret) && !surface.contains("hunter2"))
        }
    }

    @Test func rawPixelInsertRoutesNonASCIIViaInsertText() {
        var state = TUIFixtures.state(.pixel)
        #expect(state.handle(Self.key(.character("i"))) == .handled())
        #expect(state.handle(Self.key(.character("a"))) == .handled([.press(key: "a", ref: nil)]))
        #expect(
            state.handle(Self.key(.character("가")))
                == .handled([.insertText(Redacted("가"))]))
        #expect(
            state.handle(Self.key(.character("a"), .control))
                == .handled([.press(key: "Control+a", ref: nil)]))
    }

    @Test func liveGateClearedAndPixelURLSyncUpdateBannerAndAddress() {
        var state = TUIFixtures.state(.pixel)
        state.apply(tabs: [
            TabInfo(id: .first, url: "https://auth.example/done", title: "Done", active: true)
        ])
        #expect(state.url == "https://auth.example/done" && state.title == "Done")

        let gate = GateInfo(kind: .captcha, marker: "frame:slider", tab: .first)
        state.apply(control: ControlStatusResult(
            session: .default, state: .humanControl(owner: TUIFixtures.owner, preTakeoverURL: ""),
            heldBy: TUIFixtures.owner, liveGate: gate))
        #expect(state.banner?.text == "HUMAN CONTROL (captcha gate: frame:slider) · p pixel · h hands back")
        #expect(state.banner?.tone == .warning)

        state.apply(control: ControlStatusResult(
            session: .default, state: .humanControl(owner: TUIFixtures.owner, preTakeoverURL: ""),
            heldBy: TUIFixtures.owner, liveGate: nil))
        #expect(state.lease.gateCleared)
        #expect(state.banner?.text == "AUTH CLEARED · press h to hand back to agent")
        #expect(state.banner?.tone == .human)

        state.isStandalone = true
        #expect(state.banner?.text == "AUTH CLEARED · login/gate passed")
        state.lease.gateCleared = false
        state.lease.gate = nil
        #expect(state.banner == nil)
    }

    /// A page that could not be read (a dialog is open, it is loading, it did not answer in time) says
    /// nothing about its gate. Only a page that was read without a gate has cleared.
    @Test func aGateThatCannotBeReadHasNotCleared() throws {
        func status(_ gate: GateInfo?, checked: Bool?) -> ControlStatusResult {
            ControlStatusResult(
                session: .default, state: .humanControl(owner: TUIFixtures.owner, preTakeoverURL: ""),
                heldBy: TUIFixtures.owner, liveGate: gate, liveGateChecked: checked)
        }
        let gate = GateInfo(kind: .captcha, marker: "frame:slider", tab: .first)
        let gateBanner = "HUMAN CONTROL (captcha gate: frame:slider) · p pixel · h hands back"
        let cleared = "AUTH CLEARED · press h to hand back to agent"

        var state = TUIFixtures.state(.pixel)
        state.apply(control: status(gate, checked: true))
        state.apply(control: status(nil, checked: false))
        #expect(!state.lease.gateCleared && state.lease.liveGate == gate)
        #expect(state.banner?.text == gateBanner)
        state.apply(control: status(nil, checked: true))
        #expect(state.lease.gateCleared && state.lease.liveGate == nil)
        #expect(state.banner?.text == cleared)
        // What cleared stays cleared while the page cannot be read.
        state.apply(control: status(nil, checked: false))
        #expect(state.lease.gateCleared && state.banner?.text == cleared)

        // Right after the takeover of a gate: an unread page keeps the gate in mind, and the first page
        // that is read without one clears it.
        var taken = TUIFixtures.state(.gate)
        #expect(taken.lease.gate?.kind == .captcha)
        taken.apply(control: status(nil, checked: false))
        #expect(!taken.lease.gateCleared && taken.lease.gate?.kind == .captcha)
        #expect(taken.banner?.text == "HUMAN CONTROL: you drive this session · h hands back")
        taken.apply(control: status(nil, checked: true))
        #expect(taken.lease.gateCleared && taken.banner?.text == cleared)

        // A daemon that does not report the field is read as before, and the field is absent on the wire.
        var legacy = TUIFixtures.state(.gate)
        legacy.apply(control: status(nil, checked: nil))
        #expect(legacy.lease.gateCleared)
        #expect(try JSONValue(encoding: status(nil, checked: nil))["liveGateChecked"] == nil)
        let wire = try JSONValue(encoding: status(nil, checked: false))
        #expect(wire["liveGateChecked"] == false)
        #expect(try wire.decode(ControlStatusResult.self) == status(nil, checked: false))
    }

    @Test func jsDialogBannerQuickKeysAndPromptWork() {
        var state = TUIFixtures.state(.pixel)
        let confirm = PendingDialog(kind: .confirm, message: "Continue sign-in?", url: "https://shop.example")
        var opened = TUIFixtures.event(.dialogOpened, seq: 9)
        opened.dialog = confirm
        _ = state.apply(event: opened)
        #expect(state.banner?.text == "DIALOG confirm: \"Continue sign-in?\" · y accept · n dismiss")
        #expect(state.handle(Self.key(.character("n"))) == .handled([.dialogDismiss]))
        #expect(state.handle(Self.key(.character("y"))) == .handled([.dialogAccept(text: nil)]))

        let prompt = PendingDialog(
            kind: .prompt, message: "Enter OTP", defaultPrompt: "0000", url: "https://shop.example")
        state.apply(dialog: prompt)
        #expect(state.handle(Self.key(.character("y"))) == .handled())
        #expect(state.prompt == .dialog(prompt) && state.promptText == "0000")
        state.promptText = "7331"
        #expect(state.submitPrompt() == [.dialogAccept(text: Redacted("7331"))])
        #expect(state.status == "accepting dialog [redacted]")

        _ = state.apply(event: TUIFixtures.event(.dialogClosed, seq: 10))
        #expect(state.openDialog == nil && state.banner?.text == "HUMAN CONTROL: you drive this session · h hands back")
        #expect(TUICommandLine.parse("dialog accept ok", rows: []) == .intent(.dialogAccept(text: Redacted("ok"))))
        #expect(TUICommandLine.parse("dialog dismiss", rows: []) == .intent(.dialogDismiss))
    }
}
