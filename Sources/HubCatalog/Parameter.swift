public enum Presence: Sendable, Equatable {
    case optional
    case required
    case requiredOn(Set<ToolList>)
}

public struct Parameter: Sendable {
    /// Common options are still accepted on these commands, but do not apply to them.
    public var hiddenOnCommands: Set<String> = []
    public let name: String
    public var type: ValueType
    /// For help.
    public var description: String
    /// The description in the words of an earlier version, for the old lists.
    public var earlier: String?
    /// What is true only for the callers of one list.
    public var notes: [ToolList: String] = [:]
    /// Short: the tool list shows it, and so does the error for a value out of range.
    public var unit = ""
    public var presence: Presence
    public var fallback: Constant?
    /// Defaults that differ on a list. A required parameter is optional there.
    public var fallbacks: [ToolList: Constant] = [:]
    public var old: [OldSpelling] = []
    /// nil: every list of the entry.
    public var lists: Set<ToolList>?
    public var needs: [Rule] = []
    public var excludes: [Rule] = []
    public var refusals: [Refusal] = []
    /// The name of a document entry: this parameter holds such a file, or its path.
    public var document: String?
    /// Lists on which the JSON text of the document is a value too, because their code took it.
    public var documentText: Set<ToolList> = []
    /// The token of a lease. Help and the error for a missing one name the call that gives it.
    public var isLease = false
    /// The first form is the one that help shows in the usage line. Empty: the command does not have it.
    public var command: [CommandForm] = []
    /// One word of a command holds the fields of the object, in their order: `37.5,127.0`.
    public var separator: Character?
    /// Old lists take the values of a choice in any case, because their code did.
    public var ignoresCase = false
    /// Additional lists accepting the old values of this choice, without admitting other old spellings.
    public var oldChoicesOn: Set<ToolList> = []
    /// Names that callers write by mistake, such as `--name` for `--cookie`. They stay errors, and the error has the
    /// right name.
    public var corrections: [String] = []
    /// The value that deletes or overwrites something. Help says so, and it is no default.
    public var destroys: Constant?
    /// Old lists where it is the default all the same, because their callers rely on it.
    public var keepsDestroying: Set<ToolList> = []

    public init(_ name: String, _ type: ValueType, _ description: String = "", required: Bool = false) {
        self.name = name
        self.type = type
        self.description = description
        self.presence = required ? .required : .optional
    }

    /// The key that selects a variant. Its values are the variants. Without a default it is required.
    public static func selector(_ name: String, default fallback: Constant? = nil) -> Self {
        Self(name, .choice([]), required: fallback == nil).with { $0.fallback = fallback }
    }

    public func with(_ change: (inout Self) -> Void) -> Self {
        var copy = self
        change(&copy)
        return copy
    }

    func isTaken(on list: ToolList) -> Bool { (lists?.contains(list) ?? true) && (!list.isCommand || !command.isEmpty) }

    func isRequired(on list: ToolList) -> Bool {
        guard self.default(on: list) == nil else { return false }
        return switch presence {
        case .optional: false
        case .required: true
        case .requiredOn(let lists): lists.contains(list)
        }
    }

    func isSpelled(_ key: String, on list: ToolList) -> Bool {
        isTaken(on: list) && spellings(on: list).contains { $0.name == key }
    }

    func `default`(on list: ToolList) -> Constant? { fallbacks[list] ?? fallback }

    /// Each key that a caller of this list may use, with its old spelling when it is one.
    func spellings(on list: ToolList) -> [Spelling] {
        let own = old.filter { $0.lists?.contains(list) ?? list.isOld }
        let kept = own.isEmpty || own.contains(where: \.keepsName)
        return (kept ? [Spelling(name: name, old: nil)] : []) + own.map { Spelling(name: $0.name, old: $0) }
    }

    func label(on list: ToolList) -> String {
        if list.isCommand {
            guard command == [.inside] else { return command.first?.optionName ?? name }
            return type.shapes.flatMap(\.fields).map { $0.label(on: list) }.joined(separator: ", ")
        }
        return spellings(on: list).first?.name ?? name
    }
}
