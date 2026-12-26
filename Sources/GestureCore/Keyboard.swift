import Foundation

/// 글자를 USB HID 키보드 usage(page 0x07, US 배열)로 바꾼다.
public enum Keyboard {
    public struct Stroke: Hashable, Sendable {
        public var usage: UInt32
        public var shift: Bool

        public init(usage: UInt32, shift: Bool) {
            self.usage = usage
            self.shift = shift
        }
    }

    public static let leftControl: UInt32 = 0xE0
    public static let leftShift: UInt32 = 0xE1
    public static let leftOption: UInt32 = 0xE2
    public static let leftCommand: UInt32 = 0xE3
    public static let rightControl: UInt32 = 0xE4
    public static let rightShift: UInt32 = 0xE5
    public static let rightOption: UInt32 = 0xE6
    public static let rightCommand: UInt32 = 0xE7
    public static let capsLock: UInt32 = 0x39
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

extension Keyboard {
    /// Mac 가상 키코드(NSEvent.keyCode, SimulatorKit 매핑 테이블 호환) → USB HID 키보드 usage(페이지 0x07).
    public static func hidUsage(macKeyCode code: UInt16) -> UInt32? { macKeyCodes[code] }

    private static let macKeyCodes: [UInt16: UInt32] = [
        0x00: 0x04, 0x0B: 0x05, 0x08: 0x06, 0x02: 0x07, 0x0E: 0x08, 0x03: 0x09, 0x05: 0x0A, 0x04: 0x0B,
        0x22: 0x0C, 0x26: 0x0D, 0x28: 0x0E, 0x25: 0x0F, 0x2E: 0x10, 0x2D: 0x11, 0x1F: 0x12, 0x23: 0x13,
        0x0C: 0x14, 0x0F: 0x15, 0x01: 0x16, 0x11: 0x17, 0x20: 0x18, 0x09: 0x19, 0x0D: 0x1A, 0x07: 0x1B,
        0x10: 0x1C, 0x06: 0x1D,
        0x12: 0x1E, 0x13: 0x1F, 0x14: 0x20, 0x15: 0x21, 0x17: 0x22, 0x16: 0x23, 0x1A: 0x24, 0x1C: 0x25,
        0x19: 0x26, 0x1D: 0x27,
        0x24: 0x28, 0x35: 0x29, 0x33: 0x2A, 0x30: 0x2B, 0x31: 0x2C, 0x1B: 0x2D, 0x18: 0x2E, 0x21: 0x2F,
        0x1E: 0x30, 0x2A: 0x31, 0x29: 0x33, 0x27: 0x34, 0x32: 0x35, 0x2B: 0x36, 0x2F: 0x37, 0x2C: 0x38,
        0x34: 0x58, 0x39: 0x39,
        0x7A: 0x3A, 0x78: 0x3B, 0x63: 0x3C, 0x76: 0x3D, 0x60: 0x3E, 0x61: 0x3F, 0x62: 0x40, 0x64: 0x41,
        0x65: 0x42, 0x6D: 0x43, 0x67: 0x44, 0x6F: 0x45,
        0x69: 0x68, 0x6B: 0x69, 0x71: 0x6A, 0x6A: 0x6B, 0x40: 0x6C, 0x44: 0x6D, 0x4F: 0x6D, 0x50: 0x6E,
        0x5A: 0x6F,
        0x72: 0x75, 0x73: 0x4A, 0x74: 0x4B, 0x75: 0x4C, 0x77: 0x4D, 0x79: 0x4E,
        0x7C: 0x4F, 0x7B: 0x50, 0x7D: 0x51, 0x7E: 0x52,
        0x47: 0x53, 0x4B: 0x54, 0x43: 0x55, 0x4E: 0x56, 0x45: 0x57, 0x4C: 0x58,
        0x53: 0x59, 0x54: 0x5A, 0x55: 0x5B, 0x56: 0x5C, 0x57: 0x5D, 0x58: 0x5E, 0x59: 0x5F, 0x5B: 0x60,
        0x5C: 0x61, 0x52: 0x62, 0x41: 0x63, 0x51: 0x67,
        0x0A: 0x64, 0x6E: 0x65, 0x7F: 0x66, 0x5F: 0x85, 0x5D: 0x89, 0x5E: 0x87, 0x66: 0x91, 0x68: 0x90,
        0x3B: 0xE0, 0x38: 0xE1, 0x3A: 0xE2, 0x37: 0xE3, 0x3E: 0xE4, 0x3C: 0xE5, 0x3D: 0xE6, 0x36: 0xE7,
    ]

