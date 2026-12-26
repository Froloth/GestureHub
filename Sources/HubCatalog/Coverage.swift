/// Collects the reads of several calls of one entry on one list, so that every parameter of every variant must have a
/// reader. It proves no effect: a test of the area changes each value and compares what the backend gets.
public struct Coverage {
    private let entry: Entry
    private let list: ToolList
    private var reads: Set<String> = []

    public init(_ entry: Entry, on list: ToolList = .new) {
        self.entry = entry
        self.list = list
    }

    public mutating func add(_ arguments: Arguments) throws {
        let own = Reads.source(entry, list)
        guard arguments.reads.source == own else {
            throw InputError(own, "got the reads of \(arguments.reads.source)", help: entry.helpCall)
        }
        reads.formUnion(arguments.reads.paths)
    }

    /// Declared, and no handler has read a value that a caller sent.
    public var unread: [String] { entry.paths(on: list).subtracting(reads).sorted() }

    public func check() throws {
        guard unread.isEmpty else {
            let keys = unread.joined(separator: ", ")
            throw InputError(keys, "declared by \(entry.name), never read", help: entry.helpCall)
        }
    }
}

extension Entry {
    /// Every parameter that a caller of this list can send under one of its names.
    func paths(on list: ToolList) -> Set<String> {
        let names = list.isCommand ? commands.filter { $0.list == list }.map { $0.oldName(tool) } : names(on: list)
        return names.reduce(into: []) { $0.formUnion(shape.paths(on: list, as: $1)) }
    }
}
