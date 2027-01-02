import AutomatedChromeCLI
import Foundation
import GestureAutomationServer
import HubCatalog

/// The generated pages of the skills. A tool has one page. One that is too long for that has an index and a folder.
enum Reference {
    /// An agent loads a whole file, so none is much longer.
    private static let limit = 30_000
    /// A shorter entry shares a file.
    private static let short = 4_000
    private static let note = "Generated from the catalog by `scripts/generate-reference.sh`. Do not edit."

    private struct Text {
        let entry: Entry
        /// Without the two signs of the heading.
        let text: String
        var full: String { "## " + text }
        /// The first line without the name of the tool.
        var line: String { String(text.prefix { $0 != "\n" }.dropFirst(entry.tool.count + 1)) }
    }

    static func write(to folder: URL) throws {
        let catalog = JoinedCatalog.catalog, mark = "\n\n## "
        let pages = ("\n\n" + catalog.reference).components(separatedBy: mark).dropFirst()
        guard pages.count == catalog.entries.count else { throw Failed("A page contains the mark of a page") }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let texts = zip(catalog.entries, pages).map(Text.init), tools = Set(catalog.entries.map(\.tool))
        for tool in tools {
            let repeated = try repeatedCommands()
            let own = texts.filter { $0.entry.tool == tool && !($0.entry.tool == "browserctl" && repeated.contains($0.entry.action)) }
            var head = ["# \(tool)", catalog.summaries[tool], note].compactMap(\.self)
            if tool == "browserctl" {
                let note = repeated.isEmpty
                    ? "All `browserctl` subcommands (`browserctl <cmd> --help`). [All commands](commands.md)"
                    : "Only what `browser command` cannot do. The other \(repeated.count) commands take the same options with "
                        + "dashes, and `--session`: `browserctl click --help`. [All commands](commands.md)"
                head.append(note)
            }
            let more = tool == "gesturectl" ? shellOnly : []
            let whole = (head + own.map(\.full) + more).joined(separator: "\n\n")
            if whole.utf8.count <= limit {
                try write(whole, to: folder.appendingPathComponent(tool + ".md"))
            } else {
                try split(tool, own, head: head, in: folder)
            }
        }
        try write(commands, to: folder.appendingPathComponent("commands.md"))
    }

    private static func write(_ text: String, to file: URL) throws {
        try Data((text + "\n").utf8).write(to: file)
    }

    /// Every command of the programs, one line for each. It also has the forms that the new list has no entry for.
    private static var commands: String {
        let programs = [
            GestureMCPServer.catalog.commandOverview(for: .command), BrowserHelp.catalog.commandOverview(for: .browserCommand)
        ]
        return (["# Commands of the shell", note, "`browserctl browser <action>` is the older form of the tool `browser`. "
            + "It takes `--backend` or `--engine`."]
            + zip(["gesturectl", "browserctl"], programs).map { "## \($0)\n\n```text\n\($1)\n```" }).joined(separator: "\n\n")
    }

    /// Commands of simulators that no entry of the new list has.
    private static var shellOnly: [String] {
        let known = Set(JoinedCatalog.catalog.entries.flatMap(\.commands).map { [$0.list.name] + $0.words })
        let catalog = GestureMCPServer.catalog
        return catalog.entries.flatMap(\.commands).filter { $0.list == .command && !known.contains([$0.list.name] + $0.words) }
            .compactMap { use in
                catalog.commandPage(for: .command, words: use.words).map { "## \(use.words.joined(separator: " "))\n\n" + $0.text }
            }
    }

    /// The commands of `browserctl` that `browser command` has with every option.
    private static func repeatedCommands() throws -> Set<String> {
        let entries = JoinedCatalog.catalog.entries
        guard let command = entries.first(where: { $0.name == "browser command" }) else {
            return []
        }
        let options = Dictionary(uniqueKeysWithValues: command.shape.variants.map { variant in
            (variant.value.name, Set(variant.fields.flatMap { field -> [String] in
                guard case .object(let shape) = field.type else { return [] }
                return shape.fields.map(\.name)
            }))
        })
        // A session belongs to both. JSON is the only form of a tool call. The word after `get attr` is `attr`.
        let shell: Set = ["session", "json", "attribute_arg"]
        return Set(entries.filter { $0.tool == "browserctl" }.filter { entry in
            guard let known = options[entry.action == "console list" ? "console" : entry.action] else { return false }
            return Set(entry.shape.fields.map(\.name)).subtracting(shell).isSubset(of: known)
        }.map(\.action))
    }

    /// One file for each long entry. Short ones share files, or stand in the index when they are few.
    private static func split(_ tool: String, _ texts: [Text], head: [String], in folder: URL) throws {
        let inside = folder.appendingPathComponent(tool)
        try FileManager.default.createDirectory(at: inside, withIntermediateDirectories: true)
        let small = texts.filter { $0.text.utf8.count < short }
        let parts = small.reduce(0) { $0 + $1.text.utf8.count } < 2 * short ? [] : packs(small.map(\.full))
        for (number, part) in parts.enumerated() {
            try write((["# \(tool), part \(number + 1)", note] + part).joined(separator: "\n\n"),
                      to: inside.appendingPathComponent("\(number + 1).md"))
        }
        var index: [String] = [], full: [String] = []
        for text in texts {
            if text.text.utf8.count >= short {
                for (file, title, content) in long(text) {
                    try write(["# \(tool) \(title)", note, content].joined(separator: "\n\n"),
                              to: inside.appendingPathComponent(file))
                    index.append("- [\(title)](\(tool)/\(file)): " + String(text.line.drop { $0 != ":" }.dropFirst(2)))
                }
            } else if let number = parts.firstIndex(where: { $0.contains(text.full) }) {
                index.append("- [\(text.entry.action)](\(tool)/\(number + 1).md): " + String(text.line.drop { $0 != ":" }.dropFirst(2)))
            } else {
                full.append(text.full)
            }
        }
        try write((head + [index.joined(separator: "\n")] + full).joined(separator: "\n\n"),
                  to: folder.appendingPathComponent(tool + ".md"))
    }

