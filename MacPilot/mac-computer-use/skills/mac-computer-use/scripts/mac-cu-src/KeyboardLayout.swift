// Character -> virtual key code for the user's current keyboard layout. Virtual key codes are key positions, not
// letters: on AZERTY code 0 types "q", so sending US-ANSI codes blindly can turn cmd+a into cmd+q. The table covers the
// base, Shift, Option and Shift+Option layers, borrows Latin keys from the ASCII-capable layout when the current one
// is not Latin (Korean, Japanese, Cyrillic), and falls back to US-ANSI when no layout data is available.
// TIS calls run on the main thread only; lookups read the cached table from any thread.
import Carbon
public import CoreGraphics
import Foundation
import os

public struct ResolvedKey: Equatable, Sendable { public let code: CGKeyCode, extraFlags: CGEventFlags }

/// US-ANSI positions: the fallback when the system offers no Unicode layout data.
let usANSILayoutKeys: [Character: ResolvedKey] = {
    let base = Array("asdfhgzxcv·bqweryt123465=97-80]ou[ip·lj'k;\\,/nm.··`")
    let shifted = Array("ASDFHGZXCV·BQWERYT!@#$^%+(&_*)}OU{IP·LJ\"K:|<?NM>··~")
    var keys: [Character: ResolvedKey] = [" ": ResolvedKey(code: 49, extraFlags: [])]
    for (code, (plain, upper)) in zip(base, shifted).enumerated() where plain != "·" {
        keys[plain] = ResolvedKey(code: CGKeyCode(code), extraFlags: [])
        keys[upper] = ResolvedKey(code: CGKeyCode(code), extraFlags: .maskShift)
    }
    return keys
}()

/// Builds the table from `kTISPropertyUnicodeKeyLayoutData` bytes. Main keyboard keys are scanned layer by layer before
/// keypad and extended keys, so a keypad key never shadows shifted punctuation. Dead keys and control or private-use
/// output are skipped. Characters the layout cannot type come from `fallback`.
///
/// `withCommand` reads only the layer of the Command key, which can have other places than the base layer: "Dvorak -
/// QWERTY Command" goes back to QWERTY there, and Korean has its Latin letters there. Without the keypad: else cmd++
/// would be its plus key instead of the shortcut with shift.
func buildLayoutKeyMap(
    from layoutData: Data, keyboardType: UInt32 = UInt32(LMGetKbdType()), withCommand: Bool = false,
    fallback: [Character: ResolvedKey] = [:]
) -> [Character: ResolvedKey] {
    let shift = UInt32((shiftKey >> 8) & 0xff)
    let option = UInt32((optionKey >> 8) & 0xff)
    let plain: [(UInt32, CGEventFlags)] = [
        (0, []), (shift, .maskShift), (option, .maskAlternate), (shift | option, [.maskShift, .maskAlternate])
    ]
    let layers = withCommand ? [(UInt32((cmdKey >> 8) & 0xff), CGEventFlags())] : plain
    var map: [Character: ResolvedKey] = [:]
    layoutData.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
        guard raw.count >= MemoryLayout<UCKeyboardLayout>.size,
            let layout = raw.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self)
        else { return }
        let main = Array(0...50) + [93, 94] as [UInt16]
        for codes in withCommand ? [main] : [main, Array(65...126)] {
            for (modifiers, flags) in layers {
                for code in codes {
                    var dead: UInt32 = 0
                    var length = 0
                    var chars = [UniChar](repeating: 0, count: 4)
                    guard
                        UCKeyTranslate(
                            layout, code, UInt16(kUCKeyActionDown), modifiers, keyboardType, 0, &dead,
                            chars.count, &length, &chars) == noErr,
                        dead == 0, length > 0
                    else { continue }
                    let text = String(decoding: chars.prefix(length), as: UTF16.self)
                    guard text.count == 1, let ch = text.first, let scalar = text.unicodeScalars.first,
                        scalar.value >= 0x20, scalar.value != 0x7f,
                        !(0xE000...0xF8FF).contains(scalar.value), map[ch] == nil
                    else { continue }
                    map[ch] = ResolvedKey(code: CGKeyCode(code), extraFlags: flags)
                }
            }
        }
    }
    return map.merging(fallback) { current, _ in current }
}

