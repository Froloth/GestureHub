import AppKit
@testable import MacControl
import Testing

/// How a call looks for a command in the menus, what it does with an unclear answer, and when it stops.
@Suite(.serialized) @MainActor
struct MenuLookTests {
    typealias Run = MacEffectTests
    private static let copy = BehindTests.press("cmd+c")
    private static let selectAll = BehindTests.press("cmd+a")
    private static let read = MacAnswer.Earlier(tool: "get_app_state", arguments: #"{"app":"Example"}"#)
    private static let again = #","foreground":true,"receipt":"$receipt","expected":"a copy","observed":"it was off""#

    private static func presses(_ answer: Run.Answer) -> Bool {
        answer.effects.contains { $0.contains("performs Press") }
    }
    private static func reason(_ answer: Run.Answer) -> String? {
        (answer.info["recovery"] as? [String: Any])?["reason"] as? String
    }

    // MARK: cmd+a through accessibility

    /// The app took the selection or did not answer in time, and no read shows it.
    @Test(arguments: [AXError.success, .cannotComplete], [false, true])
    func selectionWithoutProofStops(_ result: AXError, _ isPage: Bool) throws {
        let actions = Self.selectAll + #",{"type":"type_text","text":"new"}"#
        for action in [Self.selectAll, actions] {
            let answer = try Run.run("act", Run.act(action), on: .new) { mac, _, desktop in
                mac.addCommand("Select All", "A", isOff: true)
                if isPage { mac.focusPage(isSettable: true) }
                let set = desktop.set
                desktop.set = { $1 == kAXSelectedTextRangeAttribute ? result : set($0, $1, $2) }
            }
            #expect(answer.isError && answer.effect == "sent" && Self.reason(answer) == "partial_execution")
            #expect(answer.info["receipt"] == nil && answer.info["failedStep"] as? Int == 1)
            #expect(BehindTests.keys(answer).isEmpty && !answer.text.contains("nothing was sent"), "\(answer.effects)")
        }
    }

    /// Nothing was changed, so the call goes on as if it had not tried.
    @Test func refusedSelectionIsNoAttempt() throws {
        for isOff in [false, true] {
            let answer = try Run.run("act", Run.act(Self.selectAll), on: .new) { mac, _, desktop in
                mac.addCommand("Select All", "A", isOff: isOff)
                let set = desktop.set
                desktop.set = { $1 == kAXSelectedTextRangeAttribute ? .attributeUnsupported : set($0, $1, $2) }
            }
            #expect(answer.isError == isOff && answer.effect == (isOff ? "refused" : "sent"))
            #expect(answer.info["receipt"] != nil && BehindTests.keys(answer).count == (isOff ? 0 : 2))
        }
    }

    /// The old list looks once, as before, and sends the key when it does not see the selection.
    @Test func oldListLooksOnce() throws {
        let answer = try Run.run("act", Run.act(Self.selectAll)) { mac, _, desktop in
            let set = desktop.set
            desktop.set = { node, name, value in
                guard name == kAXSelectedTextRangeAttribute else { return set(node, name, value) }
                mac.after(0.1) { _ = set(node, name, value) }
                return .success
            }
        }
        #expect(answer.text.contains("press_key cmd+a\n") && BehindTests.keys(answer).count == 2)
    }

    // MARK: The second try

    private enum Change: CaseIterable { case nothing, field, secret, item }

    /// The way to the front can move the focus or build the menu anew. The press would act on something else then.
    @Test(arguments: Change.allCases) private func pressNeedsTheSameTarget(_ change: Change) throws {
        let first = MacAnswer.Earlier(tool: "act", arguments: Run.act(BehindTests.menu))
        let call = MacAnswer(id: "test", tool: "act", arguments: Run.act(BehindTests.menu, more: Self.again),
                             before: [Self.read, first, Self.read])
        var command: FakeNode?
        let run = try MacRun(call, on: .new) { mac, _, _ in command = mac.addCommand("Copy", "C", isOff: true) }
        run.once("brings Example to the front") { mac in
            command?.values[kAXEnabledAttribute] = kCFBooleanTrue
            switch change {
            case .nothing: break
            case .field: mac.moveFocus(to: "X")
            case .secret: mac.moveFocus(to: "Password")
            case .item:
                if let command { command.parent?.remove(command) }
                mac.addCommand("Copy", "C")
            }
        }
        let answer = try Run.answer(of: run)
        let isSame = change == .nothing
        #expect(answer.isError != isSame && Self.presses(answer) == isSame, "\(answer.text)")
        if change == .secret { #expect(Self.reason(answer) == "authentication_required") }
        if [.field, .item].contains(change) { #expect(answer.text.contains("not the one of the background attempt")) }
    }

    /// Between the two calls the focus went to another field of the same window.
    @Test func secondTryNeedsTheSameField() throws {
        let first = MacAnswer.Earlier(tool: "act", arguments: Run.act(BehindTests.menu))
        let answer = try Run.run("act", Run.act(BehindTests.menu, more: Self.again), on: .new,
                                 before: [Self.read, first, Self.read]) { mac, _, desktop in
            mac.addCommand("Copy", "C", isOff: true)
            // Only an act in the background watches the front, and it ends the watch when it is done.
            let watch = desktop.watchFront
            desktop.watchFront = { report in
                let end = watch(report)
                return {
                    end()
                    mac.moveFocus(to: "X")
                }
            }
        }
        #expect(answer.isError && answer.text.contains("differs from the background attempt"))
        #expect(!answer.effects.contains { $0.contains("to the front") } && !Self.presses(answer))
    }

    // MARK: The end of a look

    /// Counts the questions about the shortcuts of items, and lets each take this long.
    private static func slow(_ mac: FakeMac, _ desktop: inout MacDesktop, items: Int, seconds: Double,
                             asked: @escaping () -> Void) {
        for index in 0..<items { mac.addCommand("Item \(index)", "K", modifiers: 8) }
        let answerOf = desktop.copy, rest = desktop.rest
        desktop.copy = { node, name in
            if name as String == kAXMenuItemCmdCharAttribute {
                asked()
                rest(useconds_t(seconds * 1_000_000))
            }
            return answerOf(node, name)
        }
    }

    /// The app has very many items, or answers late. The key goes out, and the answer says what is not known.
    @Test(arguments: [(3500, 0.0, 3000), (200, 0.1, 31)])
    func lookHasAnEnd(_ items: Int, _ seconds: Double, _ most: Int) throws {
        var count = 0
        let answer = try Run.run("act", Run.act(Self.copy), on: .new) { mac, _, desktop in
            mac.addCommand("Copy", "C", isOff: true)
            Self.slow(mac, &desktop, items: items, seconds: seconds) { count += 1 }
        }
        #expect(count <= most && !answer.isError && BehindTests.keys(answer).count == 2, "\(count)")
        #expect(answer.text.contains("it is not clear whether it can act behind another app"))
    }

    @Test func cancelEndsTheLook() throws {
        var count = 0, cancel = {}
        let call = MacAnswer(id: "test", tool: "act", arguments: Run.act(Self.copy))
        let run = try MacRun(call, on: .new) { mac, _, desktop in
            Self.slow(mac, &desktop, items: 100, seconds: 0) {
                count += 1
                if count == 5 { cancel() }
            }
        }
        cancel = { run.cancel() }
        let answer = try Run.answer(of: run)
        #expect(count == 5 && Self.reason(answer) == "cancelled" && BehindTests.keys(answer).isEmpty)
        // Nobody waits for the window that such an answer had.
        #expect(answer.text.contains("Inspect state before repeating any actions.") && !answer.text.contains("Save"))
    }

    /// While the item is still off in front, the person releases the focus or the call is cancelled.
    @Test(arguments: [false, true]) func waitForTheItemEnds(_ isRelease: Bool) throws {
        let text = Run.act(BehindTests.menu, more: Run.begin)
        var command: FakeNode?
        let run = try MacRun(MacAnswer(id: "test", tool: "act", arguments: text), on: .new) { mac, _, desktop in
            desktop.modes?["input"] = "foreground"
            command = mac.addCommand("Copy", "C", isOff: true)
        }
        run.once("brings Example to the front") { mac in
            mac.after(0.6) {
                command?.values[kAXEnabledAttribute] = kCFBooleanTrue
                if isRelease { mac.held?.requestRelease() } else { run.cancel() }
            }
        }
        let answer = try Run.answer(of: run)
        #expect(answer.isError && !Self.presses(answer) && Self.reason(answer) == "cancelled", "\(answer.text)")
        if isRelease { #expect(answer.text.contains("the person released the focus")) }
    }

    // MARK: Unclear answers

    private enum Doubt: CaseIterable { case laterItem, silentItem, deepPage, silentPage }

    /// The first item with the shortcut is off, but something else can still take the key.
    @Test(arguments: Doubt.allCases) private func doubtSendsTheKey(_ doubt: Doubt) throws {
        let answer = try Run.run("act", Run.act(Self.copy), on: .new) { mac, _, _ in
            let first = mac.addCommand("Copy", "C", isOff: true)
            switch doubt {
            case .laterItem: mac.addCommand("Copy Link", "C")
            case .silentItem: first?.values[kAXEnabledAttribute] = nil
            case .deepPage: mac.hidePage(isSilent: false)
            case .silentPage: mac.hidePage(isSilent: true)
            }
        }
        #expect(!answer.isError && answer.effect == "sent" && BehindTests.keys(answer).count == 2, "\(answer.text)")
        if doubt == .laterItem { #expect(answer.text.contains("Edit > Copy Link has this shortcut, but it is not")) }
    }

    @Test func twoItemsThatAreOffAreRefused() throws {
        let answer = try Run.run("act", Run.act(Self.copy), on: .new) { mac, _, _ in
            for title in ["Copy", "Copy Link"] { mac.addCommand(title, "C", isOff: true) }
        }
        #expect(answer.isError && answer.effect == "refused" && BehindTests.keys(answer).isEmpty)
    }
}
