/// Something that an entry declares and that a reader must find on its page.
///
/// The check has a limit: two variants can have a parameter of the same name, and the line of either one counts.
struct Fact: Equatable {
    /// A new kind belongs here, and `Subject.facts` must find it.
    enum Kind: String, CaseIterable {
        case purpose, distinction, lease, need, effect, omission, proof, limit, rule, note, failure
        case description, unit, choice, word, relation, reason
    }

    let kind: Kind
    let text: String
    /// What stands before the colon of its line. Empty: anywhere on the page.
    var place = ""

    /// What the help of a command leaves out, and why. No other page leaves out anything.
    static let notOnCommands: [Kind: String] = [
        .lease: "a command takes a lease until it ends, and the options of every command name --lease",
        .proof: "it is about the result of the tool, and a command prints another text",
        .failure: "the codes are those of the tool; a command prints the text of the error and ends with status 1"
    ]
}

/// One page that a reader can ask for: an entry under one name of a list, or one command.
struct Subject {
    let entry: Entry
    let list: ToolList
    let name: OldName
    var command: CommandUse?

    func page(in catalog: Catalog) -> String {
        command.map { Usage(entry, $0, in: catalog).text } ?? Page(entry, in: catalog, on: list, as: name).text
    }

    var title: String { command?.name ?? "\(name.name) on \(list.name)" }

    /// The declarations themselves. It does not use `Head` or `Fields`, because it checks them.
    var facts: [Fact] {
        let own = command.map { entry.as($0) } ?? entry
        let isOne = own.shape.selector.map { name.preset[$0.name] != nil } ?? false
        let operation = isOne ? own.shape.variants.first { name.selects($0, of: own.shape) } : nil
        let purposes = [command?.purpose ?? "", operation?.purpose ?? "", own.purpose].filter { !$0.isEmpty }
        var all = (command == nil ? purposes : Array(purposes.prefix(1))).map { Fact(kind: .purpose, text: $0) }
        all.append(Fact(kind: .reason, text: own.reason(on: list)))
        if command == nil, !own.relatedCommand.isEmpty {
            all.append(Fact(kind: .relation, text: Nearest.command(own.relatedCommand).text(for: list)))
        }
        all += own.distinctions(on: list).map { Fact(kind: .distinction, text: $0.text) }
        all += needs(own.needs + (operation?.needs ?? []))
        let effect = own.effect
        all += [effect.changes, effect.destroys, effect.unproved].map { Fact(kind: .effect, text: $0) }
        all += [Fact(kind: .proof, text: effect.proves), Fact(kind: .rule, text: own.validation?.text ?? "")]
        all.append(Fact(kind: .omission, text: own.leavesOut))
        all += [own.notes, operation?.notes ?? [:]].map { Fact(kind: .note, text: $0[list] ?? "") }
        all += own.limits.filter { $0.isUsed(on: list) }.map { Fact(kind: .limit, text: $0.text) }
        all += own.errors.flatMap { [$0.code, $0.cause(on: list), $0.cure] }.map { Fact(kind: .failure, text: $0) }
        return (all + facts(of: own.shape.limited(to: name))).filter { !$0.text.isEmpty }
    }

    private func needs(_ all: [Requirement]) -> [Fact] {
        all.map { Fact(kind: $0 == .lease ? .lease : .need, text: $0.text(on: list)) }
    }

    /// `isInWord`: one word of a command holds the fields, so they have no form of their own.
    private func facts(of shape: Shape, isInWord: Bool = false) -> [Fact] {
        let isTaken: (Parameter) -> Bool = { field in
            isInWord ? field.lists?.contains(list) ?? true : field.isTaken(on: list)
        }
        let common = ([shape.selecting(on: list)].compactMap(\.self) + shape.fields).filter(isTaken)
        let own = common.flatMap { facts(of: $0, among: common, isInWord) }
            + shape.groups.flatMap { facts(of: $0, among: common) }
        return own + shape.variants(on: list).flatMap { variant -> [Fact] in
            let fields = variant.fields.filter(isTaken), known = common + fields
            var result: [Fact] = needs(variant.needs)
            result.append(Fact(kind: .purpose, text: variant.purpose))
            result.append(Fact(kind: .note, text: variant.notes[list] ?? ""))
            result += fields.flatMap { facts(of: $0, among: known, isInWord) }
            result += variant.groups.flatMap { facts(of: $0, among: known) }
            return result
        }
    }

    /// A condition on several parameters: each set of names that it has on this list.
    private func facts(of group: Group, among known: [Parameter]) -> [Fact] {
        func label(_ key: String) -> String? { known.first { $0.name == key }?.label(on: list) }
        switch group {
        case .one(let sets):
            let labels = sets.map { ($0.count, $0.compactMap(label)) }
            let taken = labels.filter { $0 == $1.count }.map(\.1)
            guard taken.count > 1 else { return [] }
            return taken.map { names in
                Fact(kind: .relation, text: names.joined(separator: " and "), place: "Exactly one of")
            }
        case .some(let keys):
            return keys.compactMap(label).map { Fact(kind: .relation, text: $0, place: "At least one of") }
        case .together(let keys):
            let taken = keys.compactMap(label)
            return taken.count < 2 ? [] : taken.map { Fact(kind: .relation, text: $0, place: "Together") }
        }
    }

