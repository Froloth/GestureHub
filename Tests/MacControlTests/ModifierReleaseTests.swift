import Carbon
import CoreGraphics
import Foundation
@testable import HubInput
@testable import MacControl
import Testing

/// On the foreground route the system keeps the modifiers of the last event as held. So each stroke ends without one.
struct ModifierReleaseTests {
    private struct Sent {
        let isDown: Bool
        let flags: CGEventFlags
        let isOurs: Bool
        let code: CGKeyCode
        /// The string that we gave the event. Without one the system answers what the key types, and the event changes
        /// when it gets that answer as its own.
        let text: String?

        init(_ event: CGEvent) {
            isDown = event.type == .keyDown
            flags = event.flags.intersection(Self.modifiers)
            isOurs = event.getIntegerValueField(.eventSourceUserData) == macCuEventTag
            var length = 0
            var units = [UniChar](repeating: 0, count: 8)
            event.keyboardGetUnicodeString(maxStringLength: units.count, actualStringLength: &length,
                                           unicodeString: &units)
            let twin = event.copy()
            twin?.keyboardSetUnicodeString(stringLength: length, unicodeString: units)
            text = twin?.data as Data? == event.data as Data?
                ? String(decoding: units.prefix(length), as: UTF16.self) : nil
            code = CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode))
        }

        private static let modifiers: CGEventFlags = [
            .maskCommand, .maskShift, .maskAlternate, .maskControl, .maskSecondaryFn, .maskAlphaShift
        ]
    }

    private static let target: pid_t = 101

    /// The events of `body` and of the end of its call. `isStopped` looks at the events so far.
    private func events(foreground: Bool, isStopped: @escaping ([Sent]) -> Bool = { _ in false },
                        _ body: (MacCall) throws -> Void) throws -> [Sent] {
        var sent: [Sent] = []
        let client = AgentSession()
        let call = MacCall(client, isCancelled: { isStopped(sent) }, prepare: { _, _ in },
                           recorder: { event, _ in sent.append(Sent(event)) })
        try call.bind(foreground ? .foreground(TestFocus(client, pid: Self.target)) : .background(Self.target))
        do { try body(call) } catch let error as ToolError where error.reason == .cancelled {
            // A stopped call still lifts what it holds.
        }
        call.closeInput()
        let foreign = sent.count { !$0.isOurs }
        #expect(foreign == 0)
        return sent
    }

    @Test(arguments: [true, false]) func typedCapitals(foreground: Bool) throws {
        let sent = try events(foreground: foreground) { call in
            try typeText("AB", pid: Self.target, call: call) { try call.checkActive() }
        }
        #expect(sent.map(\.isDown) == [true, false, true, false])
        #expect(sent.map(\.flags) == [.maskShift, [], .maskShift, []])
    }

    @Test(arguments: [
        ("cmd", .maskCommand), ("option", .maskAlternate), ("control", .maskControl), ("shift", .maskShift),
        ("fn", .maskSecondaryFn), ("cmd+shift", [.maskCommand, .maskShift])
    ] as [(String, CGEventFlags)]) func shortcuts(_ names: String, _ flags: CGEventFlags) throws {
        for foreground in [true, false] {
            for key in ["a", "left"] {
                let sent = try events(foreground: foreground) { call in
                    try pressKey(names + "+" + key, pid: Self.target, call: call)
                }
                #expect(sent.map(\.isDown) == [true, false] && sent.map(\.flags) == [flags, []], "\(names)+\(key)")
            }
        }
    }

    /// Apps ignore cmd+a when its event carries a string.
    @Test(arguments: ["cmd", "option", "control", "shift", "fn", "cmd+shift"])
    func aCombinationCarriesNoString(_ names: String) throws {
        for foreground in [true, false] {
            for key in ["a", "A", "+"] {
                let sent = try events(foreground: foreground) { call in
                    try pressKey(names + "+" + key, pid: Self.target, call: call)
                }
                #expect(sent.map(\.text) == [nil, nil], "\(names)+\(key)")
                let alone = try events(foreground: foreground) { try pressKey(key, pid: Self.target, call: $0) }
                #expect(alone.map(\.text) == [key, key])
            }
        }
    }

    @Test func theStringOfAKey() {
        #expect(keyText("a", named: []) == "a" && keyText("+", named: []) == "+")
        for flags in Set(modifierFlags.values.map(\.rawValue)) {
            #expect(keyText("a", named: CGEventFlags(rawValue: flags)) == nil, "\(flags)")
        }
    }

    /// The key of a character on one of the layouts of macOS, whatever the keyboard of this Mac is.
    @MainActor private static func keyboard(_ layout: String) throws -> (Character, Bool) -> ResolvedKey? {
        let list = TISCreateInputSourceList(nil, true).takeRetainedValue() as? [TISInputSource] ?? []
        let source = try #require(list.first { source in
            guard let id = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else { return false }
            return (Unmanaged<CFString>.fromOpaque(id).takeUnretainedValue() as String).hasSuffix("." + layout)
        })
        let pointer = try #require(TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData))
        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        let (own, command) = (buildLayoutKeyMap(from: data), buildCommandKeyMap(from: data))
        return { character, withCommand in (withCommand ? command[character] : nil) ?? own[character] }
    }

    struct Stroke {
        let code: CGKeyCode
        var flags: CGEventFlags = .maskCommand
    }

    /// The key of a shortcut comes from the layer of cmd. On the first layout cmd+c would else be cmd+i, and cmd++
    /// would be cmd+shift+]. Without cmd that layer says nothing. German types the slash with shift+7.
    @Test(arguments: [
        ("DVORAK-QWERTYCMD", [
            "cmd+c": Stroke(code: 8), "cmd++": Stroke(code: 24, flags: [.maskCommand, .maskShift]),
            "cmd+/": Stroke(code: 44), "control+c": Stroke(code: 34, flags: .maskControl)
        ]),
        ("Dvorak", ["cmd+c": Stroke(code: 34), "cmd++": Stroke(code: 30, flags: [.maskCommand, .maskShift])]),
        ("2SetHangul", ["cmd+c": Stroke(code: 8), "cmd++": Stroke(code: 24, flags: [.maskCommand, .maskShift])]),
        ("US", ["cmd+c": Stroke(code: 8), "cmd++": Stroke(code: 24, flags: [.maskCommand, .maskShift])]),
        ("French", ["cmd+a": Stroke(code: 12), "cmd++": Stroke(code: 44, flags: [.maskCommand, .maskShift])]),
        ("German", ["cmd++": Stroke(code: 30), "cmd+/": Stroke(code: 26, flags: [.maskCommand, .maskShift])])
    ] as [(String, [String: Stroke])]) @MainActor
    func theKeyOfAShortcut(_ layout: String, _ expected: [String: Stroke]) throws {
        var desktop = MacDesktop()
        desktop.key = try Self.keyboard(layout)
        try MacDesktop.$current.withValue(desktop) { () throws in
            for (combination, stroke) in expected {
                let sent = try events(foreground: false) { try pressKey(combination, pid: Self.target, call: $0) }
                #expect(sent.map(\.code) == [stroke.code, stroke.code] && sent.first?.flags == stroke.flags,
                        "\(combination)")
            }
        }
    }

    /// After one event the first key is still down and the end of the call lifts it. After two it is between two keys.
    @Test(arguments: [1, 2]) func aStop(after count: Int) throws {
        for foreground in [true, false] {
            let sent = try events(foreground: foreground, isStopped: { $0.count >= count }, { call in
                try typeText("AB", pid: Self.target, call: call) { try call.checkActive() }
            })
            #expect(sent.map(\.isDown) == [true, false] && sent.map(\.flags) == [.maskShift, []])
        }
    }
}
