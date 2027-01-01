import AppKit
@testable import HubApproval
@testable import MacControl
import Testing

/// The real panels of the approvals. Nothing is shown here.
@MainActor
struct ApprovalPanelTests {
    /// Notes what a panel does to come on the screen, and does nothing of it.
    private final class Spy: ApprovalPanel {
        var calls: [String] = []
        override func orderFrontRegardless() { calls.append("shown") }
        override func orderFront(_: Any?) { calls.append("orderFront") }
        override func makeKeyAndOrderFront(_: Any?) { calls.append("takes the keyboard") }
        override func makeKey() { calls.append("takes the keyboard") }
    }

    @MainActor private final class Desk {
        let panels = ApprovalPanels()
        var shown: [ApprovalPanel] = [], announced: [ApprovalPanel] = []
        var replies: [PanelAnswer] = []
        var isVisible = true
        var uncovered = 0

        init() {
            panels.uncover = { [weak self] _ in self?.uncovered += 1 }
            panels.isShown = { [weak self] _ in self?.isVisible == true }
            panels.show = { [weak self] in self?.shown.append($0) }
            panels.announce = { [weak self] in self?.announced.append($0) }
        }

        func ask() -> UUID {
            let id = UUID()
            panels.enqueue(id: id, question: ApprovalPanelTests.question(), isCancelled: { false },
                           reply: { [weak self] in self?.replies.append($0) })
            return id
        }
    }

    /// The path of the list can be long and has no spaces.
    private static func question(app: String = "Example", client: String = "Codex") -> ApprovalQuestion {
        approvalQuestion(name: app, bundleID: nil, client: client)
    }

    init() throws { try MacConfigurationSlot.process.install(hostedConfiguration(AreaTests.areaURL)) }

    /// Measured over a full-screen app: only this kind of panel shows there and gets the click.
    @Test func thePersonKeepsTheAppAndTheKeyboard() {
        let panel = Spy(Self.question())
        panel.appear()
        #expect(panel.calls == ["shown"])
        #expect(panel.styleMask == [.titled, .nonactivatingPanel] && panel.level == .floating)
        #expect(panel.collectionBehavior == [.canJoinAllSpaces, .fullScreenAuxiliary])
        #expect(!panel.hidesOnDeactivate && panel.canBecomeKey && !panel.canBecomeMain && panel.worksWhenModal)
        #expect(panel.identifier?.rawValue == "GestureHub.MacApproval")
    }

    private static let screen = NSRect(x: 0, y: 0, width: 1920, height: 1050)
    private static let panel = NSRect(x: 810, y: 523, width: 300, height: 367)
    private static let sudo = NSRect(x: 750, y: 520, width: 420, height: 372)

    private func place(_ others: [NSRect], in area: NSRect = Self.screen, pointer: NSPoint = .zero, isShown: Bool = true) -> NSRect? {
        ApprovalPanel.place(for: Self.panel, beside: others, in: area, pointer: pointer, isShown: isShown).map { NSRect(origin: $0, size: Self.panel.size) }
    }

    /// Measured on a screen of 1920 x 1080: RemoteSudo came half a second later and lay over the whole panel.
    @Test func aPanelStepsAsideFromAnother() throws {
        let screen = Self.screen, sudo = Self.sudo
        #expect(sudo.contains(Self.panel))
        let new = try #require(place([sudo]))
        #expect(screen.contains(new) && !new.intersects(sudo))
        // Nothing lies over it, or there is no room: it stays.
        #expect(place([]) == nil && place([NSRect(x: 0, y: 0, width: 100, height: 100)]) == nil && place([sudo], in: sudo) == nil)
        // The free place is not under a third panel, and a transparent window over the whole screen hides nothing.
        let third = try #require(place([sudo, new, screen]))
        #expect(!third.intersects(sudo) && !third.intersects(new) && screen.contains(third))
        // Only a corner is free.
        let corner = [NSRect(x: 500, y: 600, width: 100, height: 100), NSRect(x: 1200, y: 600, width: 100, height: 100), NSRect(x: 900, y: 200, width: 100, height: 100)]
        let free = try #require(place([sudo] + corner))
        #expect(screen.contains(free) && !([sudo] + corner).contains { $0.intersects(free) })
    }

