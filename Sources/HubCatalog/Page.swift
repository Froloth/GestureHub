/// The text of one entry for one list, or of only those variants that a search found.
struct Page {
    private let entry: Entry
    private let catalog: Catalog
    private let list: ToolList
    private let name: OldName
    private let shape: Shape
    /// The selected variants. nil: the whole entry.
    private let found: [Variant]?
    /// The list of the caller does not have it, so the page has the words of one that has it.
    private let isForeign: Bool

    /// `name`: the one that the caller asked for, when the list has several for this entry.
    init(_ entry: Entry, in catalog: Catalog, on list: ToolList, as name: OldName? = nil,
         only found: [Variant]? = nil) {
        self.entry = entry
        self.catalog = catalog
        self.found = found
        isForeign = entry.runs && name == nil && entry.names(on: list, for: found).isEmpty
        self.list = isForeign ? entry.home : list
        self.name = name ?? entry.names(on: self.list, for: found).first
            ?? OldName(entry.tool, entry.action, on: [self.list])
        let limited = entry.shape.limited(to: self.name)
        shape = found.map { limited.only(Set($0.map(\.value.name))) } ?? limited
    }

    var text: String {
        ([title] + body).filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// Use a short purpose and a copyable call for each choice. A single match still gets its whole page.
    var indexedHelp: String {
        let variants = shape.variants(on: list)
        if variants.count == 1, let only = variants.first {
            return text + "\n" + entry.variantHelp(only.value.name)
        }
        var lines = [title] + head.lines
        lines += Fields(on: list).lines(of: Shape(shape.fields, groups: shape.groups), indent: "  ")
        lines += entry.errors.map { $0.line(on: list) }
        if let key = shape.selector?.label(on: list) {
            lines.append("Choose one \(key). Each help call gives its options and an example.")
        }
        for variant in variants {
            let value = variant.value.name
            let purpose = variant.purpose.split(separator: ". ", maxSplits: 1).first ?? ""
            let stop = purpose.hasSuffix(".") ? "" : "."
            lines.append("  \(value) — \(purpose)\(stop) \(entry.variantHelp(value))")
        }
        return lines.joined(separator: "\n")
    }

    private var title: String {
        let kind = switch entry.kind {
        case .action: ""
        case .unsupported: " (\(entry.absence(on: list)))"
        default: " (\(entry.kind.rawValue))"
        }
        return "\(name.name)\(selection)\(kind): \(head.purpose)"
    }

    private var head: Head {
        let isOne = entry.shape.selector.map { name.preset[$0.name] != nil } ?? false
        let variant = isOne ? entry.shape.variants.first { name.selects($0, of: entry.shape) } : nil
        return Head(entry: entry, catalog: catalog, list: list, variant: variant)
    }

    /// The operation of a hit, unless the name already stands for it.
    private var selection: String {
        guard let found, let selector = shape.selector else { return "" }
        let values = found.map { Shown.name(of: $0.value, on: list) }.joined(separator: ", ")
        return " (\(selector.label(on: list)) \(values))"
    }

    private var body: [String] {
        if entry.kind == .unsupported {
            let nearest = entry.nearest(on: list).map { catalog.text($0, for: list) } ?? "nothing"
            return ["Reason: \(entry.reason(on: list))", "Nearest: \(nearest)"]
        }
        // What decides whether this is the right action comes before the fields: some of them fill a screen.
        var lines: [String] = []
        if isForeign { lines.append("Not in this list. \(entry.whereabouts)") }
        lines += head.lines + Fields(on: list).lines(of: shape, indent: "  ")
        lines += entry.errors.map { $0.line(on: list) }
        return lines + examples + commands + sharedOptions + oldNames
    }

    /// The whole entry shows a few of them. A hit shows those of its operation.
    private var examples: [String] {
        if entry.alwaysRefuses { return [] }
        if entry.kind == .document { return entry.examples.map { "Example: \($0)" } }
        if list.isCommand { return entry.commands.map { "Example: \($0.line)" } }
        let values = found.map { Set($0.map(\.value.name)) }
        let own = catalog.examples(of: entry, as: name, on: list).filter { example in
            guard let values, let variant = example.variant else { return true }
            return values.contains(variant)
        }
        return own.prefix(3).map { "Example: \($0.call.text)" }
    }

    private var commands: [String] {
        let own = entry.commands.filter { use in
            found?.contains { use.oldName(entry.tool).selects($0, of: entry.shape) } ?? true
        }
        if !entry.relatedCommand.isEmpty {
            return ["Command: \(Nearest.command(entry.relatedCommand).text(for: list))"]
        }
        if own.isEmpty { return entry.kind == .action ? ["Command: none, MCP only"] : [] }
        return own.map { use in
            "Command: \(Usage(entry, use, in: catalog).line)" + (use.purpose.isEmpty ? "" : ": \(use.purpose)")
        }
    }

    /// The options that every command of a program takes, from the same fields as its parser. `--help` of the program
    /// has their whole text.
    private var sharedOptions: [String] {
        let related = Nearest.command(entry.relatedCommand)
        let uses: [(list: ToolList, words: [String])] = if case let .command(words, program) = related, !words.isEmpty {
            [(program, words)]
        } else {
            entry.commands.map { ($0.list, $0.words) }
        }
        return Catalog.unique(uses.map(\.list.name)).compactMap { program in
            let own = uses.filter { $0.list.name == program }
            guard let use = own.first else { return nil }
            let taken = (catalog.common[use.list] ?? []).filter { field in
                own.contains { !field.hiddenOnCommands.contains($0.words.first ?? "") }
            }
            let texts = taken.flatMap { field in
                field.command.map { "\($0.usage) (\(field.description.prefix { $0 != "." }))" }
            }
            return texts.isEmpty ? nil : "Options of every \(program) command: \(texts.joined(separator: ", "))"
        }
    }

    private var oldNames: [String] {
        let names = entry.old.filter { $0.name != entry.name }.compactMap { old -> String? in
            let lists = ToolList.all.filter(old.lists.contains).map(\.name)
            return lists.isEmpty ? nil : "\(old.name) (\(lists.joined(separator: ", ")))"
        }
        return names.isEmpty ? [] : ["Old names: " + names.joined(separator: ", ")]
    }
}

/// The lines of parameters, in the words of one list: names, types, units, defaults and conditions.
struct Fields {
    let list: ToolList
    /// The fields are the parts of one word of a command, so they have names and no forms.
    private let isInWord: Bool

