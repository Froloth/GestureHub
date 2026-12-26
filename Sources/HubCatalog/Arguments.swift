import Foundation

/// The checked arguments of a call, or one object inside them. A handler can read only what the entry declares for the
/// variant of the call: `count` of `click` is not there for `wait`.
public struct Arguments {
    /// The list of the caller. A rule can be an error on one list and a note on another.
    public let list: ToolList
    /// What was changed before the check, for the answer. Only the arguments of a whole call have notes.
    public internal(set) var notes: [String] = []
    /// Every value, also the defaults.
    let values: [String: Any]
    private let documents: [String: Payload]
    /// The keys that the caller gave.
    let sent: Set<String>
    /// Where a read of each declared key is counted.
    private let paths: [String: String]
    /// How an error names this object.
    private let shown: String
    private let help: String
    let reads: Reads

    init(on list: ToolList, values: [String: Any], documents: [String: Payload] = [:], sent: Set<String>,
         paths: [String: String], shown: String, help: String, reads: Reads) {
        self.list = list
        self.values = values
        self.documents = documents
        self.sent = sent
        self.paths = paths
        self.shown = shown
        self.help = help
        self.reads = reads
    }

    /// Checks a call. `others` are the entries that an error may name for a key that belongs to them, and the documents
    /// that a parameter names.
    public init(_ input: [String: Any], for entry: Entry, on list: ToolList = .new, others: [Entry] = []) throws {
        let name = entry.names(on: list).first ?? OldName(entry.tool, entry.action, on: [list])
        self = try Parser(entry: entry, name: name, list: list, others: others, help: name.helpCall).parse(input)
    }

    /// The value, or the default. nil when there is none. An object is `Arguments`, a list of objects `[Arguments]`.
    public func value<T>(_ key: String, as type: T.Type = T.self) throws -> T? {
        let path = try path(of: key)
        guard let value = values[key] else { return nil }
        guard let typed = value as? T else { throw failure(key, "the handler expected \(type)") }
        count(key, path)
        return typed
    }

    /// The value of a parameter that is required or has a default.
    public func require<T>(_ key: String, as type: T.Type = T.self) throws -> T {
        guard let found = try value(key, as: type) else { throw failure(key, "is missing") }
        return found
    }

    /// The checked content of a parameter that holds a document or names its file. Nobody reads the file again.
    public func document(_ key: String) throws -> Payload {
        let path = try path(of: key)
        guard let found = documents[key] else { throw failure(key, "holds no document") }
        count(key, path)
        return found
    }

    /// One value of a closed set, as the enum that the code uses.
    public func option<T>(_ key: String, as type: T.Type = T.self) throws -> T?
    where T: RawRepresentable, T.RawValue == String {
        let path = try path(of: key)
        guard let value = values[key] else { return nil }
        guard let text = value as? String else { throw failure(key, "the handler expected \(type)") }
        guard let option = T(rawValue: text) else { throw failure(key, "\(type) has no \(text)") }
        count(key, path)
        return option
    }

    /// Whether the caller gave it. A default does not count, and the question alone is not a read.
    public func isSent(_ key: String) throws -> Bool {
        _ = try path(of: key)
        return sent.contains(key)
    }

    /// All values with their new names. Only the catalog and its validators see them: a handler that could look up any
    /// name here would get nil for one that no entry declares.
    var json: [String: Any] { values.mapValues(Self.json) }

    private static func json(_ value: Any) -> Any {
        if let object = value as? Self { return object.json }
        if let items = value as? [Any] { return items.map(json) }
        return value
    }

    /// The same values with reads of their own: what a validator looks at proves nothing about the handler.
    var apart: Self { apart(Reads(source: reads.source)) }

    private func apart(_ reads: Reads) -> Self {
        // An object can stand in a list of lists too.
        func copy(_ value: Any) -> Any {
            if let object = value as? Self { return object.apart(reads) }
            if let items = value as? [Any] { return items.map(copy) }
            return value
        }
        return Self(on: list, values: values.mapValues(copy), documents: documents, sent: sent, paths: paths,
                    shown: shown, help: help, reads: reads)
    }

    private func path(of key: String) throws -> String {
        guard let path = paths[key] else { throw failure(key, "the handler reads a key that this call cannot have") }
        return path
    }

    /// Only a value that the caller sent proves that somebody uses the parameter.
    private func count(_ key: String, _ path: String) {
        if sent.contains(key) { reads.paths.insert(path) }
    }

    private func failure(_ key: String, _ reason: String) -> InputError {
        InputError(shown.isEmpty ? key : "\(shown).\(key)", reason, help: help)
    }
}

/// The reads of one call, also those inside its objects.
final class Reads {
    /// The entry and the list of the call.
    let source: String
    var paths: Set<String> = []

    init(source: String) { self.source = source }

    static func source(_ entry: Entry, _ list: ToolList) -> String { "\(entry.name) on \(list.name)" }
}
