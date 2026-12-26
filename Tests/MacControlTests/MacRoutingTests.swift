import AppKit
@testable import HubCatalog
import HubCore
import HubInput
@testable import MacControl
import Synchronization
import Testing

/// The way of a call through the catalog to a tool: what is refused, when, and what the answer says besides.
@Suite(.serialized) @MainActor
struct MacRoutingTests {
    private static func answer(_ tool: String, _ arguments: String, on list: CallerList = .old,
                               before: [String] = [], isBusy: Bool = false) throws -> (done: MacAnswer, text: String) {
        KeyboardLayoutCache.shared.refresh()
        let earlier = before.map { MacAnswer.Earlier(tool: tool, arguments: $0) }
        let call = MacAnswer(id: "test", tool: tool, arguments: arguments, before: earlier, isBusy: isBusy)
        let done = try MacRun(call, on: list).recorded()
        return (done, try #require(done.answer))
    }

    // MARK: Refused

    /// No queue, no question, no app, no event and no message to a browser.
    @Test("mac-R33 error", arguments: MacRefusalTests.wrong) func aWrongCallDoesNothing(
        _ call: MacRefusalTests.Wrong
    ) throws {
        for list in call.lists {
            let (done, text) = try Self.answer(call.tool, call.arguments, on: list.isOld ? .old : .new)
            #expect(done.effects?.isEmpty == true, "\(list.name): \(done.effects ?? [])")
            let answer = try OldMacCall.object(text)
            let info = try #require(answer["structuredContent"] as? [String: Any])
            #expect(answer["isError"] as? Bool == true && info["effect"] as? String == "refused")
            #expect((info["recovery"] as? [String: Any])?["reason"] as? String == "invalid_call")
            let message = ((answer["content"] as? [[String: Any]])?.first?["text"] as? String) ?? ""
            #expect(message.contains(call.key) && (call.says.isEmpty || message.contains(call.says)), "\(message)")
        }
    }

    /// What only the model of a walkthrough and the search for an app refuse. The last word is that of the tool, for a
    /// call that nobody looked at before.
    @Test(arguments: [
        ("get_app_state", #"{"app":"  "}"#), ("act", #"{"app":" ","actions":[{"type":"wait"}]}"#),
        ("tutor", #"{"action":"start","app":" ","steps":[{"title":"T"}]}"#),
        ("tutor", #"{"action":"start","app":"Example","steps":[{"title":" "}]}"#),
        ("tutor", #"{"action":"start","app":"Example","steps":[{"title":"T","id":" "}]}"#),
        ("tutor", #"{"action":"start","app":"Example","steps":[{"title":"T","target":{"element":1000000000}}]}"#),
        ("tutor", #"""
            {"action":"start","app":"Example","steps":[{"title":"T","target":\#
            {"rect":{"x":1e9,"y":0,"width":1,"height":1}}}]}
            """#),
        ("tutor", #"""
            {"action":"start","app":"Example","steps":[{"title":"T",\#
            "expect":{"kind":"window_title_contains","value":" "}}]}
            """#),
        ("tutor", #"{"action":"update","step_patch":{}}"#), ("tutor", #"{"action":"update","title":" "}"#),
        ("tutor", #"{"action":"update","step_patch":{"title":" "}}"#)
    ]) func theModelRefusesBeforeTheQueue(_ tool: String, _ call: String) throws {
        for (list, isChecked) in [(CallerList.old, true), (.new, true), (.old, false)] {
            let done = try MacRun(MacAnswer(id: "test", tool: tool, arguments: call), on: list,
                                  isChecked: isChecked).recorded()
            let answer = try OldMacCall.object(#require(done.answer))
            #expect(done.effects?.isEmpty == isChecked, "\(done.effects ?? [])")
            #expect(answer["isError"] as? Bool == true)
            let info = answer.dict("structuredContent")
            #expect(info?.dict("recovery")?.str("reason") == "invalid_call" && info?.str("effect") == "refused")
        }
        #expect(throws: ToolError.self) { try checkCall(tool, OldMacCall.object(call)) }
    }

    /// An engine that other actions have is no wrong word, and the nearest one would be another browser.
    @Test func anEngineWithoutTheActionSaysWhatThereIs() throws {
        let rest: [(String, String)] = [("key", #","key":"Enter""#), ("response_body", #","request_id":"1""#),
                                        ("quit", "")]
        for (action, more) in rest {
            let says = [
                "key": "With apple_events, use act press_key", "response_body": "response_body needs",
                "quit": "does not close the user's browser"
            ][action] ?? "?"
            for (engine, isKnown) in [("", true), (#","engine":"apple_events""#, true), (#","engine":null"#, true),
                                      (#","engine":"extention""#, false)] {
                let text = try Self.answer("browser", "{\"action\":\"\(action)\"\(more)\(engine)}").text
                #expect(text.contains(says) == isKnown && text.contains("invalid_call"), "\(text)")
                #expect(text.contains("unknown value extention") == !isKnown && !text.contains("value apple_events"))
            }
        }
        let quit = try Self.answer("browser", #"{"action":"quit","engine":"extension"}"#).text
        #expect(quit.contains("does not close the user's browser"))
    }

    /// The comparison above can fail: right calls of the same tools do something.
    @Test func aRightCallDoesSomething() throws {
        for (tool, call) in [
            ("act", #"{"app":"Example","actions":[{"type":"click","element":1}]}"#),
            ("browser", #"{"action":"page"}"#), ("get_app_state", #"{"app":"Example"}"#),
            ("tutor", #"{"action":"start","app":"Example","steps":[{"title":"T"}]}"#)
        ] {
            #expect(try Self.answer(tool, call).done.effects?.isEmpty == false, "\(tool)")
        }
    }

    /// It is refused while a script of the call before still runs, and without a wait for its end.
    @Test func aWrongCallDoesNotWaitForAScript() {
        let client = AgentSession()
        client.scripts.enter()
        defer { client.scripts.leave() }
        client.pendingTurn = MacTurn(client, tool: "browser", args: [:])
        client.pendingWaitStarted = { Issue.record("The wrong call waits") }
        let params: [String: Any] = ["name": "act", "arguments": [String: Any]()]
        let request: [String: Any] = ["id": 1, "method": "tools/call", "params": params]
        let reply = client.performRequest(request, acquire: { _, _ in Issue.record("The wrong call queues") },
                                          run: { _, _ in nil })
        #expect(OldMacCall.json(reply ?? [:]).contains("invalid_call"))
        client.pendingTurn = nil
    }

    @Test(arguments: [("", "The call names no tool."), ("actt", "Nearest: act")])
    func anUnknownToolIsNamed(_ name: String, _ says: String) {
        let request: [String: Any] = ["id": 1, "method": "tools/call", "params": ["name": name]]
        let reply = AgentSession().performRequest(request, acquire: { _, _ in Issue.record("It queues") },
                                                  run: { _, _ in nil })
        #expect(OldMacCall.json(reply ?? [:]).contains(says))
    }

    // MARK: Taken

    /// The new list has its own names, and they reach the queue and the tool.
    @Test func theNewListReachesTheTools() throws {
        let click = #"""
            {"app":"Example","queue_seconds":7,"actions":[\#
            {"type":"click_at","x_px":10,"y_px":20,"capture_id":"$capture_id"}]}
            """#
        KeyboardLayoutCache.shared.refresh()
        let read = MacAnswer.Earlier(tool: "get_app_state", arguments: #"{"app":"Example","screenshot":true}"#)
        let call = MacAnswer(id: "test", tool: "act", arguments: click, before: [read])
        let done = try MacRun(call, on: .new).recorded()
        #expect(done.effects?.contains("may wait 7.0 s") == true, "\(done.effects ?? [])")
        #expect(done.effects?.contains { $0.contains("left down") } == true, "\(done.answer ?? "")")
    }

    /// `stringValue` of the number: 9, not 9.0.
    @Test func aNumberAsRequestIDStaysWhole() throws {
        let call = #"{"action":"response_body","engine":"devtools","request_id":9}"#
        let effects = try Self.answer("browser", call).done.effects ?? []
        #expect(effects.contains { $0.contains("\"requestId\":\"9\"") }, "\(effects)")
    }

    // MARK: Notes

    /// They stand behind the first text, so what a tool puts last stays last.
    @Test("mac-R6 result") func notesAreInTheAnswer() throws {
        let long = String(repeating: "a", count: 241)
        let start = "{\"action\":\"start\",\"app\":\"Example\",\"steps\":[{\"title\":\"\(long)\"}]}"
        let answer = try OldMacCall.object(try Self.answer("tutor", start).text)
        let texts = (answer["content"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }
        #expect(texts.count == 2 && texts.last == "steps[0].title was cut after 240 characters.", "mac-R6")
        let plain = try Self.answer("tutor", #"{"action":"start","app":"Example","steps":[{"title":"T"}]}"#).text
        #expect((try OldMacCall.object(plain)["content"] as? [Any])?.count == 1)
        let content = withNotes(["content": [["type": "text", "text": "A"], ["type": "text", "text": "Tab: 1"]]], ["N"])
        #expect((content["content"] as? [[String: Any]])?.compactMap { $0["text"] as? String } == ["A", "N", "Tab: 1"])
    }

    /// mac-R23 for a change: the step after it decides.
    @Test("mac-R23 result", arguments: [
        (#"{"expect":{"kind":"checked"}}"#, #"{"title":"T"}"#, "names a control"),
        (#"{"target":{"window_only":true}}"#, #"{"title":"T","target":{"title":"X"},"expect":{"kind":"checked"}}"#,
         "names a control"),
        (#"{"target":{"title":"X","window_only":true}}"#,
         #"{"title":"T","target":{"title":"X"},"expect":{"kind":"element_appears"}}"#, "Remove window_only"),
        (#"{"expect":{"kind":"checked"}}"#, #"{"title":"T","target":{"title":"X"}}"#, ""),
        (#"{"title":"U"}"#, #"{"title":"T"}"#, "")
    ]) func aChangeThatCanNeverBeMet(_ patch: String, _ step: String, _ says: String) throws {
        let start = "{\"action\":\"start\",\"app\":\"Example\",\"steps\":[\(step)]}"
        for list in [CallerList.old, .new] {
            let text = try Self.answer("tutor", "{\"action\":\"update\",\"step_patch\":\(patch)}", on: list,
                                       before: [start]).text
            #expect(text.contains("Step 1, expect: ") == !says.isEmpty, "\(text)")
            #expect(says.isEmpty || text.contains(says), "\(text)")
            let isError = try OldMacCall.object(text)["isError"] as? Bool == true
            #expect(isError == (list == .new && !says.isEmpty), "\(text)")
        }
    }

    // MARK: Names in errors, mac-R30

    @Test("mac-R30 error") func errorsHaveTheNamesOfTheList() throws {
        let queue = CoordinationCoordinator(), rival = AgentSession().coordinationHolder(tool: "act")
        _ = queue.acquire(resource: .desktopFocus, holder: rival, waitSeconds: 0)
        for (list, seconds, says) in [
            (CallerList.old, 0.0, "or increase wait."), (.new, 0, "or increase queue_seconds."), (.old, 120, "finish.")
        ] {
            let args: [String: Any] = ["app": "A", "chain": "begin", "wait": seconds]
            let turn = MacTurn(AgentSession(), tool: "act", args: args, on: list, coordinator: queue)
            // The time is over at once, whatever the call allows.
            if seconds > 0 { turn.focusWait = FocusWait(deadline: .now()) { false } }
            let error = #expect(throws: ToolError.self) { try turn.acquire(args) { $0 } }
            #expect(error?.message.hasSuffix(says) == true, "\(error?.message ?? "")")
        }
        let picture = #"{"app":"Example","screenshot":true}"#
        #expect(try Self.answer("get_app_state", picture).text.contains("Screenshot: x and y for"))
        #expect(try Self.answer("get_app_state", picture, on: .new).text.contains("Screenshot: x_px and y_px for"))
    }
}

// These need the one area of the process, or the coordinator that the walkthrough of `restartArea` uses.
extension AreaTests {
    @Test func onlyStartOfTutorCanWait() throws {
        let owner = AgentSession(), other = AgentSession(), tutor = owner.services.tutor
        defer { tutor.stopAll() }
        let steps = [["title": "T"]]
        let engine = try TutorEngine.start(title: nil, app: "A", bundleID: nil, steps: steps)
        tutor.install(engine, session: owner, target: nil, args: [:], pins: [:])
        for (list, name) in [(CallerList.old, "wait"), (.new, "queue_seconds")] {
            let start = #expect(throws: ToolError.self) {
                try tutor.tool(["action": "start", "app": "A", "steps": steps], session: other, on: list) { false }
            }
            #expect(start?.message.hasSuffix(", or pass \(name).") == true, "\(start?.message ?? "")")
            let next = #expect(throws: ToolError.self) {
                try tutor.tool(["action": "next"], session: other, on: list) { false }
            }
            #expect(next?.message.hasSuffix("the menu bar).") == true, "\(next?.message ?? "")")
        }
    }

    /// `wait` of tutor leaves the way of the other calls early, and is checked too.
    @Test func theAreaRefusesAWrongCall() throws {
        let area = MacArea(configuration: hostedConfiguration(Self.areaURL)) { _ in }
        try area.start(publish: false)
        let ended = DispatchSemaphore(value: 0), written = DispatchSemaphore(value: 0)
        defer { try? FileManager.default.removeItem(at: Self.areaURL) }
        let log = Replies()
        let client = try #require(area.open(identity: nil, version: "1") { reply in
            log.add(OldMacCall.json(reply))
            written.signal()
        })
        let calls: [(params: [String: Any], says: String)] = [
            (["name": "tutor", "arguments": ["action": "wait", "seconds": 5] as [String: Any]], "seconds: "),
            (["name": "tutor", "arguments": ["action": "wait"]], "No tutor session."),
            (["name": "act", "arguments": ["app": "A", "actions": [["type": "wait"]], "waitt": 1] as [String: Any]],
             "Nearest: wait")
        ]
        for (index, call) in calls.enumerated() {
            area.handle(["id": index, "method": "tools/call", "params": call.params], for: client)
            try #require(written.wait(timeout: .now() + 10) == .success)
            let reply = log.last
            #expect(reply.contains(call.says) && reply.contains("\"effect\":\"refused\""), "\(reply)")
            #expect(reply.contains("invalid_call") == (index != 1), "\(reply)")
        }
        area.stop { ended.signal() }
        #expect(ended.wait(timeout: .now() + 10) == .success)
    }
}

private final class Replies: Sendable {
    private let texts = Mutex<[String]>([])

    var last: String { texts.withLock { $0.last ?? "" } }
    func add(_ text: String) { texts.withLock { $0.append(text) } }
}
