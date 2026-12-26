import Foundation

/// The name of an action on a list that keeps the spelling of an earlier version.
public struct OldName: Sendable, Equatable {
    public let tool: String
    /// Empty for a tool with one unnamed action.
    public let action: String
    public let lists: Set<ToolList>
    /// Values that the old name stands for, such as `op` when an old action became one operation of a new one.
    public var preset: [String: Constant] = [:]
    /// The parameters that this name takes. nil: all of the entry.
    public var takes: Set<String>?

    public init(_ tool: String, _ action: String = "", on lists: Set<ToolList>,
                preset: [String: Constant] = [:], takes: Set<String>? = nil) {
        self.tool = tool
        self.action = action
        self.lists = lists
        self.preset = preset
        self.takes = takes
    }

    var name: String { action.isEmpty ? tool : "\(tool) \(action)" }

    /// The call that explains it, in the words of the caller.
    var helpCall: String {
        action.isEmpty ? "help {\"tool\":\"\(tool)\"}" : "help {\"tool\":\"\(tool)\",\"action\":\"\(action)\"}"
    }

    /// Whether the name stands for this variant, or for all.
    func selects(_ variant: Variant, of shape: Shape) -> Bool {
        guard let selector = shape.selector, let value = preset[selector.name] else { return true }
        return value.text == variant.value.name
    }
}

/// A command that does an action: its words after the name of the program, and the words that follow in an example.
public struct CommandUse: Sendable {
    public let list: ToolList
    public let words: [String]
    /// Each one is a word as the program gets it, so a path can have a space.
    public let example: [String]
    /// Values that the words stand for: `crown-press` is `control` with `crown_press`.
    public var preset: [String: Constant] = [:]
    /// The parameters that this command takes. nil: all that have a form.
    public var takes: Set<String>?
    /// Defaults and types that differ from the other ways to call the action.
    public var fallbacks: [String: Constant] = [:]
    public var types: [String: ValueType] = [:]
    /// What the command does, where the entry or its operation says too little or something else for it. A command that
    /// presets a value needs it: nobody sees the parameter there.
    public var purpose = ""

    /// No words: what the program does when it is started without any.
    public init(_ words: String, _ purpose: String = "", example: [String] = [], on list: ToolList = .command,
                preset: [String: Constant] = [:], takes: Set<String>? = nil, fallbacks: [String: Constant] = [:],
                types: [String: ValueType] = [:]) {
        self.purpose = purpose
        self.words = words.split(separator: " ").map(String.init)
        self.example = example
        self.list = list
        self.preset = preset
        self.takes = takes
        self.fallbacks = fallbacks
        self.types = types
    }

    var name: String { ([list.name] + words).joined(separator: " ") }

    /// A command explains itself. Its caller may have no `help` tool. A program that has only options has one page.
    var helpCall: String {
        guard let first = words.first, !first.hasPrefix("-") else { return "\(list.name) --help" }
        return "\(list.name) \(first) --help"
    }

    /// A line for a shell.
    var line: String { Self.quoted([list.name] + words + example) }

    static func quoted(_ words: [String]) -> String {
        let shown = words.map { word in
            let isPlain = !word.isEmpty && word.allSatisfy { character in
                character.isASCII && (character.isLetter || character.isNumber || "-_./:,=@%+".contains(character))
            }
            return isPlain ? word : "'" + word.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
        }
        return shown.joined(separator: " ")
    }
}

/// A complete call: the tool and its arguments as JSON, with `action`.
public struct Call: Sendable, Equatable {
    public let tool: String
    public let arguments: String

    public init(_ tool: String, _ arguments: String) {
        self.tool = tool
        self.arguments = arguments
    }

    var text: String { "\(tool) \(arguments)" }

    var input: [String: Any]? {
        (try? JSONSerialization.jsonObject(with: Data(arguments.utf8))) as? [String: Any]
    }
}

/// The real way that comes closest to what a list refuses or does not have. The audit runs it through the parser of its
/// list. Everything that is not a call belongs into the reason.
public enum Nearest: Sendable, Equatable {
    case call(Call, on: ToolList = .new)
    /// The words after the name of the program.
    case command([String], on: ToolList = .command)

    /// The list is named when it is not the one of the caller.
    func text(for list: ToolList) -> String {
        switch self {
        case let .call(call, own): own == list ? call.text : "\(call.text), served by \(own.name)"
        case let .command(words, own): CommandUse.quoted([own.name] + words)
        }
    }
}

/// Another entry that a reader can take for this one, and what is different there.
public struct Distinction: Sendable, Equatable {
    /// The name of the entry: tool and action.
    public let entry: String
    public let text: String
    /// Where a reader can take one for the other. nil: every list.
    public let lists: Set<ToolList>?

    public init(_ entry: String, _ text: String, on lists: Set<ToolList>? = nil) {
        self.entry = entry
        self.text = text
        self.lists = lists
    }
}

/// An environment variable that a program reads. Without a text it serves only to look for a fault.
public struct Setting: Sendable, Equatable {
    public let name: String
    public let text: String

