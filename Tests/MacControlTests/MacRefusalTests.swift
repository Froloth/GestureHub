@testable import HubCatalog
@testable import MacControl
import Testing

/// Rows of KNOWLEDGE.md with the test "error" or "text" that the entries alone decide. `MacRoutingTests` sends the same
/// wrong calls to the tools.
struct MacRefusalTests {
    struct Wrong: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let tool: String
        let arguments: String
        /// The key of the error.
        let key: String
        /// What the error says too.
        let says: String
        var lists: [ToolList]

        init(_ row: String, _ tool: String, _ arguments: String, _ key: String, _ says: String = "",
             on lists: [ToolList]? = nil) {
            testDescription = "\(row) error: \(arguments)"
            (self.tool, self.arguments, self.key, self.says) = (tool, arguments, key, says)
            self.lists = lists ?? (tool == "browser" ? [.macCU] : [.new, .macCU])
        }
    }

    @Test(arguments: wrong) func isRefused(_ call: Wrong) throws {
        for list in call.lists {
            let input = try OldMacCall.object(call.arguments)
            let error = #expect(throws: InputError.self, "\(list.name)") {
                try MacCatalogTests.routed(call.tool, input, on: list)
            }
            #expect(error?.key == call.key, "\(error?.message ?? "")")
            #expect(call.says.isEmpty || error?.message.contains(call.says) == true, "\(error?.message ?? "")")
        }
    }

    /// A character whose key depends on the keyboard is no matter of the entry.
    @Test(arguments: ["cmd++", "+", "a", "F1", "cmd + Return", "\u{D55C}"]) func keysAreTaken(_ key: String) throws {
        for list in [ToolList.new, .macCU] {
            let input = try OldMacCall.object(Self.act("{\"type\":\"press_key\",\"key\":\"\(key)\"}"))
            let routed = try MacCatalogTests.routed("act", input, on: list).arguments
            #expect((routed["actions"] as? [[String: Any]])?.first?["key"] as? String == key)
        }
    }

    /// With `window_only` the target of `expect` is the window, and that can appear and go.
    @Test(arguments: ["element_appears", "element_disappears"]) func aWindowCanAppear(_ kind: String) throws {
        for window in [#"{"window_only":true}"#, #"{"title":"X","window_only":true}"#] {
            let expect = "\"expect\":{\"kind\":\"\(kind)\",\"target\":\(window)}"
            let input = try OldMacCall.object(Self.start(expect))
            for list in [ToolList.new, .macCU] {
                #expect(try MacCatalogTests.routed("tutor", input, on: list).notes.isEmpty, "mac-R23")
            }
        }
    }

    /// 0 is the number of an element, and no `false`.
    @Test(arguments: [ToolList.new, .macCU]) func theFirstElementIsATarget(_ list: ToolList) throws {
        let input = try OldMacCall.object(Self.start(#""target":{"element":0}"#))
        #expect(throws: Never.self) { try MacCatalogTests.routed("tutor", input, on: list) }
    }

    private static func act(_ action: String, _ more: String = "") -> String {
        "{\"app\":\"A\",\"actions\":[\(action)]\(more)}"
    }

    private static func start(_ step: String) -> String {
        "{\"action\":\"start\",\"app\":\"A\",\"steps\":[{\"title\":\"T\",\(step)}]}"
    }

    static let wrong: [Wrong] = keys + withoutRead + values + tabs + steps

    /// Each action that can read the page after it.
    private static let withoutRead: [Wrong] = [
        #""action":"click","element":1"#, #""action":"fill","element":1,"text":"x""#,
        #""action":"key","engine":"devtools","key":"a""#, #""action":"navigate","url":"https://example.com/""#,
        #""action":"select_tab","tab":"1.2""#, #""action":"select","tab":"1.2""#
    ].flatMap { call in
        [("text_limit", "100"), ("tree", #""full""#)].map { key, value in
            Wrong("mac-R31", "browser", "{\(call),\"\(key)\":\(value)}", key, "read")
        }
    }

    private static let one = "actions[0]"

    private static let keys: [Wrong] = [
        .init("mac-s1", "get_app_state", #"{"app":"A","screenshoot":true}"#, "screenshoot", "screenshot"),
        .init("mac-s1", "act", act(#"{"type":"click","element":1,"elment":2}"#), "\(one).elment", "element"),
        .init("mac-s2", "browser", #"{"action":"fill","element":1}"#, "text", "is missing"),
        .init("mac-s2", "browser", #"{"action":"fill","element":1,"value":"a"}"#, "value"),
        .init("mac-s3", "browser", #"{"action":"page","tab":"1.2"}"#, "tab"),
        .init("mac-s6", "browser", #"{"action":"page","engine":"devtools","browser":"Safari"}"#, "browser"),
        .init("mac-s7", "act", act(#"{"type":"press_key","key":"a","count":2}"#), "\(one).count"),
        .init("mac-s8", "browser", #"{"action":"wait","timeout":5}"#, "timeout"),
        .init("mac-s8", "tutor", #"{"action":"wait","queue_seconds":5}"#, "queue_seconds"),
        .init("mac-s8", "tutor", #"{"action":"wait","wait":5}"#, "wait"),
        .init("mac-s8", "act", act(#"{"type":"wait"}"#, #","wait":5"#), "wait", "queue_seconds", on: [.new]),
        .init("mac-R26", "get_app_state", #"{"app":"A","wait":5}"#, "wait", "queue_seconds", on: [.new]),
        .init("mac-s12", "browser", #"{"action":"reload","read":true}"#, "read"),
        .init("mac-R31", "browser", #"{"action":"key","engine":"devtools","key":"a","read":false,"tree":"full"}"#,
              "tree", "read"),
        .init("mac-R14", "browser", #"{"action":"key","engine":"devtools","key":"cmd+"}"#, "key"),
        .init("mac-R14", "browser", #"{"action":"key","engine":"extension","key":"cmdd+a"}"#, "key", "cmdd"),
        .init("mac-R32", "browser", #"{"action":"page","profile":"P"}"#, "profile"),
        .init("mac-R32", "browser", #"{"action":"page","engine":"devtools","profile":"P"}"#, "profile"),
        .init("unit in the name", "act", act(#"{"type":"click_at","x":1,"y":1}"#), "\(one).x", "x_px", on: [.new]),
        .init("unit in the name", "act", act(#"{"type":"click_at","x_px":1,"y_px":1}"#), "\(one).x_px",
              on: [.macCU]),
        .init("mac-R2", "act", act(#"{"type":"wait"}"#, #","receipt":"R""#), "receipt", "foreground", on: [.new]),
        .init("without a row", "act", #"{"app":"A","chain":"C","end":true,"screenshot":true}"#, "end", "screenshot",
              on: [.new]),
        .init("without a row", "act", #"{"app":"A","end":false}"#, "actions, end"),
        .init("without a row", "get_app_state", #"{"app":"A","chain":"begin"}"#, "chain", "act"),
        .init("mac-H19", "act", act(#"{"type":"click","element":3},{"type":"press_key","key":"cmd+entr"}"#),
              "actions[1].key", "entr"),
        .init("mac-H19", "act", act(#"{"type":"press_key","key":"cmdd+a"}"#), "\(one).key", "cmdd"),
        .init("mac-H19", "act", act(#"{"type":"press_key","key":"cmd+"}"#), "\(one).key")
    ]

    private static let values: [Wrong] = [
        .init("mac-s7", "act", act(#"{"type":"click","element":1,"button":"middle"}"#), "\(one).button"),
        .init("mac-s9", "act", act(#"{"type":"wait"}"#, #","wait":121"#), "wait", "120", on: [.macCU]),
        .init("mac-H20", "act", act(#"{"type":"wait"}"#, #","queue_seconds":121"#), "queue_seconds", "120",
              on: [.new]),
        .init("mac-H20", "tutor", #"{"action":"start","app":"A","steps":[{"title":"T"}],"wait":-1}"#, "wait", "120",
              on: [.macCU]),
        .init("mac-s10", "act", act(#"{"type":"wait"}"#, #","foreground":"true""#), "foreground"),
        .init("mac-s10", "get_app_state", #"{"app":"A","screenshot":"true"}"#, "screenshot"),
        .init("mac-s10", "act", act(#"{"type":"wait"}"#, #","tree":"all""#), "tree"),
        .init("mac-s10", "act", act(#"{"type":"wait"}"#, #","wait":"30""#), "wait", on: [.macCU]),
        .init("mac-s10", "act", act(#"{"type":"type_text","text":5}"#), "\(one).text"),
        .init("without a row", "get_app_state", #"{"app":"A","query":null}"#, "query", "null", on: [.new]),
        .init("without a row", "act", act(#"{"type":"click","element":1,"button":null}"#), "\(one).button", "null",
              on: [.new]),
        .init("without a row", "tutor", start(#""detail":null"#), "steps[0].detail", "null"),
        .init("without a row", "tutor", #"{"action":"update","step_patch":{"detail":null}}"#, "step_patch.detail",
              "null"),
        .init("mac-s13", "act", act(#"{"type":"scroll","element":1,"pages":0}"#), "\(one).pages", "0.1"),
        .init("mac-R1", "act", act(#"{"type":"wait","seconds":11}"#), "\(one).seconds", "10"),
        .init("mac-R1", "act", act(#"{"type":"click","element":1,"count":0}"#), "\(one).count"),
        .init("mac-R1", "browser", #"{"action":"page","text_limit":-5}"#, "text_limit"),
        .init("mac-R1", "tutor", #"{"action":"wait","seconds":121}"#, "seconds", "120", on: [.new]),
        .init("mac-R1", "tutor", #"{"action":"wait","timeout":121}"#, "timeout", "120", on: [.macCU]),
        .init("mac-H12", "browser", #"{"action":"network","limit":0}"#, "limit"),
        .init("mac-H12", "browser", #"{"action":"console","limit":501}"#, "limit", "500"),
        .init("mac-H9", "browser", #"{"action":"wait","seconds":31}"#, "seconds", "30")
    ]

    private static let tabs: [Wrong] = [
        .init("mac-R11", "browser", #"{"action":"close_tab","tab":1.10}"#, "tab", "expected text"),
        .init("mac-R11", "browser", #"{"action":"close_tab","tab":"1.bad.2"}"#, "tab", "window.tab"),
        .init("mac-R11", "browser", #"{"action":"select_tab","tab":"1.2 * Title"}"#, "tab", "window.tab"),
        .init("mac-R11", "browser", #"{"action":"select_tab","tab":"0.1"}"#, "tab", "window.tab"),
        .init("mac-R11", "browser", #"{"action":"select","tab":"3"}"#, "tab", "window.tab"),
        .init("mac-R11", "browser", #"{"action":"close_tab","tab":1.5,"engine":"extension"}"#, "tab"),
        .init("mac-R11", "browser", #"{"action":"close_tab","tab":1.5,"engine":"devtools"}"#, "tab")
    ]

    private static let target = ["element", "identifier", "title", "role", "rect", "window_only"]

    private static let steps: [Wrong] = [
        .init("mac-s11", "tutor", start(#""target":{"title":5}"#), "steps[0].target.title"),
        .init("mac-s11", "tutor", start(#""target":{}"#),
              target.map { "steps[0].target.\($0)" }.joined(separator: ", ")),
        .init("mac-s11", "tutor", start(#""target":{"window_only":false}"#),
              target.map { "steps[0].target.\($0)" }.joined(separator: ", ")),
        .init("mac-s11", "tutor", start(#""target":{"title":" ","window_only":false}"#), "steps[0].target",
              "window_only"),
        .init("mac-s11", "tutor", start(#""expect":{"kind":"any_change","target":{"title":" ","window_only":false}}"#),
              "steps[0].expect.target", "window_only"),
        .init("mac-s11", "tutor",
              #"{"action":"update","step_patch":{"target":{"role":" ","window_only":false}}}"#,
              "step_patch.target", "window_only"),
        .init("mac-s11", "tutor", #"""
            {"action":"update","step_patch":{"expect":{"kind":"any_change","target":{"title":" ","window_only":false}}}}
            """#, "step_patch.expect.target", "window_only"),
        .init("mac-R23", "tutor", start(#"""
            "target":{"element":1,"title":"X","window_only":true},"expect":{"kind":"checked"}
            """#), "steps[0].expect", "Remove window_only", on: [.new]),
        .init("without a row", "tutor", start(#""id":"step-2"},{"title":"U""#), "steps.id", "step-2"),
        .init("mac-s11", "tutor", start(#""target":{"rect":{"x":1,"y":1,"width":1,"height":1,"unit":"px"}}"#),
              "steps[0].target.rect.unit"),
        .init("mac-s11", "tutor", start(#""expect":{"kind":"checked","is":true}"#), "steps[0].expect.is"),
        .init("mac-R25", "tutor", start(#""target":{"title":"","role":" "}"#), "steps[0].target", "window_only"),
        .init("mac-R25", "tutor", start(#""expect":{"kind":"any_change","target":{"title":""}}"#),
              target.map { "steps[0].expect.target.\($0)" }.joined(separator: ", ")),
        .init("mac-R25", "tutor", #"{"action":"update","step_patch":{"target":{"identifier":""}}}"#,
              target.map { "step_patch.target.\($0)" }.joined(separator: ", ")),
        .init("mac-R25", "tutor", #"{"action":"update","title":""}"#, "step_patch, title"),
        .init("mac-R25", "tutor", #"{"action":"start","app":"A","steps":[{"title":""}]}"#, "steps[0].title"),
        .init("mac-R25", "browser", #"{"action":"page","filter":""}"#, "filter"),
        .init("mac-f5", "tutor", #"{"action":"update","step_patch":{"id":"a"}}"#, "step_patch.id"),
        .init("mac-R6", "tutor", start(#""detail":5"#), "steps[0].detail"),
        .init("mac-R6", "tutor", start(#""target_label":5"#), "steps[0].target_label"),
        .init("mac-R6", "tutor", start("\"detail\":\"\(long(2001))\""), "steps[0].detail", "2000", on: [.new]),
        .init("mac-R6", "tutor", start("\"target_label\":\"\(long(81))\""), "steps[0].target_label", "80",
              on: [.new]),
        .init("mac-R6", "tutor", "{\"action\":\"update\",\"step_patch\":{\"title\":\"\(long(241))\"}}",
              "step_patch.title", "240", on: [.new]),
        .init("mac-R23", "tutor", start(#""expect":{"kind":"checked"}"#), "steps[0].expect", "checked", on: [.new]),
        .init("mac-R23", "tutor", start(#""target":{"window_only":true},"expect":{"kind":"element_appears"}"#),
              "steps[0].expect", "element_appears", on: [.new]),
        .init("mac-R23", "tutor", start(#"""
            "target":{"title":"X"},"expect":{"kind":"value_equals","value":"1",\#
            "target":{"rect":{"x":1,"y":1,"width":1,"height":1}}}
            """#), "steps[0].expect", "value_equals", on: [.new])
    ]

    private static func long(_ count: Int) -> String { String(repeating: "a", count: count) }

    // MARK: Texts

    /// Rows with the test "text" that are about the entries, not about the skill of stage 8c.
    static let texts = statements.map { MacQuestion($0, kind: "text") }

    private static let statements: [MacQuestion] = [
        .init(row: "mac-f2", "", "act",
              ["when one single action gave no error, or its command was only off behind another app"]),
        .init(row: "mac-f4", "", "tutor start", ["value: true or false", "value: text"]),
        .init(row: "mac-f7", "", "mac-cu browser back", ["Safari needs JavaScript from Apple Events"], on: .macCU),
        .init(row: "mac-f8", "", "mac-cu browser network", ["extension and devtools keep: 500"], on: .macCU),
        .init(row: "mac-f9", "", "mac-cu browser page", ["in the order of the document", "offscreen"], on: .macCU),
        .init(row: "mac-f10", "", "mac-cu browser network", ["apple_events", "No method, no headers"], on: .macCU),
        .init(row: "mac-f12", "", "act", ["Simulator, iPhone Mirroring"]),
        .init(row: "mac-f12", "", "get_app_state", ["Simulator, iPhone Mirroring"]),
        .init(row: "mac-f13", "", "tutor start", ["No approval of the app is asked"]),
        .init(row: "mac-f16", "", "act", ["In the background unless you ask for the foreground"]),
        .init(row: "mac-f1", "", "mac_result", ["An answer without effect does not say what changed"]),
        .init(row: "mac-s5", "", "mac-cu browser fill", ["the old choice stays"], on: .macCU),
        .init(row: "mac-R27", "", "mac-cu browser navigate", ["every action in that tab is an error"], on: .macCU),
        .init(row: "mac-R12", "", "act", ["the answer says sent, and no other way of clicking is tried"]),
        .init(row: "mac-R13", "", "mac-cu browser fill", [
            "disabled or read-only", "does not take this value", "does not take the focus", "maxlength",
            "read the value back"
        ], on: .macCU),
        .init(row: "mac-R17", "", "act", ["pixels of the latest picture of this window"]),
        .init(row: "mac-R18", "", "tutor start", ["it is no control for expect", "another window in front does not"]),
        .init(row: "mac-R19", "", "tutor start", ["without one of them it is an error, also with role"]),
        .init(row: "mac-R20", "", "tutor focus", ["appFrontmost", "targetFrame"]),
        .init(row: "mac-R22", "", "tutor start", ["expectRefusal", "expect_refused"]),
        .init(row: "mac-R24", "", "tutor wait", [
            "ownedBySession false and timedOut false", "status cancelled and lastEvent replaced",
            "did not go above since_revision"
        ]),
        .init(row: "mac-H17", "", "tutor next", ["That of another session is refused while its connection is there"])
    ]

    /// Only a caller of the old list gets a cut text and a check without a control, so only it reads about them.
    @Test func theOldListReadsWhatItGets() {
        for words in ["A longer text is cut there", "Without such a target tutor start takes it all the same"] {
            let pages = [ToolList.new, .macCU].map { list in
                MacCatalogTests.catalog.help(tool: "tutor", action: "start", on: list).contains(words)
            }
            #expect(pages == [false, true], "\(words)")
        }
    }

    @Test(arguments: texts) func says(_ text: MacQuestion) throws {
        let entry = try #require(MacCatalog.entries.first { $0.name == text.name })
        #expect(!entry.examples.isEmpty)
        let page = MacCatalogTests.catalog.help(tool: entry.tool, action: entry.action, on: text.list)
        for words in text.says { #expect(page.contains(words), "\(words) is not in \(page)") }
    }

    /// The device refusal belongs to the two tools that have it, and the example of tutor has no role.
    @Test("mac-f3 text") func whatTutorDoesNotSay() {
        let entry = TutorAction.start.entry
        #expect(!entry.errors.contains(MacTool.device))
        #expect(!entry.examples.isEmpty)
        // A subrole such as AXSwitch is refused as role.
        #expect(entry.examples.allSatisfy { !$0.contains("AXSwitch") })
    }
}
