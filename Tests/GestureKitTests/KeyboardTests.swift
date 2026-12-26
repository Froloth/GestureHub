import Testing
@testable import GestureCore
@testable import SimulatorEngine
@testable import GestureKit

@Test func hangulSyllablesBecomeTwoSetKeys() {
    #expect(Hangul.keys(for: "안") == "dks")
    #expect(Hangul.keys(for: "녕") == "sud")
    #expect(Hangul.keys(for: "값") == "rkqt")
    #expect(Hangul.keys(for: "뛰") == "Enl")
    #expect(Hangul.keys(for: "닭") == "ekfr")
    #expect(Hangul.keys(for: "ㄲ") == "R")
    #expect(Hangul.keys(for: "ㅢ") == "ml")
    #expect(Hangul.keys(for: "A") == nil)
}

@Test func textIsSplitIntoLatinHangulAndPasteSegments() {
    let segments = TextSegment.split("Hi 안녕, 1!こん")
    var kinds: [String] = []
    for s in segments {
        switch s {
        case .keys(let strokes, let script): kinds.append("\(script):\(strokes.count)")
        case .paste(let text): kinds.append("paste:\(text)")
        }
    }
    // "Hi "(latin 3) "안녕, 1!"(hangul: ㅇㅏㄴ ㄴㅕㅇ 6키 + ", 1!" 4키 = 10) "こん"(붙여넣기)
    #expect(kinds == ["latin:3", "hangul:10", "paste:こん"])
    // 공백·기호만 있으면 언어를 바꾸지 않는 neutral 조각이다.
    #expect(TextSegment.split(" 123!") == [.keys(Keyboard.strokes(for: " 123!"), script: .neutral)])
}

@Test func keyboardIdentifiersAreParsed() {
    let k = InputKeyboard("ja_JP-Romaji@sw=QWERTY-Japanese;hw=Automatic")
    #expect(k.mode == "ja_JP-Romaji")
    #expect(k.language == "ja")
    #expect(!k.isLatinLike)
    #expect(InputKeyboard("en_US@sw=QWERTY;hw=Automatic").isLatinLike)
    #expect(InputKeyboard("emoji@sw=Emoji").isEmoji)
}

@Test func autoModePastesNonLatinAndMergesSurroundingSpaces() {
    func describe(_ segments: [TextSegment]) -> [String] {
        segments.map {
            switch $0 {
            case .keys(let strokes, let script): return "\(script):\(strokes.count)"
            case .paste(let text): return "paste:\(text)"
            }
        }
    }
    // 한글은 붙여넣기, 영문 조각은 키(앞뒤 공백·기호 포함 한 묶음). 붙여넣기 사이·뒤에 낀 공백은 붙여넣기에 합친다.
    #expect(describe(TextSegment.split("Hi 안녕, Hub こん 😀 끝", hangulAsKeys: false))
            == ["latin:3", "paste:안녕", "latin:6", "paste:こん 😀 끝"])
    // 붙여넣기 뒤 끝까지 이어지는 기호도 합친다.
    #expect(describe(TextSegment.split("가!", hangulAsKeys: false)) == ["paste:가!"])
    // 영문만 있으면 붙여넣기가 없다.
    #expect(describe(TextSegment.split("a b", hangulAsKeys: false)) == ["latin:3"])
}

private struct RecordedKey: Equatable {
    var usage: UInt32
    var down: Bool
}

