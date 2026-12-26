@testable import HubCatalog
@testable import MacControl
import Testing

/// Every limit of the entries that the tool list of today does not have: at which parameter of which action, for which
/// kind of value, and from where to where. A call with the last value is taken, and one with the next value is not.
struct MacRestrictionTests {
    struct Limited: Sendable, CustomTestStringConvertible {
        /// As `texts(of:)` says it.
        let limit: String
        let reason: String
        /// The last value that is taken and the first one that is refused, as JSON.
        let values: [(taken: String, refused: String)]
        let list: ToolList
        /// Calls with `#` in the place of the value.
        let calls: [String]

        init(_ limit: String, _ reason: String, _ values: [(taken: String, refused: String)],
             on list: ToolList = .macCU, _ calls: [String]) {
            (self.limit, self.reason, self.values, self.list, self.calls) = (limit, reason, values, list, calls)
        }

        var testDescription: String { "\(limit), \(reason): \(calls[0])" }
    }

    // MARK: The calls

    private static func read(_ more: String) -> String { "get_app_state {\"app\":\"A\",\(more)}" }
    private static func act(_ more: String) -> String {
        "act {\"app\":\"A\",\"actions\":[{\"type\":\"wait\"}],\(more)}"
    }
    private static func item(_ type: String, _ more: String) -> String {
        "act {\"app\":\"A\",\"actions\":[{\"type\":\"\(type)\",\(more)}]}"
    }
    private static func page(_ action: String, _ more: String) -> String {
        "browser {\"action\":\"\(action)\",\(more)}"
    }
    private static func tutor(_ action: String, _ more: String) -> String {
        "tutor {\"action\":\"\(action)\",\(more)}"
    }
    private static func step(_ more: String) -> String {
        tutor("start", "\"app\":\"A\",\"steps\":[{\"title\":\"T\",\(more)}]")
    }
    private static func patch(_ more: String) -> String { tutor("update", "\"step_patch\":{\(more)}") }

    /// A field of a step, in `start` and in a patch.
    private static func both(_ more: String) -> [String] { [step(more), patch(more)] }

    /// A field of a target: that of the step and that of its check, in `start` and in a patch.
    private static func target(_ more: String) -> [String] {
        both("\"target\":{\(more)}") + both("\"expect\":{\"kind\":\"any_change\",\"target\":{\(more)}}")
    }