    init(on list: ToolList, isInWord: Bool = false) {
        self.list = list
        self.isInWord = isInWord
    }

    private func isTaken(_ field: Parameter) -> Bool {
        isInWord ? field.lists?.contains(list) ?? true : field.isTaken(on: list)
    }

    func lines(of shape: Shape, indent: String) -> [String] {
        let common = ([shape.selecting(on: list)].compactMap(\.self) + shape.fields).filter(isTaken)
        var lines = common.flatMap { self.lines(of: $0, among: common, indent: indent) }
        lines += shape.groups.compactMap { rule($0, in: common) }.map { indent + $0 }
        guard let selector = shape.selector?.label(on: list) else { return lines }
        for variant in shape.variants(on: list) {
            let texts = [variant.purpose, variant.notes[list] ?? ""].filter { !$0.isEmpty }
            let purpose = texts.isEmpty ? "" : ": " + texts.joined(separator: ". ")
            lines.append("\(indent)With \(selector) \(Shown.name(of: variant.value, on: list))\(purpose)")
            let own = variant.fields.filter(isTaken), known = common + own
            lines += own.flatMap { self.lines(of: $0, among: known, indent: indent + "  ") }
            lines += variant.groups.compactMap { rule($0, in: known) }.map { indent + "  " + $0 }
            let needs = Head.needs(variant.needs, on: list)
            if !needs.isEmpty { lines.append("\(indent)  \(needs)") }
        }
        return lines
    }

    private func lines(of field: Parameter, among known: [Parameter], indent: String) -> [String] {
        // The options of a command that fill an object stand for themselves.
        if list.isCommand, field.command == [.inside] {
            let texts = [field.description, field.notes[list] ?? ""].filter { !$0.isEmpty }
            return (texts.isEmpty ? [] : [indent + texts.joined(separator: "; ")])
                + field.type.shapes.flatMap { lines(of: $0, indent: indent) }
        }
        let flags = list.isCommand ? field.command.filter(\.isFlag) : []
        if !flags.isEmpty { return flags.map { indent + self.line(of: $0, field, among: known) } }
        let shown = Shown(field, on: list), inner = Self(on: list, isInWord: shown.word != nil)
        let forms = field.command.map(\.usage).joined(separator: " or ")
        let name = list.isCommand && !isInWord ? forms : field.label(on: list)
        return ["\(indent)\(name): \(line(shown, among: known))"]
            + field.type.shapes.flatMap { inner.lines(of: $0, indent: indent + "  ") }
    }

