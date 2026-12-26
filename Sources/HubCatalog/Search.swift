import Foundation

/// Finds entries by the words of an intent.
final class Search: Sendable {
    /// An entry, and the variants that have all words. nil: the words fit the whole entry.
    struct Hit {
        let entry: Entry
        let variants: [Variant]?
    }

    enum Answer {
        case hits([Hit])
        /// The best match first.
        case none(closest: [Hit], unknown: [String], isEnglish: Bool)
    }

    private let indexes: [Index]
    /// The stems of all words that name a place.
    private let places: Set<String>

    /// What the caller can use, or must know that it cannot, comes before what another list has.
    init(_ entries: [Entry], on list: ToolList = .new) {
        func isServed(_ entry: Entry) -> Bool {
            !entry.names(on: list).isEmpty || entry.commands.contains { $0.list.program == list.program }
        }
        let names = ProperNames(entries)
        places = Set(entries.flatMap(\.places).flatMap(Words.split).map(Words.stem))
        let served = entries.filter(isServed)
        let tools = Set(served.map(\.tool)), documents = Set(served.flatMap(\.shape.nested).compactMap(\.document))
        indexes = entries.map { entry in
            let isOwn = switch entry.kind {
            case .unsupported: entry.about?.contains(list) ?? tools.contains(entry.tool)
            case .document: documents.contains(entry.tool)
            default: isServed(entry)
            }
            return Index(entry, isOwn: isOwn, on: list, names)
        }
    }

    func find(_ query: String) -> Answer {
        var intent = Intent(query, places: places)
        // `a web page in the simulator` names two places. The entries that have both come first.
        intent.placeCount = indexes.map { $0.placeCount(intent) }.max() ?? 0
        let hits = indexes.enumerated().compactMap { offset, index in
            // The whole name of an entry finds it on every list.
            index.match(intent, query: query).map { found in
                (hit: found.hit, rank: found.score >= Index.wholeName ? 0 : index.rank(intent), score: found.score,
                 offset: offset)
            }
        }
        // What only another place can do is no answer for this one. It stays among the closest entries.
        if hits.contains(where: { $0.rank < Index.elsewhere }) {
            return .hits(hits.sorted { ($0.rank, $1.score, $0.offset) < ($1.rank, $0.score, $1.offset) }.map(\.hit))
        }
        let unknown = intent.spelled.filter { word in
            intent.needed.contains(Words.stem(word)) && !indexes.contains { $0.knows(Words.stem(word)) }
        }
        let isKnown = intent.needed.contains { term in indexes.contains { $0.knows(term) } }
        return .none(closest: closest(intent), unknown: Catalog.unique(unknown),
                     isEnglish: intent.isLatin && (isKnown || intent.needed.isEmpty))
    }

    /// The entries with the most telling words: one that few entries have counts more than one that many have. Those of
    /// the caller's own list come first here too.
    private func closest(_ intent: Intent) -> [Hit] {
        let terms = Catalog.unique(intent.needed)
        let rarity = Dictionary(uniqueKeysWithValues: terms.map { term in
            let owners = indexes.count { $0.knows(term) }
            return (term, owners == 0 ? 0 : log(1 + Double(indexes.count) / Double(owners)))
        })
        let all = indexes.enumerated().compactMap { offset, index in
            index.closest(intent, rarity).map { found in
                (hit: found.hit, score: found.score * (index.isThere(intent) ? 1 : 0.25),
                 rank: index.rank(intent) % Index.elsewhere, offset: offset)
            }
        }
        return all.sorted { ($0.rank, $1.score, $0.offset) < ($1.rank, $0.score, $1.offset) }.map(\.hit)
    }
}

/// The words of a query, by what they can say.
struct Intent {
    /// All words, to compare them with a name.
    let words: [String]
    /// In the form of the caller, without the words that carry no intent.
    let spelled: [String]
    /// The terms that a hit must have.
    let needed: [String]
    /// The terms that count for the order.
    let terms: [String]
    /// `up`, `off`: they separate two operations, and they stand in many sentences without a meaning.
    let directions: [String]
    /// The words that name a place, such as `simulator`. They choose between entries and are no part of what these do.
    let places: Set<String>
    /// The most of these places that one entry has.
    var placeCount = 0
    /// Accents, quotes and dashes of an English text are fine; letters of another script are not.
    let isLatin: Bool

