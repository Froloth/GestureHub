import AppKit
@testable import HubCatalog
import HubInput
@testable import MacControl
import Testing

/// What the answers say about a call: the word of `effect`, and the sentences for what the code did not do in silence.
/// Each call goes the whole way on the fake Mac.
@Suite(.serialized) @MainActor
struct MacEffectTests {
    struct Case: CustomTestStringConvertible {
        let row: String
        let tool: String
        let arguments: String
        let old: String?
        let new: String?
        var before: [MacAnswer.Earlier] = []

        var testDescription: String { "\(row) \(arguments)" }
        /// The chain ended before: the only good answer with none.
        var isDone: Bool { arguments.contains("\"end\"") }

        init(_ row: String, _ tool: String, _ arguments: String, old: String?, new: String?,
             before: [MacAnswer.Earlier] = []) {
            (self.row, self.tool, self.arguments, self.old, self.new) = (row, tool, arguments, old, new)
            self.before = before
        }
    }

    struct Answer {
        let effects: [String]
        let content: [[String: Any]]
        let info: [String: Any]
        let isError: Bool

        var text: String { content.first?["text"] as? String ?? "" }
        var last: String { content.last?["text"] as? String ?? "" }
        var effect: String? { info["effect"] as? String }
    }

    static func run(_ tool: String, _ arguments: String, on list: CallerList = .old,
                    before: [MacAnswer.Earlier] = [],
                    change: MacRun.Change = { _, _, _ in }) throws -> Answer {
        KeyboardLayoutCache.shared.refresh()
        let call = MacAnswer(id: "test", tool: tool, arguments: arguments, before: before)
        // The new list has no browser of the Mac tools.
        let isChecked = tool != "browser" || list == .old
        return try answer(of: MacRun(call, on: list, isChecked: isChecked) { mac, browser, desktop in
            // In this mode the foreground needs no receipt of an act before it.
            if (before.map(\.arguments) + [arguments]).contains(where: { $0.contains(begin) }) {
                desktop.modes?["input"] = "foreground"
            }
            change(mac, browser, &desktop)
        })
    }

