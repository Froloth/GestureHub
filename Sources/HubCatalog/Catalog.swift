import Foundation

/// All entries of the areas that a process serves, with the calls that look them up.
public struct Catalog: Sendable {
    public let entries: [Entry]
    /// Read when a text needs it: a client that waits for its new app must not read its files before they are there.
    let appVersion: @Sendable () -> String
    /// One short line for each tool, for the tool list.
    public let summaries: [String: String]
    /// The options that every command of a program has, such as `--udid`.
    public let common: [ToolList: [Parameter]]
    /// The environment variables that a program reads.
    let settings: [ToolList: [Setting]]
    private(set) var state: @Sendable ([Requirement]) -> LiveState

    /// A prepared copy can be shared across live states. No device or permission state is stored in the index.
    private var prepared: (list: ToolList, index: Search)?

    package func indexed(on list: ToolList) -> Self {
        var copy = self
        copy.prepared = (list, index(on: list))
        return copy
    }

    func index(on list: ToolList) -> Search {
        if let prepared, prepared.list == list { return prepared.index }
        return Search(entries, on: list)
    }

    public init(_ entries: [Entry], appVersion: @autoclosure @escaping @Sendable () -> String,
                summaries: [String: String] = [:],
                common: [ToolList: [Parameter]] = [:], settings: [ToolList: [Setting]] = [:],
                state: @escaping @Sendable ([Requirement]) -> LiveState = { _ in .unknown }) {
        self.entries = entries.filter { $0.kind != .internal }
        self.appVersion = appVersion
        self.summaries = summaries
        self.common = common
        self.settings = settings
        self.state = state
    }

    /// The same catalog for a caller whose leases and permissions are known.
    public func with(state: @escaping @Sendable ([Requirement]) -> LiveState) -> Self {
        var copy = self
        copy.state = state
        return copy
    }

    /// The entry of a call. The error says when the action is missing, renamed, served elsewhere or does not exist.
    func resolve(_ tool: String, _ given: Any?, on list: ToolList) throws -> (Entry, OldName) {
        let known = served(on: list).filter { $0.1.tool == tool }
        if let single = known.first, known.count == 1, single.1.action.isEmpty { return single }
        let actions = known.map(\.1.action)
        guard let action = given as? String else {
            if known.isEmpty { throw missing(tool, "", valid: [], on: list) }
            throw InputError("action", given == nil || given is NSNull ? "is missing" : "expected text",
                             valid: actions, help: help(tool))
        }
        if let match = known.first(where: { $0.1.action == action }) { return match }
        throw missing(tool, action, valid: actions, on: list)
    }

    private func help(_ tool: String) -> String { "help {\"tool\":\"\(tool)\"}" }

    private func toolNames(on list: ToolList) -> [String] { Self.unique(served(on: list).map(\.1.tool)) }

    /// Each entry with each of its names on this list. The tool list, `help` and the calls all come from here.
    func served(on list: ToolList) -> [(Entry, OldName)] {
        entries.flatMap { entry in entry.names(on: list).map { (entry, $0) } }
    }

    private func missing(_ tool: String, _ action: String, valid: [String],
                         on list: ToolList) -> InputError {
        let key = action.isEmpty ? tool : "\(tool) \(action)"
        let match = entries.first { $0.isCalled(tool, action) && $0.about?.contains(list) ?? true }
            ?? (valid.isEmpty ? entries.first { $0.runs && $0.tool == tool } : nil)
        guard let known = match else {
            guard valid.isEmpty else {
                let nearest = Spell.nearest(action, in: valid)
                return InputError(key, "unknown action", nearest: nearest, valid: valid, help: help(tool))
            }
            let tools = toolNames(on: list)
            let nearest = Spell.nearest(tool, in: tools)
            return InputError(tool, "unknown tool", nearest: nearest, valid: tools, help: "help {}")
        }
        if known.kind == .unsupported {
            let reason = "does not exist: \(known.reason(on: list))"
            let nearest = known.nearest(on: list).map { text($0, for: list) }
            return InputError(key, reason, nearest: nearest, help: known.helpCall)
        }
        if known.runs, let name = known.names(on: list).first {
            return InputError(key, "this list calls it \(name.name)", nearest: name.name, help: name.helpCall)
        }
        return InputError(key, "exists, not in this list. \(known.whereabouts)", help: known.helpCall)
    }

