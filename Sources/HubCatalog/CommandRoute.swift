/// What belongs to the program itself, whichever command follows.
public struct ProgramWords: Equatable, Sendable {
    /// The value of `--as`: the name under which the program was started.
    public private(set) var name: String?
    public private(set) var asksForHelp = false
    /// The words without them.
    public private(set) var words: [String]

    init(_ given: [String], help: String) throws {
        words = given
        if let index = words.firstIndex(of: "--as") {
            guard index + 1 < words.count, !words[index + 1].hasPrefix("-") else {
                throw InputError("--as", "needs a value", help: help)
            }
            name = words[index + 1]
            words.removeSubrange(index...(index + 1))
        }
        asksForHelp = words.contains { ["--help", "-h"].contains($0) }
        words.removeAll { ["--help", "-h"].contains($0) }
    }

    func followed(by rest: ArraySlice<String>) -> Self {
        var copy = self
        copy.words += rest
        return copy
    }
}

/// The options among words that nobody has read yet.
enum OptionWords {
    /// `--name=value` in its two parts. No error repeats the value: it can be a token.
    static func split(_ word: String) -> (name: String, value: String?) {
        guard word.hasPrefix("-"), let sign = word.firstIndex(of: "=") else { return (word, nil) }
        return (String(word[..<sign]), String(word[word.index(after: sign)...]))
    }

    /// The options of these parameters, and how many words belong to each.
    static func counts(_ fields: [Parameter]) -> [String: Int] {
        let all = fields.flatMap(\.command).compactMap { form in form.optionName.map { ($0, form.count) } }
        return Dictionary(all, uniquingKeysWith: max)
    }

    /// The place behind the option and its values. nil: the word is no option, or one of its values is not there.
    static func end(of index: Int, in words: [String], _ options: [String: Int]) -> Int? {
        let (name, value) = split(words[index])
        guard let count = options[name] else { return nil }
        let end = index + 1 + (value == nil ? count : max(0, count - 1))
        guard end <= words.count, !words[(index + 1)..<end].contains(where: { options[split($0).name] != nil }) else {
            return nil
        }
        return end
    }
}

/// The command that the words name, and the words that do not name it.
struct CommandMatch {
    let entry: Entry
    let use: CommandUse
    /// The entry with the defaults and types of this command.
    let own: Entry
    let fields: [CommandField]
    /// The options before the last word of the command.
    let before: [String]
    let rest: [String]
}

extension CommandMatch {
    /// The command takes a text: what is not one of its options belongs to the text, also `--` and `-a`.
    var takesText: Bool { fields.flatMap(\.field.command).contains { if case .text = $0 { true } else { false } } }
}

extension Catalog {
    /// Takes `--as`, `--help` and `-h` out of the words. Behind `--` they are arguments, unless the command takes a
    /// text or is not in the catalog: neither ends its options there.
    public func programWords(_ words: [String], on list: ToolList = .command) throws -> ProgramWords {
        let help = "\(list.name) --help"
        if let end = words.firstIndex(of: "--") {
            let own = try ProgramWords(Array(words[..<end]), help: help)
            if let match = match(own.words, on: list), !match.takesText { return own.followed(by: words[end...]) }
        }
        return try ProgramWords(words, help: help)
    }

    /// The first word of a known command also identifies its help when its subcommand is missing or wrong.
    public func route(_ words: [String], on list: ToolList = .command) throws -> String {
        if let match = match(words, on: list) { return match.use.words.first ?? "" }
        if let first = scan(words, on: list).plain.first, paths(on: list).contains(where: { $0.first == first }) {
            return first
        }
        throw unknown(words, on: list)
    }

    /// The command with the most words. Its own options may stand before it too, and it decides how many words belong
    /// to an option that another command has as well.
    func match(_ words: [String], on list: ToolList) -> CommandMatch? {
        let given = Set(words), shared = (common[list] ?? []).map { CommandField(field: $0, isCommon: true) }
        var best = withoutWords(words, on: list, shared)
        for entry in entries {
            for use in entry.commands where use.list == list && use.words.count > best?.use.words.count ?? 0
                && given.isSuperset(of: use.words) {
                let own = entry.as(use), fields = own.fields(of: use) + shared
                guard let (before, rest) = Self.split(words, behind: use.words, OptionWords.counts(fields.map(\.field)))
                else { continue }
                best = CommandMatch(entry: entry, use: use, own: own, fields: fields, before: before, rest: rest)
            }
        }
        return best
    }

    /// What the program does without a command. Only its options can be there, such as `--help`.
    private func withoutWords(_ words: [String], on list: ToolList, _ shared: [CommandField]) -> CommandMatch? {
        for entry in entries {
            guard let use = entry.commands.first(where: { $0.list == list && $0.words.isEmpty }) else { continue }
            let own = entry.as(use), fields = own.fields(of: use) + shared
            let counts = OptionWords.counts(fields.map(\.field))
            var index = 0
            while index < words.count {
                guard let end = OptionWords.end(of: index, in: words, counts) else { return nil }
                index = end
            }
            return CommandMatch(entry: entry, use: use, own: own, fields: fields, before: [], rest: words)
        }
        return nil
    }