    private func facts(of field: Parameter, among known: [Parameter], _ isInWord: Bool) -> [Fact] {
        let flags = list.isCommand ? field.command.filter(\.isFlag) : []
        guard flags.isEmpty else {
            return flags.flatMap { form -> [Fact] in
                guard case let .flag(name, value, text) = form else { return [] }
                return rules(of: field, among: known, for: value, at: name)
                    + [Fact(kind: .description, text: text.isEmpty ? field.description : text, place: name)]
            }
        }
        let shown = Shown(field, on: list), separator = list.isCommand ? field.separator : nil
        // The options that fill an object stand for themselves, so the object has no line.
        let forms = field.command == [.inside] ? "" : field.command.map(\.usage).joined(separator: " or ")
        let place = list.isCommand && !isInWord ? forms : field.label(on: list)
        let word = separator.flatMap { sign in
            field.type.shapes.first?.fields.map(\.name).joined(separator: String(sign))
        }
        return rules(of: field, among: known, at: place) + [
            Fact(kind: .description, text: shown.description, place: place),
            Fact(kind: .unit, text: shown.unit, place: place), Fact(kind: .word, text: word ?? "", place: place)
        ] + Self.choices(of: shown.type).map { choice in
            Fact(kind: .choice, text: choice.purpose.isEmpty ? "" : "\(choice.name) (\(choice.purpose))", place: place)
        } + field.type.shapes.flatMap { facts(of: $0, isInWord: separator != nil) }
    }

    /// Also those of the elements of a list.
    private static func choices(of type: ValueType) -> [Choice] {
        type.members.flatMap { member -> [Choice] in
            switch member {
            case .choice(let choices): choices
            case .array(let element, _): Self.choices(of: element)
            default: []
            }
        }
    }

    /// `value`: a flag always sets it, so its rules need no condition, and those about another value are not about it.
    private func rules(of field: Parameter, among known: [Parameter], for value: Constant? = nil,
                       at place: String) -> [Fact] {
        func facts(_ rules: [Rule], _ word: String) -> [Fact] {
            rules.flatMap { rule -> [Fact] in
                guard let other = known.first(where: { $0.name == rule.key }), rule.lists?.contains(list) ?? true,
                      value == nil || rule.when == nil || rule.when == value else { return [] }
                let when = value == nil ? rule.when.map { "when \(Shown(field, on: list).text($0)), " } ?? "" : ""
                let relation = "\(when)\(word) \(Shown(other, on: list).target(rule.value))"
                return [Fact(kind: .relation, text: relation, place: place),
                        Fact(kind: .reason, text: rule.reason, place: place)]
            }
        }
        let refusals = field.refusals.filter { $0.lists.contains(list) }
        return facts(field.needs, "needs") + facts(field.excludes, "not with")
            + refusals.map { Fact(kind: .reason, text: $0.reason, place: place) }
            + [Fact(kind: .note, text: field.notes[list] ?? "", place: place)]
    }
}

/// The lines of a page, by what stands before their first colon.
private struct PageLines {
    private let text: String
    private let lines: [Substring: [Substring]]

    init(_ page: String) {
        text = page
        let all = page.split(separator: "\n").map { $0.drop { $0 == " " } }
        lines = Dictionary(grouping: all) { $0.prefix { $0 != ":" } }
    }

    func contain(_ fact: Fact) -> Bool {
        guard !fact.place.isEmpty else { return text.contains(fact.text) }
        return lines[fact.place.prefix { $0 != ":" }, default: []].contains { line in
            line.hasPrefix(fact.place + ": ") && line.dropFirst(fact.place.count + 2).contains(fact.text)
        }
    }
}

extension Catalog {
    /// Every page that a reader can ask for. No agent sees the web hub.
    var subjects: [Subject] {
        let calls = ToolList.all.flatMap { list in
            served(on: list).map { Subject(entry: $0.0, list: list, name: $0.1) }
        }
        let commands = entries.flatMap { entry in
            entry.commands.map { use in
                Subject(entry: entry, list: use.list, name: use.oldName(entry.tool), command: use)
            }
        }
        let others = entries.filter { !$0.runs }.map { entry in
            Subject(entry: entry, list: .new, name: OldName(entry.tool, entry.action, on: []))
        }
        return calls + commands + others
    }

    /// The declared facts that a page does not have. `page` stands for the real one, so a test can leave out something.
    func leftOut(of page: (Subject) -> String) -> [String] {
        subjects.flatMap { subject -> [String] in
            let lines = PageLines(page(subject))
            let missing = subject.facts.filter { fact in
                let isMeant = subject.list.isCommand && Fact.notOnCommands[fact.kind] != nil
                return !isMeant && !lines.contain(fact)
            }
            return missing.map { "\(subject.title) leaves out the \($0.kind.rawValue): \($0.text)" }
        }
    }
}
