import Foundation

/// Checks one value against its type. Nothing is clamped or replaced.
struct Reader {
    let parser: Parser
    let field: Parameter
    /// Takes numbers as text.
    let lenient: Bool

    private var help: String { parser.help }
    private var hideValue: Bool { parser.list == .new && parser.entry.name == "browser command" }

    func read(_ raw: Any, _ type: ValueType, at place: Parser.Place) throws -> Any {
        switch type {
        case .string, .text, .sized: try text(raw, type, at: place)
        case .boolean: try boolean(raw, at: place)
        case .null: try null(raw, at: place)
        case .whole(let bounds): try whole(raw, bounds, at: place)
        case .real(let bounds): try real(raw, bounds, type, at: place)
        case .choice(let choices): try choice(raw, choices, at: place)
        default: try compound(raw, type, at: place)
        }
    }

    private func compound(_ raw: Any, _ type: ValueType, at place: Parser.Place) throws -> Any {
        switch type {
        case let .array(element, count): return try array(raw, element, count, type, at: place)
        case .object(let shape):
            guard let object = raw as? [String: Any] else { throw wrong(raw, type, at: place) }
            return try parser.object(object, shape, at: place.inside)
        case .union(let types): return try union(raw, types, type, at: place)
        default:
            guard let object = raw as? [String: Any] else { throw wrong(raw, type, at: place) }
            return object
        }
    }

    private func wrong(_ raw: Any, _ type: ValueType, at place: Parser.Place) -> InputError {
        let reason = "expected \(type.label)" + (hideValue ? "" : ", got \(Self.show(raw))")
        return InputError(place.shown, reason, valid: type.choices.map(\.name), help: help)
    }

    static func show(_ raw: Any) -> String {
        if let boolean = raw as? NSNumber, isBoolean(boolean) { return boolean.boolValue ? "true" : "false" }
        if let text = raw as? String { return "\"\(text.prefix(60))\"" }
        if raw is NSNull { return "null" }
        if raw is [Any] { return "a list" }
        if raw is [String: Any] { return "an object" }
        return "\(raw)"
    }

    private static func isBoolean(_ number: NSNumber) -> Bool {
        number === NSNumber(value: true) || number === NSNumber(value: false)
    }

    // MARK: Plain values

    private func text(_ raw: Any, _ type: ValueType, at place: Parser.Place) throws -> Any {
        guard let text = raw as? String else { throw wrong(raw, type, at: place) }
        if text.isEmpty, !type.mayBeEmpty { throw InputError(place.shown, "is empty", help: help) }
        if case .sized(let size) = type, !size.takes(text) {
            let reason = "has \(text.count) characters and \(text.utf8.count) bytes, expected \(size.text)"
            throw InputError(place.shown, reason, help: help)
        }
        return text
    }

    private func null(_ raw: Any, at place: Parser.Place) throws -> Any {
        guard raw is NSNull else { throw wrong(raw, .null, at: place) }
        return raw
    }

    private func boolean(_ raw: Any, at place: Parser.Place) throws -> Any {
        // A command has flags, and `on` or `off`. Its reader turns them into true and false.
        let takesWords = lenient && parser.list.isLenient
        if let number = raw as? NSNumber {
            if Self.isBoolean(number) { return number.boolValue }
            if takesWords, number == 0 || number == 1 { return number.boolValue }
        }
        if takesWords, let word = (raw as? String)?.lowercased() {
            if ["true", "1", "yes", "on"].contains(word) { return true }
            if ["false", "0", "no", "off"].contains(word) { return false }
        }
        throw wrong(raw, .boolean, at: place)
    }

    private func number(_ raw: Any) -> Double? {
        if let number = raw as? NSNumber, !Self.isBoolean(number) { return number.doubleValue }
        return lenient ? (raw as? String).flatMap(Double.init) : nil
    }

    private func real(_ raw: Any, _ bounds: Bounds, _ type: ValueType, at place: Parser.Place) throws -> Double {
        guard let value = number(raw), value.isFinite else { throw wrong(raw, type, at: place) }
        guard bounds.contains(value) else { throw outOfRange(Bounds.show(value), bounds, at: place) }
        return value
    }

