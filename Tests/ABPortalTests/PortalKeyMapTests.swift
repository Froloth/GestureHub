import ABCore
import Testing

@testable import ABPortal

@Suite struct PortalKeyMapTests {
    private func action(
        _ keyCode: UInt16, _ characters: String?, _ modifiers: PortalModifiers = [], composing: Bool = false
    ) -> PortalKeyAction {
        PortalKeyMap.action(keyCode: keyCode, characters: characters, modifiers: modifiers, isComposing: composing)
    }

    @Test func theWindowKeepsItsOwnShortcuts() {
        #expect(action(13, "w", .command) == .close)
        #expect(action(12, "q", .command) == .close)
        #expect(action(3, "f", .command) == .toggleFull)
        #expect(action(9, "v", .command) == .paste)
        #expect(action(9, "V", [.command, .shift]) == .paste)
        // Also while the input method composes.
        #expect(action(3, "f", .command, composing: true) == .toggleFull)
    }

    @Test func aHangulInputSourceStillReachesTheShortcutsByKey() {
        #expect(action(9, "ㅍ", .command) == .paste)
        #expect(action(13, "ㅈ", .command) == .close)
        #expect(action(3, "ㄹ", .command) == .toggleFull)
        // A Latin layout that moved the letter wins over the key position.
        #expect(action(9, "k", .command) == .key("Meta+k"))
    }

    @Test func escapeGoesToThePageAndNeverClosesTheWindow() {
        #expect(action(53, "\u{1B}") == .key("Escape"))
        #expect(action(53, "\u{1B}", .shift) == .key("Shift+Escape"))
    }

    @Test(arguments: [
        (UInt16(36), "Enter"), (76, "Enter"), (48, "Tab"), (51, "Backspace"), (117, "Delete"), (123, "ArrowLeft"),
        (124, "ArrowRight"), (125, "ArrowDown"), (126, "ArrowUp"), (115, "Home"), (119, "End"), (116, "PageUp"),
        (121, "PageDown")
    ])
    func namedKeysAreSentByName(keyCode: UInt16, name: String) {
        #expect(action(keyCode, nil) == .key(name))
    }

    @Test func modifiersJoinANamedKey() {
        #expect(action(48, "\t", .shift) == .key("Shift+Tab"))
        #expect(action(123, nil, .option) == .key("Alt+ArrowLeft"))
        #expect(action(51, nil, .command) == .key("Meta+Backspace"))
        #expect(action(36, "\r", [.control, .shift]) == .key("Control+Shift+Enter"))
    }

    @Test func controlAndCommandCombinationsGoToThePageAsKeys() {
        #expect(action(0, "a", .command) == .key("Meta+a"))
        #expect(action(8, "c", .control) == .key("Control+c"))
        #expect(action(6, "Z", [.command, .shift]) == .key("Meta+Shift+Z"))
        // Command with Control or Option is not a shortcut of the window.
        #expect(action(9, "v", [.command, .option]) == .key("Alt+Meta+v"))
        // Nothing that `press` could parse: dropped, not sent as text.
        #expect(action(0, "ㅁ", .control) == .ignore)
        #expect(action(0, nil, .control) == .ignore)
    }

    @Test func plainTypingBelongsToTheInputMethod() {
        #expect(action(0, "a") == .compose)
        #expect(action(0, "A", .shift) == .compose)
        #expect(action(0, "å", .option) == .compose)
        #expect(action(49, " ") == .compose)
    }

    @Test func everyKeyBelongsToTheInputMethodWhileItComposes() {
        #expect(action(36, "\r", composing: true) == .compose)
        #expect(action(51, nil, composing: true) == .compose)
        #expect(action(53, "\u{1B}", composing: true) == .compose)
        #expect(action(8, "c", .control, composing: true) == .compose)
    }

    @Test func oneCommittedASCIICharacterIsAKeyPress() {
        #expect(PortalKeyMap.input(forCommittedText: "a") == .key("a"))
        #expect(PortalKeyMap.input(forCommittedText: "Z") == .key("Z"))
        #expect(PortalKeyMap.input(forCommittedText: "+") == .key("+"))
        #expect(PortalKeyMap.input(forCommittedText: " ") == .key(" "))
        #expect(PortalKeyMap.input(forCommittedText: "") == nil)
    }

    @Test func committedHangulAndLongerTextIsInsertedAsText() {
        #expect(PortalKeyMap.input(forCommittedText: "한") == .insertText(Redacted("한")))
        #expect(PortalKeyMap.input(forCommittedText: "한글 ") == .insertText(Redacted("한글 ")))
        #expect(PortalKeyMap.input(forCommittedText: "ab") == .insertText(Redacted("ab")))
        #expect(PortalKeyMap.input(forCommittedText: "é") == .insertText(Redacted("é")))
        #expect(PortalKeyMap.input(forCommittedText: "👍") == .insertText(Redacted("👍")))
        #expect(PortalKeyMap.input(forCommittedText: "\n") == .insertText(Redacted("\n")))
    }

    @Test func everyKeyTheMapSendsIsOnePressCanParse() throws {
        for keyCode in UInt16(0)...127 {
            for modifiers: PortalModifiers in [[], .shift, .control, [.command, .option], [.control, .option, .shift]] {
                guard case .key(let spec) = action(keyCode, "a", modifiers) else { continue }
                _ = try KeyPress(parsing: spec)
            }
        }
    }

    @Test func editingCommandsOfTheInputMethodBecomeKeys() {
        #expect(PortalKeyMap.key(forCommand: "insertNewline:") == "Enter")
        #expect(PortalKeyMap.key(forCommand: "insertTab:") == "Tab")
        #expect(PortalKeyMap.key(forCommand: "insertBacktab:") == "Shift+Tab")
        #expect(PortalKeyMap.key(forCommand: "deleteBackward:") == "Backspace")
        #expect(PortalKeyMap.key(forCommand: "cancelOperation:") == "Escape")
        #expect(PortalKeyMap.key(forCommand: "moveLeft:") == "ArrowLeft")
        #expect(PortalKeyMap.key(forCommand: "noop:") == nil)
    }
}
