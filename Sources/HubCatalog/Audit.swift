import Foundation

extension Catalog {
    /// Mistakes in the entries themselves. A test expects none.
    public var problems: [String] {
        let names = entries.map(\.name)
        let twice = Set(names.filter { name in names.count { $0 == name } > 1 }).sorted().map { "\($0): two entries" }
        let options = common.sorted { $0.key.name < $1.key.name }.flatMap { list, fields in
            fields.flatMap { flags(of: $0, on: list) }.map { "\(list.name): \($0)" }
        }
        return twice + sharedNames + options + entries.flatMap { entry in own(entry).map { "\(entry.name): \($0)" } }
            + leftOut { $0.page(in: self) }
    }

    /// Two entries under one name of a list: a call would always reach the first.
    private var sharedNames: [String] {
        (ToolList.all + [.web]).flatMap { list -> [String] in
            let commands = entries.flatMap(\.commands).filter { $0.list == list }
            let names = served(on: list).map(\.1.name) + commands.map(\.name)
            return Set(names.filter { name in names.count { $0 == name } > 1 }).sorted()
                .map { "\($0): two entries on \(list.name)" }
        }
    }

    private func own(_ entry: Entry) -> [String] {
        var found = shape(entry.shape, of: entry)
        switch entry.kind {
        case .unsupported:
            if entry.reason.isEmpty { found.append("no reason") }
            if entry.nearest == nil { found.append("no nearest way") }
        case .document:
            if entry.examples.isEmpty { found.append("no example") }
            found += entry.examples.flatMap { check(document: $0, of: entry) }
        default:
            if entry.lists.isEmpty, entry.commands.isEmpty { found.append("no list and no command serves it") }
            found += entry.examples.flatMap { check(example: $0, of: entry) } + missingExamples(entry)
        }
        found += [entry.nearest, entry.earlier?.nearest].compactMap(\.self).flatMap(check)
        let inverted = entry.shape.everything.flatMap(\.old).filter { $0.conversion == .inverted }
        found += inverted.filter { $0.description == nil }.map { old in
            "\(old.name) says the opposite of the new name and has no text of its own"
        }
        if !entry.relatedCommand.isEmpty { found += check(.command(entry.relatedCommand)) }
        found += entry.commands.flatMap { check($0, of: entry) }
        let others = entry.distinctions.map(\.entry).filter { other in !entries.contains { $0.name == other } }
        found += others.map { "no entry is called \($0)" }
        return found
    }

    // MARK: Calls

    private func check(example: String, of entry: Entry) -> [String] {
        let home = entry.home
        let name = entry.names(on: home).first?.tool ?? entry.tool
        return check(Call(name, example), on: home, is: entry)
    }

    /// Runs a call through the parser of its list. The files that it names need not be there.
    private func check(_ call: Call, on list: ToolList, is expected: Entry? = nil) -> [String] {
        guard let input = call.input else { return ["not an object: \(call.text)"] }
        do {
            let (entry, name) = try resolve(call.tool, input["action"], on: list)
            _ = try arguments(input, for: entry, as: name, on: list, files: .examples)
            return expected.map { $0.name == entry.name } ?? true ? [] : ["the example is \(entry.name)"]
        } catch {
            return ["\(call.text) is refused: \(error.localizedDescription)"]
        }
    }

    /// Every path of every list needs one: help shows a caller an example in the words of the list, for the operation
    /// that the query found.
    private func missingExamples(_ entry: Entry) -> [String] {
        ToolList.all.flatMap { list in
            entry.names(on: list).flatMap { name -> [String] in
                let known = Set(examples(of: entry, as: name, on: list).map { $0.variant ?? "" })
                let shape = entry.shape
                let paths = shape.selector == nil ? [""]
                    : shape.variants(on: list).filter { name.selects($0, of: shape) }.map(\.value.name)
                return paths.filter { !known.contains($0) }.map { "no example for \(name.name) \($0) on \(list.name)" }
            }
        }
    }

    private func check(document: String, of entry: Entry) -> [String] {
        guard let input = Call("", document).input else { return ["the example is not an object"] }
        do {
            _ = try Arguments(input, for: entry)
            return []
        } catch {
            return ["the example is refused: \(error.localizedDescription)"]
        }
    }

    private func check(_ command: CommandUse, of entry: Entry) -> [String] {
        var found = declaration(of: command, entry)
        do {
            let match = try self.command(command.words + command.example, on: command.list, files: .examples).entry
            if match.name != entry.name { found.append("\(command.line) is \(match.name)") }
        } catch {
            found.append("\(command.line) is refused: \(error.localizedDescription)")
        }
        return found
    }

    /// The entry as this command declares it, with its own defaults and types.
    private func declaration(of command: CommandUse, _ entry: Entry) -> [String] {
        let own = entry.as(command), fields = own.fields(of: command).map(\.field)
        let unknown = Set(command.fallbacks.keys).union(command.types.keys)
            .subtracting(entry.shape.everything.map(\.name))
        let wrong = fields.flatMap { field in
            (field.default(on: command.list).map { check(default: $0, of: field, own, on: command.list) } ?? [])
                + flags(of: field, on: command.list) + clashes(of: field, among: fields, on: command.list)
        }
        let hidden = command.purpose.isEmpty ? command.preset.keys.filter { $0 != entry.shape.selector?.name } : []
        return unknown.sorted().map { "\(command.name) changes the unknown parameter \($0)" }
            + hidden.sorted().map { "\(command.name) sets \($0) and does not say what that does" }
            + wrong.map { "\(command.name): \($0)" }
    }