    /// 수정 키 이벤트(flagsChanged)의 키코드가 지금 눌린 상태인지 판단할 때 쓰는 usage 목록.
    public static func isModifier(usage: UInt32) -> Bool { (0xE0...0xE7).contains(usage) }
}

/// Mac 키보드 이벤트(NSEvent)의 raw 값 표현. AppKit 의존성 없이 수정 키·조합 키 상태 전이를 검증할 수 있다.
public struct MacKeyEvent: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case keyDown
        case keyUp
        case flagsChanged
    }

    public var kind: Kind
    public var keyCode: UInt16
    public var rawModifierFlags: UInt
    public var isARepeat: Bool

    public init(kind: Kind, keyCode: UInt16, rawModifierFlags: UInt, isARepeat: Bool = false) {
        self.kind = kind
        self.keyCode = keyCode
        self.rawModifierFlags = rawModifierFlags
        self.isARepeat = isARepeat
    }
}

/// Mac 하드웨어 키보드 입력을 시뮬레이터 HID 키 이벤트로 변환하며 눌린 일반 키·수정 키(Shift/Control/Option) 상태를 추적한다.
///
/// 해결하는 문제:
/// 1. `⇧`를 먼저 누른 뒤 `⌘` 단축키(`⇧⌘A`, `⇧⌘H`, `⇧⌘S` 등)를 누르고 `⌘`를 떼기 전에 `⇧`를 떼면,
///    단순 `.command` 필터가 `Shift up`을 버려 시뮬레이터 안에 Shift가 영구 고착되던 문제(ㄱ → ㄲ 입력 오류).
/// 2. `⌘A` 등을 뗄 때 눌린 적 없는 `Command up`·`A up`이 시뮬레이터로 새어 나가 `missing a sequence`를 일으키던 문제.
/// 3. 좌·우 Shift(`0x38`/`0x3C`)를 함께 누른 뒤 한쪽만 뗐을 때 `.shift` 플래그가 여전히 남아 `down: true`가 다시 가던 문제.
/// 4. 포커스 이탈(`resignFirstResponder`, 창 비활성화, 앱 전환, 3D/2D 스테이지 조작)이나 다음 `keyDown` 진입 시
///    실제 Mac 수정 키 상태와 시뮬레이터 수정 키 상태를 즉시 일치시켜 Shift 고착·반전을 원천 차단한다.
public final class MacKeyboardForwarder: @unchecked Sendable {
    // AppKit NSEvent.ModifierFlags (상위 독립 비트)
    public static let capsLockMask: UInt = 1 << 16
    public static let shiftMask: UInt    = 1 << 17
    public static let controlMask: UInt  = 1 << 18
    public static let optionMask: UInt   = 1 << 19
    public static let commandMask: UInt  = 1 << 20

    // IOKit IOLLEvent.h 장치별 좌·우 구분 비트(NSEvent.modifierFlags.rawValue 하위 비트)
    public static let deviceLeftControlMask: UInt  = 0x0000_0001
    public static let deviceLeftShiftMask: UInt    = 0x0000_0002
    public static let deviceRightShiftMask: UInt   = 0x0000_0004
    public static let deviceLeftCommandMask: UInt  = 0x0000_0008
    public static let deviceRightCommandMask: UInt = 0x0000_0010
    public static let deviceLeftOptionMask: UInt   = 0x0000_0020
    public static let deviceRightOptionMask: UInt  = 0x0000_0040
    public static let deviceRightControlMask: UInt = 0x0020_0000

    private let lock = NSLock()
    private var heldKeys: [UInt32] = []
    private var heldModifiers: Set<UInt32> = []

    public init() {}

    /// 지금 시뮬레이터 쪽에 눌린 채로 전달돼 있는 HID usage 집합.
    public var pressedUsages: Set<UInt32> {
        lock.lock()
        defer { lock.unlock() }
        return Set(heldKeys).union(heldModifiers)
    }

    /// 눌려 있던 모든 일반 키와 수정 키의 뗌(up) 이벤트를 순서대로 내보내고 상태를 비운다.
    public func releaseAll(send: (UInt32, Bool) -> Bool) {
        let actions: [(UInt32, Bool)] = {
            lock.lock()
            defer { lock.unlock() }
            guard !heldKeys.isEmpty || !heldModifiers.isEmpty else { return [] }
            var list: [(UInt32, Bool)] = heldKeys.reversed().map { ($0, false) }
            list += heldModifiers.sorted().map { ($0, false) }
            heldKeys.removeAll()
            heldModifiers.removeAll()
            return list
        }()
        for (usage, down) in actions {
            _ = send(usage, down)
        }
    }

