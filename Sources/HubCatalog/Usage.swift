/// The help text of one command.
struct Usage {
    private let entry: Entry
    private let command: CommandUse
    private let shape: Shape
    /// The one operation that the words of the command select.
    private let variant: Variant?
    private let catalog: Catalog

    init(_ entry: Entry, _ command: CommandUse, in catalog: Catalog) {
        self.catalog = catalog
        self.entry = entry.as(command)
        self.command = command
        let name = command.oldName(entry.tool), whole = self.entry.shape
        shape = whole.limited(to: name)
        let isOne = whole.selector.map { name.preset[$0.name] != nil } ?? false
        variant = isOne ? whole.variants.first { name.selects($0, of: whole) } : nil
    }

    private var list: ToolList { command.list }

    var summary: String {
        let purpose = Head(entry: entry, catalog: catalog, list: list, variant: variant, command: command).purpose
        return purpose.split(separator: ". ", maxSplits: 1).first.map(String.init) ?? ""
    }

    var overviewLine: String {
        let words = (command.words.isEmpty ? [list.name] : command.words) + parts(of: shape, positionalOnly: true)
        return words.joined(separator: " ") + "  " + summary
    }

    var page: CommandPage {
        let head = Head(entry: entry, catalog: catalog, list: list, variant: variant, command: command)
        let fields = Fields(on: list)
        return CommandPage(text: text, purpose: head.purpose, notes: head.lines + fields.rules(of: shape),
                           parameters: fields.texts(of: shape))
    }

    var text: String {
        let example = CommandUse.quoted([list.name] + command.words + command.example)
        let head = Head(entry: entry, catalog: catalog, list: list, variant: variant, command: command)
        return ([line, head.purpose] + head.lines + Fields(on: list).lines(of: shape, indent: "  ")
            + (entry.alwaysRefuses ? [] : ["Example: \(example)"])).joined(separator: "\n")
    }

    /// The options that every command of a program has.
    static func common(_ fields: [Parameter], on list: ToolList) -> String {
        guard !fields.isEmpty else { return "" }
        let title = """
            Options of every command of \(list.name). They may stand before it, and so may its own.
              --name=value is the same as --name value, and after -- every word is an argument. In the text of a \
            command that takes one, both are text.
            """
        return ([title] + Fields(on: list).lines(of: Shape(fields), indent: "  "))
            .joined(separator: "\n")
    }

    /// The settings that a program reads. Those without a text are for people who look for a fault.
    static func settings(_ all: [Setting], on list: ToolList) -> String {
        guard !all.isEmpty else { return "" }
        let own = all.filter { !$0.text.isEmpty }.map { "  \($0.name): \($0.text)" }
        let others = all.filter(\.text.isEmpty).map(\.name).joined(separator: ", ")
        let faults = others.isEmpty ? [] : ["  To look for a fault only: \(others)"]
        return (["Environment of \(list.name)"] + own + faults).joined(separator: "\n")
    }

    // MARK: The line

    /// `ax tap (--label <value> | --identifier <value>)... [--index <value>]`: what must be there has no brackets.
    var line: String { ([command.name] + parts(of: shape)).joined(separator: " ") }

    private func parts(of shape: Shape, positionalOnly: Bool = false) -> [String] {
        func include(_ field: Parameter) -> Bool {
            guard field.isTaken(on: list) else { return false }
            guard positionalOnly else { return true }
            switch field.command.first {
            case .argument, .onOff, .rest, .text: return true
            default: return false
            }
        }
        let common = ([shape.selecting(on: list)].compactMap(\.self) + shape.fields).filter(include)
        var names = Set(common.map(\.name)), done: Set<String> = [], parts: [String] = []
        for field in common where !done.contains(field.name) {
            if let group = shape.groups.first(where: { $0.keys.contains(field.name) }),
               let words = grouped(group, common) {
                parts.append(words)
                done.formUnion(group.keys)
            } else {
                parts.append(written(field, isRequired: field.isRequired(on: list), beside: common))
            }
        }
        // What only some variants take; the lines below say which.
        for field in shape.variants(on: list).flatMap(\.fields) where include(field) {
            if names.insert(field.name).inserted { parts.append(written(field, isRequired: false, beside: [])) }
        }
        return parts.filter { !$0.isEmpty }
    }

    private func written(_ field: Parameter, isRequired: Bool, beside others: [Parameter]) -> String {
        let words = plain(field, beside: others)
        guard !words.isEmpty else { return "" }
        let isRepeated = field.isList && field.command.first?.optionName != nil
        return (isRequired ? words : "[\(words)]") + (isRepeated ? "..." : "")
    }

    private func plain(_ field: Parameter, beside others: [Parameter]) -> String {
        switch field.command.first {
        case .inside: return field.type.shapes.flatMap { parts(of: $0) }.joined(separator: " ")
        case let .part(name, index):
            // `--at <value> <value>` stands there once.
            let count = max(1, others.count { $0.command.first?.optionName == name })
            return index == 0 ? name + String(repeating: " <value>", count: count) : ""
        case let form?: return form.usage
        case nil: return ""
        }
    }

    private func grouped(_ group: Group, _ fields: [Parameter]) -> String? {
        func words(_ keys: [String]) -> [String] {
            keys.compactMap { key in fields.first { $0.name == key }.map { plain($0, beside: fields) } }
                .filter { !$0.isEmpty }
        }
        switch group {
        case .one(let sets):
            let known = sets.filter { $0.allSatisfy { key in fields.contains { $0.name == key } } }
            guard !known.isEmpty else { return nil }
            let choices = known.map { words($0).joined(separator: " ") }
            return choices.count == 1 ? choices[0] : "(\(choices.joined(separator: " | ")))"
        case .some(let keys):
            guard !fields.contains(where: { keys.contains($0.name) && $0.isRequired(on: list) }) else { return nil }
            // Words without a name count by their order, so nobody can choose one of them.
            guard !fields.contains(where: { keys.contains($0.name) && $0.command.first?.optionName == nil }) else {
                return nil
            }
            let choices = words(keys)
            guard !choices.isEmpty else { return nil }
            return choices.count == 1 ? choices[0] : "(\(choices.joined(separator: " | ")))..."
        case .together(let keys):
            let isRequired = fields.contains { keys.contains($0.name) && $0.isRequired(on: list) }
            let all = words(keys).joined(separator: " ")
            return isRequired ? all : "[\(all)]"
        }
    }
}
