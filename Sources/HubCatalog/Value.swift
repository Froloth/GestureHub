/// A JSON value inside an entry: a default, or the value of another parameter that a rule asks for.
public enum Constant: Sendable, Equatable {
    case bool(Bool)
    case integer(Int)
    case number(Double)
    case string(String)

    var json: Any {
        switch self {
        case .bool(let value): value
        case .integer(let value): value
        case .number(let value): value
        case .string(let value): value
        }
    }

    var text: String {
        switch self {
        case .bool(let value): String(value)
        case .integer(let value): String(value)
        case .number(let value): Bounds.show(value)
        case .string(let value): value
        }
    }

    /// Compares with a value that the parser returned.
    func equals(_ value: Any?) -> Bool {
        switch self {
        case .bool(let own): (value as? Bool) == own
        case .integer(let own): (value as? Int) == own || (value as? Double) == Double(own)
        case .number(let own): (value as? Double) == own || (value as? Int).map(Double.init) == own
        case .string(let own): (value as? String) == own
        }
    }
}

extension Constant: ExpressibleByBooleanLiteral, ExpressibleByIntegerLiteral, ExpressibleByFloatLiteral,
                    ExpressibleByStringLiteral {
    public init(booleanLiteral value: Bool) { self = .bool(value) }
    public init(integerLiteral value: Int) { self = .integer(value) }
    public init(floatLiteral value: Double) { self = .number(value) }
    public init(stringLiteral value: String) { self = .string(value) }
}

/// One value of a closed set, with the spellings of the old lists.
public struct Choice: Sendable, Equatable, ExpressibleByStringLiteral {
    public let name: String
    public let old: [String]
    public let purpose: String

    public init(_ name: String, old: [String] = [], _ purpose: String = "") {
        self.name = name
        self.old = old
        self.purpose = purpose
    }

    public init(stringLiteral value: String) { self.init(value) }

    var explained: String { purpose.isEmpty ? name : "\(name) (\(purpose))" }
}

/// The longest text that the code takes.
public struct TextSize: Sendable, Equatable {
    public let characters: Int?
    /// In UTF-8.
    public let bytes: Int?
    public let mayBeEmpty: Bool

    func takes(_ text: String) -> Bool {
        text.count <= characters ?? .max && text.utf8.count <= bytes ?? .max
    }

    var text: String {
        let limits = [characters.map { "\($0) characters" }, bytes.map { "\($0) bytes" }].compactMap(\.self)
        return limits.isEmpty ? "" : "at most \(limits.joined(separator: " and "))"
    }
}

/// Limits of a number, or of the length of an array.
public struct Bounds: Sendable, Equatable {
    /// An end of infinity is open.
    public let range: ClosedRange<Double>?
    /// Single values that are refused, such as 0 for a number of steps.
    public let not: [Double]

    public init(_ range: ClosedRange<Double>? = nil, not: [Double] = []) {
        self.range = range
        self.not = not
    }

    var isOpen: Bool { range.map { $0 == 0...(.infinity) } ?? true && not.isEmpty }

    func contains(_ value: Double) -> Bool { (range?.contains(value) ?? true) && !not.contains(value) }

    /// Compares whole numbers with each other: a large one has no exact `Double`.
    func contains(_ value: Int) -> Bool {
        guard !not.contains(where: { Int(exactly: $0) == value }) else { return false }
        guard let range else { return true }
        let isAbove = Int(exactly: range.lowerBound.rounded(.up)).map { value >= $0 } ?? (range.lowerBound < 0)
        let isBelow = Int(exactly: range.upperBound.rounded(.down)).map { value <= $0 } ?? (range.upperBound > 0)
        return isAbove && isBelow
    }

    /// The limits before a factor was applied.
    func divided(by factor: Double) -> Self {
        let ends = range.map { [$0.lowerBound / factor, $0.upperBound / factor].sorted() }
        return Self(ends.map { $0[0]...$0[1] }, not: not.map { $0 / factor })
    }

    /// `0 to 1`, `at least 0`, `not 0`. Empty without a limit.
    var text: String {
        var parts: [String] = []
        if let range {
            switch (range.lowerBound.isFinite, range.upperBound.isFinite) {
            case (true, true): parts.append("\(Self.show(range.lowerBound)) to \(Self.show(range.upperBound))")
            case (true, false): parts.append("at least \(Self.show(range.lowerBound))")
            case (false, true): parts.append("at most \(Self.show(range.upperBound))")
            case (false, false): break
            }
        }
        return (parts + not.map { "not \(Self.show($0))" }).joined(separator: ", ")
    }

