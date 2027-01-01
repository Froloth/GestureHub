import Foundation

extension Catalog {
    /// One flat object for each tool: APIs refuse `oneOf` at the top level. It takes every call that the parser takes,
    /// and more: the rules of an action are in its help.
    public func tools(on list: ToolList = .new) -> [[String: Any]] {
        let served = served(on: list)
        return Self.unique(served.map(\.1.tool)).map { tool in
            Self.tool(tool, summaries[tool], served.filter { $0.1.tool == tool }, on: list)
        } + [Self.helpTool]
    }

    private static func tool(_ tool: String, _ summary: String?, _ served: [(Entry, OldName)],
                             on list: ToolList) -> [String: Any] {
        let fields = served.flatMap { entry, name -> [[Parameter]] in
            let action = Parameter("action", .choice([Choice(name.action)]), required: true)
            let objects = entry.shape.limited(to: name).alternatives(on: list)
            return name.action.isEmpty ? objects : objects.map { [action] + $0 }
        }
        return [
            "name": tool,
            "description": summary ?? served.map(\.0.purpose).joined(separator: " "),
            "inputSchema": schema(of: fields, on: list)
        ]
    }

    /// One object that takes each of several ones, in any order. A key is required when all of them require it.
    static func schema(of objects: [[Parameter]], on list: ToolList) -> [String: Any] {
        let fields = Dictionary(grouping: objects.flatMap(\.self)) { $0.label(on: list) }
        let required = objects.map { Set($0.filter { $0.isRequired(on: list) }.map { $0.label(on: list) }) }
        let common = required.dropFirst().reduce(required.first ?? []) { $0.intersection($1) }
        var result: [String: Any] = ["type": "object", "additionalProperties": false]
        result["properties"] = fields.mapValues { same in
            let shown = same.map { Shown($0, on: list) }
            var schema = ValueType.schema(of: shown.map(\.type), on: list)
            if list == .new {
                let units = Set(shown.map(\.unit)).subtracting([""])
                // An object can have said the unit of its parts.
                if let unit = shortUnit(units, name: same.first?.name ?? "") { schema["description"] = unit }
            } else if let unit = shown.first?.unit, !unit.isEmpty, shown.allSatisfy({ $0.unit == unit }) {
                schema["description"] = unit
            }
            return schema
        }
        if !common.isEmpty { result["required"] = common.sorted() }
        return result
    }

    /// Keep the units needed for a first call. Full bounds and longer units appear on the action page.
    private static func shortUnit(_ units: Set<String>, name: String) -> String? {
        if units.contains("fraction of the current app frame"), units.count > 1 { return "points or 0-1" }
        if units.contains("meters"), units.count > 1 { return "screen widths or meters for orbit" }
        // The text of the tool says of what it is a fraction.
        if units.contains(where: { $0.hasPrefix("fraction 0-1") }) { return "0-1" }
        guard let unit = units.first, units.count == 1 else { return nil }
        return unitText(unit, name: name)
    }

    private static func unitText(_ unit: String, name: String) -> String? {
        switch unit {
        case "seconds", "degrees": return name.hasSuffix(unit) ? nil : unit
        case "milliseconds", "meters", "estimated tokens": return nil
        case "points of the portrait screen, not fractions and not pixels": return "portrait points"
        case "points from the top left of the window": return "window points"
        case "pixels or points from the top left": return "picture pixels or points"
        case "distance of each finger from the middle, fraction of the screen width": return "screen widths"
        case "fraction of the edge": return "edge fraction 0-1"
        default: return unit
        }
    }

    /// The `help` tool, which every list has.
    public static var helpTool: [String: Any] {
        let fields = helpFields.map { Parameter($0, .string) }
        return [
            "name": "help",
            "description": "Every action in full: parameters, limits, errors, example. "
                + "{} lists all names, query searches in English.",
            "inputSchema": schema(of: [fields], on: .new)
        ]
    }
}

