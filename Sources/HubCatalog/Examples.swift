import Foundation

/// Examples are written once, in the words of the first list that serves the entry. This gives them in the words of
/// another list, and the parser of that list checks them.
struct Translation {
    let catalog: Catalog
    let list: ToolList

    /// A call that this list takes and that means the same. nil when the list cannot say it.
    func call(_ arguments: Arguments, of entry: Entry, as name: OldName) -> Call? {
        for (key, value) in name.preset where !value.equals(arguments.values[key]) { return nil }
        guard var pairs = object(arguments, entry.shape, as: name) else { return nil }
        if !name.action.isEmpty { pairs.insert(("action", name.action), at: 0) }
        guard let text = Self.json(pairs), let input = Call(name.tool, text).input else { return nil }
        let isRight = (try? catalog.arguments(input, for: entry, as: name, on: list, files: .examples)) != nil
        return isRight ? Call(name.tool, text) : nil
    }

    /// The values that the example gives, in the order of the entry.
    private func object(_ arguments: Arguments, _ shape: Shape, as name: OldName?) -> [(String, Any)]? {
        let selected = shape.selector.flatMap { arguments.values[$0.name] as? String }
        let own = shape.variants.first { $0.value.name == selected }
        let fields = [shape.selecting(on: list)].compactMap(\.self) + shape.fields + (own?.fields ?? [])
        var pairs: [(String, Any)] = []
        for field in fields where arguments.sent.contains(field.name) && name?.preset[field.name] == nil {
            guard field.isTaken(on: list), name?.takes?.contains(field.name) ?? true,
                  let value = arguments.values[field.name].flatMap({ self.value($0, of: field) }) else { return nil }
            pairs.append((field.label(on: list), value))
        }
        return pairs
    }

    private func value(_ value: Any, of field: Parameter) -> Any? {
        if let object = value as? Arguments {
            return field.type.shapes.first.flatMap { self.object(object, $0, as: nil) }.map(Pairs.init)
        }
        if let objects = value as? [Arguments], let shape = field.type.shapes.first {
            let own = objects.compactMap { object($0, shape, as: nil).map(Pairs.init) }
            return own.count == objects.count ? own : nil
        }
        return Shown(field, on: list).value(value)
    }

    /// An object that keeps the order of its keys.
    private struct Pairs {
        let pairs: [(String, Any)]
        init(_ pairs: [(String, Any)]) { self.pairs = pairs }
    }

    private static func json(_ pairs: [(String, Any)]) -> String? {
        var parts: [String] = []
        for (key, value) in pairs {
            guard let text = fragment(value) else { return nil }
            parts.append("\"\(key)\":\(text)")
        }
        return "{\(parts.joined(separator: ","))}"
    }

    private static func fragment(_ value: Any) -> String? {
        if let object = value as? Pairs { return json(object.pairs) }
        if let objects = value as? [Pairs] {
            let texts = objects.compactMap { json($0.pairs) }
            return texts.count == objects.count ? "[\(texts.joined(separator: ","))]" : nil
        }
        let options: JSONSerialization.WritingOptions = [.fragmentsAllowed, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? JSONSerialization.data(withJSONObject: value, options: options) else { return nil }
        return String(bytes: data, encoding: .utf8)
    }
}

extension Catalog {
    struct Example {
        let call: Call
        /// The variant of the entry that the call uses.
        let variant: String?
    }

    /// The examples of an entry as one name of one list writes them.
    func examples(of entry: Entry, as name: OldName, on list: ToolList) -> [Example] {
        entry.examples.compactMap { text in
            let written = Call(entry.tool, text), home = entry.home
            guard let input = written.input,
                  let own = entry.names(on: home).first(where: { $0.action == input["action"] as? String ?? "" }),
                  let arguments = try? arguments(input, for: entry, as: own, on: home, files: .examples) else {
                return nil
            }
            let variant = entry.shape.selector.flatMap { arguments.values[$0.name] as? String }
            if list == home { return own == name ? Example(call: Call(own.tool, text), variant: variant) : nil }
            return Translation(catalog: self, list: list).call(arguments, of: entry, as: name)
                .map { Example(call: $0, variant: variant) }
        }
    }

    /// The other entry under the names of the caller's list: all of them, because each command of an entry does another
    /// part of it. An entry that this list does not have stands with the server that has it.
    func text(_ distinction: Distinction, for list: ToolList) -> String {
        let other = entries.first { $0.name == distinction.entry }
        let own = list.isCommand ? other?.commands.filter { $0.list == list }.map(\.name)
            : other?.names(on: list).map(\.name)
        let names = Self.unique(own ?? [])
        let shown = switch names.count {
        case 0: elsewhere(distinction.entry, other, for: list)
        case 1: names[0]
        default: names.dropLast().joined(separator: ", ") + " or " + names[names.count - 1]
        }
        return "Not to be confused with \(shown), which \(distinction.text)"
    }

    private func elsewhere(_ name: String, _ other: Entry?, for list: ToolList) -> String {
        // The name of a command begins with its program.
        guard let other, other.kind == .action else { return name }
        return list.isCommand ? "MCP \(name)" : "\(name) of \(other.home.name)"
    }

    /// A nearest way in the words of the caller's list. When that list does not have it, the text names its server.
    func text(_ nearest: Nearest, for list: ToolList) -> String {
        guard case let .call(call, home) = nearest, home != list, !list.isCommand, let input = call.input,
              let (entry, name) = try? resolve(call.tool, input["action"], on: home),
              let arguments = try? arguments(input, for: entry, as: name, on: home, files: .examples) else {
            return nearest.text(for: list)
        }
        let translation = Translation(catalog: self, list: list)
        let own = entry.names(on: list).lazy.compactMap { translation.call(arguments, of: entry, as: $0) }.first
        return own?.text ?? nearest.text(for: list)
    }
}
