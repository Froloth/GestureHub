import Foundation
@testable import MacControl
import Testing

/// What the word of `effect` is when the message was sent, and what a call does not send at all.
extension MacEffectTests {
    private static func cancelled(_ arguments: String, at words: String) throws -> Answer {
        let run = try MacRun(MacAnswer(id: "test", tool: "browser", arguments: arguments))
        run.cancel(at: words)
        return try answer(of: run)
    }

    /// The browser has the address already. The one that still waits for its turn never gets it.
    @Test func aCancelledScriptThatStarted() throws {
        let call = #"{"action":"open","url":"https://a.example/"}"#
        let started = try Self.cancelled(call, at: "make new tab")
        #expect(started.effect == "partial" && started.info.dict("recovery")?.str("reason") == "cancelled")
        let block = ScriptBlock()
        defer { block.release.signal() }
        try block.start()
        let run = try MacRun(MacAnswer(id: "test", tool: "browser", arguments: call))
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { run.cancel() }
        let queued = try Self.answer(of: run)
        #expect(queued.effect == "refused" && !queued.effects.contains { $0.contains("make new tab") })
    }

    /// The browser may have done it before it was gone. Without a browser (-600) nothing was done.
    @Test(arguments: [(-609, "partial"), (-1712, "partial"), (-600, "refused")])
    func aScriptWithoutAReply(_ number: Int, _ effect: String) throws {
        let call = #"{"action":"navigate","url":"https://a.example/"}"#
        let answer = try Self.run("browser", call) { _, browser, _ in browser.scriptFailure = ("No reply.", number) }
        #expect(answer.text.contains("(\(number))") && answer.effect == effect)
    }

    /// Chrome says these when the page went away while the script ran.
    @Test(arguments: [
        ("Inspected target navigated or closed", "partial"), ("Execution context was destroyed.", "partial"),
        ("Promise was collected", "partial"), ("Detached while handling command.", "partial"),
        ("Cannot find context with specified id", "refused")
    ]) func anErrorAfterTheScriptRan(_ error: String, _ effect: String) throws {
        for engine in ["extension", "devtools"] {
            // The first call of devtools starts its Chrome.
            let tabs = "{\"action\":\"tabs\",\"engine\":\"\(engine)\"}"
            let first = MacAnswer.Earlier(tool: "browser", arguments: tabs)
            let call = "{\"action\":\"js\",\"engine\":\"\(engine)\",\"code\":\"1\"}"
            let answer = try Self.run("browser", call, before: [first]) { _, browser, _ in browser.scriptError = error }
            #expect(answer.isError && answer.text.contains(error) && answer.effect == effect, "\(engine): \(answer)")
        }
    }

