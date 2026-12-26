package import HubCatalog
internal import Synchronization

/// The descriptions and dispatch keys of one connection. Building them never asks for live state.
package struct CombinedList: Sendable {
    package enum Area: CaseIterable, Sendable { case simulator, mac, browser }

    package struct Source: Sendable {
        let catalog: Catalog
        let settings: [ToolList: [Setting]]
        let order: [String]

        package init(_ catalog: Catalog, settings: [ToolList: [Setting]] = [:], order: [String] = []) {
            self.catalog = catalog
            self.settings = settings
            self.order = order
        }
    }

    package struct Collision: Error, Equatable {
        let tool: String
        let action: String
    }

    package let served: ServedList
    private let routes: [String: [String: Area]]
    private let names: [String]

    package init(_ sources: [Area: Source], on list: ToolList = .new, appVersion: String,
                 state: @escaping @Sendable ([Requirement]) -> LiveState = { _ in .unknown }) throws {
        var entries: [Entry] = []
        var summaries: [String: String] = [:]
        var common: [ToolList: [Parameter]] = [:]
        var settings: [ToolList: [Setting]] = [:]
        var byTool: [String: [String: Area]] = [:]
        var ordered: [String] = []
        for area in Area.allCases {
            guard let source = sources[area] else { continue }
            var added: [String] = []
            for entry in source.catalog.entries {
                // The help pages also cite command and file definitions. These have no dispatch key.
                guard entry.kind == .action, entry.lists.contains(list) else {
                    if entry.kind != .action { entries.append(entry) }
                    continue
                }
                entries.append(entry)
                let aliases = entry.old.filter { $0.lists.contains(list) }
                let own = OldName(entry.tool, entry.action, on: [list])
                for name in aliases.isEmpty ? [own] : aliases {
                    guard name.tool != "help", byTool[name.tool]?[name.action] == nil,
                          byTool[name.tool]?.values.first.map({ $0 == area }) ?? true else {
                        throw Collision(tool: name.tool, action: name.action)
                    }
                    byTool[name.tool, default: [:]][name.action] = area
                    if !added.contains(name.tool) { added.append(name.tool) }
                    summaries[name.tool] = source.catalog.summaries[name.tool]
                }
            }
            for name in source.order + added where added.contains(name) && !ordered.contains(name) {
                ordered.append(name)
            }
            common.merge(source.catalog.common, uniquingKeysWith: +)
            settings.merge(source.settings, uniquingKeysWith: +)
        }
        routes = byTool
        names = ordered
        served = ServedList(Catalog(entries, appVersion: appVersion, summaries: summaries,
                                    common: common, settings: settings, state: state), on: list)
    }

    package var tools: [[String: Any]] {
        let made = served.catalog.tools(on: served.list)
        return (names + ["help"]).compactMap { name in made.first { $0["name"] as? String == name } }
    }

    package var instructions: String {
        let lines = names.map { name in
            served.catalog.summaries[name].map { "\(name) — \($0)" } ?? name
        }
        return (["Use help {} for all actions or help with a tool and action for limits and examples."] + lines)
            .joined(separator: "\n")
    }

    /// One index per connection. Listing tools or reading a named page does not build it.
    private final class Searches: Sendable {
        let prepared = Mutex<Catalog?>(nil)
    }

    private let searches = Searches()

    package var searchable: Catalog {
        searches.prepared.withLock { cache in
            if let ready = cache { return ready }
            let catalog = served.catalog.indexed(on: served.list)
            cache = catalog
            return catalog
        }
    }

    package func help(_ arguments: [String: Any]) throws -> String {
        let catalog = arguments["query"] == nil ? served.catalog : searchable
        return try catalog.help(arguments, on: served.list)
    }

    package func area(for tool: String, action: String) -> Area? { routes[tool]?[action] }

    /// The area reader validates its arguments. In particular, a Mac reader normalizes them before checking.
    package func area(for tool: String) throws -> Area {
        if let area = routes[tool]?.values.first { return area }
        _ = try served.check(tool, [:])
        throw InputError(tool, "unknown tool", valid: names, help: "help {}")
    }
}