    /// A click must never get another answer because the panel moved.
    @Test func thePanelDoesNotMoveUnderThePointer() throws {
        // The pointer is on a button, and the other window lies over the edge only.
        let edge = NSRect(x: 750, y: 500, width: 420, height: 60)
        #expect(place([edge]) != nil && place([edge], pointer: NSPoint(x: 900, y: 700)) == nil)
        // A panel that is not on the screen yet does not appear there.
        let first = try #require(place([edge], pointer: NSPoint(x: 900, y: 700), isShown: false))
        #expect(!first.contains(NSPoint(x: 900, y: 700)) && !first.intersects(edge))
        // The next question after a click on Allow, also when nothing lies over it.
        let second = try #require(place([], pointer: NSPoint(x: 900, y: 700), isShown: false))
        #expect(!second.contains(NSPoint(x: 900, y: 700)) && Self.screen.contains(second))
        #expect(place([], pointer: NSPoint(x: 900, y: 700)) == nil && place([], isShown: false) == nil)
        // On the cover it belongs to the other window, and the panel does not come under it.
        let covered = try #require(place([Self.sudo], pointer: NSPoint(x: 900, y: 700)))
        let there = NSPoint(x: covered.midX, y: covered.midY), other = try #require(place([Self.sudo], pointer: there))
        #expect(!other.contains(there) && !other.intersects(Self.sudo))
        // The only free side has the pointer: there is room below it.
        let small = NSRect(x: 0, y: 0, width: 1024, height: 768), cover = NSRect(x: 280, y: 295, width: 420, height: 372), pointer = NSPoint(x: 850, y: 500)
        let low = try #require(ApprovalPanel.place(for: NSRect(x: 362, y: 300, width: 300, height: 367), beside: [cover], in: small, pointer: pointer, isShown: true))
        let new = NSRect(origin: low, size: Self.panel.size)
        #expect(small.contains(new) && !new.contains(pointer) && !new.intersects(cover))
        // A small screen has room only at its edge.
        let wide = NSRect(x: 302, y: 295, width: 420, height: 372), tight = NSRect(x: 0, y: 0, width: 1024, height: 738)
        #expect(ApprovalPanel.place(for: NSRect(x: 362, y: 300, width: 300, height: 367), beside: [wide], in: tight, pointer: NSPoint(x: 512, y: 400), isShown: true) != nil)
        // The free place is only ten points wider than the panel.
        let short = NSRect(x: 0, y: 0, width: 1280, height: 690), tools = NSRect(x: 0, y: 240, width: 120, height: 200)
        let narrow = try #require(ApprovalPanel.place(for: NSRect(x: 490, y: 250, width: 300, height: 367), beside: [NSRect(x: 430, y: 245, width: 420, height: 372), tools], in: short, pointer: NSPoint(x: 1050, y: 345), isShown: true))
        #expect((120...130).contains(narrow.x))
    }

    /// On the screen, because AppKit drops the clicks for a window that is not there, and nobody sees it.
    private final class Clear: ApprovalPanel {
        override func orderFrontRegardless() {
            alphaValue = 0
            super.orderFrontRegardless()
        }
    }