    /// What each action that reads the page needs before that.
    private static let reading = [
        page("page", #""text_limit":#"#), page("click", #""element":1,"read":true,"text_limit":#"#),
        page("fill", #""element":1,"text":"a","read":true,"text_limit":#"#),
        page("key", #""engine":"devtools","key":"a","read":true,"text_limit":#"#),
        page("navigate", #""url":"a","read":true,"text_limit":#"#),
        page("select_tab", #""tab":"1.1","read":true,"text_limit":#"#),
        page("select", #""tab":"1.1","read":true,"text_limit":#"#)
    ]

    private static func tabs(_ engine: String) -> [String] {
        ["select_tab", "select", "close_tab"].map { page($0, "\"engine\":\"\(engine)\",\"tab\":#") }
    }

    // MARK: The table

    private static func long(_ count: Int) -> String { "\"" + String(repeating: "a", count: count) + "\"" }
    private static let twenty = (1...21).map { "{\"title\":\"\($0)\"}" }
    private static let empty = "an empty text is an error today"
    private static let filled = [(taken: #""a""#, refused: #""""#)]
    private static let index = [(taken: "0", refused: "-1")]

    static let table: [Limited] = texts + numbers

    private static let texts: [Limited] = [
        .init("text, not empty", empty, filled, [
            read(##""chain":#"##), #"get_app_state {"app":#}"#, act(##""chain":#"##),
            #"act {"actions":[{"type":"wait"}],"app":#}"#, item("press_key", #""key":#"#),
            item("select_text", #""element":1,"text":#"#), item("perform", #""element":1,"action":#"#),
            item("click_at", #""x":1,"y":1,"capture_id":#"#),
            item("drag", #""x":1,"y":1,"to_x":1,"to_y":1,"capture_id":#"#),
            page("page", #""browser":#"#), page("page", #""engine":"extension","profile":#"#),
            page("open", #""url":#"#), page("navigate", #""url":#"#),
            page("key", #""engine":"devtools","key":#"#), page("wait", #""selector":#"#), page("js", #""code":#"#),
            page("response_body", #""engine":"devtools","request_id":#"#),
            tutor("start", #""steps":[{"title":"T"}],"app":#"#), step(#""id":#"#)
        ] + tabs("extension") + tabs("devtools") + both(#""expect":{"kind":"window_title_contains","value":#}"#)),
        .init("text, not empty", "mac-R11", [(#""1.1""#, #""""#), (#""1.1""#, #""1""#)], tabs("apple_events")),
        .init("each text, not empty", empty, filled, [item("menu", #""path":[#]"#)]),
        .init("text, not empty, at most 240 characters", empty, filled, [
            tutor("start", #""app":"A","steps":[{"title":#}]"#), patch(#""title":#"#)
        ]),
        // The old list cuts these before the check, as the code does.
        .init("text, not empty, at most 240 characters", "mac-R6", [(long(240), long(241))], on: .new, [
            tutor("start", #""app":"A","steps":[{"title":#}]"#), patch(#""title":#"#)
        ]),
        .init("text, at most 2000 characters", "mac-R6", [(long(2000), long(2001))], on: .new, both(#""detail":#"#)),
        .init("text, at most 80 characters", "mac-R6", [(long(80), long(81))], on: .new, both(#""target_label":#"#))
    ]

    private static let numbers: [Limited] = [
        .init("whole from 0", "a negative number names nothing today", index, [
            item("click", #""element":#"#), item("set_value", #""text":"a","element":#"#),
            item("select_text", #""text":"a","element":#"#), item("scroll", #""element":#"#),
            item("perform", #""action":"a","element":#"#), page("click", #""element":#"#),
            page("fill", #""text":"a","element":#"#)
        ] + target(#""element":#"#)),
        .init("whole from 0", "mac-R1", index, reading),
        .init("number from 0", "a place left of the window is no place in it", [("0", "-0.5")], [
            item("click_at", #""y":1,"x":#"#), item("click_at", #""x":1,"y":#"#)
        ] + ["x", "y", "to_x", "to_y"].map { name in
            let others = ["x", "y", "to_x", "to_y"].filter { $0 != name }.map { "\"\($0)\":1," }.joined()
            return item("drag", others + "\"\(name)\":#")
        }),
        .init("whole from 1", "mac-R1", [("1", "0")], [
            item("click", #""element":1,"count":#"#), item("click_at", #""x":1,"y":1,"count":#"#)
        ]),
        .init("number from 0.1", "mac-s13", [("0.1", "0.09")], [item("scroll", #""element":1,"pages":#"#)]),
        .init("number 0 to 10", "mac-R1", [("0", "-0.1"), ("10", "10.1")], [item("wait", #""seconds":#"#)]),
        .init("number 0 to 120", "mac-s9", [("0", "-0.1"), ("120", "120.1")], [
            read(#""wait":#"#), act(#""wait":#"#), page("page", #""wait":#"#),
            tutor("start", #""app":"A","steps":[{"title":"T"}],"wait":#"#)
        ]),
        .init("number 0.5 to 30", "mac-R1", [("0.5", "0.4"), ("30", "30.1")], [page("wait", #""seconds":#"#)]),
        .init("number 1 to 120", "mac-R1", [("1", "0.9"), ("120", "120.1")], [tutor("wait", #""timeout":#"#)]),
        .init("whole 1 to 500", "mac-H12", [("1", "0"), ("500", "501")], [
            page("network", #""limit":#"#), page("console", #""limit":#"#)
        ]),
        .init("whole 1 to 20", "a walkthrough has at most 20 steps today", [("1", "0"), ("20", "21")], [
            tutor("goto", #""step":#"#), tutor("update", #""title":"T","step":#"#)
        ]),
        .init("number 0 to 20000 without 0, 20000", "an error today", [("0.1", "0"), ("19999", "20000")],
              target(#""rect":{"x":1,"y":1,"height":1,"width":#}"#)
                  + target(#""rect":{"x":1,"y":1,"width":1,"height":#}"#)),
        .init("items from 1", "an empty list is an error today", [(#"[{"type":"wait"}]"#, "[]")], [
            #"act {"app":"A","actions":#}"#
        ]),
        .init("items from 1", "an empty list is an error today", [(#"["File"]"#, "[]")], [item("menu", #""path":#"#)]),
        .init("items 1 to 20", "a walkthrough has 1 to 20 steps today", [
            ("[\(twenty[0])]", "[]"),
            ("[\(twenty.prefix(20).joined(separator: ","))]", "[\(twenty.joined(separator: ","))]")
        ], [tutor("start", #""app":"A","steps":#"#)])
    ]

    // MARK: The limits of the entries

    static func texts(of type: ValueType) -> [String] {
        switch type {
        case .string: ["text, not empty"]
        case .sized(let size): ["text, " + (size.mayBeEmpty ? "" : "not empty, ") + size.text]
        case .whole(let bounds): bounds == Bounds() ? [] : ["whole " + text(bounds)]
        case .real(let bounds): bounds == Bounds() ? [] : ["number " + text(bounds)]
        case let .array(element, count): (count.isOpen ? [] : ["items " + text(count)])
            + texts(of: element).map { "each " + $0 }
        case .union(let types): types.flatMap(texts)
        default: []
        }
    }

    private static func text(_ bounds: Bounds) -> String {
        let range = bounds.range ?? -Double.infinity...Double.infinity
        let end = range.upperBound == .infinity ? "from \(Bounds.show(range.lowerBound))"
            : "\(Bounds.show(range.lowerBound)) to \(Bounds.show(range.upperBound))"
        return end + (bounds.not.isEmpty ? "" : " without \(bounds.not.map(Bounds.show).joined(separator: ", "))")
    }

    static func limits(_ entries: [Entry]) -> Set<String> {
        let catalog = Catalog(entries, appVersion: "9.9")
        return catalog.served(on: .macCU).filter { $0.0.kind == .action }.reduce(into: []) { all, served in
            let (entry, name) = served
            for (path, limit) in limits(of: entry.shape) {
                all.insert(MacPaths.reader(of: path, as: name) + ": " + limit)
            }
        }
    }

    private static func limits(of shape: Shape, below prefix: String = "") -> [(path: String, limit: String)] {
        let own = shape.fields.map { ($0.name, $0) } + shape.variants(on: .macCU).flatMap { variant in
            variant.fields.map { (Shape.path($0, in: variant), $0) }
        }
        return own.filter { $0.1.isTaken(on: .macCU) }.flatMap { path, field in
            texts(of: field.type).map { (prefix + path, $0) }
                + field.type.shapes.flatMap { limits(of: $0, below: prefix + path + ".") }
        }
    }

    // MARK: The checks

    private struct Call {
        let tool: String
        let template: String

        init(_ text: String) {
            let parts = text.split(separator: " ", maxSplits: 1).map(String.init)
            (tool, template) = (parts[0], parts[1])
        }

        func input(_ value: String) throws -> [String: Any] {
            try OldMacCall.object(template.replacingOccurrences(of: "#", with: value))
        }

        /// The key before the value.
        var key: String {
            String(template.components(separatedBy: "#")[0].split(separator: "\"").dropLast().last ?? "")
        }

        /// The parameter as the entries call it: the one that is not there without the key.
        func path() throws -> String {
            let input = try self.input("\"#\""), less = MacRestrictionTests.without(input)
            let (entry, name) = try MacCatalogTests.catalog.resolve(tool, input["action"], on: .macCU)
            let paths = MacPaths.sent(input, in: entry.shape).subtracting(MacPaths.sent(less, in: entry.shape))
            return MacPaths.reader(of: try #require(paths.count == 1 ? paths.first : nil, "\(template)"), as: name)
        }
    }

    /// The object without the key that has the value `#`, or a list of it.
    private static func without(_ object: [String: Any]) -> [String: Any] {
        object.filter { ($0.value as? String ?? ($0.value as? [String])?.first) != "#" }.mapValues { value in
            if let inner = value as? [String: Any] { return without(inner) }
            return (value as? [[String: Any]])?.map(without) ?? value
        }
    }

    @Test func eachLimitIsWritten() throws {
        let written = try Self.table.flatMap { row in
            try row.calls.map { try Call($0).path() + ": " + row.limit }
        }
        let own = Self.limits(MacCatalog.entries)
        #expect(own.subtracting(written).isEmpty, "\(own.subtracting(written).sorted())")
        #expect(Set(written).subtracting(own).isEmpty, "\(Set(written).subtracting(own).sorted())")
    }

    @Test(arguments: table) func eachLimitIsWhereItSays(_ row: Limited) throws {
        for call in row.calls.map(Call.init) {
            for (taken, refused) in row.values {
                #expect(throws: Never.self, "\(call.template) \(taken.prefix(60))") {
                    try MacCatalogTests.parse(call.tool, call.input(taken), on: row.list)
                }
                let error = #expect(throws: InputError.self, "\(call.template) \(refused.prefix(60))") {
                    try MacCatalogTests.parse(call.tool, call.input(refused), on: row.list)
                }
                #expect(error?.key.contains(call.key) == true, "\(call.template): \(error?.key ?? "")")
            }
        }
    }

    /// The same limit at another action, and another one at the same place, are both new.
    @Test func anotherLimitIsFound() {
        let own = Self.limits(MacCatalog.entries)
        func found(_ item: String, _ name: String, _ type: ValueType) -> Set<String> {
            var shape = ActItem.shape
            shape.variants = shape.variants.map { variant in
                guard variant.value.name == item else { return variant }
                return variant.with { own in
                    own.fields = own.fields.map { field in field.name == name ? field.with { $0.type = type } : field }
                }
            }
            let entries = MacCatalog.entries.map { entry in
                entry.name != "act" ? entry : entry.with { entry in
                    entry.shape.fields = entry.shape.fields.map { field in
                        guard field.name == "actions" else { return field }
                        return field.with { $0.type = .list(of: .object(shape), count: 1...(.infinity)) }
                    }
                }
            }
            return Self.limits(entries).subtracting(own)
        }
        #expect(found("type_text", "text", .string) == ["act actions.type_text.text: text, not empty"])
        #expect(found("scroll", "pages", .number(0.2...(.infinity))) == ["act actions.scroll.pages: number from 0.2"])
    }
}
