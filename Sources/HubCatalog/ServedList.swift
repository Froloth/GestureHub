/// A catalog as the callers of one list see it.
public struct ServedList: Sendable {
    public let catalog: Catalog
    public let list: ToolList

    public init(_ catalog: Catalog, on list: ToolList = .new) {
        self.catalog = catalog
        self.list = list
    }

    /// The names of its tools.
    public var names: [String] { Catalog.unique(catalog.served(on: list).map(\.1.tool)) }
}

/// A call whose tool, action and arguments are right.
public struct CheckedCall {
    public let entry: Entry
    public let arguments: Arguments

    /// What the answer must say about the arguments.
    public var notes: [String] { arguments.notes }
}

extension ServedList {
    /// Checks a call. Nothing has happened yet when this throws. `files`: who reads a document that the call names.
    public func check(_ tool: String, _ input: [String: Any], files: Files = .disk) throws -> CheckedCall {
        let (entry, name) = try catalog.resolve(tool, input["action"], on: list)
        let arguments = try catalog.arguments(input, for: entry, as: name, on: list, files: files)
        return CheckedCall(entry: entry, arguments: arguments)
    }
}

/// The actions of a tool are the cases of one enum. The compiler refuses a case without an entry or without a handler.
public protocol CatalogAction: CaseIterable, Sendable {
    associatedtype Backend
    associatedtype Result
    var entry: Entry { get }
    func run(_ arguments: Arguments, on backend: Backend) throws -> Result
}

extension CatalogAction {
    /// The one way from a call to its handler, for every area.
    public static func call(_ tool: String, _ input: [String: Any], in served: ServedList,
                            backend: Backend) throws -> Result {
        try run(served.check(tool, input), on: backend)
    }

    /// Runs a call that was checked before.
    public static func run(_ call: CheckedCall, on backend: Backend) throws -> Result {
        guard let action = allCases.first(where: { $0.entry.name == call.entry.name }) else {
            throw InputError(call.entry.name, "belongs to another area", help: call.entry.helpCall)
        }
        return try action.run(call.arguments, on: backend)
    }
}