    /// 마우스 이동·클릭·포커스 바깥 `flagsChanged` 등에서 현재 Mac 수정 키 플래그에 더 이상 없는 수정 키만 해제한다.
    /// (새 수정 키를 누르지는 않으므로 `⌥`·`⇧` 마우스 미리보기 중에 불필요한 수정 키 누름을 보내지 않는다.)
    public func releaseStaleModifiers(rawModifierFlags: UInt, send: (UInt32, Bool) -> Bool) {
        if (rawModifierFlags & Self.commandMask) != 0 {
            releaseAll(send: send)
            return
        }
        let toRelease: [UInt32] = {
            lock.lock()
            defer { lock.unlock() }
            guard !heldModifiers.isEmpty else { return [] }
            let desired = Self.desiredModifierUsages(rawFlags: rawModifierFlags, keyCode: nil, currentModifiers: heldModifiers)
            let stale = heldModifiers.subtracting(desired).sorted()
            for u in stale { heldModifiers.remove(u) }
            return stale
        }()
        for u in toRelease {
            _ = send(u, false)
        }
    }

    /// Mac 키 이벤트 하나를 처리한다. 시뮬레이터로 전달했거나 소비했으면 `true`, 호스트(단축키 등)로 넘기면 `false`.
    @discardableResult
    public func handle(
        _ event: MacKeyEvent,
        ignoreCapsLock: Bool = false,
        claimOnKeyDown: () -> Bool = { true },
        send: (UInt32, Bool) -> Bool
    ) -> Bool {
        // ⌘가 눌리는 순간 이미 시뮬레이터에 들어가 있던 Shift/Option/Control/일반 키를 즉시 모두 떼어
        // ⇧⌘A, ⇧⌘H, ⇧⌘S 등 호스트 단축키 도중이나 직후에 Shift가 시뮬레이터에 남지 않게 한다.
        if (event.rawModifierFlags & Self.commandMask) != 0 {
            releaseAll(send: send)
            return false
        }

        switch event.kind {
        case .flagsChanged:
            // Caps Lock (keyCode 57 = 0x39)
            if event.keyCode == 0x39 {
                releaseStaleModifiers(rawModifierFlags: event.rawModifierFlags, send: send)
                guard !ignoreCapsLock else { return false }
                _ = send(Keyboard.capsLock, true)
                return send(Keyboard.capsLock, false)
            }
            // ⌘를 방금 뗀 이벤트(0x37/0x36): Command up 자체는 시뮬레이터로 보내지 않되,
            // ⌘를 뗀 뒤에도 여전히 ⇧·⌥·⌃를 누르고 있으면 지금 실제 상태에 맞춰 복구한다.
            if event.keyCode == 0x37 || event.keyCode == 0x36 {
                let actions = reconcileModifierActions(rawFlags: event.rawModifierFlags, keyCode: nil)
                return performActions(actions, send: send) && false
            }
            guard let usage = Keyboard.hidUsage(macKeyCode: event.keyCode), Keyboard.isModifier(usage: usage) else {
                releaseStaleModifiers(rawModifierFlags: event.rawModifierFlags, send: send)
                return false
            }
            let actions = reconcileModifierActions(rawFlags: event.rawModifierFlags, keyCode: event.keyCode)
            _ = performActions(actions, send: send)
            return true

        case .keyDown:
            guard let usage = Keyboard.hidUsage(macKeyCode: event.keyCode), !Keyboard.isModifier(usage: usage) else {
                return false
            }
            if !claimOnKeyDown() {
                releaseAll(send: send)
                return true
            }
            // 일반 키를 보내기 직전 항상 현재 NSEvent.modifierFlags와 시뮬레이터 수정 키 상태를 동기화한다.
            // 혹시 이전에 Shift가 남아 있었는데 지금 Shift를 누르지 않았다면 여기서 먼저 Shift up이 나가고,
            // 반대로 포커스 진입 전부터 Shift를 누르고 있었다면 여기서 먼저 Shift down이 나간다.
            let modActions = reconcileModifierActions(rawFlags: event.rawModifierFlags, keyCode: nil)
            _ = performActions(modActions, send: send)

            let ok = send(usage, true)
            if ok {
                lock.lock()
                if !heldKeys.contains(usage) { heldKeys.append(usage) }
                lock.unlock()
            }
            return ok

        case .keyUp:
            releaseStaleModifiers(rawModifierFlags: event.rawModifierFlags, send: send)
            guard let usage = Keyboard.hidUsage(macKeyCode: event.keyCode), !Keyboard.isModifier(usage: usage) else {
                return false
            }
            let wasHeld: Bool = {
                lock.lock()
                defer { lock.unlock() }
                if let idx = heldKeys.firstIndex(of: usage) {
                    heldKeys.remove(at: idx)
                    return true
                }
                return false
            }()
            // 우리가 keyDown을 보낸 적이 있는 키만 keyUp을 보낸다(⌘A 직후 고아 keyUp 차단).
            guard wasHeld else { return false }
            return send(usage, false)
        }
    }

