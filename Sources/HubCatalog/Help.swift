extension Catalog {
    /// Hits that are given in full. More are named.
    private static let fullHits = 3
    private static let searchBytes = 16_000
    /// Entries that come close, when nothing has all words.
    private static let closestEntries = 5

    /// The parameters of the `help` tool. All are text and optional.
    static let helpFields = ["tool", "action", "query"]

    /// The answer to a call of the `help` tool.
    public func help(_ input: [String: Any], on list: ToolList) throws -> String {
        for (key, value) in input.sorted(by: { $0.key < $1.key }) {
            guard Self.helpFields.contains(key) else {
                let nearest = Spell.nearest(key, in: Self.helpFields)
                throw InputError(key, "unknown parameter", nearest: nearest, valid: Self.helpFields, help: "help {}")
            }
            guard value is String else { throw InputError(key, "expected text", help: "help {}") }
        }
        return help(tool: input["tool"] as? String, action: input["action"] as? String,
                    query: input["query"] as? String, on: list)
    }

    /// The answer of the `help` tool. It needs no lease, never waits and asks for no permission.
    public func help(tool: String? = nil, action: String? = nil, query: String? = nil,
                     on list: ToolList = .new) -> String {
        if let query { return search(query, on: list) }
        guard let tool else { return overview(on: list) }
        // The name on the list of the caller wins over the name on another one.
        let served = served(on: list).filter { $0.1.tool == tool && (action == nil || $0.1.action == action) }
        if served.count == 1, action != nil || served[0].1.action.isEmpty {
            return full(served[0].0, as: served[0].1, on: list)
        }
        if served.isEmpty, let action, let part = part(tool, action, on: list) { return part }
        let others = served.isEmpty ? called(tool, action) : action == nil ? absent(tool, on: list) : []
        if served.isEmpty, others.isEmpty {
            let name = [tool, action].compactMap(\.self).joined(separator: " ")
            return "No entry has this name: \(name)\n" + search(name, on: list)
        }
        if served.isEmpty, others.count == 1 {
            return pages(hit(others[0], as: tool, action ?? ""), on: list).joined(separator: "\n\n")
        }
        let lines = served.map { "\($0.1.name): \($0.0.purpose)" }
            + others.map { "\($0.name): \($0.purpose) (\(remark($0, on: list) ?? "not in this list"))" }
        return (lines + ["For one action in full: help {\"tool\":\"\(tool)\",\"action\":…}"]).joined(separator: "\n")
    }

    /// One variant of a long entry: `command wait` is the command `wait` of the action `command`.
    private func part(_ tool: String, _ words: String, on list: ToolList) -> String? {
        guard list == .new else { return nil }
        for (entry, name) in served(on: list) where name.tool == tool && words.hasPrefix(name.action + " ") {
            guard entry.hasVariantIndex(on: list) else { continue }
            let value = words.dropFirst(name.action.count + 1)
            let found = entry.shape.variants(on: list).filter { $0.value.name == value }
            if !found.isEmpty { return full(entry, as: name, only: found, on: list) }
            let names = entry.shape.variants(on: list).map(\.value.name)
            if let near = Spell.nearest(String(value), in: names) {
                return "No entry has this name: \(tool) \(words)\nNearest: " + entry.variantHelp(near)
            }
        }
        return nil
    }

    /// The entries that any list or version knows under this name.
    private func called(_ tool: String, _ action: String?) -> [Entry] {
        entries.filter { entry in
            action.map { entry.isCalled(tool, $0) } ?? (entry.tool == tool || entry.spoken.contains { $0.tool == tool })
        }
    }

    /// An old name can stand for one operation. The page shows only that one.
    private func hit(_ entry: Entry, as tool: String, _ action: String) -> Search.Hit {
        let name = entry.spoken.first { $0.tool == tool && $0.action == action }
        guard let name, let key = entry.shape.selector?.name, name.preset[key] != nil else {
            return Search.Hit(entry: entry, variants: nil)
        }
        return Search.Hit(entry: entry, variants: entry.shape.variants.filter { name.selects($0, of: entry.shape) })
    }

    private func absent(_ tool: String, on list: ToolList) -> [Entry] {
        entries.filter { $0.tool == tool && $0.names(on: list).isEmpty && $0.about?.contains(list) ?? true }
    }

    /// What a short line says about an entry that the caller cannot call.
    private func remark(_ entry: Entry, on list: ToolList, brief: Bool = false) -> String? {
        switch entry.kind {
        case .unsupported where brief && (entry.about?.contains(list) ?? true): "absent"
        case .unsupported: entry.absence(on: list)
        case .document: "document"
        case .command where list == .new || list == .browserHub:
            brief ? "shell only" : "\(entry.home.name) in a shell, not in this list"
        default: entry.names(on: list).isEmpty ? entry.home.name : nil
        }
    }

    private func full(_ entry: Entry, as name: OldName? = nil, only found: [Variant]? = nil,
                      on list: ToolList) -> String {
        full([(name, found)], of: entry, on: list)[0]
    }

    /// The page stays whole. The live states share what is left of the budget, so that no state of a Mac exceeds it.
    /// Only a path that this list serves has one.
    private func full(_ parts: [(name: OldName?, found: [Variant]?)], of entry: Entry, on list: ToolList) -> [String] {
        let pages = parts.map { name, found in
            let item = Page(entry, in: self, on: list, as: name, only: found)
            return entry.hasVariantIndex(on: list) ? item.indexedHelp : item.text
        }
        let taken = pages.reduce(0) { $0 + $1.utf8.count + 2 }
        let room = max(0, Self.searchBytes - taken) / parts.count
        return zip(pages, parts).map { page, part in
            guard part.name != nil || !entry.names(on: list, for: part.found).isEmpty else { return page }
            let own = part.found ?? part.name.map { name in
                entry.shape.variants(on: list).filter { name.selects($0, of: entry.shape) }
            }
            let states = now(entry, own, on: list).joined(separator: "\n")
            return page + "\n" + Names.clipped(states, to: room)
        }
    }

    private var title: String { "GestureHub \(appVersion()), catalog \(Self.version)" }

    private func overview(on list: ToolList) -> String {
        let elsewhere = entries.filter { $0.runs && $0.names(on: list).isEmpty }
        let sections = [
            Self.names(served(on: list).map(\.1)),
            Self.section("Exists, not in this list", elsewhere),
            Self.section("Documents", entries.filter { $0.kind == .document }),
            Self.section("Does not exist; help gives the nearest way", entries.filter { entry in
                entry.kind == .unsupported && entry.about?.contains(list) ?? true
            })
        ]
        return ([title] + sections.filter { !$0.isEmpty }).joined(separator: "\n")
    }

    private static func section(_ title: String, _ entries: [Entry]) -> String {
        entries.isEmpty ? "" : "\(title):\n" + names(entries.map { OldName($0.tool, $0.action, on: []) })
    }

    /// One line for each tool.
    private static func names(_ names: [OldName]) -> String {
        let lines = unique(names.map(\.tool)).map { tool in
            let actions = names.filter { $0.tool == tool && !$0.action.isEmpty }.map(\.action)
            return actions.isEmpty ? tool : "\(tool): \(actions.joined(separator: ", "))"
        }
        return lines.joined(separator: "\n")
    }

    // MARK: Search

    private func search(_ query: String, on list: ToolList) -> String {
        search(index(on: list).find(query), on: list)
    }

    func search(_ answer: Search.Answer, on list: ToolList) -> String {
        switch answer {
        case .hits(let hits):
            // Keep each hit together, including the pages for all of its old names.
            var full = hits.prefix(Self.fullHits).map { pages($0, on: list).joined(separator: "\n\n") }
            var more = hits.dropFirst(full.count).map { line($0, on: list) }
            while true {
                let head = full.joined(separator: "\n\n")
                let marker = "\n\nMore hits:\n"
                let text = more.isEmpty ? head : head + marker + more.joined(separator: "\n")
                if text.utf8.count <= Self.searchBytes || hits.count == 1 { return text }
                if full.count == 1 {
                    return head + brief(hits.dropFirst(), marker, room: Self.searchBytes - head.utf8.count, on: list)
                }
                full.removeLast()
                more.insert(line(hits[full.count], on: list), at: 0)
            }
        case let .none(closest, unknown, isEnglish):
            return noHit(closest, unknown, isEnglish: isEnglish, on: list)
        }
    }

    /// The last hits go when the short lines do not fit either.
    private func brief(_ hits: ArraySlice<Search.Hit>, _ marker: String, room: Int, on list: ToolList) -> String {
        var lines = hits.map { line($0, on: list, style: .brief) }
        while !lines.isEmpty {
            let left = hits.count - lines.count
            let text = marker + lines.joined(separator: "\n")
                + (left == 0 ? "" : "\n\(left) more had no room. Search with more exact words")
            if text.utf8.count <= room { return text }
            lines.removeLast()
        }
        return ""
    }

    /// One page, or one for each old name that stands for a part of the entry.
    func pages(_ hit: Search.Hit, on list: ToolList) -> [String] {
        let names = hit.entry.names(on: list, for: hit.variants)
        guard names.count > 1 else { return [full(hit.entry, as: names.first, only: hit.variants, on: list)] }
        return full(names.map { name in
            (name, hit.variants?.filter { name.selects($0, of: hit.entry.shape) })
        }, of: hit.entry, on: list)
    }

    private enum LineStyle { case closest, summary, brief }

    /// On broad searches drop descriptions before losing a hit, its availability or its help call.
    private func line(_ hit: Search.Hit, on list: ToolList, style: LineStyle = .summary) -> String {
        let names = hit.entry.names(on: list, for: hit.variants)
        let name = names.first?.name ?? hit.entry.name
        let values = hit.variants.map { $0.map { Shown.name(of: $0.value, on: list) }.joined(separator: ", ") }
        let path = values.map { " \(hit.entry.shape.selector?.label(on: list) ?? "") \($0)" } ?? ""
        let remark = remark(hit.entry, on: list, brief: style == .brief).map { " (\($0))" } ?? ""
        let advice: [String]
        if hit.entry.hasVariantIndex(on: list) {
            advice = hit.variants?.map { hit.entry.variantHelp($0.value.name) } ?? [hit.entry.helpCall]
        } else if style != .closest {
            advice = names.isEmpty ? [hit.entry.helpCall] : names.map(\.helpCall)
        } else {
            advice = []
        }
        let purpose = style == .brief ? "" : ": " + hit.entry.purpose
        return ([name + (style == .brief ? "" : path) + remark + purpose] + advice).joined(separator: " ")
    }

    /// Says which words no entry knows, and what comes closest. It never says that a feature does not exist: one other
    /// word can hide one that does.
    private func noHit(_ closest: [Search.Hit], _ unknown: [String], isEnglish: Bool, on list: ToolList) -> String {
        let near = closest.prefix(Self.closestEntries)
        let tools = Set(near.map(\.entry.tool))
        let offered = served(on: list)
        let actions = offered.filter { tools.contains($0.0.tool) }.map(\.1)
        let simulatorOnly = list == .simulator || list == .legacy
            || (list == .new && offered.contains { $0.0.tool == "device" }
                && !offered.contains { ["act", "browser"].contains($0.0.tool) })
        let missing: String = unknown.isEmpty ? "all of these words together" : unknown.joined(separator: ", ")
        let nearest: String = near.map { line($0, on: list, style: .closest) }.joined(separator: "\n")
        let allActions: String = actions.isEmpty ? "" : "All actions of these tools:\n" + Self.names(actions)
        let scopeNote: String = simulatorOnly
            ? "This server serves simulator tools only. For Mac and browser tools, run the app’s gesturectl mcp "
                + "without --no-app or --areas simulator."
            : "help {} lists every action on this server."
        let lines: [String] = [
            "No entry covers: " + missing,
            isEnglish ? "" : "search uses English words",
            near.isEmpty ? "" : "Closest entries:",
            nearest,
            allActions,
            scopeNote
        ]
        return lines.filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

extension Entry {
    /// A long selector gets an index in interactive help. References always print the complete page.
    func hasVariantIndex(on list: ToolList) -> Bool {
        list == .new && kind == .action && !action.isEmpty && shape.variants(on: list).count >= 20
    }

    package func variantHelp(_ value: String) -> String {
        OldName(tool, action + " " + value, on: [.new]).helpCall
    }
}