@Test func shiftCommandShortcutReleasesShiftAndBlocksOrphanKeyUps() {
    let forwarder = MacKeyboardForwarder()
    var sent: [RecordedKey] = []
    let record: (UInt32, Bool) -> Bool = { u, d in
        sent.append(RecordedKey(usage: u, down: d))
        return true
    }

    let lShiftFlags = MacKeyboardForwarder.shiftMask | MacKeyboardForwarder.deviceLeftShiftMask
    let lCmdFlags = MacKeyboardForwarder.commandMask | MacKeyboardForwarder.deviceLeftCommandMask

    // 1. ⇧ 먼저 누름 → 0xE1 down 전송
    #expect(forwarder.handle(.init(kind: .flagsChanged, keyCode: 0x38, rawModifierFlags: lShiftFlags), send: record))
    #expect(sent == [.init(usage: Keyboard.leftShift, down: true)])

    // 2. ⌘ 추가로 누름(⇧⌘A 등) → 시뮬레이터에 눌려 있던 0xE1 즉시 해제, 호스트 단축키로 넘김(false)
    #expect(!forwarder.handle(.init(kind: .flagsChanged, keyCode: 0x37, rawModifierFlags: lShiftFlags | lCmdFlags), send: record))
    #expect(sent == [
        .init(usage: Keyboard.leftShift, down: true),
        .init(usage: Keyboard.leftShift, down: false),
    ])
    #expect(forwarder.pressedUsages.isEmpty)

    // 3. A 누름(⇧⌘A) → 호스트 단축키로 넘기고 시뮬레이터로 보내지 않음
    #expect(!forwarder.handle(.init(kind: .keyDown, keyCode: 0x00, rawModifierFlags: lShiftFlags | lCmdFlags), send: record))
    // 4. ⌘를 누른 채 ⇧ 먼저 뗌 → 이미 해제돼 있으므로 누락 없음
    #expect(!forwarder.handle(.init(kind: .flagsChanged, keyCode: 0x38, rawModifierFlags: lCmdFlags), send: record))
    // 5. ⌘ 뗌 → 고아 Command up(0xE3) 나가지 않음
    #expect(!forwarder.handle(.init(kind: .flagsChanged, keyCode: 0x37, rawModifierFlags: 0), send: record))
    // 6. A 뗌(⌘를 먼저 뗀 뒤) → 고아 A up(0x04) 나가지 않음
    #expect(!forwarder.handle(.init(kind: .keyUp, keyCode: 0x00, rawModifierFlags: 0), send: record))
    #expect(sent.count == 2)

    // 7. 이어서 한글 ㄱ(r, keyCode 0x0F → usage 0x15) 입력 → Shift 고착(ㄲ) 없이 순수 0x15만 전달됨
    sent.removeAll()
    #expect(forwarder.handle(.init(kind: .keyDown, keyCode: 0x0F, rawModifierFlags: 0), send: record))
    #expect(forwarder.handle(.init(kind: .keyUp, keyCode: 0x0F, rawModifierFlags: 0), send: record))
    #expect(sent == [
        .init(usage: 0x15, down: true),
        .init(usage: 0x15, down: false),
    ])
    #expect(forwarder.pressedUsages.isEmpty)
}

@Test func shiftHeldPastCommandReleaseReassertsForSubsequentTyping() {
    let forwarder = MacKeyboardForwarder()
    var sent: [RecordedKey] = []
    let record: (UInt32, Bool) -> Bool = { u, d in
        sent.append(RecordedKey(usage: u, down: d))
        return true
    }

    let lShiftFlags = MacKeyboardForwarder.shiftMask | MacKeyboardForwarder.deviceLeftShiftMask
    let lCmdFlags = MacKeyboardForwarder.commandMask | MacKeyboardForwarder.deviceLeftCommandMask

    forwarder.handle(.init(kind: .flagsChanged, keyCode: 0x38, rawModifierFlags: lShiftFlags), send: record)
    forwarder.handle(.init(kind: .flagsChanged, keyCode: 0x37, rawModifierFlags: lShiftFlags | lCmdFlags), send: record)
    sent.removeAll()

    // ⇧를 계속 누른 채 ⌘만 떼면 0xE1이 다시 복원되어 다음 Shift+ㄱ(ㄲ)이 정상 입력된다.
    #expect(!forwarder.handle(.init(kind: .flagsChanged, keyCode: 0x37, rawModifierFlags: lShiftFlags), send: record))
    #expect(sent == [.init(usage: Keyboard.leftShift, down: true)])

    forwarder.handle(.init(kind: .keyDown, keyCode: 0x0F, rawModifierFlags: lShiftFlags), send: record)
    forwarder.handle(.init(kind: .keyUp, keyCode: 0x0F, rawModifierFlags: lShiftFlags), send: record)
    forwarder.handle(.init(kind: .flagsChanged, keyCode: 0x38, rawModifierFlags: 0), send: record)

    #expect(sent == [
        .init(usage: Keyboard.leftShift, down: true),
        .init(usage: 0x15, down: true),
        .init(usage: 0x15, down: false),
        .init(usage: Keyboard.leftShift, down: false),
    ])
    #expect(forwarder.pressedUsages.isEmpty)
}

@Test func leftAndRightShiftIndependentReleaseNeverSticksEitherShift() {
    let forwarder = MacKeyboardForwarder()
    var sent: [RecordedKey] = []
    let record: (UInt32, Bool) -> Bool = { u, d in
        sent.append(RecordedKey(usage: u, down: d))
        return true
    }

    let leftOnly = MacKeyboardForwarder.shiftMask | MacKeyboardForwarder.deviceLeftShiftMask
    let both = MacKeyboardForwarder.shiftMask | MacKeyboardForwarder.deviceLeftShiftMask | MacKeyboardForwarder.deviceRightShiftMask
    let rightOnly = MacKeyboardForwarder.shiftMask | MacKeyboardForwarder.deviceRightShiftMask

    // 좌 Shift 누름 → 우 Shift 추가 누름 → 좌 Shift만 먼저 뗌 → 우 Shift 마저 뗌
    forwarder.handle(.init(kind: .flagsChanged, keyCode: 0x38, rawModifierFlags: leftOnly), send: record)
    forwarder.handle(.init(kind: .flagsChanged, keyCode: 0x3C, rawModifierFlags: both), send: record)
    forwarder.handle(.init(kind: .flagsChanged, keyCode: 0x38, rawModifierFlags: rightOnly), send: record)
    forwarder.handle(.init(kind: .flagsChanged, keyCode: 0x3C, rawModifierFlags: 0), send: record)

    #expect(sent == [
        .init(usage: Keyboard.leftShift, down: true),
        .init(usage: Keyboard.rightShift, down: true),
        .init(usage: Keyboard.leftShift, down: false),
        .init(usage: Keyboard.rightShift, down: false),
    ])
    #expect(forwarder.pressedUsages.isEmpty)
}

