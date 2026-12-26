import AutomatedChromeCLI
import BrowserKit
import GestureAutomationServer
package import HubCatalog
package import HubMCP
import MacControl

/// Only the new list joins areas. The compatibility readers still own their published schemas.
package enum HostedList {
    /// The words of a query that names a browser. The commands of the automated one do nothing in the browser of
    /// the person.
    private static func placed(_ entry: Entry) -> Entry {
        guard entry.places.isEmpty else { return entry }
        let isAutomated = entry.kind == .command || entry.name == "browser command"
        return entry.with { own in
            own.places = ["browser", "Chromium", "headless", "web"] + (isAutomated ? [] : ["Chrome", "Safari"])
        }
    }

    package static func make(
        areas: Set<CombinedList.Area> = Set(CombinedList.Area.allCases), appVersion: String,
        simulatorHelp: @escaping @Sendable ([Requirement]) -> LiveState = { _ in .unknown },
        browserHelp: @escaping @Sendable ([Requirement]) -> LiveState = { _ in .unknown },
        macHelp: @escaping @Sendable ([Requirement]) -> LiveState = { _ in .unknown }
    ) throws -> CombinedList {
        var sources: [CombinedList.Area: CombinedList.Source] = [:]
        if areas.contains(.simulator) {
            let order = GestureMCPServer.tools(on: .new).compactMap { $0["name"] as? String }
            sources[.simulator] = .init(GestureMCPServer.catalog, settings: [.command: SimulatorCatalog.settings],
                                        order: order)
        }
        let mac = areas.contains(.mac) ? MacCatalog.entries.filter { entry in
            switch entry.kind {
            case .action: entry.lists.contains(.new)
            case .document, .command: true
            case .unsupported: entry.about?.contains(.new) != false
            default: false
            }
        } : []
        if !mac.isEmpty {
            // A distinction for mac-cu alone can refer to a command absent from the hosted list.
            let actions = mac.map { action in
                action.with { entry in
                    entry.distinctions.removeAll { $0.lists?.contains(.new) == false }
                }
            }
            sources[.mac] = .init(Catalog(actions, appVersion: appVersion, summaries: MacCatalog.summaries,
                                          common: MacCatalog.common))
        }
        if areas.contains(.browser) {
            let entries = BrowserCatalog.entries.map(placed)
            sources[.browser] = .init(Catalog(entries, appVersion: appVersion,
                                              summaries: ["browser": BrowserCatalog.summary]))
        }
        // Catalog asks for state by requirements, including on a search hit. A Mac reader can
        // answer only the paths of the Mac tools served on this connection.
        let macPaths = mac.flatMap { entry in
            [entry.needs] + entry.shape.variants.map { entry.needs + $0.needs }
        }
        return try CombinedList(sources, appVersion: appVersion) { needs in
            if needs.contains(where: { if case .engine = $0 { true } else { false } }) {
                return browserHelp(needs)
            }
            guard !needs.isEmpty, macPaths.contains(needs) else { return simulatorHelp(needs) }
            return macHelp(needs)
        }
    }
}