    /// Without a way through `Double`, which has no exact value for a large whole number.
    private func whole(_ raw: Any, _ bounds: Bounds, at place: Parser.Place) throws -> Any {
        guard let value = integer(raw) else {
            // 1.5 and 1e30 are numbers, and no whole ones that the program can hold.
            if let number = number(raw), number.isFinite, !bounds.contains(number) {
                throw outOfRange(Bounds.show(number), bounds, at: place)
            }
            throw wrong(raw, .whole(bounds), at: place)
        }
        guard bounds.contains(value) else { throw outOfRange(String(value), bounds, at: place) }
        return value
    }

    private func integer(_ raw: Any) -> Int? {
        if let number = raw as? NSNumber { return Self.isBoolean(number) ? nil : Int(exactly: number) }
        guard lenient, let text = raw as? String else { return nil }
        if let value = Int(text) { return value }
        // `1e3` and `2.0` are whole numbers too. `Decimal` keeps 38 digits.
        guard Double(text) != nil, text.allSatisfy({ "0123456789.eE+-".contains($0) }) else { return nil }
        return Decimal(string: text).flatMap { Int(NSDecimalNumber(decimal: $0).stringValue) }
    }

    private func outOfRange(_ value: String, _ bounds: Bounds, at place: Parser.Place) -> InputError {
        let unit = field.unit.isEmpty ? "" : " (\(field.unit))"
        let prefix = hideValue ? "" : value + " is "
        return InputError(place.shown, prefix + "out of range, expected \(bounds.text)\(unit)", help: help)
    }

    private func choice(_ raw: Any, _ choices: [Choice], at place: Parser.Place) throws -> Any {
        let names = choices.map(\.name)
        guard let text = raw as? String else { throw wrong(raw, .choice(choices), at: place) }
        if names.contains(text) { return text }
        let takesOld = parser.list.isOld || parser.list.isCommand || field.oldChoicesOn.contains(parser.list)
        if takesOld || parser.list.isLenient, field.ignoresCase,
           let match = names.first(where: { $0.lowercased() == text.lowercased() }) { return match }
        if let renamed = choices.first(where: { choice in
            choice.old.contains { $0 == text || (field.ignoresCase && $0.lowercased() == text.lowercased()) }
        }) {
            if takesOld { return renamed.name }
            let reason = hideValue ? "renamed to " + renamed.name : "\(text) is now \(renamed.name)"
            throw InputError(place.shown, reason, nearest: renamed.name, valid: names, help: help)
        }
        let nearest = Spell.nearest(text, in: names)
        let reason = hideValue ? "unknown value" : "unknown value \(text)"
        throw InputError(place.shown, reason, nearest: nearest, valid: names, help: help)
    }

    // MARK: Lists and unions

    private func array(_ raw: Any, _ element: ValueType, _ count: Bounds, _ type: ValueType,
                       at place: Parser.Place) throws -> Any {
        guard let items = raw as? [Any] else { throw wrong(raw, type, at: place) }
        guard count.contains(Double(items.count)) else {
            throw InputError(place.shown, "has \(items.count) items, expected \(count.text)", help: help)
        }
        return try items.enumerated().map { try read($0.element, element, at: place.element($0.offset)) }
    }

    private func union(_ raw: Any, _ types: [ValueType], _ type: ValueType, at place: Parser.Place) throws -> Any {
        // Exact JSON types win over text that only looks like a number.
        for reader in lenient ? [Self(parser: parser, field: field, lenient: false), self] : [self] {
            for member in types {
                if let value = try? reader.read(raw, member, at: place) { return value }
            }
        }
        // The members with the same JSON type know best what is wrong. Several closed sets are one.
        let matches = types.filter { Self.isKind(raw, of: $0) }
        let choices = matches.flatMap(\.choices)
        if !choices.isEmpty, !matches.contains(where: \.isFreeText) { return try choice(raw, choices, at: place) }
        if matches.count == 1 || matches.first?.jsonName == "object" { return try read(raw, matches[0], at: place) }
        throw wrong(raw, type, at: place)
    }

    private static func isKind(_ raw: Any, of type: ValueType) -> Bool {
        switch type.jsonName {
        case "string": raw is String
        case "object": raw is [String: Any]
        case "array": raw is [Any]
        case "integer", "number": (raw as? NSNumber).map { !isBoolean($0) } ?? false
        default: false
        }
    }
}