@Test func keyDownReconcilesMissedShiftUpAndPreHeldShiftDown() {
    let forwarder = MacKeyboardForwarder()
    var sent: [RecordedKey] = []
    let record: (UInt32, Bool) -> Bool = { u, d in
        sent.append(RecordedKey(usage: u, down: d))
        return true
    }

    let lShiftFlags = MacKeyboardForwarder.shiftMask | MacKeyboardForwarder.deviceLeftShiftMask

    // 1. Shift down 뒤 포커스 이동 등으로 flagsChanged(up)를 놓친 상태에서 Shift 없이 ㄱ(0x0F)을 누르면
    //    0x15 down 직전에 자동으로 0xE1 up이 먼저 전송되어 ㄲ 오입력을 막는다.
    forwarder.handle(.init(kind: .flagsChanged, keyCode: 0x38, rawModifierFlags: lShiftFlags), send: record)
    sent.removeAll()

    forwarder.handle(.init(kind: .keyDown, keyCode: 0x0F, rawModifierFlags: 0), send: record)
    forwarder.handle(.init(kind: .keyUp, keyCode: 0x0F, rawModifierFlags: 0), send: record)
    #expect(sent == [
        .init(usage: Keyboard.leftShift, down: false),
        .init(usage: 0x15, down: true),
        .init(usage: 0x15, down: false),
    ])

    // 2. 반대로 포커스를 얻기 전부터 Shift를 누르고 있다가 바로 ㄱ(0x0F)을 누르면
    //    0x15 down 직전에 자동으로 0xE1 down이 먼저 전송되어 ㄲ이 정상 입력된다.
    sent.removeAll()
    forwarder.handle(.init(kind: .keyDown, keyCode: 0x0F, rawModifierFlags: lShiftFlags), send: record)
    forwarder.handle(.init(kind: .keyUp, keyCode: 0x0F, rawModifierFlags: lShiftFlags), send: record)
    forwarder.handle(.init(kind: .flagsChanged, keyCode: 0x38, rawModifierFlags: 0), send: record)
    #expect(sent == [
        .init(usage: Keyboard.leftShift, down: true),
        .init(usage: 0x15, down: true),
        .init(usage: 0x15, down: false),
        .init(usage: Keyboard.leftShift, down: false),
    ])
}

@Test func focusLossAndCapsLockHandlingStayConsistent() {
    let forwarder = MacKeyboardForwarder()
    var sent: [RecordedKey] = []
    let record: (UInt32, Bool) -> Bool = { u, d in
        sent.append(RecordedKey(usage: u, down: d))
        return true
    }

    let lShiftFlags = MacKeyboardForwarder.shiftMask | MacKeyboardForwarder.deviceLeftShiftMask
    forwarder.handle(.init(kind: .flagsChanged, keyCode: 0x38, rawModifierFlags: lShiftFlags), send: record)
    forwarder.handle(.init(kind: .keyDown, keyCode: 0x0F, rawModifierFlags: lShiftFlags), send: record)
    sent.removeAll()

    // 포커스 이탈(releaseAll) 시 눌린 일반 키(0x15)를 먼저 떼고 수정 키(0xE1)를 뗀다.
    forwarder.releaseAll(send: record)
    #expect(sent == [
        .init(usage: 0x15, down: false),
        .init(usage: Keyboard.leftShift, down: false),
    ])
    #expect(forwarder.pressedUsages.isEmpty)

    // 마우스 이동 시의 releaseStaleModifiers는 새 수정 키를 누르지 않는다.
    sent.removeAll()
    forwarder.releaseStaleModifiers(rawModifierFlags: MacKeyboardForwarder.optionMask, send: record)
    #expect(sent.isEmpty)

    // Caps Lock: syncInputSource == true(ignoreCapsLock: true)이면 보내지 않고, false이면 탭(down+up)만 보낸다.
    #expect(!forwarder.handle(.init(kind: .flagsChanged, keyCode: 0x39, rawModifierFlags: MacKeyboardForwarder.capsLockMask), ignoreCapsLock: true, send: record))
    #expect(sent.isEmpty)

    #expect(forwarder.handle(.init(kind: .flagsChanged, keyCode: 0x39, rawModifierFlags: MacKeyboardForwarder.capsLockMask), ignoreCapsLock: false, send: record))
    #expect(sent == [
        .init(usage: Keyboard.capsLock, down: true),
        .init(usage: Keyboard.capsLock, down: false),
    ])
    #expect(forwarder.pressedUsages.isEmpty)
}
