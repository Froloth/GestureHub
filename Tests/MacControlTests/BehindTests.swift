import AppKit
@testable import MacControl
import Testing

/// Commands that macOS turns off while the app is behind another one. `Example` is behind `Editor`.
@Suite(.serialized) @MainActor
struct BehindTests {
    typealias Run = MacEffectTests
    private static let copy = press("cmd+c")
    static let menu = #"{"type":"menu","path":["Edit","Copy"]}"#
    private static let read = MacAnswer.Earlier(tool: "get_app_state", arguments: #"{"app":"Example"}"#)

    static func press(_ key: String) -> String { "{\"type\":\"press_key\",\"key\":\"\(key)\"}" }

    /// The command Copy, off.
    private static func off(_ mac: FakeMac, _: FakeBrowser, _: inout MacDesktop) {
        mac.addCommand("Copy", "C", isOff: true)
    }

    static func keys(_ answer: Run.Answer) -> [String] { answer.effects.filter { $0.contains("key") } }

    @Test(arguments: [copy, menu]) func commandThatIsOffIsRefused(_ action: String) throws {
        let answer = try Run.run("act", Run.act(action), on: .new, change: Self.off)
        #expect(answer.isError && answer.effect == "refused")
        #expect(answer.text.contains("Edit > Copy is off while Example is behind another app, so nothing"))
        #expect(answer.text.contains("Instead, the tree has a text of up to 160 characters."))
        #expect(answer.text.contains("In the foreground it can work: read"))
        #expect(Self.keys(answer).isEmpty && !answer.effects.contains { $0.contains("performs") }, "\(answer.effects)")
        // The foreground needs it in the mode auto.
        #expect(answer.info["receipt"] != nil)
        #expect((answer.info["recovery"] as? [String: Any])?["reason"] as? String == "foreground_readback_required")
    }

    @Test(arguments: [copy, menu]) func foregroundIsTheSecondTry(_ action: String) throws {
        let more = #","foreground":true,"receipt":"$receipt","expected":"a copy","observed":"it was off""#
        let first = MacAnswer.Earlier(tool: "act", arguments: Run.act(action))
        let before = [Self.read, first, Self.read]
        let answer = try Run.run("act", Run.act(action, more: more), on: .new, before: before) { mac, browser, fake in
            Self.off(mac, browser, &fake)
            mac.addCommand("Paste", "V")
        }
        // In the test it stays off in front too. A key goes out all the same, a press on the item does not.
        #expect(answer.effects.contains { $0.contains("brings Example to the front") }, "\(answer.effects)")
        let isMenu = action == Self.menu
        #expect(answer.isError == isMenu && Self.keys(answer).isEmpty == isMenu && answer.info["receipt"] == nil)
        if isMenu { #expect(answer.text.contains("Edit > Copy is off now, so nothing was done.")) }
    }

    /// Text typed after a cmd+a that did nothing would come behind the old one.
    @Test func refusalEndsTheBatch() throws {
        let actions = Self.copy + #",{"type":"type_text","text":"new"}"#
        let answer = try Run.run("act", Run.act(actions), on: .new, change: Self.off)
        #expect(answer.isError && answer.info["failedStep"] as? Int == 1 && answer.info["receipt"] == nil)
        #expect(Self.keys(answer).isEmpty)
    }

    @Test func pageGetsTheKey() throws {
        let answer = try Run.run("act", Run.act(Self.copy), on: .new) { mac, browser, desktop in
            Self.off(mac, browser, &desktop)
            mac.focusPage()
        }
        #expect(!answer.isError && answer.effect == "sent" && Self.keys(answer).count == 2, "\(answer.text)")
        #expect(answer.text.contains("Edit > Copy is off while Example"))
        #expect(answer.text.contains("The key was sent, because a web page can have a shortcut of its own."))
    }

    /// The key alone does it. With the item too it would act twice.
    @Test func commandThatIsOnIsNamed() throws {
        let answer = try Run.run("act", Run.act(Self.press("cmd+shift+d")), on: .new) { mac, _, _ in
            mac.addCommand("Send Message", "D", modifiers: 1)
        }
        #expect(!answer.isError && answer.text.contains("press_key cmd+shift+d: Edit > Send Message\n"))
        #expect(Self.keys(answer).count == 2 && !answer.effects.contains { $0.contains("performs") })
        #expect(answer.info["advisoryRisk"] as? [String] == ["send"])
    }

    @Test func shortcutWithoutACommand() throws {
        let answer = try Run.run("act", Run.act(Self.press("cmd+left")), on: .new, change: Self.off)
        #expect(!answer.isError && Self.keys(answer).count == 2)
        #expect(answer.text.contains("found no menu item with this shortcut, so nothing confirms it"))
        let plain = try Run.run("act", Run.act(Self.press("left")), on: .new, change: Self.off)
        #expect(plain.text.contains("press_key left\n"))
    }

    @Test func oldListAndFrontStayAsTheyWere() throws {
        for action in [Self.copy, Self.menu] {
            let old = try Run.run("act", Run.act(action), change: Self.off)
            #expect(!old.isError && old.info["receipt"] != nil && !old.text.contains("off while"))
        }
        let front = try Run.run("act", Run.act(Self.copy), on: .new) { mac, browser, desktop in
            Self.off(mac, browser, &desktop)
            mac.comes("com.example.app", byPerson: true)
        }
        #expect(!front.isError && front.text.contains("press_key cmd+c\n") && Self.keys(front).count == 2)
    }

    /// The first one in the order of the menus counts, whatever the keyboard has on the base layer.
    @Test(arguments: [
        ("cmd+c", "Copy"), ("cmd+C", "Copy"), ("command+c", "Copy"), ("cmd+shift+c", "Colors"), ("cmd+=", nil),
        ("cmd++", "Bigger"), ("cmd+shift+=", "Bigger"), ("cmd+/", "Comment"), ("cmd+?", "Help"),
        ("cmd+shift+/", "Help"),
        ("cmd+backspace", "Clear"), ("cmd+up", "Up"), ("cmd+alt+c", nil), ("cmd+x", nil)
    ]) func commandOfAShortcut(_ key: String, _ title: String?) throws {
        for isOther in [false, true] {
            let answer = try Run.run("act", Run.act(Self.press(key)), on: .new) { mac, _, desktop in
                for (name, character) in [
                    ("Copy", "C"), ("Second", "C"), ("Bigger", "+"), ("Comment", "/"), ("Help", "?")
                ] {
                    mac.addCommand(name, character)
                }
                mac.addCommand("Colors", "C", modifiers: 1)
                mac.addCommand("Clear", "\u{8}", code: 51)
                mac.addCommand("Up", "", code: 126)
                mac.addCommand("Without cmd", "X", modifiers: 8)
                // As Dvorak-QWERTY: the letters have other places without cmd.
                let ansi = desktop.key
                desktop.key = { ansi(isOther && !$1 ? "k" : $0, $1) }
            }
            let words = title.map { "press_key \(key): Edit > \($0)\n" } ?? "found no menu item with this shortcut"
            #expect(answer.text.contains(words), "\(answer.text)")
        }
    }
}

extension BehindTests {
    /// TextEdit turned its commands on only a moment after it came to the front.
    @Test func foregroundWaitsForTheCommand() throws {
        let text = MacEffectTests.act(Self.menu, more: MacEffectTests.begin)
        let call = MacAnswer(id: "test", tool: "act", arguments: text)
        var turnOn = {}
        let run = try MacRun(call, on: .new) { mac, _, desktop in
            desktop.modes?["input"] = "foreground"
            let copy = mac.addCommand("Copy", "C", isOff: true)
            turnOn = { mac.after(0.7) { copy?.values[kAXEnabledAttribute] = kCFBooleanTrue } }
        }
        run.once("brings Example to the front") { _ in turnOn() }
        let answer = try MacEffectTests.answer(of: run)
        #expect(!answer.isError && answer.effects.contains { $0 == "performs Press on AXMenuItem \"Copy\"" })
    }

    /// Chrome tells the new selection a moment after it was set. The key is not sent then.
    @Test func selectAllWaitsForTheSelection() throws {
        let action = MacEffectTests.act(Self.press("cmd+a"))
        let answer = try MacEffectTests.run("act", action, on: .new) { mac, _, desktop in
            let set = desktop.set
            desktop.set = { node, name, value in
                guard name == kAXSelectedTextRangeAttribute else { return set(node, name, value) }
                mac.after(0.1) { _ = set(node, name, value) }
                return .success
            }
        }
        #expect(answer.text.contains("press_key cmd+a (AX select-all verified)") && Self.keys(answer).isEmpty)
    }
}
