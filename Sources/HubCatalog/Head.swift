/// What a reader must know before the fields: what the entry does, when it is the wrong one, what it needs and changes,
/// and where it ends. `help` and the help of a command take it from here, so none of them can leave out something else.
struct Head {
    let entry: Entry
    let catalog: Catalog
    let list: ToolList
    /// The one operation that an old name or the words of a command stand for.
    var variant: Variant?
    var command: CommandUse?

    /// The words of a command can mean less than the entry, or more than their operation.
    var purpose: String {
        guard let command else { return entry.purpose }
        return [command.purpose, variant?.purpose ?? ""].first { !$0.isEmpty } ?? entry.purpose
    }

    var lines: [String] {
        let operation = command == nil ? variant?.purpose ?? "" : ""
        let limits = entry.limits.filter { $0.isUsed(on: list) }.map(\.text).joined(separator: "; ")
        let all = [operation] + entry.distinctions(on: list).map { catalog.text($0, for: list) }
            + [Self.needs(entry.needs + (variant?.needs ?? []), on: list)] + entry.effect.lines(on: list)
            + [entry.leavesOut.isEmpty ? "" : "Leaves out: \(entry.leavesOut)", entry.notes[list] ?? "",
               variant?.notes[list] ?? "", limits.isEmpty ? "" : "Limits: \(limits)",
               entry.validation.map { "Rule: \($0.text)" } ?? ""]
        return all.filter { !$0.isEmpty }
    }

    /// A command takes a lease by itself, so it does not name one.
    static func needs(_ all: [Requirement], on list: ToolList) -> String {
        let texts = all.filter { !list.isCommand || $0 != .lease }.map { $0.text(on: list) }
        return texts.isEmpty ? "" : "Needs " + Catalog.unique(texts).joined(separator: "; ")
    }
}

extension Entry {
    func distinctions(on list: ToolList) -> [Distinction] {
        distinctions.filter { $0.lists?.contains(list) ?? true }
    }
}