    /// The files of one entry: its name, a title and the text. Only an entry with variants can need more than one.
    private static func long(_ text: Text) -> [(file: String, title: String, content: String)] {
        let action = text.entry.action
        guard text.full.utf8.count > limit, let selector = text.entry.shape.selector?.name else {
            return [(action + ".md", action, text.full)]
        }
        let start = "  With \(selector) ", lines = text.full.components(separatedBy: "\n")
        let first = lines.firstIndex { $0.hasPrefix(start) } ?? lines.endIndex
        let end = lines[first...].firstIndex { !$0.hasPrefix("  ") } ?? lines.endIndex
        var variants: [String] = []
        for line in lines[first..<end] {
            if line.hasPrefix(start) { variants.append(line) } else { variants[variants.count - 1] += "\n" + line }
        }
        return packs(variants).enumerated().map { number, part in
            let names = part.map { String($0.dropFirst(start.count).prefix { $0 != ":" }) }
            return ("\(action)-\(number + 1).md", "\(action): \(names.joined(separator: ", "))",
                    (lines[..<first] + part + lines[end...]).joined(separator: "\n"))
        }
    }

    /// Texts in their order, in as few files of about the same length as the limit allows.
    private static func packs(_ texts: [String]) -> [[String]] {
        let total = texts.reduce(0) { $0 + $1.utf8.count }, count = (total + limit - 1) / limit
        var parts: [[String]] = [[]], size = 0
        for text in texts {
            if size >= total / count, parts.count < count {
                parts.append([])
                size = 0
            }
            parts[parts.count - 1].append(text)
            size += text.utf8.count
        }
        return parts
    }
}

/// Every name that the new list, the files and the commands have, for the checks of written text.
enum Vocabulary {
    static var all: [String: Any] {
        let catalog = JoinedCatalog.catalog, settings = SimulatorCatalog.settings.map(\.name)
        let programs = Set(catalog.entries.flatMap(\.commands).map(\.list))
        return [
            "version": Catalog.version,
            "problems": catalog.problems,
            "entries": catalog.entries.map(entry),
            "common": Dictionary(uniqueKeysWithValues: programs.map { list in
                (list.name, (catalog.common[list] ?? []).flatMap(\.command).compactMap(option))
            }),
            "commands": JoinedCatalog.shells.flatMap(\.entries).flatMap(\.commands)
                .map { ["program": $0.list.name, "words": $0.words] as [String: Any] },
            "settings": settings,
            "text": ([catalog.reference] + JoinedCatalog.shells.flatMap { shell in
                programs.sorted { $0.name < $1.name }.map { shell.commandHelp(for: $0) }
            }).joined(separator: "\n")
        ]
    }

    private static func entry(_ entry: Entry) -> [String: Any] {
        [
            "name": entry.name, "tool": entry.tool, "action": entry.action, "kind": entry.kind.rawValue,
            "served": entry.lists.contains(.new),
            "old": entry.old.map { [$0.tool, $0.action].filter { !$0.isEmpty }.joined(separator: " ") },
            "fields": fields(of: entry.shape, under: ""),
            "commands": entry.commands.map { ["program": $0.list.name, "words": $0.words] as [String: Any] }
        ]
    }

    /// The fields of a shape and of the objects inside, with the path of each.
    private static func fields(of shape: Shape, under prefix: String) -> [[String: Any]] {
        let selector = shape.selector.map { key in
            key.with { $0.type = .choice(shape.variants.map(\.value)) }
        }
        let all = [selector].compactMap(\.self) + shape.fields + shape.variants.flatMap(\.fields)
        return all.flatMap { field -> [[String: Any]] in
            let (values, shapes) = parts(of: field.type), path = prefix + field.name
            let own: [String: Any] = [
                "path": path, "name": field.name, "values": values.map(\.name), "oldValues": values.flatMap(\.old),
                "old": field.old.map(\.name), "options": field.command.compactMap(option),
                "served": field.lists?.contains(.new) ?? true
            ]
            return [own] + shapes.flatMap { fields(of: $0, under: path + ".") }
        }
    }

    private static func parts(of type: ValueType) -> ([Choice], [Shape]) {
        switch type {
        case .choice(let choices): (choices, [])
        case .object(let shape): ([], [shape])
        case .array(let element, _): parts(of: element)
        case .union(let types): types.map(parts).reduce(into: ([], [])) { all, own in
            all.0 += own.0
            all.1 += own.1
        }
        default: ([], [])
        }
    }

    private static func option(_ form: CommandForm) -> String? {
        switch form {
        case .option(let name), .flag(let name, _, _), .part(let name, _): name
        case .argument, .onOff, .rest, .text, .inside: nil
        }
    }
}
