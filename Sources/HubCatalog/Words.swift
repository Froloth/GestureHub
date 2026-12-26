import Foundation

/// English words, as the search compares them.
enum Words {
    static func split(_ text: String) -> [String] {
        let plain = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .replacingOccurrences(of: "\u{2019}", with: "'")
        return plain.split { !$0.isLetter && !$0.isNumber && $0 != "'" }.compactMap { word in
            let stem = word.split(separator: "'").first.map(String.init)
            // `can't` and `doesn't` say no; the rest of a word after an apostrophe says nothing.
            return word.hasSuffix("n't") ? "not" : stem
        }
    }

    /// One form for screenshot, screenshots; rotate, rotating, rotated.
    static func stem(_ word: String) -> String {
        guard word.count > 3 else { return word }
        var stem = word
        if stem.hasSuffix("ies") {
            stem = stem.dropLast(3) + "y"
        } else if stem.hasSuffix("ie") {
            // `cookies` has lost the same three letters.
            stem = stem.dropLast(2) + "y"
        } else if ["sses", "xes", "zes", "ches", "shes"].contains(where: stem.hasSuffix) {
            stem.removeLast(2)
        } else if stem.hasSuffix("s"), !["ss", "us", "is"].contains(where: stem.hasSuffix) {
            stem.removeLast()
        }
        for ending in ["ing", "ed"] where stem.hasSuffix(ending) && stem.count >= ending.count + 2
            && !stem.hasSuffix("eed") {
            stem.removeLast(ending.count)
            // `using` and `used` are `use`. What is left of a longer word needs no vowel: both sides lose it.
            if stem.count == 2 { return stem + "e" }
            let last = stem.suffix(2)
            if last.count == 2, last.first == last.last, !["l", "s"].contains(last.last) { stem.removeLast() }
            break
        }
        if stem.count > 3, stem.hasSuffix("e") { stem.removeLast() }
        return stem
    }

    /// Words of a direction. A name with the other one is no answer.
    static let opposites = ["up": "down", "down": "up", "in": "out", "out": "in", "on": "off", "off": "on"]

    private static let functionWords = """
        a about after again all also am an and any are as at be been before being but by can could did do does doing
        during each either every few for from had has have having he her here hers him his how i if into is it its
        itself just let like may me might mine more most must my of once one only onto or other our over own per please
        shall she should so some such than that the their them then there these they this those through to too under
        until upon us very was we were what when where whether which while who whom whose why will with within would you
        your yours
        """
    /// They carry no intent. `not`, `no` and `without` do.
    static let function: Set<String> = Set(functionWords.split(whereSeparator: \.isWhitespace).map(String.init))

    /// Words that go with every feature: take a screenshot, simulate a swipe, on the phone. They count only for the
    /// order.
    static let light = Set("""
        take get make use show see want need possible way perform feature first
        simulator simulate simulated simulation emulator phone
        """.split { $0 == " " || $0 == "\n" }.map { stem(String($0)) })
}