    static func show(_ value: Double) -> String { Int(exactly: value).map(String.init) ?? String(value) }
}

/// The type of a parameter. It holds every rule about the value itself, so that elements and unions have them too.
public indirect enum ValueType: Sendable {
    /// Not empty.
    case string
    /// May be empty.
    case text
    /// Text whose length the code limits.
    case sized(TextSize)
    case boolean
    case null
    case whole(Bounds)
    case real(Bounds)
    case choice([Choice])
    case array(Self, Bounds)
    case object(Shape)
    /// Any JSON object, for content that belongs to someone else, such as the body of an answer. Help says that nobody
    /// checks its keys, unless the parameter names a document.
    case anyObject
    case union([Self])

    public static var integer: Self { .whole(Bounds()) }
    public static var number: Self { .real(Bounds()) }

    public static func integer(_ range: ClosedRange<Double>, not: [Double] = []) -> Self {
        .whole(Bounds(range, not: not))
    }
    public static func number(_ range: ClosedRange<Double>, not: [Double] = []) -> Self {
        .real(Bounds(range, not: not))
    }
    public static func list(of element: Self, count: ClosedRange<Double> = 0...(.infinity)) -> Self {
        .array(element, Bounds(count))
    }

    /// Text with the limits of the code.
    public static func limited(characters: Int? = nil, bytes: Int? = nil, mayBeEmpty: Bool = false) -> Self {
        .sized(TextSize(characters: characters, bytes: bytes, mayBeEmpty: mayBeEmpty))
    }

    /// The value set of an enum that the code uses, so that the entry has no copy of it.
    public static func cases<T>(of _: T.Type) -> Self where T: CaseIterable & RawRepresentable, T.RawValue == String {
        .choice(T.allCases.map { Choice($0.rawValue) })
    }

    /// The types of a union, or this type alone.
    var members: [Self] {
        if case .union(let types) = self { return types.flatMap(\.members) }
        return [self]
    }

    var shapes: [Shape] {
        members.flatMap { type -> [Shape] in
            switch type {
            case .object(let shape): [shape]
            case .array(let element, _): element.shapes
            default: []
            }
        }
    }

    var choices: [Choice] {
        members.flatMap { type -> [Choice] in
            if case .choice(let choices) = type { return choices }
            return []
        }
    }

    /// Text that is not a closed set.
    var isFreeText: Bool {
        switch self {
        case .string, .text, .sized: true
        default: false
        }
    }

    var mayBeEmpty: Bool {
        switch self {
        case .text: true
        case .sized(let size): size.mayBeEmpty
        default: false
        }
    }

    /// The name of the type in JSON Schema.
    var jsonName: String {
        switch self {
        case .string, .text, .sized, .choice: "string"
        case .boolean: "boolean"
        case .null: "null"
        case .whole: "integer"
        case .real: "number"
        case .array: "array"
        case .object, .anyObject, .union: "object"
        }
    }

    /// For errors.
    var label: String { label(isExplained: false) }

    /// `isExplained`: with what each value of a closed set means. `object`: what stands for an object.
    func label(isExplained: Bool, object: String = "object") -> String {
        switch self {
        case .string: "text"
        case .text: "text, may be empty"
        case .sized(let size): ["text", size.mayBeEmpty ? "may be empty" : "", size.text].filter { !$0.isEmpty }
                .joined(separator: ", ")
        case .boolean: "true or false"
        case .null: "null"
        case .whole(let bounds): ["whole number", bounds.text].filter { !$0.isEmpty }.joined(separator: " ")
        case .real(let bounds): ["number", bounds.text].filter { !$0.isEmpty }.joined(separator: " ")
        case .choice(let choices):
            "one of " + choices.map { isExplained ? $0.explained : $0.name }.joined(separator: ", ")
        default: compoundLabel(isExplained, object)
        }
    }

    /// The label of a parameter whose content help describes in another entry.
    var documentLabel: String {
        members.map { if case .anyObject = $0 { "object" } else { $0.label } }.joined(separator: ", or ")
    }

    private func compoundLabel(_ isExplained: Bool, _ object: String) -> String {
        func label(_ type: Self) -> String { type.label(isExplained: isExplained, object: object) }
        return switch self {
        case let .array(element, count):
            "list of \(label(element))" + (count.isOpen ? "" : ", \(count.text) items")
        case .union(let types): types.map(label).joined(separator: ", or ")
        case .anyObject: "any object, its keys are not checked"
        default: object
        }
    }
}