    /// The options before and between the words of a command, and all words behind it.
    private static func split(_ words: [String], behind path: [String], _ options: [String: Int])
    -> ([String], [String])? {
        var before: [String] = [], index = 0, open = path[...]
        while let next = open.first {
            guard index < words.count else { return nil }
            if words[index] == next {
                open.removeFirst()
                index += 1
            } else {
                guard let end = OptionWords.end(of: index, in: words, options) else { return nil }
                before += words[index..<end]
                index = end
            }
        }
        return (before, Array(words[index...]))
    }

    // MARK: Words without a command

    /// What can be said about words that name no command.
    struct Scan {
        /// The words that are surely no value of an option.
        var plain: [String] = []
        var used: [String] = []
        var problem: InputError?
    }

    func paths(on list: ToolList) -> [[String]] {
        entries.flatMap(\.commands).filter { $0.list == list && !$0.words.isEmpty }.map(\.words)
    }

    /// The commands of a program that are options, such as `mac-cu --status`.
    func optionCommands(on list: ToolList) -> [String] {
        Self.unique(paths(on: list).compactMap(\.first).filter { $0.hasPrefix("-") })
    }

    /// The value of an option can be a token. A word counts only when no option before it can have it as a value.
    private func scan(_ words: [String], on list: ToolList) -> Scan {
        let known = options(on: list), help = "\(list.name) --help"
        var scan = Scan(), index = 0
        while index < words.count {
            let word = words[index]
            guard word.hasPrefix("-") else {
                scan.plain.append(word)
                index += 1
                continue
            }
            let name = OptionWords.split(word).name
            guard let counts = known[name] else {
                let own = optionCommands(on: list)
                let valid = own + (common[list] ?? []).flatMap(\.command).compactMap(\.optionName)
                scan.problem = InputError(name, own.isEmpty ? "unknown option before the command" : "unknown option",
                                          nearest: Spell.nearest(name, in: valid), valid: valid, help: help)
                break
            }
            // Commands differ in how many words belong to it, so nobody knows what the next word is.
            guard counts.count == 1, let count = counts.first else {
                scan.problem = InputError(name, "no command that has this option is there", help: help)
                break
            }
            guard let end = OptionWords.end(of: index, in: words, known.mapValues { _ in count }) else {
                scan.plain = []
                scan.problem = InputError(name, "needs a value", help: help)
                break
            }
            scan.used.append(name)
            index = end
        }
        return scan
    }

    /// Every option of every command. Two commands can have one name for options of another length.
    private func options(on list: ToolList) -> [String: Set<Int>] {
        let own = entries.flatMap { entry in
            entry.commands.filter { $0.list == list }.map { entry.as($0).fields(of: $0).map(\.field) }
        }
        let all = ([common[list] ?? []] + own).map(OptionWords.counts)
        return all.reduce(into: [:]) { known, counts in
            for (name, count) in counts { known[name, default: []].insert(count) }
        }
    }

    func unknown(_ words: [String], on list: ToolList) -> InputError {
        let scan = scan(words, on: list), plain = scan.plain
        if plain.isEmpty, let problem = scan.problem { return problem }
        let paths = paths(on: list), help = "\(list.name) --help"
        guard !plain.isEmpty else {
            return InputError(list.name, "the command is missing", valid: paths.map { $0.joined(separator: " ") },
                              help: help)
        }
        // Behind a first word that is right, only the commands with that word can be meant: `app` has `app launch`.
        let family = paths.filter { $0.first == plain[0] }
        // An option belonging to a different command can make an otherwise exact path fail to match.
        // Report that option without repeating any of its values.
        if let path = family.filter({ plain.starts(with: $0) }).max(by: { $0.count < $1.count }) {
            for entry in entries {
                guard let use = entry.commands.first(where: { $0.list == list && $0.words == path }) else { continue }
                let fields = entry.as(use).fields(of: use).map(\.field) + (common[list] ?? [])
                let known = OptionWords.counts(fields)
                if let name = scan.used.first(where: { known[$0] == nil }) {
                    return InputError(name, "unknown option for " + path.joined(separator: " "), help: use.helpCall)
                }
            }
        }
        let meant = family.isEmpty ? paths : family
        // As many words as each command has: `webinspector cokies` is close to `webinspector cookies`.
        let nearest = Spell.nearest(in: meant) { plain.prefix($0.count).joined(separator: " ") }
        // A word that cannot be a command can be a token in the wrong place, so the error does not repeat it.
        let shown = plain.prefix(family.isEmpty ? 1 : 2).prefix { word in
            word.allSatisfy { ("a"..."z").contains($0) || $0 == "-" }
        }
        return InputError(shown.isEmpty ? list.name : shown.joined(separator: " "), "unknown command",
                          nearest: nearest, valid: meant.map { $0.joined(separator: " ") }, help: help)
    }
}
