@testable import HubCatalog
import Testing

/// The parameters of the old list, each under the name of the code that reads it.
enum MacPaths {
    /// Each parameter that the input sends: `actions.click_at.x`, `steps.expect.checked.value`.
    static func sent(_ input: [String: Any], in shape: Shape, below prefix: String = "") -> Set<String> {
        let key = shape.selecting(on: .macCU)
        let given = key.flatMap { key in input[key.name] as? String }?.lowercased()
        let variant = shape.variants.first { variant in
            given.map { ([variant.value.name] + variant.value.old).map { $0.lowercased() }.contains($0) } ?? true
        }
        let common = ([key].compactMap(\.self) + shape.fields).map { ($0.name, $0) }
        let own = variant.map { variant in variant.fields.map { (Shape.path($0, in: variant), $0) } } ?? []
        var paths: Set<String> = []
        for (name, field) in common + own {
            for (word, value) in input where field.isSpelled(word, on: .macCU) {
                paths.insert(prefix + name)
                let objects = (value as? [String: Any]).map { [$0] } ?? value as? [[String: Any]] ?? []
                for object in objects {
                    for inner in field.type.shapes {
                        paths.formUnion(sent(object, in: inner, below: prefix + name + "."))
                    }
                }
            }
        }
        return paths
    }

    /// Every action of the tool has these, whatever it does: the queue and the engine read them before the action.
    private static let shared: Set<String> = ["queue_seconds", "engine", "apple_events.browser", "extension.profile"]

    static func reader(of path: String, as name: OldName) -> String {
        name.tool == "browser" && shared.contains(path) ? "browser \(path)" : "\(name.name) \(path)"
    }

    static func declared(by catalog: Catalog) -> Set<String> {
        catalog.served(on: .macCU).filter { $0.0.kind == .action }.reduce(into: []) { all, served in
            let (entry, name) = served
            all.insert(name.name)
            all.formUnion(entry.shape.paths(on: .macCU, as: name).map { reader(of: $0, as: name) })
        }
    }
}