    static func answer(of run: MacRun) throws -> Answer {
        let done = try run.recorded()
        let answer = try OldMacCall.object(#require(done.answer))
        return Answer(effects: done.effects ?? [], content: answer["content"] as? [[String: Any]] ?? [],
                      info: answer["structuredContent"] as? [String: Any] ?? [:],
                      isError: answer["isError"] as? Bool == true)
    }

    static func act(_ actions: String, more: String = "", app: String = "Example") -> String {
        #"{"app":"\#(app)","actions":[\#(actions)]\#(more)}"#
    }

    // MARK: The word

    private static let set = #"{"type":"set_value","element":2,"text":"new"}"#
    static let save = #"{"type":"click","element":1}"#
    private static let absent = #"{"type":"click","element":99}"#
    private static let rest = #"{"type":"wait","seconds":1}"#
    private static let noMenu = #"{"type":"menu","path":["File","Nothing"]}"#
    static let begin = #","foreground":true,"chain":"begin""#
    private static let chain = MacAnswer.Earlier(tool: "act", arguments: act(save, more: begin))

    private static let cases: [Case] = [
        .init("mac-H5", "act", act(set), old: "unverifiable", new: "verified"),
        .init("mac-H5", "act", act(set + "," + rest), old: "unverifiable", new: "verified"),
        .init("mac-H5", "act", act(set + "," + save), old: "unverifiable", new: "sent"),
        .init("mac-H5", "act", act(save), old: "unverifiable", new: "sent"),
        .init("mac-H5", "act", act(rest), old: "unverifiable", new: "sent"),
        .init("mac-H5", "act", act(#"{"type":"select_text","element":2,"text":"old"}"#),
              old: "unverifiable", new: "verified"),
        .init("mac-H5", "act", act(#"{"type":"press_key","key":"cmd+a"}"#), old: "unverifiable", new: "verified"),
        .init("mac-H5", "act", act(absent), old: "refused", new: "none"),
        .init("mac-H5", "act", act(noMenu), old: "refused", new: "none"),
        .init("mac-H5", "get_app_state", #"{"app":"Nobody"}"#, old: "refused", new: "none"),
        .init("mac-H5", "get_app_state", #"{"app":"Example"}"#, old: nil, new: nil),
        .init("mac-H5", "act", #"{"app":"Example","chain":"$chain","end":true}"#, old: nil, new: "verified",
              before: [chain]),
        .init("mac-H5", "act", #"{"app":"Example","chain":"$chain","end":true}"#, old: nil, new: "none",
              before: [chain, .init(tool: "act", arguments: #"{"app":"Example","chain":"$chain","end":true}"#)]),
        .init("mac-f1", "act", act(save + "," + absent), old: "partial", new: "partial"),
        .init("mac-f1", "act", act(rest + "," + absent), old: "refused", new: "none"),
        .init("mac-f1", "act", act(#"{"type":"set_value","element":13,"text":"x"}"#), old: "partial", new: "partial"),
        .init("mac-R28", "act", act(noMenu, more: begin), old: "partial", new: "partial"),
        .init("mac-R28", "act", act(noMenu, app: "notes"), old: "partial", new: "partial"),
        .init("mac-R5", "tutor", #"{"action":"start","app":"notes","steps":[{"title":"A","target":{"element":5}}]}"#,
              old: "partial", new: "partial"),
        .init("mac-R5", "tutor", #"{"action":"start","app":"Nobody","steps":[{"title":"A"}]}"#,
              old: "refused", new: "none"),
        .init("mac-f1", "tutor", #"{"action":"wait"}"#, old: "refused", new: "refused"),
        .init("mac-f1", "tutor", #"{"action":"stop"}"#, old: "refused", new: "refused")
    ]

    @Test("mac-H5 result, mac-f1 result, mac-R5 result, mac-R28 result", arguments: cases)
    func effectSaysWhatWasDone(_ item: Case) throws {
        for (list, expected) in [(CallerList.old, item.old), (.new, item.new)] {
            let answer = try Self.run(item.tool, item.arguments, on: list, before: item.before)
            #expect(answer.effect == expected, "\(list): \(answer.info)")
            #expect(answer.isError == !["verified", "sent", "unverifiable", nil].contains(expected) || item.isDone)
        }
    }

    /// An error of the browser, by what happened before it. The Mac browser is only on the old list; the word of the
    /// new one is what the code would say there.
    @Test("mac-s4 error", arguments: ["apple_events", "extension", "devtools"])
    func effectOfTheBrowser(_ engine: String) throws {
        func effect(_ arguments: String, isReady: Bool = true, on list: CallerList = .new) throws -> Answer {
            try Self.run("browser", "{\"engine\":\"\(engine)\",\(arguments)}", on: list) { _, browser, _ in
                browser.isReady = isReady
            }
        }
        for action in ["click\"", "fill\",\"text\":\"x\""] {
            let missing = "\"action\":\"\(action),\"element\":99"
            // The first call of devtools starts its Chrome.
            #expect(try effect(missing).effect == (engine == "devtools" ? "partial" : "none"), "mac-s4")
            let old = try effect(missing, on: .old)
            #expect(old.isError && old.text.contains("No element 99."), "mac-s4")
        }
        let moved = try effect(#""action":"navigate","url":"https://a.example/""#, isReady: false)
        #expect(moved.isError && moved.effect == "partial", "mac-R28")
        let late = try effect(#""action":"wait","seconds":1"#, isReady: false)
        #expect(late.isError && late.effect == (engine == "devtools" ? "partial" : "refused"), "mac-f1")
    }

    /// The errors before the tool runs have a word too.
    @Test func effectWithoutThePermission() {
        let call = MacCall(AgentSession(), on: .new)
        let answer = callTool("act", ["app": "TextEdit"], call: call, configuration: hostedConfiguration()) { false }
        let info = answer["structuredContent"] as? [String: Any]
        #expect(info?["effect"] as? String == "refused")
        #expect((info?["recovery"] as? [String: Any])?["reason"] as? String == "accessibility_required")
    }

    // MARK: Sentences

    @Test("mac-s13 result") func nothingToScroll() throws {
        let actions = Self.act(#"{"type":"scroll","element":8},"# + Self.save)
        let old = try Self.run("act", actions), new = try Self.run("act", actions, on: .new)
        #expect(!old.isError && old.text.contains("nothing to scroll"), "mac-s13")
        #expect(old.effects.contains { $0.contains("Save") })
        #expect(new.isError && new.info["failedStep"] as? Int == 1 && new.effect == "refused", "mac-s13")
        #expect(!new.effects.contains { $0.contains("performs") })
    }

    @Test func anotherValueIsShown() throws {
        for list in [CallerList.old, .new] {
            let answer = try Self.run("act", Self.act(Self.set), on: list) { mac, _, _ in mac.correction = "third" }
            #expect(answer.effect == (list == .new ? "sent" : "unverifiable"))
            #expect(answer.text.contains("the field now has another value, \"third\"") == (list == .new))
        }
    }

    @Test("mac-H1 result, mac-R29 result") func cutsAreCounted() throws {
        let read = #"{"app":"Example"}"#
        for list in [CallerList.old, .new] {
            let plain = try Self.run("get_app_state", read, on: list)
            #expect(plain.text.contains("cut at 160 characters, marked with … at the end: 1."), "mac-H1")
            #expect(!plain.text.contains("left out"))
            let deep = try Self.run("get_app_state", read, on: list) { mac, _, _ in mac.addToWindow(levels: 60) }
            #expect(deep.text.contains("deeper than 60 levels: 1."), "mac-R29")
            let less = try Self.run("get_app_state", read, on: list) { mac, _, _ in mac.addToWindow(levels: 59) }
            #expect(!less.text.contains("left out"), "mac-R29")
        }
        // The changes after an act count what they show: here nothing, then the long text itself.
        let still = try Self.run("act", Self.act(Self.save))
        #expect(still.text.contains("No change.") && !still.text.contains("cut at 160"), "mac-H1")
        let long = Self.act("{\"type\":\"set_value\",\"element\":2,\"text\":\"\(String(repeating: "a", count: 200))\"}")
        let changed = try Self.run("act", long)
        #expect(changed.content.contains { ($0["text"] as? String)?.contains("at the end: 1.") == true }, "mac-H1")
        let found = try Self.run("get_app_state", #"{"app":"Example","query":"Save"}"#)
        #expect(!found.text.contains("cut at 160"))
    }

    @Test("mac-R3 result") func missingTapIsNamed() throws {
        let front = Self.act(Self.save, more: Self.begin)
        for list in [CallerList.old, .new] {
            #expect(!(try Self.run("act", front, on: list).text.contains("Input Monitoring")))
            let blind = try Self.run("act", front, on: list) { mac, _, _ in mac.hasTap = false }
            #expect(blind.text.contains("the permission Input Monitoring is missing"), "mac-R3")
        }
    }

    @Test(arguments: [
        (ScreenAnswer.allowed, "the window was not found"), (.opened, "System Settings opened at"),
        (.asked, "does not open again"), (.busy, "did not open, because another session")
    ]) func missingPictureSaysWhy(_ answer: ScreenAnswer, _ words: String) throws {
        let read = try Self.run("get_app_state", #"{"app":"Example","screenshot":true}"#) { mac, _, _ in
            mac.screenAnswer = answer
        }
        #expect(read.last.contains(words), "mac-R8")
    }

    // MARK: Browser

    @Test("mac-H3 result") func emptyRecordSaysWhy() throws {
        for engine in ["extension", "devtools"] {
            for action in ["network", "console"] {
                let call = "{\"action\":\"\(action)\",\"engine\":\"\(engine)\"}"
                #expect(!(try Self.run("browser", call).text.contains("is not recorded")))
                let empty = try Self.run("browser", call) { _, browser, _ in browser.hasRecords = false }
                #expect(empty.text.contains("before that is not recorded"), "mac-H3")
            }
        }
        let filtered = try Self.run("browser", #"{"action":"network","engine":"devtools","filter":"nothing"}"#)
        #expect(!filtered.text.contains("is not recorded"), "mac-H3")
    }

    @Test("mac-H7 result", arguments: [
        ("apple_events", "1.1", "1.2", "1.1"), ("extension", "123456789", "5", "123456789"),
        ("devtools", "6F1B2C", "7A", "7A")
    ]) func tabIsNamed(_ engine: String, _ current: String, _ other: String, _ after: String) throws {
        func last(_ arguments: String) throws -> String {
            try Self.run("browser", "{\"engine\":\"\(engine)\",\(arguments)}").last
        }
        #expect(try last(#""action":"page""#) == "Tab: \(current)", "mac-H7")
        #expect(try last(#""action":"click","element":3"#) == "Tab: \(current)", "mac-H7")
        let moved = after == other ? "" : "\nThe current tab is \(after)."
        #expect(try last("\"action\":\"select_tab\",\"tab\":\"\(other)\"") == "Tab: \(other)" + moved, "mac-H7")
        #expect(try last("\"action\":\"close_tab\",\"tab\":\"\(other)\"")
            == "Tab: \(other)\nThe current tab is \(current).", "mac-H7")
        #expect(!(try last(#""action":"tabs""#).hasPrefix("Tab: ")))
    }

    @Test func stoppedTabDoesNotMove() throws {
        for action in ["navigate\",\"url\":\"https://a.example/", "back", "forward", "reload"] {
            let call = "{\"engine\":\"extension\",\"action\":\"\(action)\"}"
            let answer = try Self.run("browser", call) { _, browser, _ in browser.isStopped = true }
            #expect(answer.isError && answer.text.contains("The user stopped mac-cu in this tab"), "mac-R27")
            #expect(answer.effect == "refused")
            let name = String(action.prefix { $0 != "\"" })
            #expect(!answer.effects.contains { $0.hasPrefix("extension home \(name)") }, "\(answer.effects)")
        }
    }

    @Test("mac-s8 result") func pageWaitIsNamed() throws {
        let wrong = try Self.run("browser", #"{"action":"wait","wait":5}"#)
        #expect(wrong.text.contains("had up to 10 seconds"), "mac-s8")
        for call in [#"{"action":"wait","wait":5,"seconds":5}"#, #"{"action":"wait"}"#] {
            #expect(!(try Self.run("browser", call).text.contains("had up to")), "mac-s8")
        }
    }

    // MARK: Tutor

    @Test func searchThatGaveUpIsNamed() throws {
        let start = #"{"action":"start","app":"Example","steps":[{"title":"A","target":{"title":"Nothing"}}]}"#
        func answer(_ buttons: Int, _ list: CallerList) throws -> Any? {
            let started = try Self.run("tutor", start, on: list) { mac, _, _ in mac.addToWindow(buttons: buttons) }
            #expect((started.info["resolution"] as? String) == "target_not_found")
            return started.info["searchLimitReached"]
        }
        #expect(try answer(2500, .new) as? Bool == true)
        #expect(try answer(2500, .old) == nil)
        #expect(try answer(100, .new) == nil)
    }

    @Test("mac-f3 error") func subroleIsNoRole() throws {
        for (role, wanted) in [("AXSwitch", "AXCheckBox"), ("switch", "AXCheckBox"), ("AXSearchField", "AXTextField")] {
            let step = "{\"title\":\"A\",\"target\":{\"role\":\"\(role)\"}}"
            for call in ["{\"action\":\"start\",\"app\":\"notes\",\"steps\":[\(step)]}",
                         "{\"action\":\"update\",\"step_patch\":\(step)}"] {
                let start = MacAnswer.Earlier(tool: "tutor", arguments: """
                    {"action":"start","app":"Example","steps":[{"title":"A"}]}
                    """)
                let answer = try Self.run("tutor", call, before: [start])
                #expect(answer.isError && answer.text.contains("such an element is \(wanted)"), "mac-f3")
                #expect(answer.effect == "refused" && !answer.effects.contains { $0.contains("opens") })
            }
        }
        #expect(tutorRoleRefusal("AXCheckBox") == nil && tutorRoleRefusal("button") == nil)
    }

    // MARK: The document

    /// The state of tutor is no `mac_result`; its errors are. The recorded answers are those of the old list.
    @Test(arguments: MacAnswer.all) func answersFitTheDocument(_ call: MacAnswer) throws {
        KeyboardLayoutCache.shared.refresh()
        // They have the names of the old list too.
        let new = try MacRun(call, on: .new, isChecked: false).recorded().answer
        for (list, text) in [(ToolList.macCU, call.answer), (.new, new)] {
            let answer = try OldMacCall.object(#require(text))
            guard let info = answer["structuredContent"] as? [String: Any], info["sessionId"] == nil else { continue }
            #expect(throws: Never.self) {
                _ = try Arguments(info, for: MacResult.entry, on: list)
            }
            #expect(answer["isError"] as? Bool != true || info["effect"] != nil, "mac-f1: \(call.id)")
        }
    }
}

extension MacEffectTests {
    @Test(arguments: [(CallerList.new, "Example walkthrough"), (.old, "Example 안내")])
    func walkthroughWithoutTitle(_ list: CallerList, _ title: String) throws {
        let answer = try Self.run("tutor", #"{"action":"start","app":"Example","steps":[{"title":"A"}]}"#, on: list)
        #expect(answer.info["title"] as? String == title)
    }

    /// Text typed after a wrong selection would replace words that nobody named.
    @Test func wrongSelectionEndsTheBatch() throws {
        let actions = Self.act(#"{"type":"select_text","element":2,"text":"old"},{"type":"type_text","text":"new"}"#)
        let old = try Self.run("act", actions) { mac, _, _ in mac.selection = CFRange(location: 4, length: 4) }
        #expect(!old.isError && old.info["completed"] as? Int == 2)
        let new = try Self.run("act", actions, on: .new) { mac, _, _ in
            mac.selection = CFRange(location: 4, length: 4)
        }
        #expect(new.isError && new.info["failedStep"] as? Int == 1 && new.effect == "partial")
        #expect(new.text.contains("select_text 2 selected another part of the text: 4 characters at 4."))
        #expect(!old.effects.elementsEqual(new.effects))
        let right = try Self.run("act", actions, on: .new)
        #expect(!right.isError && right.info["completed"] as? Int == 2)
    }
}