    /// Where no place is free, the next question appears under the pointer.
    @Test func aDoubleClickAnswersOneQuestion() throws {
        let panel = Clear(Self.question()), button = panel.buttons[2]
        var answers: [Int] = []
        panel.answer = { answers.append($0) }
        panel.appear()
        defer { panel.orderOut(nil) }
        // A key and VoiceOver press the button at once. `performClick` on a panel that is on the screen stops the main
        // loop, and the whole test run ends there without a failure.
        button.sendAction(button.action, to: button.target)
        #expect(answers == [2])
        let point = button.convert(NSPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil)
        // The release can come later than the double-click time.
        for (press, release, count) in [(0.1, 0.2, 1), (0.7, 1.1, 1), (1.1, 1.3, 2)] {
            for (type, time) in [(NSEvent.EventType.leftMouseDown, press), (.leftMouseUp, release)] {
                try panel.sendEvent(#require(NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [], timestamp: panel.appeared + time * NSEvent.doubleClickInterval,
                    windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
                )))
            }
            #expect(answers.count == count)
        }
    }

    /// The other panel can come at any time while the question waits.
    @Test func thePanelsLookForACover() {
        let desk = Desk()
        desk.panels.check()
        #expect(desk.uncovered == 0)
        _ = desk.ask()
        for _ in 0..<3 { desk.panels.check() }
        #expect(desk.uncovered == 3 && desk.shown.count == 1)
        desk.isVisible = false
        desk.panels.check()
        #expect(desk.uncovered == 3)
    }

    /// The person can hide GestureHub. What it shows to the person must stay.
    @Test func aHiddenAppKeepsItsPanels() {
        let guide = AccessibilityGuide(.accessibility, app: AreaTests.areaURL, iconApp: AreaTests.areaURL)
        let panels = [ApprovalPanel(Self.question()), TutorPaneWindow(), TutorSpotlightWindow(), guide.panel]
        #expect(panels.allSatisfy { !$0.canHide && !$0.isVisible })
    }

    @Test func theButtonsAnswer() {
        let desk = Desk()
        for index in 0..<3 {
            _ = desk.ask()
            #expect(desk.shown.last?.buttons.map(\.title) == ["Allow", "Don’t Allow", "Always Allow"])
            desk.shown.last?.buttons[index].performClick(nil)
        }
        #expect(desk.replies == [.button(0), .button(1), .button(2)] && desk.shown.count == 3)
    }

    /// As in the alert before. A person who clicks the first button by habit must not allow by it.
    @Test func theRefusalStandsFirst() throws {
        let panel = ApprovalPanel(Self.question())
        let stack = try #require(panel.contentView as? NSStackView)
        let titles = stack.arrangedSubviews.compactMap { ($0 as? NSButton)?.title }
        #expect(titles == ["Don’t Allow", "Allow", "Always Allow"])
    }

    /// Return and Escape refuse. No other key answers, so typing can never allow.
    @Test func theKeysRefuse() throws {
        let desk = Desk()
        for refusal in [(UInt16(36), "\r"), (53, "\u{1B}")] {
            desk.replies = []
            _ = desk.ask()
            let panel = try #require(desk.shown.last)
            // As the window does when it comes on the screen.
            panel.makeFirstResponder(panel.initialFirstResponder)
            for (code, text) in [(UInt16(0), "a"), refusal] {
                #expect(desk.replies.isEmpty)
                let event = try #require(NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber,
                    context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code
                ))
                if !panel.performKeyEquivalent(with: event) { panel.sendEvent(event) }
            }
            #expect(desk.replies == [.button(1)], "key \(refusal.0)")
        }
        let handoff = ApprovalPanel(ApprovalQuestion(title: "", text: "", buttons: ["No", "Yes"], refusal: 0))
        #expect(handoff.buttons.map(\.keyEquivalent) == ["\r", ""])
    }

    @Test func voiceOverKnowsThePanel() {
        let desk = Desk()
        _ = desk.ask()
        _ = desk.ask()
        #expect(desk.announced.count == 1 && desk.announced.first === desk.shown.first)
        let panel = desk.announced[0]
        #expect(panel.accessibilityTitle() == panel.title && panel.title.contains("“Example”"))
        #expect(panel.buttons.map { $0.accessibilityTitle() } == panel.buttons.map(\.title))
        #expect(panel.announcement == panel.labels.map(\.stringValue).joined(separator: " "))
        #expect(panel.announcement.contains("“Codex”"))
    }

    nonisolated private static let names = [
        ("Example", "Codex"), (String(repeating: "Long Name ", count: 12), String(repeating: "W", count: 80)),
        (String(repeating: "W", count: 120), String(repeating: "이름 ", count: 26) + "끝.")
    ]

    @Test(arguments: names) func nothingIsCut(app: String, client: String) throws {
        let panel = ApprovalPanel(Self.question(app: app, client: client))
        let content = try #require(panel.contentView)
        content.layoutSubtreeIfNeeded()
        let texts = panel.labels.map(\.stringValue)
        #expect(texts[0].contains(app) && texts[1].contains(client))
        for label in panel.labels {
            let room = NSRect(x: 0, y: 0, width: label.bounds.width, height: .greatestFiniteMagnitude)
            let needed = try #require(label.cell?.cellSize(forBounds: room))
            #expect(needed.height <= label.bounds.height + 0.5 && label.maximumNumberOfLines == 0)
        }
        for view in panel.labels + panel.buttons {
            let frame = view.convert(view.bounds, to: content)
            #expect(content.bounds.contains(frame), "\(frame) in \(content.bounds)")
            #expect(view.alignmentRect(forFrame: view.frame).width == 260)
        }
    }

    /// Set the folder to look at the panels. They are drawn into files, not on the screen.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["GH_PANEL_PICTURES"] != nil))
    func pictures() throws {
        let folder = URL(filePath: ProcessInfo.processInfo.environment["GH_PANEL_PICTURES"] ?? "")
        for (index, name) in Self.names.enumerated() {
            for look in [NSAppearance.Name.aqua, .darkAqua] {
                let panel = ApprovalPanel(Self.question(app: name.0, client: name.1))
                panel.appearance = NSAppearance(named: look)
                let view = try #require(panel.contentView?.superview)
                view.layoutSubtreeIfNeeded()
                let picture = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: picture)
                let file = folder.appending(path: "panel-\(index)-\(look == .aqua ? "light" : "dark").png")
                try picture.representation(using: .png, properties: [:])?.write(to: file)
            }
        }
    }

    // MARK: The queue

    @Test func oneAfterTheOther() {
        let desk = Desk()
        let ids = (0..<4).map { _ in desk.ask() }
        #expect(desk.shown.count == 1)
        desk.panels.cancel(ids[1])
        #expect(desk.shown.count == 1 && desk.replies == [.cancelled])
        desk.shown[0].buttons[0].performClick(nil)
        // An answer counts once.
        desk.shown[0].buttons[2].performClick(nil)
        #expect(desk.shown.count == 2 && desk.replies == [.cancelled, .button(0)])
        desk.panels.cancel(ids[2])
        desk.shown.last?.buttons[1].performClick(nil)
        #expect(desk.shown.count == 3 && desk.replies == [.cancelled, .button(0), .cancelled, .button(1)])
    }

    /// Another Space or a window that macOS took away: the panel comes back to the person.
    @Test func aLostPanelComesBack() {
        let desk = Desk()
        _ = desk.ask()
        for round in 1...3 {
            desk.isVisible = false
            // Each time it may be away for as many looks as at the first time.
            for _ in 0..<ApprovalPanels.looks { desk.panels.check() }
            #expect(desk.shown.count == 1 + round * ApprovalPanels.looks && desk.replies.isEmpty)
            desk.isVisible = true
            desk.panels.check()
        }
        #expect(desk.announced.count == 1)
        desk.shown.last?.buttons[0].performClick(nil)
        #expect(desk.replies == [.button(0)])
    }

    @Test func aPanelThatStaysAwayEndsItsRequest() {
        let desk = Desk()
        _ = (desk.ask(), desk.ask())
        desk.isVisible = false
        for _ in 0...ApprovalPanels.looks { desk.panels.check() }
        #expect(desk.replies == [.notShown])
        // The next request starts anew.
        desk.isVisible = true
        desk.panels.check()
        desk.shown.last?.buttons[0].performClick(nil)
        #expect(desk.replies == [.notShown, .button(0)])
    }

    /// Nobody calls `check` here: the panels look for themselves, and only while a request waits.
    @Test func thePanelsLook() async throws {
        let desk = Desk()
        desk.panels.interval = 0.01
        desk.isVisible = false
        _ = desk.ask()
        for _ in 0..<500 where desk.replies.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        #expect(desk.replies == [.notShown])
        let count = desk.shown.count
        try await Task.sleep(for: .milliseconds(100))
        #expect(desk.shown.count == count)
    }

    @Test func aRemoteAnswerStillCounts() throws {
        let unseen: (ApprovalCancellation) -> AppApprovalDecision = { _ in .notShown }
        for remote in [AppApprovalDecision.remoteDenied, nil] {
            let ask: (ApprovalCancellation) -> AppApprovalDecision? = { cancellation in
                Thread.sleep(forTimeInterval: 0.05)
                return cancellation.isCancelled ? .decline : remote
            }
            let decision = try raceAppApproval(local: unseen, remote: ask) { false }
            #expect(decision == remote ?? .notShown)
        }
    }

    @Test func theAnswerNamesTheReason() throws {
        let error = #expect(throws: ToolError.self) {
            try approve("Example", bundleID: "org.example", call: MacCall(AgentSession())) { _ in .notShown }
        }
        #expect(error?.message.contains("could not keep its question about “Example” on the screen") == true)
        #expect(error?.reason == .approvalTimeout)
    }
}