    public init(_ name: String, _ text: String = "") {
        self.name = name
        self.text = text
    }
}

/// The reason and the nearest way of a missing feature in the words of an earlier version. The old lists keep them when
/// the new ones get better ones.
public struct Earlier: Sendable, Equatable {
    public let reason: String
    public let nearest: Nearest

    public init(_ reason: String, nearest: Nearest) {
        self.reason = reason
        self.nearest = nearest
    }
}

/// One way to run a flat entry, such as one engine of an old name, and what it needs.
public struct Way: Sendable, Equatable {
    /// As the caller writes it: `engine devtools`.
    public let name: String
    public let needs: [Requirement]

    public init(_ name: String, _ needs: [Requirement]) {
        self.name = name
        self.needs = needs
    }
}

/// One action, command, document or missing feature.
public struct Entry: Sendable {
    public let tool: String
    /// Empty for a tool with one unnamed action.
    public let action: String
    public let purpose: String
    public var shape: Shape
    public var kind: CatalogKind
    /// Words of an agent that looks for this and does not know the name.
    public var keywords: [String] = []
    /// What a person says who does not know the name: "make text larger". Each one counts as a whole, and less than
    /// a word of `keywords`, so that words of two phrases together make no hit.
    public var phrases: [String] = []
    public var old: [OldName] = []
    /// The lists that serve it. The commands are served in addition, so a command is on no list of tools by itself.
    public var lists: Set<ToolList>
    public var needs: [Requirement] = []
    /// The ways to run an entry whose parameters are one flat list. Each one can have another live state.
    public var ways: [Way] = []
    /// Only where a reader decides wrongly without it.
    public var distinctions: [Distinction] = []
    public var effect = Effect()
    /// What the tool behind the action can do and the action cannot, with the way outside of it.
    public var leavesOut = ""
    /// What is true only for the callers of one list.
    public var notes: [ToolList: String] = [:]
    public var limits: [Limit] = []
    public var errors: [Failure] = []
    /// For a document: the largest file that is read.
    public var byteLimit = 16 << 20
    /// Runs on the arguments of a call before every check.
    public var preparation: Preparation?
    /// A rule on the whole call or document that no type can say.
    public var validation: Validation?
    /// Arguments as JSON, each a complete call with `action`, in the words of the first list that serves it. Help and
    /// the audit translate them for the other lists. For a document: its content.
    public var examples: [String] = []
    /// Each call is refused, so help shows no example that looks as if it works.
    public var alwaysRefuses = false
    public var commands: [CommandUse] = []
    /// A complete example for a command declared by another entry, checked by the same audit.
    public var relatedCommand: [String] = []
    /// Only for `unsupported`.
    public var reason = ""
    public var nearest: Nearest?
    public var earlier: Earlier?
    /// Only for `unsupported`: the words that say which part is meant, such as "real" or "Safari", when another part
    /// can do it. A query without any of them gets this entry after all others. Empty: it is about everything.
    public var scope: [String] = []
    /// The words that name where it works, or where it is missing: simulator, Mac, Chromium. A query that names a place
    /// gets the entries of this place first. Empty: no query can exclude it by a place.
    public var places: [String] = []
    /// The lists that do not have it, when another one can. nil: every list.
    public var about: Set<ToolList>?

    public init(_ tool: String, _ action: String, _ purpose: String, _ shape: Shape = [], kind: CatalogKind = .action) {
        self.tool = tool
        self.action = action
        self.purpose = purpose
        self.shape = shape
        self.kind = kind
        lists = kind == .action ? [.new] : []
    }

    public static func unsupported(_ tool: String, _ name: String, _ purpose: String, because reason: String,
                                   nearest: Nearest) -> Self {
        var entry = Self(tool, name, purpose, kind: .unsupported)
        entry.reason = reason
        entry.nearest = nearest
        return entry
    }

    public func with(_ change: (inout Self) -> Void) -> Self {
        var copy = self
        change(&copy)
        return copy
    }

    public var name: String { action.isEmpty ? tool : "\(tool) \(action)" }

    public var helpCall: String { OldName(tool, action, on: lists).helpCall }

    /// An action or a command: something that a caller can start.
    var runs: Bool { kind == .action || kind == .command }

    func reason(on list: ToolList) -> String { list.isOld ? earlier?.reason ?? reason : reason }
    func nearest(on list: ToolList) -> Nearest? { list.isOld ? earlier?.nearest ?? nearest : nearest }

    /// The names under which this list serves the entry.
    func names(on list: ToolList) -> [OldName] {
        guard runs, lists.contains(list) else { return [] }
        let own = old.filter { $0.lists.contains(list) }
        return own.isEmpty ? [OldName(tool, action, on: [list])] : own
    }

    /// The list whose words the examples use, and help for a caller of a list that does not have the entry.
    var home: ToolList { ToolList.all.first(where: lists.contains) ?? commands.first?.list ?? .new }
}
