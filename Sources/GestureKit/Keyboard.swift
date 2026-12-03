import Foundation

/// 글자를 USB HID 키보드 usage(page 0x07, US 배열)로 바꾼다.
public enum Keyboard {
    public struct Stroke: Hashable, Sendable {
        public var usage: UInt32
        public var shift: Bool
    }

    public static let leftShift: UInt32 = 0xE1
    public static let leftCommand: UInt32 = 0xE3
    public static let returnKey: UInt32 = 0x28
    public static let escape: UInt32 = 0x29
    public static let backspace: UInt32 = 0x2A
    public static let tab: UInt32 = 0x2B

    private static let table: [Character: Stroke] = {
        var t: [Character: Stroke] = [:]
        let letters = Array("abcdefghijklmnopqrstuvwxyz")
        for (i, c) in letters.enumerated() {
            t[c] = Stroke(usage: 0x04 + UInt32(i), shift: false)
            t[Character(c.uppercased())] = Stroke(usage: 0x04 + UInt32(i), shift: true)
        }
        let digits = Array("1234567890")
        let shifted = Array("!@#$%^&*()")
        for (i, c) in digits.enumerated() {
            t[c] = Stroke(usage: 0x1E + UInt32(i), shift: false)
            t[shifted[i]] = Stroke(usage: 0x1E + UInt32(i), shift: true)
        }
        let pairs: [(Character, Character, UInt32)] = [
            ("-", "_", 0x2D), ("=", "+", 0x2E), ("[", "{", 0x2F), ("]", "}", 0x30),
            ("\\", "|", 0x31), (";", ":", 0x33), ("'", "\"", 0x34), ("`", "~", 0x35),
            (",", "<", 0x36), (".", ">", 0x37), ("/", "?", 0x38),
        ]
        for (plain, shift, usage) in pairs {
            t[plain] = Stroke(usage: usage, shift: false)
            t[shift] = Stroke(usage: usage, shift: true)
        }
        t[" "] = Stroke(usage: 0x2C, shift: false)
        t["\n"] = Stroke(usage: returnKey, shift: false)
        t["\t"] = Stroke(usage: tab, shift: false)
        return t
    }()

    public static func canType(_ text: String) -> Bool {
        text.allSatisfy { table[$0] != nil }
    }

    public static func strokes(for text: String) -> [Stroke] {
        text.compactMap { table[$0] }
    }
}