    /// Checks the arguments of a call whose entry is known.
    func arguments(_ input: [String: Any], for entry: Entry, as name: OldName, on list: ToolList,
                   files: Files = .disk, help: String? = nil) throws -> Arguments {
        let others = entries.filter { other in
            other.kind == .document || other.tool == entry.tool
                || other.names(on: list).contains { $0.tool == name.tool }
        }
        return try Parser(entry: entry, name: name, list: list, others: others, files: files,
                          help: help ?? name.helpCall).parse(input)
    }

    static func unique(_ words: [String]) -> [String] {
        var seen: Set<String> = []
        return words.filter { seen.insert($0).inserted }
    }

    // MARK: Generated texts

    /// Every entry in full: the reference page.
    public var reference: String {
        entries.map { "## " + Page($0, in: self, on: .new).text }.joined(separator: "\n\n")
    }

    /// The first screen points to the pages. Each command has one line under its tool.
    public func commandOverview(for list: ToolList = .command) -> String {
        // A program that has --help among its own options shows every page with it. It knows no --all.
        let hasHelp = common[list]?.contains { $0.command.contains { $0.optionName == "--help" } } == true
        let start = "\(list.name) <command> --help  Show the page for one command.\n" + (hasHelp
            ? "\(list.name) --help  Show every page."
            : "\(list.name) --help --all  Show every page, file format and environment setting.")
        let shown = entries.filter { entry in entry.commands.contains { $0.list == list } }
        let groups = Self.unique(shown.map(\.tool)).map { tool in
            let lines = shown.filter { $0.tool == tool }.flatMap { entry in
                entry.commands.filter { $0.list == list }.map { Usage(entry, $0, in: self).overviewLine }
            }
            return ([tool] + lines.sorted()).joined(separator: "\n")
        }
        return ([start] + groups + [Usage.common(common[list] ?? [], on: list)])
            .filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    /// The help text of the commands of one program, with the format of the files that they take.
    public func commandHelp(for list: ToolList = .command, startingWith word: String? = nil) -> String {
        func isShown(_ use: CommandUse) -> Bool { use.list == list && (word == nil || use.words.first == word) }
        let shown = entries.filter { $0.commands.contains { isShown($0) } }
        let pages = shown.flatMap { entry in
            entry.commands.filter(isShown).map { Usage(entry, $0, in: self).text }
        }
        let files = Set(shown.flatMap(\.shape.nested).compactMap(\.document))
        let formats = entries.filter { $0.kind == .document && files.contains($0.tool) }
            .map { Page($0, in: self, on: .new).text }
        let environment = word == nil ? Usage.settings(settings[list] ?? [], on: list) : ""
        let options = (common[list] ?? []).filter { field in
            guard let word else { return true }
            return !field.hiddenOnCommands.contains(word)
        }
        return (pages + formats + [Usage.common(options, on: list), environment]).filter { !$0.isEmpty }
            .joined(separator: "\n\n")
    }

    /// The page of one command, given by its words. nil: the program has none with exactly these.
    public func commandPage(for list: ToolList, words: [String]) -> CommandPage? {
        for entry in entries {
            guard let use = entry.commands.first(where: { $0.list == list && $0.words == words }) else { continue }
            return Usage(entry, use, in: self).page
        }
        return nil
    }
}

/// The page of a command, whole and in parts.
public struct CommandPage: Sendable {
    public let text: String
    public let purpose: String
    /// What a reader must know before the parameters.
    public let notes: [String]
    /// The text of each parameter, by its form: `--timeout-ms <value>`, `--json`, `<url>`.
    public let parameters: [String: String]
}

extension Entry {
    /// Whether any version or any list knows the entry under this name.
    func isCalled(_ tool: String, _ action: String) -> Bool {
        (self.tool == tool && self.action == action) || spoken.contains { $0.tool == tool && $0.action == action }
    }

    /// The old names that an agent can have met. Only its own clients know those of the web hub.
    var spoken: [OldName] { old.filter { $0.lists != [.web] } }

    /// What a page and a short line say about a missing feature. Another list can have it.
    func absence(on list: ToolList) -> String {
        guard let about, !about.contains(list) else { return "does not exist" }
        return "does not exist on " + ToolList.all.filter(about.contains).map(\.name).joined(separator: ", ")
    }

    /// Where a caller finds it, for a list that does not serve it.
    var whereabouts: String {
        let servers = ToolList.all.filter(lists.contains).map { "\($0.name): \(names(on: $0)[0].name)" }
        let all = servers + commands.map { "command: \($0.name)" }
        return all.isEmpty ? "No list serves it" : "Served by " + all.joined(separator: ", ")
    }
}