extension ValueType {
    /// One schema that takes the values of all these types. Each kind of JSON value stands in it once.
    static func schema(of types: [Self], on list: ToolList) -> [String: Any] {
        let members = types.flatMap(\.members)
        let kinds = Catalog.unique(members.map(\.kind))
        let parts = kinds.map { kind in
            let fields = schema(of: kind, members.filter { $0.kind == kind }, on: list)
            guard list == .new else { return fields }
            return fields.filter { !["minimum", "maximum", "minItems", "maxItems", "maxLength"].contains($0.key) }
        }
        if parts.count == 1 { return parts[0] }
        let isPlain = parts.allSatisfy { $0.count == 1 }
        return isPlain ? ["type": parts.compactMap { $0["type"] }] : ["anyOf": parts]
    }

    /// A whole number is a number too.
    private var kind: String { jsonName == "integer" ? "number" : jsonName }

    private static func schema(of kind: String, _ types: [Self], on list: ToolList) -> [String: Any] {
        switch kind {
        case "string": textSchema(types)
        case "number": numberSchema(types)
        case "array": arraySchema(types, on: list)
        case "object":
            // An open object takes the keys of the closed ones.
            types.contains { if case .anyObject = $0 { true } else { false } } ? ["type": kind]
                : objectSchema(types, on: list)
        default: ["type": kind]
        }
    }

    /// An object whose parts all have one unit says it once, for example the points of a rectangle in a window.
    private static func objectSchema(_ types: [Self], on list: ToolList) -> [String: Any] {
        let schema = Catalog.schema(of: types.flatMap(\.shapes).flatMap { $0.alternatives(on: list) }, on: list)
        guard list == .new, var parts = schema["properties"] as? [String: [String: Any]], parts.count > 1 else {
            return schema
        }
        // `points` of a size and `window points` of a corner are the same unit.
        let units = parts.values.map { $0["description"] as? String ?? "" }
        let unit = units.max { $0.count < $1.count } ?? ""
        guard units.allSatisfy({ !$0.isEmpty && unit.hasSuffix($0) }) else { return schema }
        parts = parts.mapValues { $0.filter { $0.key != "description" } }
        return schema.merging(["properties": parts, "description": unit]) { $1 }
    }

    private static func textSchema(_ types: [Self]) -> [String: Any] {
        guard types.contains(where: \.isFreeText) else {
            return ["type": "string", "enum": Catalog.unique(types.flatMap(\.choices).map(\.name))]
        }
        // The length in a schema counts code points, and no text has more of them than bytes.
        let bytes = types.map { type -> Int? in
            if case .sized(let size) = type { return size.bytes }
            return type.choices.map(\.name.utf8.count).max()
        }
        var schema: [String: Any] = ["type": "string"]
        if !bytes.contains(nil), let most = bytes.compactMap(\.self).max() { schema["maxLength"] = most }
        return schema
    }

    private static func numberSchema(_ types: [Self]) -> [String: Any] {
        let bounds = types.map { type -> Bounds in
            switch type {
            case .whole(let bounds), .real(let bounds): bounds
            default: Bounds()
            }
        }
        let isWhole = types.allSatisfy { $0.jsonName == "integer" }
        var schema = limits(bounds, "minimum", "maximum")
        schema["type"] = isWhole ? "integer" : "number"
        return schema
    }

    private static func arraySchema(_ types: [Self], on list: ToolList) -> [String: Any] {
        var elements: [Self] = [], counts: [Bounds] = []
        for case let .array(element, count) in types {
            elements.append(element)
            counts.append(count)
        }
        var result = limits(counts, "minItems", "maxItems")
        result["type"] = "array"
        result["items"] = schema(of: elements, on: list)
        return result
    }

    /// The smallest range with all of them. An open end stays open.
    private static func limits(_ bounds: [Bounds], _ low: String, _ high: String) -> [String: Any] {
        let ranges = bounds.compactMap(\.range)
        guard ranges.count == bounds.count, let least = ranges.map(\.lowerBound).min(),
              let most = ranges.map(\.upperBound).max() else { return [:] }
        var limits: [String: Any] = [:]
        if least.isFinite, !(low == "minItems" && least == 0) { limits[low] = json(least) }
        if most.isFinite { limits[high] = json(most) }
        return limits
    }

    private static func json(_ value: Double) -> Any { Int(exactly: value) ?? value }
}
