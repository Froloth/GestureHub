import AppKit
import HubInput
@testable import MacControl
import Testing

/// A foreground action that opens or closes a window of its own app, on the fake Mac.
@Suite(.serialized) @MainActor
struct MacWindowTests {
    typealias Answer = MacEffectTests.Answer

    static let new = #"{"type":"menu","path":["File","New"]}"#
    static let letter = #"{"type":"type_text","text":"a"}"#
    static let pressed = #"performs Press on AXMenuItem "New""#
    static let begin = MacEffectTests.begin
    static let editor = "brings Editor to the front"
    static let person = "Stopped: user pressed a key."

    /// `work` happens right after the effect with these words.
    func act(_ actions: String, more: String = "", app: String = "Example", on list: CallerList = .new,
             hasTap: Bool = true, at words: String = Self.pressed,
             change: (FakeMac, inout MacDesktop) -> Void = { _, _ in },
             _ work: @escaping (FakeMac) -> Void = { _ in }) throws -> Answer {
        KeyboardLayoutCache.shared.refresh()
        let call = MacAnswer(id: "test", tool: "act", arguments: MacEffectTests.act(actions, more: more, app: app))
        let run = try MacRun(call, on: list) { mac, _, desktop in
            mac.hasTap = hasTap
            desktop.modes?["input"] = "foreground"
            change(mac, &desktop)
        }
        run.once(words, work)
        return try MacEffectTests.answer(of: run)
    }

    func reason(_ answer: Answer) -> String? { answer.info.dict("recovery")?.str("reason") }

    func key(_ mac: FakeMac) { mac.held?.personActed(.userTakeover(Self.person)) }

    @Test func aWindowAfterTheLastActionIsASuccess() throws {
        let answer = try act(Self.new) { $0.openWindow("Untitled") }
        #expect(!answer.isError && answer.effect == "sent" && answer.info.int("completed") == 1, "\(answer.text)")
        #expect(answer.text.contains(#"The front window of Example is now "Untitled". Read it with get_app_state"#))
        #expect(answer.effects.last == Self.editor && !answer.text.contains("not restored"), "\(answer.effects)")
        let old = try act(Self.new, on: .old) { $0.openWindow("Untitled") }
        #expect(old.isError && reason(old) == "cancelled" && !old.effects.contains(Self.editor))
    }

    @Test func aWindowThatClosesIsASuccess() throws {
        let answer = try act(Self.new) { $0.closeWindow() }
        #expect(!answer.isError && answer.text.contains(#"The front window of Example is now "Details"."#))
        #expect(answer.effects.last == Self.editor)
    }

    /// The window is there before the key is up. The app has the press, so it gets the lift, and nothing after it.
    @Test func aWindowBetweenPressAndLift() throws {
        let down = "foreground key down"
        let single = try act(#"{"type":"press_key","key":"cmd+n"}"#, at: down) { $0.openWindow("Untitled") }
        #expect(!single.isError && single.info.int("completed") == 1, "\(single.text)")
        #expect(single.effects.filter { $0.contains("foreground key up") }.count == 1)
        let text = try act(#"{"type":"type_text","text":"ab"}"#, at: down) { $0.openWindow("Untitled") }
        #expect(text.isError && reason(text) == "target_changed" && text.info.int("completed") == 0)
        #expect(text.effects.filter { $0.contains(down) }.count == 1, "\(text.effects)")
    }

    @Test func aWindowBeforeTheLastActionStopsTheBatch() throws {
        let answer = try act(Self.new + "," + Self.letter + "," + Self.letter) { $0.openWindow("Untitled") }
        #expect(answer.isError && reason(answer) == "target_changed" && answer.effect == "partial", "\(answer.info)")
        #expect(answer.info.int("completed") == 1 && answer.info.int("failedStep") == 2)
        #expect(answer.info.int("skipped") == 1 && !answer.effects.contains { $0.contains("key down") })
        #expect(answer.text.contains(#"The front window of Example is now "Untitled""#))
        #expect(!["user", "person", "took over"].contains { answer.text.contains($0) }, "\(answer.text)")
        #expect(answer.effects.last == Self.editor)
    }

    @Test func aChainEndsWithTheWindow() throws {
        for (actions, isError) in [(Self.new, false), (Self.new + "," + Self.letter, true)] {
            let answer = try act(actions, more: Self.begin) { $0.openWindow("Untitled") }
            #expect(answer.isError == isError && answer.info["chain"] == nil)
            #expect(answer.text.contains("The foreground chain ended."), "\(answer.text)")
            #expect(answer.effects.last == Self.editor)
        }
    }

    /// The key of the person can be known later than the window that it seems to explain.
    @Test func thePersonWins() throws {
        for late in [0.1, 0.5] {
            for actions in [Self.new, Self.new + "," + Self.letter] {
                let answer = try act(actions) { mac in
                    mac.openWindow("Untitled")
                    mac.after(late) { key(mac) }
                }
                #expect(answer.isError && reason(answer) == "cancelled", "\(late) \(answer.info)")
                #expect(answer.text.contains(Self.person) && !answer.effects.contains(Self.editor))
            }
        }
    }

    @Test func inDoubtItStaysAStop() throws {
        let another = try act(Self.new) { mac in
            mac.openWindow("Untitled")
            mac.after(0.5) { mac.comes("com.apple.Safari", byPerson: true) }
        }
        #expect(another.isError && reason(another) == "cancelled")
        // Without the permission nobody sees whether it was the person.
        let blind = try act(Self.new, hasTap: false) { $0.openWindow("Untitled") }
        #expect(blind.isError && reason(blind) == "cancelled")
        for rest in [FakeMac.Rest.unread, .unfocused] {
            for actions in [Self.new, Self.new + "," + Self.letter] {
                let silent = try act(actions) { $0.leaveWindows(rest) }
                #expect(silent.isError && reason(silent) == "cancelled", "\(rest) \(silent.info)")
                #expect(!silent.effects.contains(Self.editor))
            }
        }
    }

    @Test func aSheetIsPartOfTheTarget() throws {
        let answer = try act(Self.new + "," + Self.letter, more: Self.begin) { $0.openSheet() }
        #expect(!answer.isError && answer.info.int("completed") == 2 && answer.info["chain"] != nil, "\(answer.text)")
        #expect(!answer.text.contains("The front window of"))
    }
}
