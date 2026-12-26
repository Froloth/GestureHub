import AppKit
import HubInput
@testable import MacControl
import Testing

/// The last window that closes, and who may be the reason for a window: the app itself or the person.
extension MacWindowTests {
    /// The app says that it has no window: its list is there, and empty.
    @Test func theLastWindowThatClosesIsASuccess() throws {
        let line = "Example has no window now. Read it with get_app_state before the next action."
        let answer = try act(Self.new) { $0.leaveWindows(.nothing) }
        #expect(!answer.isError && answer.effect == "sent" && answer.text.contains(line), "\(answer.text)")
        #expect(answer.effects.last == Self.editor && !answer.text.contains("not restored"))
        let key = try act(#"{"type":"press_key","key":"cmd+w"}"#, at: "foreground key down") { mac in
            mac.leaveWindows(.nothing)
        }
        #expect(!key.isError && key.text.contains(line), "\(key.text)")
        #expect(key.effects.filter { $0.contains("foreground key up") }.count == 1)
        let chain = try act(Self.new, more: Self.begin) { $0.leaveWindows(.nothing) }
        #expect(!chain.isError && chain.info["chain"] == nil && chain.effects.last == Self.editor)
        #expect(chain.text.contains(line) && chain.text.contains("The foreground chain ended."), "\(chain.text)")
        let old = try act(Self.new, on: .old) { $0.leaveWindows(.nothing) }
        #expect(old.isError && reason(old) == "cancelled" && !old.effects.contains(Self.editor))
    }

    @Test func theLastWindowBeforeTheLastActionStopsTheBatch() throws {
        let place = #"{"type":"click","element":1,"count":2}"#
        for next in [Self.letter, place, #"{"type":"wait","seconds":0.1}"#] {
            let answer = try act(Self.new + "," + next) { $0.leaveWindows(.nothing) }
            #expect(answer.isError && reason(answer) == "target_changed", "\(answer.info)")
            #expect(answer.info.int("completed") == 1 && answer.info.int("failedStep") == 2)
            #expect(answer.text.contains("Example has no window now. The focus left the window"), "\(answer.text)")
            #expect(!answer.effects.contains { $0.contains("key down") || $0.contains("mouse") }, "\(answer.effects)")
            #expect(answer.effects.last == Self.editor)
        }
    }

    /// An app without a window can be there because of the person, or lose the front to another one.
    @Test func theLastWindowInDoubtIsAStop() throws {
        for actions in [Self.new, Self.new + "," + Self.letter] {
            let late = try act(actions) { mac in
                mac.leaveWindows(.nothing)
                mac.after(0.5) { key(mac) }
            }
            #expect(late.isError && reason(late) == "cancelled" && late.text.contains(Self.person))
            let another = try act(actions) { mac in
                mac.leaveWindows(.nothing)
                mac.comes("com.apple.Safari", byPerson: false)
            }
            #expect(another.isError && reason(another) == "cancelled", "\(another.info)")
            let blind = try act(actions, hasTap: false) { $0.leaveWindows(.nothing) }
            #expect(blind.isError && reason(blind) == "cancelled", "\(blind.info)")
        }
    }

    // MARK: Who it was

    /// The text of a key goes to the window that got the press, or nowhere. The lift after it has none.
    @Test func aLiftAfterTheMoveHasNoText() throws {
        for text in ["\u{6F22}", "\u{6F22}b"] {
            let answer = try act(#"{"type":"type_text","text":"\#(text)"}"#, at: "foreground key down") { mac in
                mac.openWindow("Untitled")
            }
            let keys = answer.effects.filter { $0.contains("foreground key") }
            #expect(keys == ["foreground key down \u{6F22}", "foreground key up a"])
            #expect(answer.isError == (text.count > 1) && reason(answer) == (text.count > 1 ? "target_changed" : nil))
        }
    }

    /// The app is asked for the name of its new window, first for the answer and then before the front goes back. The
    /// person presses a key meanwhile.
    @Test func aKeyWhileTheAppAnswersCounts() throws {
        for number in [1, 2] {
            for actions in [Self.new, Self.new + "," + Self.letter] {
                var asked = 0
                let change = { (mac: FakeMac, desktop: inout MacDesktop) in
                    let copy = desktop.copy
                    desktop.copy = { [weak mac] node, name in
                        let answer = copy(node, name)
                        if name as String == kAXTitleAttribute, answer as? String == "Untitled" {
                            asked += 1
                            if asked == number, let mac { key(mac) }
                        }
                        return answer
                    }
                }
                let answer = try act(actions, change: change) { $0.openWindow("Untitled") }
                #expect(asked >= number && answer.isError && reason(answer) == "cancelled", "\(number) \(answer.info)")
                #expect(answer.text.contains(Self.person) && !answer.text.contains("Read it with get_app_state"))
                #expect(!answer.effects.contains(Self.editor))
            }
        }
    }