    init(_ query: String, places known: Set<String> = []) {
        isLatin = query.unicodeScalars.allSatisfy { !$0.properties.isAlphabetic || $0.value < 0x250 }
        words = Words.split(query)
        spelled = words.filter { !Words.function.contains($0) && Words.opposites[$0] == nil }
        directions = words.filter { Words.opposites[$0] != nil }
        terms = spelled.map(Words.stem)
        // A number is a value of the call: 60 degrees, status 503.
        let named = Set(words.map(Words.stem)).intersection(known)
        places = named
        let all = terms.filter { !Words.light.contains($0) && Double($0) == nil }
        let own = all.allSatisfy(named.contains) ? all : all.filter { !named.contains($0) }
        needed = own.isEmpty ? (terms.isEmpty ? directions : terms) : own
    }
}

/// The words of one entry, each with a weight. Those of a variant are apart, so that two variants together make no hit.
private struct Index {
    private let entry: Entry
    private let servedNames: [OldName]
    /// The caller's list has it, or it says what that list does not have.
    let isOwn: Bool
    private let common: [String: Int]
    private let variants: [(variant: Variant, words: [String: Int])]
    /// The old names and commands that stand for one variant, in words.
    private let names: [(name: [String], value: String)]
    /// Stems of the words that the caller must say to mean this missing feature.
    private let scope: Set<String>
    /// Stems of the words that name where the entry works.
    private let places: Set<String>
    /// Added to the rank of an entry of another place than the query names.
    static let elsewhere = 10
    /// The stems of each phrase of a person.
    private let phrases: [Set<String>]
    /// More than the words of a query can give.
    static let wholeName = 1_000

    init(_ entry: Entry, isOwn: Bool, on list: ToolList, _ proper: ProperNames) {
        servedNames = entry.names(on: list)
        self.entry = entry
        self.isOwn = isOwn
        phrases = entry.phrases.map { phrase in
            let words = Words.split(phrase).filter { !Words.function.contains($0) && Words.opposites[$0] == nil }
            return Set(words.map(Words.stem))
        }
        places = Set(entry.places.flatMap(Words.split).map(Words.stem))
        scope = Set(entry.scope.flatMap(Words.split).map(Words.stem))
        let shape = entry.shape
        // A name that stands for one variant belongs to that one.
        func called(_ variant: Variant?) -> [String] {
            func isOwn(_ preset: [String: Constant]) -> Bool {
                shape.selector.flatMap { preset[$0.name]?.text } == variant?.value.name
            }
            return entry.spoken.filter { isOwn($0.preset) }.map(\.name)
                + entry.commands.filter { isOwn($0.preset) }.map { $0.words.joined(separator: " ") }
        }
        var words = Weights()
        words.add([entry.action], 8, isName: true)
        words.add(entry.keywords + called(nil), 6, isName: true)
        words.add([entry.tool], 4, isName: true)
        words.add([entry.purpose], 3)
        // A document has the names of many features inside. They must not lead to it.
        words.add(entry.kind == .document ? shape.fields : shape.fields.flatMap(\.withNested))
        if entry.kind != .document { words.add(kindsOf: shape.fields) }
        words.add(proper.all(in: entry.prose + shape.fields.flatMap(\.prose)), 1, isName: true)
        common = words.all
        names = shape.variants.flatMap { variant in
            called(variant).map { (Words.split($0), variant.value.name) }
        }
        variants = shape.variants.map { variant in
            var own = Weights()
            own.add(variant.keywords + called(variant), 6, isName: true)
            own.add([variant.value.name] + variant.value.old, 5, isName: true)
            own.add([variant.purpose], 3)
            own.add(entry.kind == .document ? variant.fields : variant.fields.flatMap(\.withNested))
            if entry.kind != .document { own.add(kindsOf: variant.fields) }
            own.add(proper.all(in: variant.fields.flatMap(\.prose)), 1, isName: true)
            return (variant, own.all.merging(words.all) { max($0, $1) })
        }
    }

    /// First what the list of the caller has or lacks, then what another one has, and last what is missing elsewhere.
    func rank(_ intent: Intent) -> Int {
        let isMeant = scope.isEmpty || intent.words.contains { scope.contains(Words.stem($0)) }
        return (isMeant ? isOwn ? 0 : 1 : 2) + (isThere(intent) ? 0 : Self.elsewhere)
    }

    func isThere(_ intent: Intent) -> Bool {
        places.isEmpty || placeCount(intent) >= intent.placeCount
    }

    /// An entry also has the place that a phrase of it names, when the query says the whole phrase.
    func placeCount(_ intent: Intent) -> Int {
        if intent.places.isEmpty { return 0 }
        let words = Set(intent.words.map(Words.stem))
        let said = phrases.filter { $0.subtracting(intent.places).count > 1 && $0.isSubset(of: words) }
        return said.reduce(places) { $0.union($1) }.intersection(intent.places).count
    }