    @Test(arguments: [
        (#""action":"navigate","url":"https://a.example/""#, "Page.navigate"),
        (#""action":"js","code":"1""#, "Runtime.evaluate"),
        (#""action":"fill","element":4,"text":"x""#, "Runtime.evaluate"),
        (#""action":"fill","element":4,"text":"x""#, "Input.insertText")
    ]) func aLostChromeMayHaveDoneIt(_ call: String, _ method: String) throws {
        let first = MacAnswer.Earlier(tool: "browser", arguments: #"{"action":"tabs","engine":"devtools"}"#)
        let answer = try Self.run("browser", "{\"engine\":\"devtools\",\(call)}", before: [first]) { _, browser, _ in
            browser.lostMethod = method
        }
        #expect(answer.text.contains("The selected Chrome tab is unavailable") && answer.effect == "partial")
    }

    /// Without the catalog, as in the standalone mac-cu.
    @Test("mac-s2 error", arguments: ["apple_events", "extension", "devtools"])
    func fillNeedsAText(_ engine: String) throws {
        for text in ["", #","text":5"#, #","text":null"#, #","text":"""#] {
            let isTaken = text.hasSuffix("\"\"")
            let call = "{\"action\":\"fill\",\"element\":4,\"engine\":\"\(engine)\"\(text)}"
            let answer = try Self.run("browser", call, on: .new)
            #expect(answer.isError == !isTaken, "mac-s2: \(call)")
            #expect(answer.effects.contains { $0.contains("sets the value of element 4") } == isTaken)
            #expect(isTaken || answer.info.dict("recovery")?.str("reason") == "invalid_call")
            let error = #expect(throws: (any Error).self) {
                try checkCall("browser", OldMacCall.object(call))
                throw CancellationError()
            }
            #expect(error is ToolError != isTaken)
        }
    }

    /// The standalone mac-cu took it, because these engines do not read the key.
    @Test func anUnusedBrowserMayBeEmpty() throws {
        for engine in ["extension", "devtools"] {
            try checkCall("browser", ["action": "tabs", "engine": engine, "browser": ""])
        }
        #expect(throws: ToolError.self) { try checkCall("browser", ["action": "tabs", "browser": ""]) }
    }

    @Test func anAppThatDoesNotOpenInTime() throws {
        let calls = [("get_app_state", #"{"app":"notes"}"#),
                     ("tutor", #"{"action":"start","app":"notes","steps":[{"title":"A"}]}"#)]
        for (tool, call) in calls {
            let late = try Self.run(tool, call) { mac, _, _ in mac.launchAnswer = .unanswered }
            #expect(late.effect == "partial" && late.text.contains("did not open within 15 s. It can still open."))
            let failed = try Self.run(tool, call) { mac, _, _ in mac.launchAnswer = .failed }
            #expect(failed.effect == "refused" && failed.text.contains("Could not open Notes.app."))
        }
    }

    /// Nobody waits for the walkthrough any more.
    @Test func aCancelledStart() throws {
        let start = #"{"action":"start","app":"notes","persist":true,"steps":[{"title":"A"}]}"#
        let run = try MacRun(MacAnswer(id: "test", tool: "tutor", arguments: start))
        run.cancel(at: "opens Notes")
        let late = try Self.answer(of: run)
        #expect(late.effect == "partial" && late.info.dict("recovery")?.str("reason") == "cancelled")
        #expect(!late.effects.contains { $0.contains("raises") || $0.contains("goes on after") }, "\(late.effects)")

        try MacConfigurationSlot.process.install(hostedConfiguration(AreaTests.areaURL))
        var opened: [String] = [], changes = 0
        let mac = FakeMac { opened.append($0) }
        try MacDesktop.$current.withValue(mac.desktop) {
            let tutor = TutorRuntime(companion: CompanionBridge())
            let error = #expect(throws: ToolError.self) {
                try tutor.tool(OldMacCall.object(start), session: nil, changed: { changes += 1 }, isCancelled: { true })
            }
            #expect(error?.reason == .cancelled && opened.isEmpty && changes == 0)
        }
    }

    // MARK: Missing permissions

    /// Whole answers, with the hint before the message.
    @Test func noPermissionTextNamesAnotherProgram() throws {
        var answers = [false, true].map { asked in
            let answer = callTool("act", ["app": "TextEdit"], call: MacCall(AgentSession()),
                                  configuration: hostedConfiguration(), asked: asked) { false }
            return OldMacCall.json(answer)
        }
        #expect(answers.map { $0.contains("does not open again") } == [false, true], "mac-R8")
        for screen in [ScreenAnswer.opened, .asked, .busy] {
            answers += try [("get_app_state", #"{"app":"Example","screenshot":true}"#),
                            ("browser", #"{"action":"screenshot"}"#)].map { tool, call in
                let answer = try Self.run(tool, call) { mac, _, _ in mac.screenAnswer = screen }
                return OldMacCall.json(["content": answer.content, "info": answer.info])
            }
        }
        let blind = try Self.run("act", Self.act(Self.save, more: Self.begin)) { mac, _, _ in mac.hasTap = false }
        let page = try Self.run("browser", #"{"action":"page"}"#) { _, browser, _ in
            browser.scriptFailure = ("Not authorized to send Apple events.", -1743)
        }
        #expect(page.text.contains("under GestureHub"))
        answers += [blind, page].map { OldMacCall.json(["content": $0.content, "info": $0.info]) }
        #expect(answers.count == 10)
        for answer in answers {
            let isBusy = answer.contains("another session has the desktop focus")
            #expect(isBusy || answer.contains("GestureHub"), "\(answer)")
            #expect(!answer.contains("mac-cu"), "\(answer)")
        }
    }

    // MARK: Browser

    /// The picture of the window needs no message to the browser, and the person might be asked for one.
    @Test func aWindowPictureAsksTheBrowserNothing() throws {
        let answer = try Self.run("browser", #"{"action":"screenshot"}"#)
        #expect(!answer.isError && !answer.effects.contains { $0.contains("com.google.Chrome ") }, "mac-H7")
        let page = try MacCatalogTests.catalog.help(tool: MacBrowserAction.tool, action: "screenshot", on: .macCU)
        #expect(page.components(separatedBy: "The answer ends with Tab:").count == 3, "Only extension and devtools")
    }

    /// The questions of the call are not its work, and it can be the way out of a page that hangs.
    @Test func questionsAreShort() throws {
        var limits: [String: Int] = [:]
        let call = #"{"action":"back","engine":"extension"}"#
        var fake: FakeBrowser?
        _ = try Self.run("browser", call) { _, browser, _ in fake = browser }
        limits = try #require(fake).limits
        #expect(limits["tabs"] == 5 && limits["log"] == 5 && limits["back"] == 30, "\(limits)")
    }

    /// One host is refused or silent. The other profile still works.
    @Test func oneBadProfileStopsNoOther() throws {
        for (profile, isFound) in [("home", true), ("work", false)] {
            let call = "{\"action\":\"page\",\"engine\":\"extension\",\"profile\":\"\(profile)\"}"
            let answer = try Self.run("browser", call) { _, browser, _ in
                browser.hasTwoProfiles = true
                browser.brokenProfile = "work"
            }
            #expect(answer.isError == !isFound && answer.text.contains("The host is refused") == !isFound)
        }
    }
}
