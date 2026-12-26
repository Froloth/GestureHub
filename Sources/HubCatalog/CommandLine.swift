/// A command whose words are right.
public struct CommandCall {
    public let entry: Entry
    /// The words of the command, such as `app launch`.
    public let words: [String]
    public let arguments: Arguments
    /// The options that every command of the program has.
    public let common: Arguments
}

extension Catalog {
    /// Turns the words after the name of a program into a command. Nothing is left over in silence.
    ///
    /// The options may stand before, between and after the words of the command.
    public func command(_ words: [String], on list: ToolList = .command) throws -> CommandCall {
        try command(words, on: list, files: .disk)
    }

    func command(_ words: [String], on list: ToolList, files: Files) throws -> CommandCall {
        guard let match = match(words, on: list) else { throw unknown(words, on: list) }
        let use = match.use, every = everyCommand(of: list)
        // Each of them stands alone: two would do one thing and leave the other out.
        let others = Set(optionCommands(on: list)).subtracting(use.words)
        if let other = match.rest.first(where: { others.contains(OptionWords.split($0).name) }) {
            throw InputError(OptionWords.split(other).name, "cannot be used with \(use.words.joined(separator: " "))",
                             help: use.helpCall)
        }
        var reader = CommandReader(match)
        let input = try reader.read()
        let checked = try arguments(input.own, for: match.own, as: use.oldName(match.entry.tool), on: list,
                                    files: files, help: use.helpCall)
        let name = OldName(list.name, on: [list])
        let shared = try arguments(input.common, for: every, as: name, on: list, help: use.helpCall)
        return CommandCall(entry: match.entry, words: use.words, arguments: checked, common: shared)
    }

    private func everyCommand(of list: ToolList) -> Entry {
        Entry(list.name, "", "Options of every command", Shape(common[list] ?? []), kind: .command)
    }
}

extension CommandUse {
    /// A command is one more name of the action: it can stand for values and take fewer parameters.
    func oldName(_ tool: String) -> OldName { OldName(tool, "", on: [list], preset: preset, takes: takes) }
}

/// A parameter with a form, and the object that it belongs to.
struct CommandField {
    let field: Parameter
    var parent: String?
    var isCommon = false
}

extension Entry {
    /// The entry with the defaults and types of this command.
    func `as`(_ command: CommandUse) -> Self {
        with { entry in
            let change: (Parameter) -> Parameter = { field in
                field.with { own in
                    own.type = command.types[field.name] ?? own.type
                    own.fallbacks[command.list] = command.fallbacks[field.name] ?? own.fallbacks[command.list]
                }
            }
            entry.shape.fields = entry.shape.fields.map(change)
            entry.shape.variants = entry.shape.variants.map { variant in
                variant.with { $0.fields = variant.fields.map(change) }
            }
        }
    }

    /// What a caller of the command can write. Variants may share a parameter.
    func fields(of command: CommandUse) -> [CommandField] {
        var seen: Set<String> = []
        let own = shape.limited(to: command.oldName(tool)).alternatives(on: command.list).flatMap(\.self)
        return own.filter { seen.insert($0.name).inserted }.flatMap { field -> [CommandField] in
            guard field.command == [.inside] else { return [CommandField(field: field)] }
            let nested = field.type.shapes.flatMap { $0.alternatives(on: command.list).flatMap(\.self) }
            return nested.map { CommandField(field: $0, parent: field.name) }
        }
    }
}