    /// Nobody saw the person while macOS had the tap switched off.
    @Test func aGapOfTheTapIsAStop() throws {
        for actions in [Self.new, Self.new + "," + Self.letter] {
            for late in [nil, 0.1] {
                let answer = try act(actions) { mac in
                    if late == nil { mac.held?.tapWasOff() }
                    mac.openWindow("Untitled")
                    if let late { mac.after(late) { mac.held?.tapWasOff() } }
                }
                #expect(answer.isError && reason(answer) == "cancelled", "\(answer.info)")
                #expect(!answer.effects.contains(Self.editor))
            }
        }
        let quiet = try act(Self.new) { $0.held?.tapWasOff() }
        #expect(!quiet.isError && quiet.effects.last == Self.editor)
    }

    /// The way to a menu item takes time, and the app can open a window meanwhile.
    @Test func theTargetIsLookedAtBeforeAPress() throws {
        let press = #"{"type":"perform","element":1,"action":"Press"}"#
        for (action, name) in [(Self.new, kAXMenuBarAttribute), (press, "actions")] {
            for list in [CallerList.new, .old] {
                let answer = try act(action, on: list, change: { mac, desktop in
                    let copy = desktop.copy, actions = desktop.actions
                    var hasOpened = false
                    let open = { [weak mac] in
                        guard !hasOpened, mac?.held != nil else { return }
                        hasOpened = true
                        mac?.openWindow("Untitled")
                    }
                    desktop.copy = { node, asked in
                        if asked as String == name { open() }
                        return copy(node, asked)
                    }
                    desktop.actions = { node in
                        if name == "actions" { open() }
                        return actions(node)
                    }
                }, { _ in })
                #expect(answer.isError && reason(answer) == (list == .new ? "target_changed" : "cancelled"))
                #expect(answer.effects.contains { $0.hasPrefix("performs Press") } == (list == .old))
            }
        }
    }

    // MARK: While the call looks

    /// `work` happens once: at the first read of the focused window after `isReady` said yes.
    private func onLook(_ mac: FakeMac, _ desktop: inout MacDesktop, once isReady: @escaping () -> Bool,
                        _ work: @escaping (FakeMac) -> Void) {
        let copy = desktop.copy
        var isDone = false
        desktop.copy = { [weak mac] node, name in
            let answer = copy(node, name)
            if name as String == kAXFocusedWindowAttribute, !isDone, let mac, mac.held != nil, isReady() {
                isDone = true
                work(mac)
            }
            return answer
        }
    }

    /// The person acts while the app answers the last question before an action, or before the focus of a field.
    @Test func aKeyDuringTheLastLookCounts() throws {
        let field = #"{"type":"set_value","element":2,"text":"new"}"#
        for (action, effect) in [(Self.new, "performs Press"), (field, "sets AXFocused")] {
            var isReady = false
            let answer = try act(action, change: { mac, desktop in
                onLook(mac, &desktop, once: { isReady }, key)
                let copy = desktop.copy, isSettable = desktop.isSettable
                desktop.copy = { node, name in
                    if name as String == kAXMenuBarAttribute { isReady = true }
                    return copy(node, name)
                }
                desktop.isSettable = { node, name in
                    if name == kAXFocusedAttribute { isReady = true }
                    return isSettable(node, name)
                }
            }, { _ in })
            #expect(answer.isError && reason(answer) == "cancelled" && answer.text.contains(Self.person))
            #expect(!answer.effects.contains { $0.hasPrefix(effect) }, "\(answer.effects)")
        }
    }

    /// Everything was done, and another app comes to the front before the one from before can come back.
    @Test func anotherAppAtTheEndIsAStop() throws {
        for list in [CallerList.new, .old] {
            var isReady = false
            let answer = try act(Self.new, on: list, change: { mac, desktop in
                onLook(mac, &desktop, once: { isReady }, { $0.comes("com.apple.Safari", byPerson: true) })
            }, { _ in isReady = true })
            #expect(answer.isError == (list == .new) && reason(answer) == (list == .new ? "cancelled" : nil))
            #expect(answer.text.contains("Another app became active.") == (list == .new), "\(answer.text)")
            #expect(answer.info.int("completed") == 1 && !answer.effects.contains(Self.editor))
        }
    }

    /// The action failed by itself, and the person took over as well.
    @Test func aFailureAndThePerson() throws {
        let absent = #"{"type":"menu","path":["File","Absent"]}"#
        for isPerson in [true, false] {
            let answer = try act(absent, change: { mac, desktop in
                let copy = desktop.copy
                desktop.copy = { [weak mac] node, name in
                    if isPerson, name as String == kAXMenuBarAttribute, let mac, mac.held != nil {
                        mac.after(0.1) { key(mac) }
                    }
                    return copy(node, name)
                }
            }, { _ in })
            #expect(answer.isError && answer.text.contains(#"No menu item "Absent""#), "\(answer.text)")
            #expect(answer.text.contains(Self.person) == isPerson)
            #expect((reason(answer) == "cancelled") == isPerson, "\(answer.info)")
        }
    }
}
