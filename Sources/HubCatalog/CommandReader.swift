import Foundation

/// Sorts the words of a command into options and arguments.
struct CommandReader {
    struct Input {
        var own: [String: Any] = [:]
        var common: [String: Any] = [:]
    }

    private let fields: [CommandField]
    /// The options that stand before the command.
    private let leading: [String]
    private var words: [String]
    private let help: String
    private let takesText: Bool
    private var input = Input()
    private var plain: [String] = []

    init(_ match: CommandMatch) {
        fields = match.fields
        leading = match.before
        words = match.rest
        help = match.use.helpCall
        takesText = match.takesText
    }

    mutating func read() throws -> Input {
        // Only options stand before the command, so nothing there is text.
        let own = words
        words = leading
        while !words.isEmpty { try next(isText: false) }
        words = own
        while !words.isEmpty { try next(isText: takesText) }
        try arguments()
        return input
    }

    private mutating func next(isText: Bool) throws {
        let given = words.removeFirst()
        if given == "--", !isText {
            plain += words
            words = []
            return
        }
        let (word, value) = isText ? (given, nil) : OptionWords.split(given)
        let forms = forms(word)
        // A second `--udid x` of a text is text, as it always was. A second `--keys` says nothing new.
        let isRepeated = isText && forms.contains { isSet($0.0) && !$0.0.field.isList && !$0.1.isFlag }
        if !forms.isEmpty, !isRepeated {
            if let value {
                guard forms.allSatisfy({ !$0.1.isFlag }) else { throw InputError(word, "takes no value", help: help) }
                guard !value.isEmpty else { throw InputError(word, "the value is empty", help: help) }
                words.insert(value, at: 0)
            }
            var isGiven = value != nil
            for (own, form) in forms {
                try option(own, form, word, isGiven: isGiven)
                isGiven = false
            }
        } else if !isText, given.hasPrefix("-"), given.count > 1, Double(given) == nil {
            throw unknown(word)
        } else {
            plain.append(given)
        }
    }

    // MARK: Options

    private func forms(_ word: String) -> [(CommandField, CommandForm)] {
        fields.flatMap { own in own.field.command.filter { $0.optionName == word }.map { (own, $0) } }
    }

    private func unknown(_ word: String) -> InputError {
        let valid = Catalog.unique(fields.flatMap { $0.field.command.compactMap(\.optionName) })
        let right = fields.first { $0.field.corrections.contains(word) }?.field.command.first?.optionName
        let nearest = right ?? Spell.nearest(word, in: valid)
        return InputError(word, "unknown option", nearest: nearest, valid: valid, help: help)
    }

    /// `isGiven`: the next word is the value for sure, because it stood behind `=`.
    private mutating func option(_ own: CommandField, _ form: CommandForm, _ word: String, isGiven: Bool) throws {
        if case let .flag(_, value, _) = form {
            if !value.equals(self.value(of: own)) { try set(own, value.json, word) }
            return
        }
        // `--cookie --values`: the second one is an option of this command, so the first one has no value.
        guard let value = words.first, isGiven || forms(OptionWords.split(value).name).isEmpty else {
            throw InputError(word, "needs a value", help: help)
        }
        words.removeFirst()
        guard !value.isEmpty || own.field.type.members.contains(where: \.mayBeEmpty) else {
            throw InputError(word, "the value is empty", help: help)
        }
        try set(own, try split(value, own.field, word), word)
    }

    // MARK: Arguments

    private mutating func arguments() throws {
        for own in fields where !plain.isEmpty && !isSet(own) {
            for form in own.field.command {
                switch form {
                case .argument(let name): try set(own, try split(plain.removeFirst(), own.field, name), name)
                case .onOff(let name): try set(own, try isOn(plain.removeFirst(), name), name)
                case .rest(let name):
                    try set(own, try plain.map { try split($0, own.field, name) }, name)
                    plain = []
                case .text(let name):
                    try set(own, plain.joined(separator: " "), name)
                    plain = []
                default: continue
                }
            }
        }
        guard plain.isEmpty else { throw InputError(plain[0], "one argument too many", help: help) }
    }

    private func isOn(_ word: String, _ name: String) throws -> Bool {
        switch word.lowercased() {
        case "on": return true
        case "off": return false
        default: throw InputError(name, "expected on or off, got \"\(word)\"", valid: ["on", "off"], help: help)
        }
    }

    /// `37.5,127.0` becomes an object when the parameter has a separator.
    private func split(_ word: String, _ field: Parameter, _ shown: String) throws -> Any {
        guard let separator = field.separator, let keys = field.type.shapes.first?.fields.map(\.name) else {
            return word
        }
        let parts = word.split(separator: separator, maxSplits: keys.count - 1, omittingEmptySubsequences: false)
        guard parts.count == keys.count else {
            let form = keys.joined(separator: String(separator))
            throw InputError(shown, "expected \(form), got \(word)", help: help)
        }
        return Dictionary(uniqueKeysWithValues: zip(keys, parts.map { $0.trimmingCharacters(in: .whitespaces) as Any }))
    }

    // MARK: Values

    private func isSet(_ own: CommandField) -> Bool { value(of: own) != nil }

    private func value(of own: CommandField) -> Any? {
        if own.isCommon { return input.common[own.field.name] }
        guard let parent = own.parent else { return input.own[own.field.name] }
        return (input.own[parent] as? [String: Any])?[own.field.name]
    }

    /// A repeated option adds to a list. Any other one is an error.
    private mutating func set(_ own: CommandField, _ value: Any, _ word: String) throws {
        let before = self.value(of: own)
        var new = value
        if own.field.isList, !(value is [Any]) {
            new = (before as? [Any] ?? []) + [value]
        } else if before != nil {
            throw InputError(word, "is given twice", help: help)
        }
        if own.isCommon {
            input.common[own.field.name] = new
        } else if let parent = own.parent {
            input.own[parent] = (input.own[parent] as? [String: Any] ?? [:]).merging([own.field.name: new]) { $1 }
        } else {
            input.own[own.field.name] = new
        }
    }
}

extension Parameter {
    var isList: Bool { type.members.contains { $0.jsonName == "array" } }
}
