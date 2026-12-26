internal import ABCore

/// The modifier keys of a key event, without AppKit.
struct PortalModifiers: OptionSet, Sendable, Hashable {
    let rawValue: Int

    static let control = Self(rawValue: 1 << 0)
    static let option = Self(rawValue: 1 << 1)
    static let command = Self(rawValue: 1 << 2)
    static let shift = Self(rawValue: 1 << 3)
}

/// What a key pressed in the portal window does.
enum PortalKeyAction: Equatable, Sendable {
    /// Cmd-W or Cmd-Q: the window closes.
    case close
    /// Cmd-F: the gate region or the whole page.
    case toggleFull
    /// Cmd-V: the text of the pasteboard goes to the page.
    case paste
    /// The key goes to the page as a key press, in the form `press` takes.
    case key(String)
    /// The input method gets the key: it composes text, or commits it as text for the page.
    case compose
    case ignore
}

/// Maps the keyboard of the window to the page. Escape is a key of the page and never closes the window.
enum PortalKeyMap {
    /// The keys that are sent by name, by their macOS virtual key code.
    private static let namedKeys: [UInt16: String] = [
        36: "Enter", 76: "Enter", 48: "Tab", 51: "Backspace", 117: "Delete", 53: "Escape",
        123: "ArrowLeft", 124: "ArrowRight", 125: "ArrowDown", 126: "ArrowUp",
        115: "Home", 119: "End", 116: "PageUp", 121: "PageDown"
    ]

    /// What the input method asks for after it committed a composition, by the name of its selector.
    private static let commandKeys: [String: String] = [
        "insertNewline:": "Enter", "insertLineBreak:": "Enter", "insertTab:": "Tab", "insertBacktab:": "Shift+Tab",
        "deleteBackward:": "Backspace", "deleteForward:": "Delete", "cancelOperation:": "Escape",
        "moveLeft:": "ArrowLeft", "moveRight:": "ArrowRight", "moveUp:": "ArrowUp", "moveDown:": "ArrowDown"
    ]

    /// `characters` are the characters of the event without its modifiers. While the input method composes,
    /// every key but a Command shortcut belongs to it.
    static func action(
        keyCode: UInt16, characters: String?, modifiers: PortalModifiers, isComposing: Bool
    ) -> PortalKeyAction {
        if let shortcut = localShortcut(keyCode: keyCode, characters: characters, modifiers: modifiers) {
            return shortcut
        }
        if isComposing { return .compose }
        if let name = namedKeys[keyCode] {
            return spec(name, modifiers: modifiers, withShift: true).map(PortalKeyAction.key) ?? .ignore
        }
        guard !modifiers.isDisjoint(with: [.control, .command]) else { return .compose }
        guard let characters, characters.count == 1, isPrintableASCII(characters) else { return .ignore }
        return spec(characters, modifiers: modifiers, withShift: true).map(PortalKeyAction.key) ?? .ignore
    }

    /// Text the input method committed: one printable ASCII character is a key press, anything longer or
    /// outside ASCII (a Hangul syllable, an emoji, a pasted word) is inserted as text.
    static func input(forCommittedText text: String) -> PortalInput? {
        guard !text.isEmpty else { return nil }
        if text.count == 1, isPrintableASCII(text), (try? KeyPress(parsing: text)) != nil { return .key(text) }
        return .insertText(Redacted(text))
    }

    /// The key of an editing command of the input method, such as `insertNewline:`. Nil for any other.
    static func key(forCommand selector: String) -> String? {
        commandKeys[selector]
    }

    /// The letters of the window's own shortcuts by their key code on an ANSI keyboard, for an input source
    /// whose keys are not Latin letters: Hangul reports `ㅍ` for the V key.
    private static let shortcutLetters: [UInt16: String] = [3: "f", 9: "v", 12: "q", 13: "w"]

    private static func localShortcut(
        keyCode: UInt16, characters: String?, modifiers: PortalModifiers
    ) -> PortalKeyAction? {
        guard modifiers.contains(.command), modifiers.isDisjoint(with: [.control, .option]) else { return nil }
        let typed = characters.flatMap { isPrintableASCII($0) && !$0.isEmpty ? $0.lowercased() : nil }
        switch typed ?? shortcutLetters[keyCode] {
        case "w", "q": return .close
        case "f": return .toggleFull
        case "v": return .paste
        default: return nil
        }
    }

    /// `Control+Alt+Meta+Shift+<key>` with the modifiers that are down, when `press` can parse it.
    private static func spec(_ key: String, modifiers: PortalModifiers, withShift: Bool) -> String? {
        var parts: [String] = []
        if modifiers.contains(.control) { parts.append("Control") }
        if modifiers.contains(.option) { parts.append("Alt") }
        if modifiers.contains(.command) { parts.append("Meta") }
        if withShift, modifiers.contains(.shift) { parts.append("Shift") }
        let spec = (parts + [key]).joined(separator: "+")
        return (try? KeyPress(parsing: spec)) == nil ? nil : spec
    }

    private static func isPrintableASCII(_ text: String) -> Bool {
        text.unicodeScalars.allSatisfy { (0x20...0x7E).contains($0.value) }
    }
}