    func knows(_ term: String) -> Bool {
        common[term] != nil || variants.contains { $0.words[term] != nil } || phrases.contains { $0.contains(term) }
    }

    /// The words of an entry together with those of the one phrase that fits the query best. Two phrases never join.
    private func spoken(_ words: [String: Int], _ intent: Intent) -> [String: Int] {
        let terms = Set(intent.terms)
        let near = phrases.filter { !$0.isDisjoint(with: terms) }.map { phrase in
            // The whole phrase in the query is a strong sign, a single word of it a weak one.
            let isWhole = phrase.count > 1 && phrase.isSubset(of: terms)
            let own = Dictionary(uniqueKeysWithValues: phrase.map { ($0, isWhole ? 6 : 2) })
            return own.merging(words) { max($0, $1) }
        }
        return near.max { left, right in
            let covers = (Self.covers(left, intent), Self.covers(right, intent))
            return covers.0 == covers.1 ? Self.score(left, intent) < Self.score(right, intent) : covers.1
        } ?? words
    }

    /// The variants that have every word, or the whole entry when it has them without its variants.
    func match(_ intent: Intent, query: String) -> (hit: Search.Hit, score: Int)? {
        if let name = servedNames.first(where: { $0.name == query }) {
            let selected = variants.map(\.variant).filter { name.selects($0, of: entry.shape) }
            let path = selected.count == variants.count ? nil : selected
            return (Search.Hit(entry: entry, variants: path), Self.wholeName + 1)
        }
        // `save_state` and `saved_states` have the same stems and are two operations.
        let named = Set(names.filter { $0.name == intent.words }.map(\.value))
        if !named.isEmpty {
            let own = variants.map(\.variant).filter { named.contains($0.value.name) }
            return (Search.Hit(entry: entry, variants: own), Self.wholeName)
        }
        guard !intent.needed.isEmpty else { return nil }
        let shared = spoken(common, intent)
        if variants.isEmpty {
            guard Self.covers(shared, intent), !Self.isOpposite(shared, intent) else { return nil }
            return (Search.Hit(entry: entry, variants: nil), Self.score(shared, intent))
        }
        let all: [(variant: Variant, words: [String: Int])] = variants.map { ($0.variant, spoken($0.words, intent)) }
        let own = all.filter { Self.covers($0.words, intent) && !Self.isOpposite($0.words, intent) }
        guard !own.isEmpty else { return nil }
        let score = own.map { Self.score($0.words, intent) }.max() ?? 0
        // `pool up`: the entry has `pool`, and only one operation has `up`.
        let directed = own.filter { variant in intent.directions.contains { variant.words[$0] != nil } }
        if !directed.isEmpty, directed.count < variants.count {
            return (Search.Hit(entry: entry, variants: directed.map(\.variant)), score)
        }
        // One that does the reverse stays out, also when all others fit.
        let isReversed = all.contains { Self.isOpposite($0.words, intent) }
        let isWhole = !isReversed && (Self.covers(shared, intent) || own.count == variants.count)
        return (Search.Hit(entry: entry, variants: isWhole ? nil : own.map(\.variant)), score)
    }

    func closest(_ intent: Intent, _ rarity: [String: Double]) -> (hit: Search.Hit, score: Double)? {
        func score(_ words: [String: Int]) -> Double {
            rarity.reduce(0) { $0 + $1.value * Double(words[$1.key] ?? 0) } + Double(Self.joined(words, intent.needed))
        }
        let base = score(spoken(common, intent))
        let best = variants.map { ($0.variant, score(spoken($0.words, intent))) }.max { $0.1 < $1.1 }
        if let best, best.1 > base { return (Search.Hit(entry: entry, variants: [best.0]), best.1) }
        return base > 0 ? (Search.Hit(entry: entry, variants: nil), base) : nil
    }

    // MARK: Terms

    /// Two words match one name that joins them: `screen shot`.
    private static func covers(_ words: [String: Int], _ intent: Intent) -> Bool {
        let terms = intent.needed
        return terms.indices.allSatisfy { position in
            if words[terms[position]] != nil { return true }
            let before = position > 0 && words[terms[position - 1] + terms[position]] != nil
            return before || position + 1 < terms.count && words[terms[position] + terms[position + 1]] != nil
        }
    }

    /// It does the reverse of what the caller wants: `pool down` for `pool up`.
    private static func isOpposite(_ words: [String: Int], _ intent: Intent) -> Bool {
        intent.directions.contains { word in
            words[word] == nil && (Words.opposites[word].map { words[$0] != nil } ?? false)
        }
    }

