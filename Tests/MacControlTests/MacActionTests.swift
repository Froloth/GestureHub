import AppKit
@testable import MacControl
import Testing

/// What an action looks at before and after it sends something: the selection, the name of a menu item, the place of an
/// element. On the fake Mac.
@Suite(.serialized) @MainActor
struct MacActionTests {
    typealias Answer = MacEffectTests.Answer

    private static let letter = #"{"type":"type_text","text":"a"}"#

    private func reason(_ answer: Answer) -> String? { answer.info.dict("recovery")?.str("reason") }

    // MARK: select_text

    @Test func selectionIsReadBackInTheForeground() throws {
        let select = #"{"type":"select_text","element":2,"text":"old"}"#
        func answer(_ range: CFRange?, on list: CallerList = .new) throws -> Answer {
            let call = MacAnswer(id: "test", tool: "act", arguments: MacEffectTests.act(select + "," + Self.letter))
            return try MacEffectTests.answer(of: MacRun(call, on: list) { mac, _, desktop in
                mac.selection = range
                desktop.modes?["input"] = "foreground"
            })
        }
        let right = try answer(nil)
        #expect(!right.isError && right.text.contains("select_text 2 (verified)"))
        let other = try answer(CFRange(location: 4, length: 4))
        #expect(other.isError && other.info.int("failedStep") == 1)
        #expect(other.text.contains("select_text 2 selected another part of the text: 4 characters at 4."))
        #expect(!other.effects.contains { $0.contains("key down") })
        #expect(try answer(CFRange(location: 0, length: 0)).text.contains("did not select the requested text."))
        #expect(!(try answer(CFRange(location: 4, length: 4), on: .old)).isError)
    }

    /// An app that says neither the range nor the text.
    @Test func aSilentSelectionStaysSent() throws {
        let call = MacAnswer(id: "test", tool: "act", arguments: MacEffectTests.act("""
            {"type":"select_text","element":2,"text":"old"}
            """))
        let answer = try MacEffectTests.answer(of: MacRun(call, on: .new) { _, _, desktop in
            desktop.modes?["input"] = "foreground"
            let copy = desktop.copy
            desktop.copy = { $1 as String == kAXSelectedTextRangeAttribute ? nil : copy($0, $1) }
        })
        #expect(!answer.isError && answer.effect == "sent" && !answer.text.contains("verified"))
    }

    // MARK: advisoryRisk

    @Test func theNameOfAMenuItemCounts() throws {
        func risk(_ title: String, on list: CallerList = .new) throws -> [String]? {
            let path = MacEffectTests.act(#"{"type":"menu","path":["File","\#(title)"]}"#)
            let answer = try MacEffectTests.run("act", path, on: list) { mac, _, _ in mac.addToMenu(title) }
            #expect(!answer.isError)
            return answer.info["advisoryRisk"] as? [String]
        }
        #expect(try risk("Move to Trash") == ["delete"])
        #expect(try risk("Send Message") == ["send"])
        #expect(try risk("Close") == nil && risk("Duplicate") == nil)
        #expect(try risk("Move to Trash", on: .old) == nil)
    }

    // MARK: Elements out of view

    /// 6 is the row in the area. It has no action, so only the mouse is left.
    @Test func aClickOutOfViewIsRefused() throws {
        func click(_ place: FakeMac.Place, _ action: String = #"{"type":"click","element":$n,"count":2}"#,
                   actions: [String] = [], on list: CallerList = .new) throws -> Answer {
            let probe = try MacEffectTests.run("get_app_state", #"{"app":"Example"}"#) { mac, _, _ in
                mac.addRow(place, actions: actions)
            }
            let line = try #require(probe.text.split(separator: "\n").first { $0.contains("\"Hidden\"") })
            let number = try #require(Int(line.trimmingCharacters(in: .whitespaces).prefix(while: \.isNumber)))
            let call = MacEffectTests.act(action.replacingOccurrences(of: "$n", with: "\(number)"))
            let answer = try MacEffectTests.run("act", call, on: list) { mac, _, _ in
                mac.addRow(place, actions: actions)
            }
            if answer.isError { #expect(answer.text.contains("Element \(number) is scrolled out of view. Scroll its")) }
            return answer
        }
        for place in [FakeMac.Place.belowArea, .belowWindow] {
            let answer = try click(place)
            #expect(answer.isError && reason(answer) == "stale_target" && answer.effect == "refused", "\(answer.info)")
            #expect(!answer.effects.contains { $0.contains(" down ") } && answer.info["next_call"] != nil)
            #expect(!(try click(place, on: .old)).isError)
            // The actions of accessibility need no place.
            #expect(!(try click(place, #"{"type":"click","element":$n}"#, actions: ["AXPress"])).isError)
        }
        #expect(!(try click(.inArea)).isError)
        #expect(!(try click(.inPopover)).isError)
    }

    /// Some fields come into view, or can be pressed, only with the focus. A refusal after that did not click.
    @Test func theFocusComesBeforeTheLook() throws {
        func click(count: Int, isShown: Bool, actions: [String] = [], after earlier: String = "") throws -> Answer {
            let add: MacRun.Change = { mac, _, _ in mac.addField(isShown: isShown, actions: actions) }
            let probe = try MacEffectTests.run("get_app_state", #"{"app":"Example"}"#, change: add)
            let line = try #require(probe.text.split(separator: "\n").first { $0.contains("\"Hidden\"") })
            let number = try #require(Int(line.trimmingCharacters(in: .whitespaces).prefix(while: \.isNumber)))
            let action = #"{"type":"click","element":\#(number),"count":\#(count)}"#
            return try MacEffectTests.run("act", MacEffectTests.act(earlier + action), on: .new, change: add)
        }
        let pressed = try click(count: 1, isShown: false, actions: ["AXPress"])
        #expect(!pressed.isError && pressed.effects.contains { $0.hasPrefix("performs Press") }, "\(pressed.text)")
        let shown = try click(count: 2, isShown: true)
        #expect(!shown.isError && shown.effects.contains { $0.contains("left down") || $0.contains(" down ") })
        let hidden = try click(count: 2, isShown: false)
        #expect(hidden.isError && reason(hidden) == "stale_target" && hidden.effect == "partial", "\(hidden.info)")
        #expect(!hidden.effects.contains { $0.contains(" down ") })
        // A pause before it changed nothing. A new value did.
        let pause = #"{"type":"wait","seconds":0.1},"#, write = #"{"type":"set_value","element":2,"text":"new"},"#
        #expect(reason(try click(count: 2, isShown: false, after: pause)) == "stale_target")
        #expect(reason(try click(count: 2, isShown: false, after: write)) == "partial_execution")
    }
}
