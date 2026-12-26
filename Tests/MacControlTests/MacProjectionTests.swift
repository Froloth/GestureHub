@testable import MacControl
import Testing

/// What the code gets from each call of the old list, compared as a whole with what the caller sent. Only a default of
/// `defaults` may be new, and only a line of `changes` may be different.
struct MacProjectionTests {
    /// Calls with what no recording has, `MacCatalogTests.unrecordable`.
    private static let more: [(tool: String, call: String)] = [
        ("get_app_state", #"{"app":"A","query":"q","guides":true,"chain":"C","screenshot":true,"wait":3}"#),
        ("act", #"{"app":"A","chain":"C","end":true}"#),
        ("act", #"""
            {"app":"A","goal":"g","tree":"full","screenshot":true,"guides":true,"actions":[\#
            {"type":"click","element":1,"count":2,"button":"right"},{"type":"set_value","element":2,"text":""},\#
            {"type":"select_text","element":2,"text":"t"},{"type":"perform","element":3,"action":"ShowMenu"},\#
            {"type":"scroll","element":3,"direction":"up","pages":0.5},{"type":"menu","path":["File","New"]},\#
            {"type":"click_at","x":1,"y":2.5,"capture_id":"P"},\#
            {"type":"drag","x":1,"y":2,"to_x":3,"to_y":4,"capture_id":"P"}]}
            """#),
        ("act", #"{"app":"A","actions":[{"type":"click","element":1},{"type":"scroll","element":3},{"type":"wait"}]}"#),
        ("browser", #"{"action":"wait","engine":"extension","profile":"P","selector":"a","seconds":5}"#),
        ("browser", #"{"action":"wait"}"#),
        ("tutor", #"{"action":"start","app":"A","window":"W","persist":true,"steps":[{"title":"T"}]}"#),
        ("tutor", #"{"action":"update","step_patch":{"expect":{"kind":"checked","target":{"title":"X"}}}}"#),
        ("tutor", #"{"action":"wait","timeout":5,"since_revision":4}"#),
        ("tutor", #"{"action":"wait"}"#),
        ("tutor", #"{"action":"focus"}"#)
    ]

    /// The defaults of the code, written by hand.
    private static let defaults: [String: String] = [
        "get_app_state wait": "15", "get_app_state screenshot": "false", "get_app_state guides": "false",
        "act wait": "15", "act screenshot": "false", "act guides": "false", "act foreground": "false",
        "act end": "false", "act tree": #""delta""#, "act actions.count": "1", "act actions.button": #""left""#,
        "act actions.direction": #""down""#, "act actions.pages": "1", "act actions.seconds": "1",
        "browser wait": "15", "browser engine": #""apple_events""#, "browser browser": #""com.google.Chrome""#,
        "browser read": "false", "browser text_limit": "4000", "browser tree": #""delta""#, "browser limit": "50",
        "browser seconds": "10",
        "tutor wait": "0", "tutor persist": "false", "tutor timeout": "30", "tutor steps.action_hint": #""click""#,
        "tutor steps.auto_advance": "false", "tutor steps.target.window_only": "false",
        "tutor steps.expect.target.window_only": "false", "tutor steps.expect.value": "true",
        "tutor step_patch.target.window_only": "false", "tutor step_patch.expect.target.window_only": "false",
        "tutor step_patch.expect.value": "true"
    ]

    /// One field of one call that is different on purpose. nil: it is not there.
    private struct Change {
        let call: String
        let field: String
        let before: String?
        let after: String?
        let row: String

        init(_ call: String, _ field: String, _ before: String?, _ after: String?, _ row: String) {
            (self.call, self.field, self.before, self.after, self.row) = (call, field, before, after, row)
        }
    }

    private static func renamed(_ old: String, _ new: String, _ value: String) -> [Change] {
        let call = "tutor start step keys in camelCase", place = "steps[0]."
        return [Change(call, place + old, value, nil, "mac-R9"), Change(call, place + new, nil, value, "mac-R9")]
    }

    private static func long(_ letter: String, _ count: Int) -> String {
        "\"" + String(repeating: letter, count: count) + "\""
    }

    private static let changes: [Change] = [
        "browser select", "browser select read tree text_limit", "browser select extension number",
        "browser select devtools"
    ].map { Change($0, "action", #""select""#, #""select_tab""#, "mac-H22") } + [
        Change("tutor start expect kind in camelCase", "steps[0].expect.kind", #""valueEquals""#, #""value_equals""#,
               "mac-R9"),
        Change("act empty texts", "receipt", "\"\"", nil, "mac-R25"),
        Change("act empty texts", "expected", "\"\"", nil, "mac-R25"),
        Change("act empty texts", "observed", "\"\"", nil, "mac-R25"),
        Change("tutor start empty texts", "title", "\"\"", nil, "mac-R25"),
        Change("tutor start empty texts", "steps[0].detail", "\"\"", nil, "mac-R25"),
        Change("tutor start empty texts", "steps[0].target_label", "\"\"", nil, "mac-R25"),
        Change("tutor start empty texts", "steps[0].target.identifier", "\"\"", nil, "mac-R25"),
        Change("tutor start empty texts", "steps[0].target.role", "\"\"", nil, "mac-R25"),
        Change("tutor update empty title", "title", "\"\"", nil, "mac-R25"),
        Change("tutor start long texts", "steps[0].title", long("T", 241), long("T", 240), "mac-R6"),
        Change("tutor start long texts", "steps[0].detail", long("D", 2001), long("D", 2000), "mac-R6"),
        Change("tutor start long texts", "steps[0].target_label", long("L", 81), long("L", 80), "mac-R6")
    ] + renamed("targetLabel", "target_label", #""B""#) + renamed("actionHint", "action_hint", #""type""#)
        + renamed("autoAdvance", "auto_advance", "true")
        + renamed("target.windowOnly", "target.window_only", "true")

    /// What the answer tells the caller. No other call has a note.
    private static let notes: [String: [String]] = [
        "tutor start long texts": [
            "steps[0].detail was cut after 2000 characters.", "steps[0].target_label was cut after 80 characters.",
            "steps[0].title was cut after 240 characters."
        ]
    ]

    /// Every recorded call, the calls before it, and those of `more`.
    private static let calls: [Sent] = OldMacCall.all.flatMap { old in
        [Sent(id: old.id, tool: old.tool, call: old.arguments)] + (old.before ?? []).enumerated().map { index, call in
            Sent(id: "\(old.id), before \(index + 1)", tool: old.tool, call: call)
        }
    } + more.enumerated().map { Sent(id: "more \($0 + 1)", tool: $1.tool, call: $1.call) }

    /// Each value with its place: `steps[0].target.title`.
    private static func flat(_ value: Any, at place: String = "") -> [String: String] {
        if let object = value as? [String: Any], !object.isEmpty {
            return object.reduce(into: [:]) { all, pair in
                all.merge(flat(pair.value, at: place.isEmpty ? pair.key : "\(place).\(pair.key)")) { $1 }
            }
        }
        if let list = value as? [Any], !list.isEmpty {
            return list.enumerated().reduce(into: [:]) { all, item in
                all.merge(flat(item.element, at: "\(place)[\(item.offset)]")) { $1 }
            }
        }
        return [place: OldMacCall.json(value)]
    }

    private static func without(_ place: String) -> String { place.replacing(#/\[\d+\]/#, with: "") }

    private struct Sent {
        let id: String
        let tool: String
        let call: String
    }

    private struct Found {
        /// The differences that no line explains.
        var wrong: [String] = []
        /// The names of the defaults that were added.
        var defaults: Set<String> = []
        /// How many lines of `changes` the call has.
        var changes = 0
    }

    private static func differences(_ sent: [String: Any], _ given: [String: Any], id: String,
                                    tool: String) -> Found {
        let old = flat(sent), new = flat(given), own = changes.filter { $0.call == id }
        var found = Found(changes: own.count)
        // A line that does not happen is a difference too.
        let places = Set(old.keys).union(new.keys).filter { old[$0] != new[$0] }.union(own.map(\.field))
        for place in places.sorted() {
            let name = "\(tool) \(without(place))"
            if let change = own.first(where: { $0.field == place }) {
                if change.before == old[place], change.after == new[place] { continue }
            } else if old[place] == nil, let value = new[place], defaults[name] == value {
                found.defaults.insert(name)
                continue
            }
            found.wrong.append("\(id): \(place) was \(old[place] ?? "absent") and is \(new[place] ?? "absent")")
        }
        return found
    }

    /// The arguments that the queue and the tool really get from the worker.
    private static func received(_ tool: String, _ sent: [String: Any]) throws -> MacArguments.Routed {
        var queued: [String: Any]?, given: [String: Any]?, told: [String] = []
        let request: [String: Any] = ["id": 1, "method": "tools/call", "params": ["name": tool, "arguments": sent]]
        let refusal = AgentSession().performRequest(request, acquire: { queued = $1 }, run: { message, call in
            given = message.dict("params")?.dict("arguments")
            told = call.notes
            return nil
        })
        let arguments = try #require(given, "\(OldMacCall.json(refusal ?? [:]))")
        #expect(OldMacCall.json(arguments) == OldMacCall.json(queued ?? [:]))
        return (arguments, told)
    }

    @Test func theCodeGetsWhatWasSent() throws {
        var wrong: [String] = [], used: Set<String> = [], count = 0
        for item in Self.calls {
            let sent = try OldMacCall.object(item.call)
            let routed = try Self.received(item.tool, sent)
            let found = Self.differences(sent, routed.arguments, id: item.id, tool: item.tool)
            wrong += found.wrong
            used.formUnion(found.defaults)
            count += found.changes
            #expect(routed.notes == Self.notes[item.id] ?? [], "\(item.id)")
        }
        #expect(wrong.isEmpty, "\(wrong.joined(separator: "\n"))")
        // A line for no call, or a default that no call needs, would hide the next fault.
        #expect(count == Self.changes.count)
        #expect(Set(Self.defaults.keys).subtracting(used).isEmpty, "\(Set(Self.defaults.keys).subtracting(used))")
        #expect(Self.changes.allSatisfy { $0.row.hasPrefix("mac-") })
    }

    /// A value nobody sent, a lost one, a changed one and a wrong default are found, also in a call with a line.
    @Test func aDifferenceIsFound() throws {
        func problems(_ id: String, _ change: (inout [String: Any]) -> Void) throws -> [String] {
            let old = try #require(OldMacCall.all.first { $0.id == id })
            let sent = try OldMacCall.object(old.arguments)
            var given = try Self.received(old.tool, sent).arguments
            change(&given)
            return Self.differences(sent, given, id: id, tool: old.tool).wrong
        }
        #expect(try problems("browser select") { _ in }.isEmpty)
        #expect(try problems("browser select") { $0["tab"] = nil } == ["browser select: tab was \"1.2\" and is absent"])
        #expect(try problems("browser select") { $0["wait"] = 0 } == ["browser select: wait was absent and is 0"])
        #expect(try problems("tutor start empty texts") { $0["persist"] = true }.count == 1)
        #expect(try problems("tutor start empty texts") { $0["title"] = "" }.count == 1)
        #expect(try problems("tutor start empty texts") { $0["app"] = "B" }.count == 1)
    }
}