    /// What stands beside each word of a command, for a program that sets its pages itself.
    func texts(of shape: Shape) -> [String: String] {
        let known = shape.fields.filter(isTaken)
        let pairs = known.flatMap { field in
            field.command.map { form in
                guard form.isFlag else { return (form.usage, line(Shown(field, on: list), among: known)) }
                let text = line(of: form, field, among: known)
                let skipped = "\(form.optionName ?? ""): flag, no value; "
                return (form.usage, text.hasPrefix(skipped) ? String(text.dropFirst(skipped.count)) : text)
            }
        }
        return Dictionary(pairs) { first, _ in first }
    }

    /// What must stand together, and what must not.
    func rules(of shape: Shape) -> [String] {
        shape.groups.compactMap { rule($0, in: shape.fields.filter(isTaken)) }
    }

    /// A flag has no value, so it has no type and no default. Only rules for the value that it sets are about it.
    private func line(of form: CommandForm, _ field: Parameter, among known: [Parameter]) -> String {
        guard case let .flag(name, value, text) = form else { return "" }
        let own = field.with { own in
            own.needs = field.needs.compactMap { $0.always(for: value) }
            own.excludes = field.excludes.compactMap { $0.always(for: value) }
        }
        let parts = ["flag, no value", text.isEmpty ? field.description : text, field.notes[list] ?? ""]
            + rules(Shown(own, on: list), known)
            + [field.destroys == value ? "deletes or overwrites" : ""]
        return "\(name): " + parts.filter { !$0.isEmpty }.joined(separator: "; ")
    }

    private func rules(_ shown: Shown, _ known: [Parameter]) -> [String] {
        shown.field.needs.compactMap { condition($0, "needs", of: shown, among: known) }
            + shown.field.excludes.compactMap { condition($0, "not with", of: shown, among: known) }
    }

    private func line(_ shown: Shown, among known: [Parameter]) -> String {
        let field = shown.field
        var parts = [shown.form, shown.unit, shown.description, field.notes[list] ?? ""]
        parts.append(field.isRequired(on: list) ? "required" : shown.fallback.map { "default \($0)" } ?? "")
        parts += rules(shown, known)
        if list.isCommand, field.command.contains(where: { if case .text = $0 { true } else { false } }) {
            parts.append("every word that is no option, also one after a flag")
        }
        parts += field.refusals.filter { $0.lists.contains(list) }.map { refusal in
            "\(shown.text(refusal.value)): \(refusal.reason), \(refusal.nearest.text(for: list))"
        }
        if let value = field.destroys, !list.isOld { parts.append("\(shown.text(value)) deletes or overwrites") }
        if let document = field.document {
            // A program has no call of help. It shows the format below its commands.
            parts.append(list.isCommand ? "its format is \(document), below" : "see help {\"tool\":\"\(document)\"}")
        }
        if !shown.others.isEmpty { parts.append("also \(shown.others.joined(separator: ", "))") }
        let old = oldSpellings(of: field)
        if !old.isEmpty { parts.append("old spelling \(old.joined(separator: ", "))") }
        return parts.filter { !$0.isEmpty }.joined(separator: "; ")
    }

    /// Only a new list explains the old words.
    private func oldSpellings(of field: Parameter) -> [String] {
        guard !list.isOld, !list.isCommand else { return [] }
        let names = field.old.filter { $0.lists != [.web] && $0.name != field.name }.map(\.name)
        return Catalog.unique(names) + field.type.choices.flatMap { choice in
            choice.old.filter { $0 != choice.name }.map { "\($0) for \(choice.name)" }
        }
    }

    private func condition(_ rule: Rule, _ word: String, of shown: Shown, among known: [Parameter]) -> String? {
        guard let other = known.first(where: { $0.name == rule.key }), rule.lists?.contains(list) ?? true else {
            return nil
        }
        let when = rule.when.map { "when \(shown.text($0)), " } ?? ""
        return "\(when)\(word) \(Shown(other, on: list).target(rule.value))"
            + (rule.reason.isEmpty ? "" : ", because \(rule.reason)")
    }

    private func rule(_ group: Group, in fields: [Parameter]) -> String? {
        let labels = Dictionary(fields.map { ($0.name, $0.label(on: list)) }) { first, _ in first }
        switch group {
        case .one(let sets):
            let known = sets.map { $0.map { labels[$0] } }.filter { !$0.contains(nil) }
            let choices = known.map { $0.compactMap(\.self).joined(separator: " and ") }
            return choices.count < 2 ? nil : "Exactly one of: \(choices.joined(separator: ", or "))"
        case .some(let keys):
            let known = keys.compactMap { labels[$0] }
            return known.isEmpty ? nil : "At least one of: \(known.joined(separator: ", "))"
        case .together(let keys):
            let known = keys.compactMap { labels[$0] }
            return known.count < 2 ? nil : "Together: \(known.joined(separator: ", "))"
        }
    }
}
