/// A search finds a path that a call can really take: an entry, and one operation, kind or engine of it. The words of a
/// hit, its live state, its needs and its examples all belong to the same path.
extension Entry {
    /// The names that lead to these variants on a list. One that stands for a single variant wins. nil: all variants.
    func names(on list: ToolList, for variants: [Variant]?) -> [OldName] {
        let all = names(on: list)
        guard let variants else {
            // One name for the whole entry says more than several for its parts.
            let whole = all.filter { name in shape.variants.allSatisfy { name.selects($0, of: shape) } }
            return whole.isEmpty ? all : Array(whole.prefix(1))
        }
        let here = variants.filter { $0.lists?.contains(list) ?? true }
        let own = all.filter { name in here.contains { name.selects($0, of: shape) } }
        let exact = own.filter { name in shape.selector.map { name.preset[$0.name] != nil } ?? false }
        return exact.isEmpty ? own : exact
    }
}

extension Catalog {
    /// Whether the caller can take these paths now, one line for each different answer.
    func now(_ entry: Entry, _ found: [Variant]?, on list: ToolList) -> [String] {
        guard entry.ways.isEmpty else {
            return Self.grouped(entry.ways.map { ($0.name, state(entry.needs + $0.needs).text) })
        }
        let all = found ?? entry.shape.variants(on: list)
        guard all.contains(where: { !$0.needs.isEmpty }), let selector = entry.shape.selector?.label(on: list) else {
            return ["Now: " + state(entry.needs).text]
        }
        let states = all.map { (Shown.name(of: $0.value, on: list), state(entry.needs + $0.needs).text) }
        return Self.grouped(states, "\(selector) ")
    }

    private static func grouped(_ states: [(String, String)], _ selector: String = "") -> [String] {
        let texts = unique(states.map(\.1))
        guard texts.count > 1 else { return texts.map { "Now: " + $0 } }
        return texts.map { text in
            "Now, \(selector)\(states.filter { $0.1 == text }.map(\.0).joined(separator: ", ")): \(text)"
        }
    }
}