    private func reconcileModifierActions(rawFlags: UInt, keyCode: UInt16?) -> [(UInt32, Bool)] {
        lock.lock()
        defer { lock.unlock() }
        let desired = Self.desiredModifierUsages(rawFlags: rawFlags, keyCode: keyCode, currentModifiers: heldModifiers)
        var actions: [(UInt32, Bool)] = []
        for u in heldModifiers.subtracting(desired).sorted() {
            heldModifiers.remove(u)
            actions.append((u, false))
        }
        for u in desired.subtracting(heldModifiers).sorted() {
            heldModifiers.insert(u)
            actions.append((u, true))
        }
        return actions
    }

    @discardableResult
    private func performActions(_ actions: [(UInt32, Bool)], send: (UInt32, Bool) -> Bool) -> Bool {
        var allSucceeded = true
        for (usage, down) in actions {
            let ok = send(usage, down)
            if !ok {
                allSucceeded = false
                if down {
                    lock.lock()
                    heldModifiers.remove(usage)
                    lock.unlock()
                }
            }
        }
        return allSucceeded
    }

    /// rawModifierFlags(독립 마스크 + 장치별 좌·우 마스크)로부터 지금 시뮬레이터에 눌려 있어야 할 수정 키 usage 집합을 계산한다.
    static func desiredModifierUsages(rawFlags: UInt, keyCode: UInt16?, currentModifiers: Set<UInt32>) -> Set<UInt32> {
        var result: Set<UInt32> = []

        // Shift (0xE1 Left, 0xE5 Right)
        if (rawFlags & shiftMask) != 0 {
            let left = (rawFlags & deviceLeftShiftMask) != 0
            let right = (rawFlags & deviceRightShiftMask) != 0
            if left || right {
                if left { result.insert(Keyboard.leftShift) }
                if right { result.insert(Keyboard.rightShift) }
            } else if keyCode == 0x3C {
                result.insert(Keyboard.rightShift)
            } else if keyCode == 0x38 {
                result.insert(Keyboard.leftShift)
            } else if currentModifiers.contains(Keyboard.rightShift) {
                result.insert(Keyboard.rightShift)
            } else {
                result.insert(Keyboard.leftShift)
            }
        }

        // Control (0xE0 Left, 0xE4 Right)
        if (rawFlags & controlMask) != 0 {
            let left = (rawFlags & deviceLeftControlMask) != 0
            let right = (rawFlags & deviceRightControlMask) != 0
            if left || right {
                if left { result.insert(Keyboard.leftControl) }
                if right { result.insert(Keyboard.rightControl) }
            } else if keyCode == 0x3E {
                result.insert(Keyboard.rightControl)
            } else if keyCode == 0x3B {
                result.insert(Keyboard.leftControl)
            } else if currentModifiers.contains(Keyboard.rightControl) {
                result.insert(Keyboard.rightControl)
            } else {
                result.insert(Keyboard.leftControl)
            }
        }

        // Option (0xE2 Left, 0xE6 Right)
        if (rawFlags & optionMask) != 0 {
            let left = (rawFlags & deviceLeftOptionMask) != 0
            let right = (rawFlags & deviceRightOptionMask) != 0
            if left || right {
                if left { result.insert(Keyboard.leftOption) }
                if right { result.insert(Keyboard.rightOption) }
            } else if keyCode == 0x3D {
                result.insert(Keyboard.rightOption)
            } else if keyCode == 0x3A {
                result.insert(Keyboard.leftOption)
            } else if currentModifiers.contains(Keyboard.rightOption) {
                result.insert(Keyboard.rightOption)
            } else {
                result.insert(Keyboard.leftOption)
            }
        }

        return result
    }
}
