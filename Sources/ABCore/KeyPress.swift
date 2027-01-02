/// Parsed key specification for `press` (`Enter`, `Control+a`, `Shift+Tab`, etc.).
public struct KeyPress: Sendable, Equatable {
    public static let altModifier = 1
    public static let controlModifier = 2
    public static let metaModifier = 4
    public static let shiftModifier = 8

    public var key: String
    public var code: String
    public var windowsVirtualKeyCode: Int
    public var text: String?
    public var modifiers: Int

    public init(key: String, code: String, windowsVirtualKeyCode: Int, text: String?, modifiers: Int) {
        self.key = key
        self.code = code
        self.windowsVirtualKeyCode = windowsVirtualKeyCode
        self.text = text
        self.modifiers = modifiers
    }

    public init(parsing spec: String) throws(ABError) {
        guard !spec.isEmpty else {
            throw Self.invalid(spec, message: "key must not be empty")
        }

        let (modifierTokens, keyToken) = try Self.splitSpec(spec)
        var modifierMask = 0
        for token in modifierTokens {
            let bit = try Self.modifierBit(for: token, spec: spec)
            guard (modifierMask & bit) == 0 else {
                throw Self.invalid(spec, message: "duplicate modifier \(token)")
            }
            modifierMask |= bit
        }

        let suppressesText = (modifierMask & (Self.controlModifier | Self.metaModifier)) != 0
        if let named = Self.namedKeys[keyToken.lowercased()] {
            self.init(
                key: named.key, code: named.code, windowsVirtualKeyCode: named.virtualKeyCode,
                text: suppressesText ? nil : named.text, modifiers: modifierMask)
            return
        }

        guard keyToken.count == 1, let character = keyToken.first,
            let scalar = character.unicodeScalars.first, keyToken.unicodeScalars.count == 1,
            scalar.properties.generalCategory != .control,
            character == " " || !character.isWhitespace
        else {
            throw Self.invalid(spec, message: "unknown key \(keyToken)")
        }

        if character == " " {
            self.init(
                key: " ", code: "Space", windowsVirtualKeyCode: 32,
                text: suppressesText ? nil : " ", modifiers: modifierMask)
            return
        }

        let resolved = Self.characterKey(character, scalar: scalar, modifiers: modifierMask)
        self.init(
            key: resolved.key, code: resolved.code, windowsVirtualKeyCode: resolved.virtualKeyCode,
            text: suppressesText ? nil : resolved.text, modifiers: modifierMask)
    }

    /// Key, code, and virtual key code for one printable character; `text` is the unsuppressed output.
    private static func characterKey(_ character: Character, scalar: Unicode.Scalar, modifiers: Int) -> NamedKeySpec {
        guard scalar.value <= 127 else {
            let output = String(character)
            return NamedKeySpec(key: output, code: "", virtualKeyCode: 0, text: output)
        }
        let ascii = Int(scalar.value)
        if let letter = asciiLetterKey(ascii, modifiers: modifiers) {
            return letter
        }
        let output = String(character)
        if (48...57).contains(ascii) {
            return NamedKeySpec(key: output, code: "Digit\(character)", virtualKeyCode: ascii, text: output)
        }
        let mapped = punctuationMap[character]
        return NamedKeySpec(key: output, code: mapped?.code ?? "", virtualKeyCode: mapped?.vk ?? 0, text: output)
    }

    /// Resolves an ASCII letter; Shift or an uppercase letter selects the uppercase output.
    private static func asciiLetterKey(_ ascii: Int, modifiers: Int) -> NamedKeySpec? {
        guard (65...90).contains(ascii) || (97...122).contains(ascii) else {
            return nil
        }
        let upperValue = ascii >= 97 ? ascii - 32 : ascii
        guard let upperScalar = UnicodeScalar(upperValue), let lowerScalar = UnicodeScalar(upperValue + 32) else {
            return nil
        }
        let upperChar = Character(upperScalar)
        let lowerChar = Character(lowerScalar)
        let shifted = (modifiers & shiftModifier) != 0 || (65...90).contains(ascii)
        let output = String(shifted ? upperChar : lowerChar)
        return NamedKeySpec(key: output, code: "Key\(upperChar)", virtualKeyCode: upperValue, text: output)
    }

