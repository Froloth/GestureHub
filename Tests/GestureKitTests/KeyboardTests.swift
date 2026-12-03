import Testing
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
