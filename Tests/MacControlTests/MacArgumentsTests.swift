import Foundation
@testable import HubCatalog
@testable import MacControl
import Testing

typealias CallOnList = (call: String, list: ToolList)

/// What the code of the tools gets from a call that the entries take: names, defaults, empty texts, cuts and notes.
struct MacArgumentsTests {
    private static func routed(_ tool: String, _ call: String, on list: ToolList) throws -> MacArguments.Routed {
        try MacCatalogTests.routed(tool, OldMacCall.object(call), on: list)
    }

    /// Both forms of a call mean the same.
    struct Pair: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let tool: String
        let first: CallOnList
        let second: CallOnList

        init(_ row: String, _ tool: String, _ first: CallOnList, _ second: CallOnList) {
            testDescription = "\(row) same: \(first.call)"
            (self.tool, self.first, self.second) = (tool, first, second)
        }

        /// The same list for both.
        init(_ row: String, _ tool: String, _ first: String, _ second: String, on list: ToolList) {
            self.init(row, tool, (first, list), (second, list))
        }
    }

    @Test(arguments: names + empty) func isSame(_ pair: Pair) throws {
        let first = try Self.routed(pair.tool, pair.first.call, on: pair.first.list)
        let second = try Self.routed(pair.tool, pair.second.call, on: pair.second.list)
        #expect(OldMacCall.json(first.arguments) == OldMacCall.json(second.arguments))
    }

    // MARK: Names of both lists

    private static let names: [Pair] = [
        .init("unit in the name", "act",
              (#"{"app":"A","actions":[{"type":"drag","x_px":1,"y_px":2,"to_x_px":3,"to_y_px":4}]}"#, .new),
              (#"{"app":"A","actions":[{"type":"drag","x":1,"y":2,"to_x":3,"to_y":4}]}"#, .macCU)),
        .init("mac-R26", "get_app_state",
              (#"{"app":"A","queue_seconds":0}"#, .new), (#"{"app":"A","wait":0}"#, .macCU)),
        .init("mac-s8", "tutor",
              (#"{"action":"wait","seconds":9}"#, .new), (#"{"action":"wait","timeout":9}"#, .macCU))
    ]

    @Test func theCodeGetsItsOwnNames() throws {
        let act = #"{"app":"A","actions":[{"type":"click_at","x_px":1,"y_px":2}],"queue_seconds":7}"#
        let input = try Self.routed("act", act, on: .new).arguments
        let action = try #require((input["actions"] as? [[String: Any]])?.first)
        #expect(action["x"] as? Double == 1 && action["y"] as? Double == 2 && action["x_px"] == nil)
        #expect(input["wait"] as? Double == 7 && input["queue_seconds"] == nil)
        let wait = try Self.routed("tutor", #"{"action":"wait","seconds":9,"since_revision":-1}"#, on: .new).arguments
        #expect(wait["action"] as? String == "wait" && wait["timeout"] as? Double == 9)
        #expect(wait["since_revision"] as? Int == -1)
    }

    // MARK: null

    /// Only on the old list, whose code reads it as a key that is not there.
    @Test func nullIsAbsentOnTheOldList() throws {
        for (tool, call, less) in [
            ("get_app_state", #"{"app":"A","query":null,"screenshot":null,"wait":null}"#, #"{"app":"A"}"#),
            ("act", #"{"app":"A","goal":null,"actions":[{"type":"click","element":1,"button":null,"x":null}]}"#,
             #"{"app":"A","actions":[{"type":"click","element":1}]}"#),
            ("browser", #"{"action":"page","engine":null,"url":null,"tab":null}"#, #"{"action":"page"}"#),
            ("tutor", #"{"action":"update","title":"T","step_patch":null}"#, #"{"action":"update","title":"T"}"#)
        ] {
            let full = try Self.routed(tool, call, on: .macCU).arguments
            #expect(OldMacCall.json(full) == OldMacCall.json(try Self.routed(tool, less, on: .macCU).arguments))
        }
        let patch = #"{"action":"update","step_patch":{"expect":null}}"#
        let update = try Self.routed("tutor", patch, on: .macCU).arguments
        #expect((update["step_patch"] as? [String: Any])?["expect"] is NSNull, "In a step it removes the check")
    }

    // MARK: Empty texts, mac-R25

    private static let empty: [Pair] = [ToolList.new, .macCU].flatMap { list in
        [
            // On the new list these three need `foreground`, and an empty one counts as absent for that rule too.
            Pair("mac-R25", "act", #"{"app":"A","actions":[{"type":"wait"}],"receipt":"","expected":"","observed":""}"#,
                 #"{"app":"A","actions":[{"type":"wait"}]}"#, on: list),
            Pair("mac-R25", "tutor", #"""
                {"action":"update","title":"","step_patch":{"target":{"title":"X","role":""},\#
                "expect":{"kind":"checked","target":{"element":1,"title":""}}}}
                """#, #"""
                {"action":"update","step_patch":{"target":{"title":"X"},\#
                "expect":{"kind":"checked","target":{"element":1}}}}
                """#, on: list),
            Pair("mac-R25", "get_app_state", #"{"app":"A","query":""}"#, #"{"app":"A"}"#, on: list),
            Pair("mac-R25", "act", #"""
                {"app":"A","actions":[{"type":"wait"}],"foreground":true,"receipt":"","expected":"","observed":"",\#
                "goal":""}
                """#, #"{"app":"A","actions":[{"type":"wait"}],"foreground":true}"#, on: list),
            Pair("mac-R25", "tutor", #"""
                {"action":"start","app":"A","title":"","window":"",\#
                "steps":[{"title":"T","detail":"","target_label":"","target":{"title":"X","identifier":"","role":""}}]}
                """#, #"{"action":"start","app":"A","steps":[{"title":"T","target":{"title":"X"}}]}"#, on: list)
        ]
    } + [
        Pair("mac-R25", "browser", #"{"action":"network","filter":""}"#, #"{"action":"network"}"#, on: .macCU)
    ]

    /// These may really be empty.
    @Test(arguments: [ToolList.new, .macCU]) func anEmptyTextArrives(_ list: ToolList) throws {
        let act = #"{"app":"A","actions":[{"type":"type_text","text":""},{"type":"set_value","element":1,"text":""}]}"#
        let actions = try #require(Self.routed("act", act, on: list).arguments["actions"] as? [[String: Any]])
        #expect(actions.allSatisfy { ($0["text"] as? String)?.isEmpty == true })
        guard list == .macCU else { return }
        let fill = #"{"action":"fill","element":1,"text":""}"#
        let text = try Self.routed("browser", fill, on: list).arguments["text"] as? String
        #expect(text?.isEmpty == true)
    }

    @Test(arguments: [ToolList.new, .macCU]) func anEmptyTextInAPatchRemovesIt(_ list: ToolList) throws {
        let steps = [["title": "T", "detail": "D", "target_label": "L"]]
        var engine = try TutorEngine.start(id: "S", title: nil, app: "A", bundleID: nil, steps: steps)
        let call = #"{"action":"update","step_patch":{"detail":"","target_label":""}}"#
        let input = try Self.routed("tutor", call, on: list).arguments
        try engine.update(step: nil, patch: #require(input["step_patch"] as? [String: Any]))
        #expect(engine.state.steps[0].detail == nil && engine.state.steps[0].targetLabel == nil)
        #expect(engine.state.steps[0].title == "T")
    }

    // MARK: What an old list is told

    /// mac-R6: the old list cuts as the code does, whatever the spelling of the key, and names each cut.
    @Test func theOldListNamesACut() throws {
        func long(_ count: Int) -> String { String(repeating: "a", count: count) }
        let step = "{\"title\":\"\(long(241))\",\"detail\":\"\(long(2000))  \",\"targetLabel\":\"\(long(81))\"}"
        let start = "{\"action\":\"start\",\"app\":\"A\",\"steps\":[{\"title\":\"T\"},\(step)]}"
        let (input, notes) = try Self.routed("tutor", start, on: .macCU)
        let cut = try #require((input["steps"] as? [[String: Any]])?.last)
        #expect(cut["title"] as? String == long(240))
        #expect(cut["detail"] as? String == long(2000))
        #expect(cut["target_label"] as? String == long(80))
        #expect(notes == [
            "steps[1].target_label was cut after 80 characters.",
            "steps[1].title was cut after 240 characters."
        ])
        let patch = "{\"action\":\"update\",\"step_patch\":{\"title\":\"\(long(300))\"}}"
        #expect(try Self.routed("tutor", patch, on: .macCU).notes
            == ["step_patch.title was cut after 240 characters."])
    }

    /// The cut keeps a space at its end, and the code removes it. So the note names the place of the cut and no length.
    @Test func aCutBeforeASpaceIsNamedRight() throws {
        func text(_ limit: Int) -> String { String(repeating: "a", count: limit - 1) + " b" }
        let step = ["title": text(240), "detail": text(2000), "target_label": text(80)]
        let call = OldMacCall.json(["action": "start", "app": "A", "steps": [step]])
        let (input, notes) = try Self.routed("tutor", call, on: .macCU)
        #expect(notes == [("detail", 2000), ("target_label", 80), ("title", 240)].map { name, limit in
            "steps[0].\(name) was cut after \(limit) characters."
        })
        let steps = try #require(input["steps"] as? [[String: Any]])
        let engine = try TutorEngine.start(id: "S", title: nil, app: "A", bundleID: nil, steps: steps)
        #expect(engine.state.steps[0].title == String(repeating: "a", count: 239))
        #expect(engine.state.steps[0].detail == String(repeating: "a", count: 1999))
        #expect(engine.state.steps[0].targetLabel == String(repeating: "a", count: 79))
    }

    /// mac-R23: the old list takes a check that can never be met, and says so. The new one refuses it.
    @Test func theOldListNamesACheckWithoutAControl() throws {
        func notes(_ step: String) throws -> [String] {
            let call = "{\"action\":\"start\",\"app\":\"A\",\"steps\":[{\"title\":\"T\",\(step)}]}"
            return try Self.routed("tutor", call, on: .macCU).notes
        }
        for kind in ["checked", "element_appears", "element_disappears"] {
            #expect(try notes("\"expect\":{\"kind\":\"\(kind)\"}").first?.contains(kind) == true)
            #expect(try notes("\"target\":{\"role\":\"AXButton\"},\"expect\":{\"kind\":\"\(kind)\"}").isEmpty)
        }
        let whole = #""target":{"element":3,"window_only":true},"expect":{"kind":"checked"}"#
        #expect(try notes(whole).first?.contains("Remove window_only") == true)
        #expect(try notes(#""target":{"rect":{"x":1,"y":1,"width":1,"height":1}},"expect":{"kind":"checked"}"#)
            .first?.contains("names a control") == true)
        #expect(try notes(#""expect":{"kind":"any_change"}"#).isEmpty)
        #expect(try notes(#""expect":{"kind":"checked","target":{"element":3}}"#).isEmpty)
        #expect(try notes(#""expect":null"#).isEmpty)
    }

    // MARK: The spelling of an old list, mac-R9

    @Test("mac-R9 same") func anOldListMayWriteAnyKey() throws {
        let free = #"""
            {"Title":"T","TARGET_label":"L","Action__Hint":"type","AUTOADVANCE":true,"Target":{"Identifier":"i",\#
            "windowonly":false},"Expect":{"kind":"Value__Equals","value":"1","target":{"TITLE":"X"}}}
            """#
        let declared = #"""
            {"title":"T","target_label":"L","action_hint":"type","auto_advance":true,"target":{"identifier":"i",\#
            "window_only":false},"expect":{"kind":"value_equals","value":"1","target":{"title":"X"}}}
            """#
        for frame in ["{\"action\":\"start\",\"app\":\"A\",\"steps\":[%]}",
                      "{\"action\":\"update\",\"step_patch\":%}"] {
            func call(_ step: String) -> String { frame.replacingOccurrences(of: "%", with: step) }
            let first = try Self.routed("tutor", call(free), on: .macCU).arguments
            let second = try Self.routed("tutor", call(declared), on: .macCU).arguments
            #expect(OldMacCall.json(first) == OldMacCall.json(second))
            #expect(throws: InputError.self) { try Self.routed("tutor", call(free), on: .new) }
        }
    }

    /// Two spellings of one key, also when one is empty and would be dropped, and keys that were never free.
    @Test("mac-R9 error", arguments: [
        (#"{"title":"T","targetLabel":"","target_label":"L"}"#, "steps[0].target_label", "targetLabel"),
        (#"{"title":"T","target":{"title":"","Title":"X"}}"#, "steps[0].target.title", "Title"),
        (#"{"title":"T","expect":{"kind":"any_change","target":{"role":"A","ROLE":"B"}}}"#,
         "steps[0].expect.target.role", "ROLE"),
        (#"{"title":"T","expect":{"Kind":"any_change"}}"#, "steps[0].expect.kind", "is missing"),
        (#"{"title":"T","target":{"rect":{"X":1,"y":1,"width":1,"height":1}}}"#, "steps[0].target.rect.X", "")
    ]) func aWrongSpellingIsNamed(_ step: String, _ key: String, _ says: String) throws {
        let error = #expect(throws: InputError.self) {
            try Self.routed("tutor", "{\"action\":\"start\",\"app\":\"A\",\"steps\":[\(step)]}", on: .macCU)
        }
        #expect(error?.key == key, "\(error?.message ?? "")")
        #expect(says.isEmpty || error?.message.contains(says) == true, "\(error?.message ?? "")")
    }

    /// Without the names of the code the arguments are others, so the comparison above can fail.
    @Test func anotherNameIsSeen() throws {
        let known = try Self.routed("get_app_state", #"{"app":"A","wait":0}"#, on: .macCU).arguments
        let other = try Self.routed("get_app_state", #"{"app":"A"}"#, on: .macCU).arguments
        #expect(OldMacCall.json(known) != OldMacCall.json(other))
    }
}