/// The keys of the shortcuts with cmd, for what that layer has. A character that needs shift, such as the plus of
/// cmd++, has the place of the character that its key types without shift. The layer of cmd with shift is no source
/// for it: on ABC it has no plus, and on German its slash is another key than the slash that the person types.
func buildCommandKeyMap(from layoutData: Data) -> [Character: ResolvedKey] {
    var command = buildLayoutKeyMap(from: layoutData, withCommand: true)
    let own = buildLayoutKeyMap(from: layoutData)
    let plain = Dictionary(own.filter(\.value.extraFlags.isEmpty).map { ($1.code, $0) }) { first, _ in first }
    for (character, key) in own where key.extraFlags == .maskShift && command[character] == nil {
        guard let place = plain[key.code].flatMap({ command[$0] }) else { continue }
        command[character] = ResolvedKey(code: place.code, extraFlags: .maskShift)
    }
    return command
}

public final class KeyboardLayoutCache: Sendable {
    public static let shared = KeyboardLayoutCache()
    private struct State: Sendable {
        var map: [Character: ResolvedKey] = [:]
        var command: [Character: ResolvedKey] = [:]
        var layoutID = ""
        var sourceKey: String?
    }
    private let state = OSAllocatedUnfairLock(initialState: State())
    @MainActor private static var observer: (any NSObjectProtocol)?

    /// Rebuilds the table when the selected layout changed. Main thread only (TIS asserts it).
    @MainActor public func refresh() {
        dispatchPrecondition(condition: .onQueue(.main))
        if Self.observer == nil {
            Self.observer = DistributedNotificationCenter.default().addObserver(
                forName: Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
                object: nil, queue: .main
            ) { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } }
        }
        let current = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue()
        let asciiSource = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue()
        let id = current.flatMap { stringProperty($0, kTISPropertyInputSourceID) } ?? ""
        let key = id + "|" + (asciiSource.flatMap { stringProperty($0, kTISPropertyInputSourceID) } ?? "")
        if state.withLock({ key == $0.sourceKey }) { return }
        let ascii = asciiSource.flatMap(layoutData).map { buildLayoutKeyMap(from: $0) } ?? [:]
        // A non-Latin layout (Hangul, Kana, Cyrillic) may still reach Latin letters through Option or other layers, but
        // shortcuts use the ASCII-capable layout first.
        let latin = current.flatMap { boolProperty($0, kTISPropertyInputSourceIsASCIICapable) } ?? true
        let own = current.flatMap(layoutData).map { buildLayoutKeyMap(from: $0) } ?? [:]
        let table = latin ? own.merging(ascii) { mine, _ in mine } : ascii.merging(own) { mine, _ in mine }
        let command = current.flatMap(layoutData).map(buildCommandKeyMap) ?? [:]
        // US-ANSI only when the system has no usable layout data; otherwise a missing character stays unresolved rather
        // than typing whatever sits at its US position on this layout.
        let map = table.isEmpty ? usANSILayoutKeys : table
        state.withLock { $0 = State(map: map, command: command, layoutID: id, sourceKey: key) }
    }

    func resolve(_ character: Character, withCommand: Bool = false) -> ResolvedKey? {
        if state.withLock({ $0.sourceKey == nil }) {
            if Thread.isMainThread {
                MainActor.assumeIsolated { refresh() }
            } else {
                DispatchQueue.main.sync { refresh() }
            }
        }
        return state.withLock { (withCommand ? $0.command[character] : nil) ?? $0.map[character] }
    }

    var currentLayoutID: String { state.withLock { $0.layoutID } }

    private func stringProperty(_ source: TISInputSource, _ key: CFString) -> String? {
        TISGetInputSourceProperty(source, key).map { pointer in
            Unmanaged<CFString>.fromOpaque(pointer).takeUnretainedValue() as String
        }
    }
    private func boolProperty(_ source: TISInputSource, _ key: CFString) -> Bool? {
        TISGetInputSourceProperty(source, key).map { pointer in
            CFBooleanGetValue(Unmanaged<CFBoolean>.fromOpaque(pointer).takeUnretainedValue())
        }
    }
    private func layoutData(_ source: TISInputSource) -> Data? {
        TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData).map { pointer in
            Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        }
    }
}

/// Key code and layer modifiers that type `character` on the current layout, or the US-ANSI position when the layout
/// is unknown. `withCommand`: the key of a shortcut with cmd.
/// Safe from any thread; the first call off the main thread waits for the main thread to build the table.
public func resolveLayoutKey(for character: Character, withCommand: Bool = false) -> ResolvedKey? {
    KeyboardLayoutCache.shared.resolve(character, withCommand: withCommand)
}
