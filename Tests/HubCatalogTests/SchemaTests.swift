import Foundation
import HubCatalog
import Testing

/// As much of JSON Schema as the tool lists use.
enum Validator {
    /// Why the schema refuses the value. nil: it takes it.
    static func mistake(_ value: Any, _ schema: [String: Any], at path: String = "") -> String? {
        if let choices = schema["anyOf"] as? [[String: Any]] {
            return choices.contains { mistake(value, $0, at: path) == nil } ? nil : "\(path): fits no choice"
        }
        let types = (schema["type"] as? [String]) ?? [schema["type"] as? String].compactMap(\.self)
        guard types.contains(where: { isType(value, $0) }) else { return "\(path): is not \(types)" }
        if let values = schema["enum"] as? [String], !values.contains(value as? String ?? "") {
            return "\(path): not in the value set"
        }
        if let object = value as? [String: Any] { return mistake(object: object, schema, at: path) }
        if let list = value as? [Any] { return mistake(list: list, schema, at: path) }
        let length = (value as? String)?.unicodeScalars.count ?? 0
        if length > schema["maxLength"] as? Int ?? .max { return "\(path): is too long" }
        return isInside((value as? NSNumber)?.doubleValue, schema, "minimum", "maximum") ? nil : "\(path): out of range"
    }

    private static func mistake(object: [String: Any], _ schema: [String: Any], at path: String) -> String? {
        let missing = (schema["required"] as? [String] ?? []).filter { object[$0] == nil }
        if !missing.isEmpty { return "\(path): needs \(missing)" }
        let known = schema["properties"] as? [String: [String: Any]] ?? [:]
        for (key, value) in object {
            guard let own = known[key] else {
                if schema["additionalProperties"] as? Bool == false { return "\(path): has no \(key)" }
                continue
            }
            if let wrong = mistake(value, own, at: "\(path).\(key)") { return wrong }
        }
        return nil
    }

    private static func mistake(list: [Any], _ schema: [String: Any], at path: String) -> String? {
        guard isInside(Double(list.count), schema, "minItems", "maxItems") else { return "\(path): wrong count" }
        guard let items = schema["items"] as? [String: Any] else { return nil }
        return list.lazy.compactMap { mistake($0, items, at: path + "[]") }.first
    }

    private static func isInside(_ value: Double?, _ schema: [String: Any], _ low: String, _ high: String) -> Bool {
        guard let value else { return true }
        let least = (schema[low] as? NSNumber)?.doubleValue ?? -.infinity
        return value >= least && value <= (schema[high] as? NSNumber)?.doubleValue ?? .infinity
    }

    private static func isType(_ value: Any, _ type: String) -> Bool {
        let number = value as? NSNumber
        let isBoolean = number.map { $0 === NSNumber(value: true) || $0 === NSNumber(value: false) } ?? false
        return switch type {
        case "boolean": isBoolean
        case "integer": !isBoolean && number.map { $0.doubleValue == $0.doubleValue.rounded() } ?? false
        case "number": !isBoolean && number != nil
        case "string": value is String
        case "array": value is [Any]
        case "object": value is [String: Any]
        case "null": value is NSNull
        default: false
        }
    }
}

/// The schema of a tool takes every call that the parser takes, in any order of the declarations.
@Suite struct Schemas {
    private static let all = RealTools.entries + MoreTools.entries

    private static func turned(_ shape: Shape) -> Shape {
        Shape(shape.fields.reversed().map(turned), groups: shape.groups, by: shape.selector,
              shape.variants.reversed().map { own in own.with { $0.fields = $0.fields.reversed().map(turned) } })
    }

    private static func turned(_ field: Parameter) -> Parameter { field.with { $0.type = turned($0.type) } }

    private static func turned(_ type: ValueType) -> ValueType {
        switch type {
        case .object(let shape): .object(turned(shape))
        case let .array(element, count): .array(turned(element), count)
        case .union(let types): .union(types.reversed().map(turned))
        default: type
        }
    }

    private static func object(_ text: some StringProtocol) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    }

    /// Every example that help shows, on every list, with the variants in both orders.
    @Test(arguments: [false, true])
    func examples(_ isTurned: Bool) throws {
        let entries = isTurned ? Self.all.map { entry in entry.with { $0.shape = Self.turned($0.shape) } } : Self.all
        let catalog = Catalog(entries, appVersion: "1")
        #expect(catalog.problems.isEmpty)
        var count = 0
        for list in ToolList.all {
            for tool in catalog.tools(on: list) {
                let name = try #require(tool["name"] as? String), start = "Example: \(name) {"
                let schema = try #require(tool["inputSchema"] as? [String: Any])
                let pages = Self.pages(catalog, name, schema, on: list)
                for line in pages.flatMap({ $0.split(separator: "\n") }) where line.hasPrefix(start) {
                    let input = try Self.object("{\(line.dropFirst(start.count))")
                    #expect(Validator.mistake(input, schema) == nil, "\(list.name): \(line)")
                    count += 1
                }
            }
        }
        #expect(count > 30)
    }

    private static func pages(_ catalog: Catalog, _ tool: String, _ schema: [String: Any],
                              on list: ToolList) -> [String] {
        let fields = schema["properties"] as? [String: [String: Any]]
        let actions = fields?["action"]?["enum"] as? [String]
        return actions?.map { catalog.help(tool: tool, action: $0, on: list) } ?? [catalog.help(tool: tool, on: list)]
    }

    /// Calls whose variants have the same key with another type or other required keys.
    @Test(arguments: [
        ("tutor", #"{"action":"update","step_patch":{"expect":{"kind":"checked","value":true}}}"#),
        ("tutor", #"{"action":"update","step_patch":{"expect":{"kind":"value_equals","value":"a"}}}"#),
        ("tutor", #"{"action":"update","step_patch":{"expect":{"kind":"value_equals","value":2.5}}}"#),
        ("tutor", #"{"action":"update","step_patch":{"expect":{"kind":"any_change"}}}"#),
        ("browser", #"{"action":"command","command":"select","options":{"session":"s","values":[""]}}"#),
        ("browser", #"{"action":"command","command":"wait","options":{"session":"s"}}"#),
        ("browser", #"{"action":"key","engine":"apple_events","key":"F1"}"#),
        ("tutor", #"{"action":"start","label":"éééé","steps":[{"title":"ééééé"}]}"#)
    ])
    func differentVariants(_ tool: String, _ text: String) throws {
        for entries in [Self.all, Self.all.map { entry in entry.with { $0.shape = Self.turned($0.shape) } }] {
            let catalog = Catalog(entries, appVersion: "1"), input = try Self.object(text)
            _ = try ServedList(catalog).check(tool, input)
            let schema = catalog.tools().first { $0["name"] as? String == tool }?["inputSchema"]
            #expect(try Validator.mistake(input, #require(schema as? [String: Any])) == nil)
        }
    }

    /// The validator is no use when it takes everything.
    @Test(arguments: [
        #"{"step_patch":{}}"#, #"{"action":"update","step_patch":{"expect":{}}}"#,
        #"{"action":"update","step_patch":{"expect":{"kind":"other"}}}"#, #"{"action":"update","step_patch":{"a":1}}"#,
        #"{"action":"update","step_patch":{"expect":{"kind":"checked","value":null}}}"#
    ])
    func validatorRefuses(_ text: String) throws {
        let catalog = Catalog([RealTools.update], appVersion: "1")
        let schema = try #require(catalog.tools().first?["inputSchema"] as? [String: Any])
        #expect(try Validator.mistake(Self.object(text), schema) != nil)
    }
}