    /// A flag stands without a value, so its text must say what it does.
    private func flags(of field: Parameter, on list: ToolList) -> [String] {
        field.command.flatMap { form -> [String] in
            guard case let .flag(name, value, text) = form else { return [] }
            var found: [String] = []
            if text.isEmpty, value != true {
                found.append("\(name) sets \(field.name) to \(value.text) and has no text of its own")
            } else if text.isEmpty, field.description.isEmpty {
                found.append("\(name) has no text")
            }
            if field.default(on: list) == value { found.append("\(name) sets the default") }
            return found
        }
    }

    private func check(_ nearest: Nearest) -> [String] {
        switch nearest {
        case let .call(call, list): return check(call, on: list)
        case let .command(words, list):
            do {
                _ = try command(words, on: list, files: .examples)
                return []
            } catch {
                return ["\(nearest.text(for: list)) is refused: \(error.localizedDescription)"]
            }
        }
    }

    // MARK: Parameters

    private func shape(_ shape: Shape, of entry: Entry) -> [String] {
        let common = shape.fields.map(\.name) + [shape.selector?.name].compactMap(\.self)
        var found = shape.everything.flatMap { field(field: $0, of: entry) }
        found += keys(shape.groups, shape.fields, known: common) + clashes(among: shape.fields)
        for variant in shape.variants {
            let known = common + variant.fields.map(\.name)
            found += keys(variant.groups, variant.fields, known: known).map { "\(variant.value.name): \($0)" }
            found += clashes(among: shape.fields + variant.fields)
            if Set(known).count != known.count { found.append("\(variant.value.name): a field is declared twice") }
        }
        if Set(common).count != common.count { found.append("a field is declared twice") }
        return found + sharedValues(shape)
    }

    /// Two variants for one value of the key: a call would always select the first.
    private func sharedValues(_ shape: Shape) -> [String] {
        guard let key = shape.selector?.name else { return [] }
        return (ToolList.all + [.web]).flatMap { list -> [String] in
            let values = shape.variants(on: list).flatMap { variant in
                [variant.value.name] + (list.isOld || list.isCommand ? variant.value.old : [])
            }
            return Set(values.filter { value in values.count { $0 == value } > 1 }).sorted()
                .map { "\(key) \($0) selects two variants on \(list.name)" }
        }
    }

    private func clashes(among fields: [Parameter]) -> [String] {
        Self.unique(ToolList.all.flatMap { list in
            fields.flatMap { clashes(of: $0, among: fields, on: list) }.map { "\($0) on \(list.name)" }
        })
    }

    /// Nobody sends a default, so no call would show that two of them exclude each other. A default that needs another
    /// value is fine: the handler reads it only then.
    private func clashes(of field: Parameter, among fields: [Parameter], on list: ToolList) -> [String] {
        guard let own = field.default(on: list) else { return [] }
        let broken = field.excludes.filter { rule in
            guard let value = rule.value, rule.lists?.contains(list) ?? true, rule.when?.equals(own.json) ?? true,
                  let other = fields.first(where: { $0.name == rule.key })?.default(on: list) else { return false }
            return value.equals(other.json)
        }
        return broken.map { "the defaults of \(field.name) and \($0.key) exclude each other" }
    }

    private func keys(_ groups: [Group], _ fields: [Parameter], known: [String]) -> [String] {
        let used = groups.flatMap(\.keys) + fields.flatMap { ($0.needs + $0.excludes).map(\.key) }
        return Set(used).subtracting(known).sorted().map { "a rule names the unknown key \($0)" }
    }

    private func field(field: Parameter, of entry: Entry) -> [String] {
        var found = field.type.shapes.flatMap { shape($0, of: entry) }
        found += field.refusals.map(\.nearest).flatMap(check)
        for list in ToolList.all + [.web] {
            found += (field.default(on: list).map { check(default: $0, of: field, entry, on: list) }) ?? []
        }
        let needless = field.keepsDestroying.filter { list in
            !list.isOld || field.destroys == nil || field.destroys != field.default(on: list)
        }
        found += needless.map { "\(field.name) names \($0.name) as an exception, and needs none there" }.sorted()
        if let document = field.document, !entries.contains(where: { $0.kind == .document && $0.tool == document }) {
            found.append("\(field.name) names the unknown document \(document)")
        }
        return Self.unique(found)
    }

    private func check(default value: Constant, of field: Parameter, _ entry: Entry, on list: ToolList) -> [String] {
        let place = Parser.Place(shown: field.name, tracked: field.name)
        let name = OldName(entry.tool, entry.action, on: [])
        let parser = Parser(entry: entry, name: name, list: list, others: [], help: name.helpCall)
        do {
            let read = try Reader(parser: parser, field: field, lenient: false).read(value.json, field.type, at: place)
            if field.refusals.contains(where: { $0.lists.contains(list) && $0.value.equals(read) }) {
                return ["the default \(value.text) of \(field.name) is refused on \(list.name)"]
            }
            if !field.keepsDestroying.contains(list), field.destroys?.equals(read) == true {
                return ["the default \(value.text) of \(field.name) deletes or overwrites on \(list.name)"]
            }
            return []
        } catch {
            return ["the default is refused: \(error.localizedDescription)"]
        }
    }
}
