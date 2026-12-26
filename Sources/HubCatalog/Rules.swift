/// A condition of a parameter on another one.
public struct Rule: Sendable, Equatable, ExpressibleByStringLiteral {
    public let key: String
    /// The other parameter must have this value. nil: any value that the caller sent.
    public let value: Constant?
    /// The rule holds only while the parameter itself has this value.
    public let when: Constant?
    /// nil: on every list.
    public let lists: Set<ToolList>?
    /// Only where the rule does not explain itself. Help and the error say it.
    public let reason: String

    public init(_ key: String, is value: Constant? = nil, when: Constant? = nil, on lists: Set<ToolList>? = nil,
                because reason: String = "") {
        self.reason = reason
        self.key = key
        self.value = value
        self.when = when
        self.lists = lists
    }

    public init(stringLiteral value: String) { self.init(value) }

    /// The rule of a flag that always sets this value. nil: it is about another one.
    func always(for value: Constant) -> Self? {
        guard let when else { return self }
        return when == value ? Self(key, is: self.value, on: lists, because: reason) : nil
    }
}

/// A condition on several parameters of one object.
public enum Group: Sendable, Equatable {
    /// Exactly one of the sets, and that one complete: x and y, or target.
    case one([[String]])
    /// One or more of the keys.
    case some([String])
    /// All of the keys, or none.
    case together([String])

    var keys: [String] {
        switch self {
        case .one(let sets): sets.flatMap(\.self)
        case .some(let keys), .together(let keys): keys
        }
    }
}

/// A value that the parameter has, and that some lists refuse, with the way that works.
public struct Refusal: Sendable, Equatable {
    public let value: Constant
    public let lists: Set<ToolList>
    public let reason: String
    public let nearest: Nearest

    public init(_ value: Constant, on lists: Set<ToolList>, _ reason: String, nearest: Nearest) {
        self.value = value
        self.lists = lists
        self.reason = reason
        self.nearest = nearest
    }
}