    private static func joined(_ words: [String: Int], _ terms: [String]) -> Int {
        zip(terms, terms.dropFirst()).reduce(0) { $0 + (words[$1.0 + $1.1] ?? 0) }
    }

    private static func score(_ words: [String: Int], _ intent: Intent) -> Int {
        (intent.terms + intent.directions).reduce(joined(words, intent.terms)) { $0 + (words[$1] ?? 0) }
    }
}

/// Words with the highest weight that a place gives them.
private struct Weights {
    var all: [String: Int] = [:]

    /// Only a name says which way something goes. In a sentence `on` and `up` mean nothing.
    mutating func add(_ texts: [String], _ weight: Int, isName: Bool = false) {
        for word in texts.flatMap(Words.split) where isName || Words.opposites[word] == nil {
            all[Words.stem(word), default: 0] = max(all[Words.stem(word)] ?? 0, weight)
        }
    }

    mutating func add(_ fields: [Parameter]) {
        add(fields.flatMap { $0.type.choices.flatMap { [$0.name] + $0.old } }, 2, isName: true)
        add(fields.map(\.name) + fields.flatMap { $0.old.map(\.name) }, 1, isName: true)
    }

    /// What the kinds of the objects inside do, such as those of `actions`: a caller looks for "drag", not for a list.
    mutating func add(kindsOf fields: [Parameter]) {
        let kinds = fields.flatMap(\.type.shapes).flatMap(\.kinds)
        add(kinds.flatMap { [$0.purpose] + $0.keywords }, 1)
    }
}

/// Programs, formats and products that stand only inside a sentence: "Vivaldi", "WebSocket", "simctl". A caller asks
/// for them by name. The other words of a sentence say nothing about what an entry does, so they are not searched.
private struct ProperNames {
    /// Words that some text has in lower case. They have a capital letter only as a title: Settings, New.
    private let ordinary: Set<String>
    private static let lowerWords = """
        avfoundation bmp csv curl devicectl dmg ffmpeg gif har heic hevc html ipa jpeg jpg json junit lldb lsappinfo
        m4a mov mp4 ndjson osascript pbcopy pbpaste pbsync pcm pdf plist png screencapture simctl speedscope svg tiff
        vcf wav xcodebuild xcrun xctest xctrace xml
        """
    /// Programs and formats that everyone writes in lower case.
    private static let lower: Set<String> = Set(lowerWords.split(whereSeparator: \.isWhitespace).map(String.init))

    init(_ entries: [Entry]) {
        var texts: [String] = []
        for entry in entries {
            texts.append(entry.purpose)
            texts += entry.prose
            texts += entry.shape.nested.flatMap(\.prose)
            texts += entry.shape.variants.map(\.purpose)
        }
        ordinary = Set(texts.flatMap(Self.tokens).map(\.word).filter { $0 == $0.lowercased() })
    }

    func all(in texts: [String]) -> [String] {
        let names = texts.flatMap(Self.tokens).filter { token in
            let plain = token.word.lowercased()
            if Self.lower.contains(plain) { return true }
            guard token.word != plain, !ordinary.contains(plain) else { return false }
            // The first word of a sentence always has a capital letter. A second one, as in JavaScript, is a name.
            return !token.isFirst || token.word.dropFirst().contains { $0.isUppercase || $0.isNumber }
        }
        return Catalog.unique(names.map(\.word))
    }

    private static func tokens(_ text: String) -> [(word: String, isFirst: Bool)] {
        var isFirst = true
        return text.split { $0 == " " || $0 == "\n" }.flatMap { part -> [(word: String, isFirst: Bool)] in
            let words = part.split { !$0.isLetter && !$0.isNumber }.map(String.init)
            let own = words.enumerated().map { (word: $1, isFirst: isFirst && $0 == 0) }
            isFirst = part.last.map { ".:;!?".contains($0) } ?? false
            return own
        }
    }
}

private extension Entry {
    /// The sentences beside the purpose and the parameters.
    var prose: [String] {
        let effects = [effect.changes, effect.destroys, effect.proves, effect.unproved]
        return effects + limits.map(\.text) + errors.flatMap { [$0.cause, $0.cure] }
            + [validation?.text ?? "", reason, leavesOut]
    }
}

private extension Shape {
    /// The variants of the shape and of every object in it.
    var kinds: [Variant] {
        variants + everything.flatMap(\.type.shapes).flatMap(\.kinds)
    }
}

private extension Parameter {
    /// The sentences about it, about its values and about the fields inside.
    var prose: [String] {
        withNested.flatMap { [$0.description] + $0.type.choices.map(\.purpose) + $0.refusals.map(\.reason) }
    }

    var withNested: [Self] { [self] + type.shapes.flatMap(\.nested) }
}