    private static func splitSpec(_ spec: String) throws(ABError) -> ([String], String) {
        if spec == "+" {
            return ([], "+")
        }
        if spec.hasSuffix("++") {
            let prefix = String(spec.dropLast(2))
            let parts = prefix.split(separator: "+", omittingEmptySubsequences: false).map(String.init)
            if parts.contains(where: \.isEmpty) {
                throw invalid(spec, message: "invalid key combination")
            }
            return (parts, "+")
        }
        if spec.hasSuffix("+") {
            throw invalid(spec, message: "missing key after '+'")
        }
        let parts = spec.split(separator: "+", omittingEmptySubsequences: false).map(String.init)
        if parts.contains(where: \.isEmpty) {
            throw invalid(spec, message: "invalid key combination")
        }
        return (Array(parts.dropLast()), parts[parts.index(before: parts.endIndex)])
    }

    private static func modifierBit(for token: String, spec: String) throws(ABError) -> Int {
        switch token.lowercased() {
        case "alt", "option": altModifier
        case "control", "ctrl": controlModifier
        case "meta", "command", "cmd": metaModifier
        case "shift": shiftModifier
        default: throw invalid(spec, message: "unknown modifier \(token)")
        }
    }

    /// A resolved key; `text` is the output when no Control or Meta modifier suppresses it.
    private struct NamedKeySpec {
        var key: String
        var code: String
        var virtualKeyCode: Int
        var text: String?
    }

    private struct NamedKey {
        let name: String
        let spec: NamedKeySpec

        init(_ name: String, _ spec: NamedKeySpec) {
            self.name = name
            self.spec = spec
        }
    }

