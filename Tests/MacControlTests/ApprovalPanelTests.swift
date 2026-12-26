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

        init() {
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

    /// The person can hide GestureHub. What it shows to the person must stay.
    @Test func aHiddenAppKeepsItsPanels() {
        let guide = AccessibilityGuide(.accessibility, app: AreaTests.areaURL, iconApp: AreaTests.areaURL)
        let panels = [ApprovalPanel(Self.question()), TutorPaneWindow(), TutorSpotlightWindow(), guide.panel]
        #expect(panels.allSatisfy { !$0.canHide })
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
