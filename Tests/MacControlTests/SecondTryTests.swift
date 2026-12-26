import AppKit
@testable import MacControl
import Testing

/// What a call does with its second try in front when the app moved something on the way, when an answer offers that
/// try, and how the way through a slow menu ends.
@Suite(.serialized) @MainActor
struct SecondTryTests {
    typealias Run = MacEffectTests
    private static let copy = BehindTests.press("cmd+c")
    private static let type = #"{"type":"type_text","text":"new"}"#
    private static let read = MacAnswer.Earlier(tool: "get_app_state", arguments: #"{"app":"Example"}"#)
    private static let again = #","foreground":true,"receipt":"$receipt","expected":"a copy","observed":"it was off""#

    private static func reason(_ answer: Run.Answer) -> String? {
        (answer.info["recovery"] as? [String: Any])?["reason"] as? String
    }
    private static func acts(_ answer: Run.Answer) -> Bool {
        answer.effects.contains { $0.contains("key") || $0.contains("performs Press") }
    }

    /// The same action in the background, a read, and then in front.
    private static func second(_ action: String, change: MacRun.Change = { _, _, _ in }) throws -> MacRun {
        let first = MacAnswer.Earlier(tool: "act", arguments: Run.act(action))
        let call = MacAnswer(id: "test", tool: "act", arguments: Run.act(action, more: again),
                             before: [read, first, read])
        return try MacRun(call, on: .new, change: change)
    }

    // MARK: The way to the front

    /// Activation moves the keyboard focus to another field of the same window. Nothing may go there.
    @Test(arguments: [copy, type, BehindTests.menu], [false, true])
    func inputNeedsTheSameField(_ action: String, _ isMoved: Bool) throws {
        var command: FakeNode?
        let run = try Self.second(action) { mac, _, _ in command = mac.addCommand("Copy", "C", isOff: true) }
        run.once("brings Example to the front") { mac in
            command?.values[kAXEnabledAttribute] = kCFBooleanTrue
            if isMoved { mac.moveFocus(to: "X") }
        }
        let answer = try Run.answer(of: run)
        #expect(answer.isError == isMoved && Self.acts(answer) != isMoved, "\(answer.text)")
        guard isMoved else { return }
        // The app came to the front, so the word stays partial. The reason says that the action itself was not done.
        #expect(answer.effect == "partial" && Self.reason(answer) == "target_changed")
        #expect(answer.text.contains("so nothing was sent") && !answer.text.contains("Never replay the batch"))
    }

    /// The app puts another window in front before the action has its turn.
    @Test func anotherWindowBeforeTheActionKeepsTheReason() throws {
        let run = try Self.second(Self.type) { mac, _, desktop in
            let watch = desktop.watch
            desktop.watch = { focus in
                let hasTap = watch?(focus) ?? false
                mac.openWindow("New")
                return hasTap
            }
        }
        let answer = try Run.answer(of: run)
        #expect(answer.isError && !Self.acts(answer) && answer.effect == "partial")
        #expect(Self.reason(answer) == "target_changed", "\(answer.text)")
    }

    // MARK: What a refusal offers

    @Test(arguments: [copy, BehindTests.menu]) func onlyAReceiptIsPromised(_ action: String) throws {
        func refusal(_ actions: String, _ change: @escaping (FakeMac, inout MacDesktop) -> Void) throws -> Run.Answer {
            let answer = try Run.run("act", Run.act(actions), on: .new) { mac, _, desktop in
                mac.addCommand("Copy", "C", isOff: true)
                change(mac, &desktop)
            }
            #expect(answer.isError && answer.effect == "refused" && !Self.acts(answer))
            #expect(answer.text.contains("so nothing was sent"))
            let isPromised = answer.text.contains("with foreground, the receipt, expected and observed")
            #expect(isPromised == (answer.info["receipt"] != nil), "\(answer.text)")
            #expect(isPromised == (Self.reason(answer) == "foreground_readback_required"))
            return answer
        }
        #expect(try refusal(action) { _, _ in }.info["receipt"] != nil)
        let batch = try refusal(action + "," + Self.type) { _, _ in }
        #expect(Self.reason(batch) == "invalid_call" && batch.text.contains("send this action alone"))
        let background = try refusal(action) { $1.modes?["input"] = "background" }
        #expect(Self.reason(background) == "unknown" && background.text.contains("allows only the background"))
        guard action == BehindTests.menu else { return }
        let bare = try refusal(action) { mac, _ in mac.leaveWindows(.nothing) }
        #expect(Self.reason(bare) == "stale_target" && bare.text.contains("this answer has no receipt"))
    }

    /// The app does not say what has the focus. That is no web page.
    @Test func unknownFocusIsNotCalledAPage() throws {
        let answer = try Run.run("act", Run.act(Self.copy), on: .new) { mac, _, _ in
            mac.addCommand("Copy", "C", isOff: true)
            mac.moveFocus(to: "Nothing with this name")
        }
        #expect(!answer.isError && Self.acts(answer))
        #expect(answer.text.contains("because it is not clear whether a web page has the keyboard focus"))
    }

    // MARK: The way through the menus

    private static let items = 50

    /// Calls `asked` with each question for the title of an item, and with whether the first act is over.
    private static func watchTitles(_ mac: FakeMac, _ desktop: inout MacDesktop,
                                    asked: @escaping (_ isAfterFirst: Bool) -> Void) {
        for index in 0..<items { mac.addCommand("Item \(index)", "K", modifiers: 8) }
        mac.addCommand("Copy", "C", isOff: true)
        var isAfterFirst = false
        let answerOf = desktop.copy, watch = desktop.watchFront
        desktop.copy = { node, name in
            if name as String == kAXTitleAttribute, mac.nodes[node]?.name.contains("Item \"Item") == true {
                asked(isAfterFirst)
            }
            return answerOf(node, name)
        }
        // Only an act in the background watches the front, and it ends the watch when it is done.
        desktop.watchFront = { report in
            let end = watch(report)
            return {
                end()
                isAfterFirst = true
            }
        }
    }

    /// The first try looks for its item before anything else, and an item that is missing makes it name all the others.
    @Test(arguments: [("Copy", 5), ("Nothing", items + 5)])
    func cancelEndsTheWayToTheItem(_ title: String, _ last: Int) throws {
        var count = 0, cancel = {}
        let action = "{\"type\":\"menu\",\"path\":[\"Edit\",\"\(title)\"]}"
        let call = MacAnswer(id: "test", tool: "act", arguments: Run.act(action))
        let run = try MacRun(call, on: .new) { mac, _, desktop in
            Self.watchTitles(mac, &desktop) { _ in
                count += 1
                if count == last { cancel() }
            }
        }
        cancel = { run.cancel() }
        let answer = try Run.answer(of: run)
        #expect(count == last && Self.reason(answer) == "cancelled" && !Self.acts(answer), "\(count) \(answer.text)")
    }

    /// The second try looks before the app comes to the front.
    @Test func cancelEndsTheLookBeforeTheFront() throws {
        var count = 0, cancel = {}
        let run = try Self.second(BehindTests.menu) { mac, _, desktop in
            Self.watchTitles(mac, &desktop) { isAfterFirst in
                guard isAfterFirst else { return }
                count += 1
                if count == 5 { cancel() }
            }
        }
        cancel = { run.cancel() }
        let answer = try Run.answer(of: run)
        #expect(count == 5 && Self.reason(answer) == "cancelled", "\(count) \(answer.text)")
        #expect(!answer.effects.contains { $0.contains("to the front") })
    }

    @Test func releaseEndsTheWayToTheItem() throws {
        var count = 0
        let text = Run.act(BehindTests.menu, more: Run.begin)
        let run = try MacRun(MacAnswer(id: "test", tool: "act", arguments: text), on: .new) { mac, _, desktop in
            desktop.modes?["input"] = "foreground"
            Self.watchTitles(mac, &desktop) { _ in
                count += 1
                if count == 5 { mac.held?.requestRelease() }
            }
        }
        let answer = try Run.answer(of: run)
        #expect(count == 5 && Self.reason(answer) == "cancelled" && !Self.acts(answer), "\(count) \(answer.text)")
        #expect(answer.text.contains("the person released the focus"))
    }

    /// The app answers the last question late, and by then its focus is elsewhere too.
    @Test func cancelCountsMoreThanAChangedTarget() throws {
        var count = 0, cancel = {}
        let action = Run.act(BehindTests.press("left"))
        let run = try MacRun(MacAnswer(id: "test", tool: "act", arguments: action), on: .new) { mac, _, desktop in
            let answerOf = desktop.copy, other = mac.nodes.values.first { $0.name == "AXButton \"Done\"" }
            desktop.copy = { node, name in
                guard name as String == kAXFocusedUIElementAttribute else { return answerOf(node, name) }
                count += 1
                // The first question is for the receipt.
                guard count > 1 else { return answerOf(node, name) }
                cancel()
                return other?.element
            }
        }
        cancel = { run.cancel() }
        let answer = try Run.answer(of: run)
        #expect(answer.isError && !Self.acts(answer) && Self.reason(answer) == "cancelled", "\(answer.text)")
    }
}