    /// The named keys in the order that help lists them. A name is read without regard to case.
    private static let keyTable = [
        NamedKey("Enter", NamedKeySpec(key: "Enter", code: "Enter", virtualKeyCode: 13, text: "\r")),
        NamedKey("Return", NamedKeySpec(key: "Enter", code: "Enter", virtualKeyCode: 13, text: "\r")),
        NamedKey("Tab", NamedKeySpec(key: "Tab", code: "Tab", virtualKeyCode: 9, text: nil)),
        NamedKey("Escape", NamedKeySpec(key: "Escape", code: "Escape", virtualKeyCode: 27, text: nil)),
        NamedKey("Esc", NamedKeySpec(key: "Escape", code: "Escape", virtualKeyCode: 27, text: nil)),
        NamedKey("Backspace", NamedKeySpec(key: "Backspace", code: "Backspace", virtualKeyCode: 8, text: nil)),
        NamedKey("Delete", NamedKeySpec(key: "Delete", code: "Delete", virtualKeyCode: 46, text: nil)),
        NamedKey("Insert", NamedKeySpec(key: "Insert", code: "Insert", virtualKeyCode: 45, text: nil)),
        NamedKey("Space", NamedKeySpec(key: " ", code: "Space", virtualKeyCode: 32, text: " ")),
        NamedKey("ArrowUp", NamedKeySpec(key: "ArrowUp", code: "ArrowUp", virtualKeyCode: 38, text: nil)),
        NamedKey("ArrowDown", NamedKeySpec(key: "ArrowDown", code: "ArrowDown", virtualKeyCode: 40, text: nil)),
        NamedKey("ArrowLeft", NamedKeySpec(key: "ArrowLeft", code: "ArrowLeft", virtualKeyCode: 37, text: nil)),
        NamedKey("ArrowRight", NamedKeySpec(key: "ArrowRight", code: "ArrowRight", virtualKeyCode: 39, text: nil)),
        NamedKey("Home", NamedKeySpec(key: "Home", code: "Home", virtualKeyCode: 36, text: nil)),
        NamedKey("End", NamedKeySpec(key: "End", code: "End", virtualKeyCode: 35, text: nil)),
        NamedKey("PageUp", NamedKeySpec(key: "PageUp", code: "PageUp", virtualKeyCode: 33, text: nil)),
        NamedKey("PageDown", NamedKeySpec(key: "PageDown", code: "PageDown", virtualKeyCode: 34, text: nil)),
        NamedKey("F1", NamedKeySpec(key: "F1", code: "F1", virtualKeyCode: 112, text: nil)),
        NamedKey("F2", NamedKeySpec(key: "F2", code: "F2", virtualKeyCode: 113, text: nil)),
        NamedKey("F3", NamedKeySpec(key: "F3", code: "F3", virtualKeyCode: 114, text: nil)),
        NamedKey("F4", NamedKeySpec(key: "F4", code: "F4", virtualKeyCode: 115, text: nil)),
        NamedKey("F5", NamedKeySpec(key: "F5", code: "F5", virtualKeyCode: 116, text: nil)),
        NamedKey("F6", NamedKeySpec(key: "F6", code: "F6", virtualKeyCode: 117, text: nil)),
        NamedKey("F7", NamedKeySpec(key: "F7", code: "F7", virtualKeyCode: 118, text: nil)),
        NamedKey("F8", NamedKeySpec(key: "F8", code: "F8", virtualKeyCode: 119, text: nil)),
        NamedKey("F9", NamedKeySpec(key: "F9", code: "F9", virtualKeyCode: 120, text: nil)),
        NamedKey("F10", NamedKeySpec(key: "F10", code: "F10", virtualKeyCode: 121, text: nil)),
        NamedKey("F11", NamedKeySpec(key: "F11", code: "F11", virtualKeyCode: 122, text: nil)),
        NamedKey("F12", NamedKeySpec(key: "F12", code: "F12", virtualKeyCode: 123, text: nil))
    ]

    public static let names = keyTable.map(\.name)
    /// The keys behind the names: `Esc` and `Escape` are one.
    public static let namedCodes = Set(keyTable.map(\.spec.code))

    private static let namedKeys = Dictionary(uniqueKeysWithValues: keyTable.map { ($0.name.lowercased(), $0.spec) })

    private static let punctuationMap: [Character: (code: String, vk: Int)] = [
        "`": ("Backquote", 192), "~": ("Backquote", 192),
        "!": ("Digit1", 49), "@": ("Digit2", 50), "#": ("Digit3", 51), "$": ("Digit4", 52),
        "%": ("Digit5", 53), "^": ("Digit6", 54), "&": ("Digit7", 55), "*": ("Digit8", 56),
        "(": ("Digit9", 57), ")": ("Digit0", 48),
        "-": ("Minus", 189), "_": ("Minus", 189),
        "=": ("Equal", 187), "+": ("Equal", 187),
        "[": ("BracketLeft", 219), "{": ("BracketLeft", 219),
        "]": ("BracketRight", 221), "}": ("BracketRight", 221),
        "\\": ("Backslash", 220), "|": ("Backslash", 220),
        ";": ("Semicolon", 186), ":": ("Semicolon", 186),
        "'": ("Quote", 222), "\"": ("Quote", 222),
        ",": ("Comma", 188), "<": ("Comma", 188),
        ".": ("Period", 190), ">": ("Period", 190),
        "/": ("Slash", 191), "?": ("Slash", 191)
    ]

    private static func invalid(_ spec: String, message: String) -> ABError {
        ABError(
            .invalidArguments,
            message,
            hint: "pass a key like Enter, Tab, Escape, a, or Shift+Tab",
            details: ["key": .string(String(spec.prefix(64)))]
        )
    }
}
