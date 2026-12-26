/// A list of tools that a client can see, or the commands of a program. A name can be spelled differently on each.
public struct ToolList: Sendable, Hashable {
    /// How a person or an agent starts it.
    public let name: String
    /// Keeps the spelling of the versions before the merge.
    public let isOld: Bool
    /// Takes numbers as text and words such as `yes`, and reads null and an empty text as absent.
    public let isLenient: Bool
    /// The values come from a command line, where a number is a word too. An empty word is a mistake.
    public let isCommand: Bool

    /// The call that gives a lease.
    public var acquire: String { self == .legacy ? "acquire_device" : "device acquire" }

    var takesText: Bool { isLenient || isCommand }

    /// The program that serves it. Its commands are at hand for a caller of its tools.
    var program: Substring { name.prefix { $0 != " " } }

    init(_ name: String, isOld: Bool = false, isLenient: Bool = false, isCommand: Bool = false) {
        self.name = name
        self.isOld = isOld
        self.isLenient = isLenient
        self.isCommand = isCommand
    }

    public static let new = Self("gesturectl mcp")
    /// The 8 tools of version 2.
    public static let simulator = Self("gesturectl mcp --areas simulator", isOld: true, isLenient: true)
    /// The 41 tools of version 1.
    public static let legacy = Self("gesturectl mcp --legacy-tools", isOld: true, isLenient: true)
    public static let macCU = Self("mac-cu", isOld: true)
    public static let browserHub = Self("browserctl mcp", isOld: true)
    public static let command = Self("gesturectl", isCommand: true)
    public static let browserCommand = Self("browserctl", isCommand: true)
    /// The options of the program, beside the tools that it serves.
    public static let macCUCommand = Self("mac-cu", isCommand: true)
    /// Requests of the web hub: its page and `gesturectl-remote`. Their names are declared like those of an old list.
    /// No agent sees it, so help does not name it.
    public static let web = Self("web hub", isLenient: true)
    /// The lists that help names.
    public static let all = [new, simulator, legacy, macCU, browserHub, command, browserCommand, macCUCommand]
}

public enum CatalogKind: String, Sendable {
    case action, command, document, unsupported
    case `internal`
}

/// Whether an action works now. Read without a prompt.
public enum LiveState: Sendable, Equatable {
    case available
    /// It works for some calls. The text says for which, and what the others lack.
    case partly(String)
    case unavailable(reason: String, cure: String)
    case unknown
    /// The first use decides. The text says what happens then.
    case open(String)

    package var text: String {
        switch self {
        case .available: "available"
        case .partly(let text): "available in part: \(text)"
        case let .unavailable(reason, cure): "not now: \(reason). \(cure)"
        case .unknown: "unknown until first use"
        case .open(let text): "unknown until first use: \(text)"
        }
    }
}

/// What must be true before an action can run. The live state is computed from it.
public enum Requirement: Sendable, Equatable {
    /// The caller's own lease of the device.
    case lease
    /// The person allows it once, for the named thing.
    case approval(String)
    /// A permission of macOS.
    case permission(String)
    /// A state of an app or a device that the caller can reach with another call.
    case state(String)
    case engine([String])
    case family([String])

    func text(on list: ToolList) -> String {
        switch self {
        case .lease: "lease: the token of \(list.acquire)"
        case .approval(let what): "approval: \(what)"
        case .permission(let what): "permission: \(what)"
        case .state(let what): "state: \(what)"
        case .engine(let names): "engine: \(names.joined(separator: ", "))"
        case .family(let names): "device family: \(names.joined(separator: ", "))"
        }
    }
}

/// A limit that the code uses. The value is the constant of that code, not a copy.
public struct Limit: Sendable, Equatable {
    public let name: String
    public let value: Double
    public let unit: String
    /// nil: every list. Commands are a list too.
    public let lists: Set<ToolList>?

    public init(_ name: String, _ value: Double, _ unit: String = "", on lists: Set<ToolList>? = nil) {
        self.name = name
        self.value = value
        self.unit = unit
        self.lists = lists
    }

    public init(_ name: String, _ value: Int, _ unit: String = "", on lists: Set<ToolList>? = nil) {
        self.init(name, Double(value), unit, on: lists)
    }

    func isUsed(on list: ToolList) -> Bool { lists?.contains(list) ?? true }

    var text: String { [name + ":", Bounds.show(value), unit].filter { !$0.isEmpty }.joined(separator: " ") }
}

public struct Failure: Sendable, Equatable {
    public let code: String
    public let cause: String
    public let cure: String
    /// The cause in the words of an earlier version, for the old lists.
    public var earlier: String?

    public init(_ code: String, _ cause: String, cure: String) {
        self.code = code
        self.cause = cause
        self.cure = cure
    }

    func line(on list: ToolList) -> String {
        "Error \(code): \(cause(on: list)). \(cure)"
    }

    func cause(on list: ToolList) -> String { list.isOld ? earlier ?? cause : cause }
}

/// What a call does and what its answer is worth.
public struct Effect: Sendable, Equatable {
    public var changes = ""
    public var destroys = ""
    public var proves = ""
    public var unproved = ""

    public init(changes: String = "", destroys: String = "", proves: String = "", unproved: String = "") {
        self.changes = changes
        self.destroys = destroys
        self.proves = proves
        self.unproved = unproved
    }

    /// What the result proves is about the result of a tool. A command prints another text.
    func lines(on list: ToolList) -> [String] {
        [("Changes", changes), ("Destroys", destroys), ("The result proves", list.isCommand ? "" : proves),
         ("Not checked", unproved)].filter { !$0.1.isEmpty }.map { "\($0.0): \($0.1)" }
    }
}
