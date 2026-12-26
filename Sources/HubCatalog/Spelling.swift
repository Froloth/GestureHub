/// How the value of an old spelling becomes the value of the new parameter.
public enum Conversion: Sendable, Equatable {
    case same
    case scaled(Double)
    case inverted
    /// true for this value.
    case matches(String)
    /// One value becomes a list with one element.
    case single

    func apply(_ value: Any) -> Any {
        switch self {
        case .same: value
        case .scaled(let factor): ((value as? Double) ?? (value as? Int).map(Double.init)).map { $0 * factor } ?? value
        case .inverted: (value as? Bool).map { !$0 } ?? value
        case .matches(let text): (value as? String) == text
        case .single: [value]
        }
    }

    /// The old value for a new one. nil when the old spelling cannot say it.
    func oldValue(_ value: Any) -> Any? {
        switch self {
        case .scaled(let factor):
            return ((value as? Double) ?? (value as? Int).map(Double.init)).map { $0 / factor }
        case .matches(let text): return (value as? Bool) == true ? text : nil
        case .single:
            let list = value as? [Any] ?? []
            return list.count == 1 ? list[0] : nil
        default: return apply(value)
        }
    }

    /// The old type, when the entry does not give one.
    func oldType(_ type: ValueType) -> ValueType {
        guard case .scaled(let factor) = self, case .real(let bounds) = type else { return type }
        return .real(bounds.divided(by: factor))
    }
}

/// The spelling of a parameter on the old lists.
public struct OldSpelling: Sendable, ExpressibleByStringLiteral {
    public let name: String
    /// nil: every old list of the entry.
    public var lists: Set<ToolList>?
    /// The new name works there too.
    public var keepsName = false
    /// A companion that must use the corresponding spelling in the same call.
    public var companion: String?
    /// The old type, when it differs. It is checked before the conversion.
    public var type: ValueType?
    public var conversion = Conversion.same
    /// For help and errors, when the old value has another unit or meaning.
    public var unit: String?
    public var description: String?

    public init(_ name: String, on lists: Set<ToolList>? = nil, keepsName: Bool = false,
                type: ValueType? = nil, _ conversion: Conversion = .same, companion: String? = nil) {
        self.name = name
        self.lists = lists
        self.keepsName = keepsName
        self.companion = companion
        self.type = type
        self.conversion = conversion
    }

    public init(stringLiteral value: String) { self.init(value) }

    func type(of field: Parameter) -> ValueType { type ?? conversion.oldType(field.type) }

    /// The unit of the new value is not that of another old one.
    func unit(of field: Parameter) -> String { unit ?? (type == nil && conversion == .same ? field.unit : "") }

    /// What the old value says, for help and errors.
    public func saying(_ description: String, unit: String = "") -> Self {
        var copy = self
        copy.description = description
        copy.unit = unit
        return copy
    }
}

struct Spelling {
    let name: String
    let old: OldSpelling?
}

/// A parameter in the words of one list: its name there, and the old type, unit, values and default.
struct Shown {
    let field: Parameter
    let label: String
    /// Other names that the list takes too.
    let others: [String]
    let type: ValueType
    let unit: String
    let description: String
    private let old: OldSpelling?
    private let list: ToolList

    init(_ field: Parameter, on list: ToolList) {
        let spellings = field.spellings(on: list)
        self.field = field
        self.list = list
        old = spellings.first?.old
        label = field.label(on: list)
        others = list.isCommand ? [] : spellings.dropFirst().map(\.name)
        type = (old?.type(of: field) ?? field.type).words(on: list)
        unit = old?.unit(of: field) ?? field.unit
        description = field.isLease ? "from \(list.acquire)" : old?.description
            ?? (list.isOld ? field.earlier : nil) ?? field.description
    }

    /// A value of a closed set as the list writes it.
    static func name(of choice: Choice, on list: ToolList) -> String {
        list.isOld ? choice.old.first ?? choice.name : choice.name
    }

    var fallback: String? { field.default(on: list).map(text) }

    /// `on` or `off` stands in a command, not true or false.
    private var isSwitch: Bool {
        list.isCommand && field.command.contains { if case .onOff = $0 { true } else { false } }
    }

    /// The form of one word of a command that holds the fields of an object: `latitude,longitude`.
    var word: String? {
        guard list.isCommand, let sign = field.separator, let shape = field.type.shapes.first else { return nil }
        return shape.fields.map(\.name).joined(separator: String(sign))
    }

    /// The type for help, with what the values of a closed set mean.
    var form: String { label(isExplained: true) }

    /// The type for an error: the names alone.
    var expected: String { label(isExplained: false) }

    private func label(isExplained: Bool) -> String {
        if isSwitch { return "on or off" }
        if field.document != nil { return type.documentLabel }
        return type.label(isExplained: isExplained, object: word ?? "object")
    }

    /// What a rule asks for. A flag of a command says it alone.
    func target(_ value: Constant?) -> String {
        guard let wanted = value else { return label }
        let flag = list.isCommand ? field.command.first { $0.sets(wanted) }?.optionName : nil
        return flag ?? "\(label) = \(text(wanted))"
    }

    /// A value of the new parameter as this list writes it.
    func text(_ value: Constant) -> String {
        if isSwitch, case .bool(let isOn) = value { return isOn ? "on" : "off" }
        return self.value(value.json).map(Self.text) ?? value.text
    }

    /// nil when this list cannot say it.
    func value(_ value: Any) -> Any? {
        var own = value
        if let old {
            guard let before = old.conversion.oldValue(value) else { return nil }
            own = before
        }
        guard let name = own as? String, let choice = field.type.choices.first(where: { $0.name == name }) else {
            return own
        }
        return Self.name(of: choice, on: list)
    }

    private static func text(_ value: Any) -> String {
        if let flag = value as? Bool { return String(flag) }
        if let number = value as? Double { return Bounds.show(number) }
        return "\(value)"
    }
}

extension ValueType {
    /// The type with the value names of an old list.
    func words(on list: ToolList) -> Self {
        guard list.isOld else { return self }
        return switch self {
        case .choice(let choices): .choice(choices.map { Choice(Shown.name(of: $0, on: list), $0.purpose) })
        case .union(let types): .union(types.map { $0.words(on: list) })
        case let .array(element, count): .array(element.words(on: list), count)
        default: self
        }
    }
}
