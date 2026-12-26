import Foundation
@testable import MacControl
import Testing

private final class SlowBrowser: CDPEngine {
    let evaluating = DispatchSemaphore(value: 0)
    let resume = DispatchSemaphore(value: 0)
    private(set) var sent: [String] = []

    override func sendCDP(_ method: String, _: [String: Any], press _: CDPPress?) throws -> [String: Any] {
        sent.append(method)
        guard method == "Runtime.evaluate" else { return [:] }
        evaluating.signal()
        try #require(resume.wait(timeout: .now() + 10) == .success)
        return ["result": ["value": "focused"]]
    }
}

struct BrowserCallTests {
    @Test func cancelDuringEvaluation() throws {
        for cancel in [true, false] {
            let client = AgentSession()
            client.beginRequest(1)
            let call = MacCall(client)
            let browser = SlowBrowser(appName: "fixture", call: call)
            let finished = DispatchSemaphore(value: 0)
            Thread.detachNewThread {
                defer { finished.signal() }
                do {
                    _ = try browser.fill(1, "never inserted")
                    Issue.record("Fill continued after cancellation or close")
                } catch let error as ToolError {
                    #expect(error.reason == .cancelled)
                    // The script has moved the focus and the selection already.
                    #expect(call.effect(of: error) == .partial)
                } catch {
                    Issue.record(error)
                }
            }
            try #require(browser.evaluating.wait(timeout: .now() + 10) == .success)
            if cancel {
                client.cancelRequest(1)
            } else {
                call.closeInput()
            }
            browser.resume.signal()
            try #require(finished.wait(timeout: .now() + 15) == .success)
            #expect(browser.sent == ["Runtime.evaluate"])
            client.endRequest()
        }
    }

    @Test func approvalBeforeLock() {
        var authorized = false
        DevTools.command {
            let available = DevTools.commandLock.try()
            if available { DevTools.commandLock.unlock() }
            #expect(available)
            authorized = true
        } run: {
            #expect(authorized)
            let available = DevTools.commandLock.try()
            if available { DevTools.commandLock.unlock() }
            #expect(!available)
        }
    }
}

extension BrowserCallTests {
    private func expectFillError(_ engine: BrowserEngine, text: String, message: String) throws {
        do {
            _ = try engine.fill(3, text)
            Issue.record("Fill succeeded unexpectedly")
        } catch let error as ToolError {
            #expect(error.message == message)
        }
    }

    @Test func focusAdvice() throws {
        let page = try ScriptBrowser.editingPage(), browser = ProbeBrowser()
        browser.probe = { try page.evaluate($0) }
        _ = try page.evaluate("document.activeElement = {localName:'body', getAttribute:()=>null}")
        try expectFillError(browser, text: "new", message:
            "Element 3 does not take the focus. No text was sent. Read the page again.")
        _ = try page.evaluate("document.activeElement = {localName:'input', value:'old', getAttribute:()=>'7'}")
        let numbered = "Element 3 does not take the focus; element 7 has it. No text was sent. "
            + "Read the page; fill element 7 only if it is the field you want."
        try expectFillError(browser, text: "new", message: numbered)
        #expect(try page.evaluate("document.activeElement.value") as? String == "old")
        #expect(browser.events.isEmpty)
    }

    @Test func protectedFormFields() throws {
        let page = try ScriptBrowser.editingPage(), browser = ProbeBrowser()
        browser.probe = { try page.evaluate($0) }
        _ = try page.evaluate("""
            let effects = 0;
            el.focus = el.dispatchEvent = () => { effects++; };
            el.value = 'old';
            el.matches = selector => selector === ':disabled' && !el.readOnly;
            """)
        for engine: BrowserEngine in [page, browser] {
            for (kind, type) in [("input", "text"), ("input", "date"), ("select", "select-one"), ("textarea", "text")] {
                _ = try page.evaluate("el.localName = '\(kind)'; el.type = '\(type)'; el.readOnly = false")
                try expectFillError(engine, text: "2026-01-03", message: "Element 3 is disabled. No text was sent.")
                _ = try page.evaluate("el.readOnly = true")
                try expectFillError(engine, text: "2026-01-03", message: "Element 3 is read-only. No text was sent.")
            }
        }
        #expect(try page.evaluate("effects") as? Int == 0)
        #expect(try page.evaluate("el.value") as? String == "old")
        #expect(browser.events.isEmpty)
    }
}

extension BrowserCallTests {
    private func sanitizingPage() throws -> ScriptBrowser {
        let page = try ScriptBrowser.editingPage()
        _ = try page.evaluate("""
            let effects = 0;
            el.focus = el.dispatchEvent = () => { effects++; };
            delete el.value;
            Object.setPrototypeOf(el, {
              cloneNode() { return Object.create(Object.getPrototypeOf(this), {
                type:{value:this.type}, max:{value:this.max}
              }); },
              get value() { return this.stored; },
              set value(v) {
                if (this.type === 'range') this.stored = String(Math.min(this.max, Number(v)));
                else if (this.type === 'color') this.stored = v.startsWith('#') ? v.toLowerCase() : '#000000';
                else if (this.type === 'time' && v === '12:30:00') this.stored = '12:30';
                else this.stored = v === '2026-01-03' ? v : '';
              }
            });
            el.max = 10;
            """)
        return page
    }

    @Test func rejectInvalidFill() throws {
        let page = try sanitizingPage(), browser = ProbeBrowser()
        browser.probe = { try page.evaluate($0) }
        let formats = ["date": "YYYY-MM-DD", "time": "HH:MM", "datetime-local": "YYYY-MM-DDTHH:MM",
                       "month": "YYYY-MM", "week": "YYYY-Www", "range": "a number inside min, max and step",
                       "color": "#rrggbb"]
        for engine: BrowserEngine in [page, browser] {
            for (type, format) in formats {
                _ = try page.evaluate("el.type = '\(type)'; el.stored = 'old'")
                let bad = type == "range" ? "11" : "01/03/2026"
                let message = "Element 3 (\(type)) does not take this value. Use \(format). The old value stays."
                try expectFillError(engine, text: bad, message: message)
                #expect(try page.evaluate("el.value") as? String == "old")
            }
        }
        #expect(try page.evaluate("effects") as? Int == 0)
        #expect(browser.events.isEmpty)
    }

    @Test func acceptNormalizedFill() throws {
        let page = try sanitizingPage(), browser = ProbeBrowser()
        browser.probe = { try page.evaluate($0) }
        let cases = [("date", "2026-01-03", "2026-01-03"), ("date", "", ""), ("time", "12:30:00", "12:30"),
                     ("range", "3.0", "3"), ("color", "#ABCDEF", "#abcdef")]
        for engine: BrowserEngine in [page, browser] {
            for (type, value, expected) in cases {
                _ = try page.evaluate("el.type = '\(type)'; el.stored = 'old'; effects = 0")
                #expect(try engine.fill(3, value) == "filled")
                #expect(try page.evaluate("el.value") as? String == expected)
                #expect(try page.evaluate("effects") as? Int == 3)
            }
        }
        #expect(browser.events.isEmpty)
    }
}

extension BrowserCallTests {
    @Test func unfocusedEditor() throws {
        let page = try ScriptBrowser.editingPage(), browser = ProbeBrowser()
        browser.probe = { try page.evaluate($0) }
        _ = try page.evaluate("""
            document.activeElement = {localName:'body'};
            el.localName = 'div';
            const host = {isContentEditable:true, contains: e => e === el,
                          focus() { document.activeElement = this; selected = null; }};
            el.parentElement = {isContentEditable:true, parentElement:host};
            void 0;
            """)
        #expect(try browser.fill(3, "inside") == "filled")
        #expect(try page.evaluate("document.activeElement === host && selected === el") as? Bool == true)
        #expect(browser.events.first?.str("text") == "inside")
        _ = try page.evaluate("document.activeElement = {localName:'input'}; host.focus = () => {}; void 0;")
        try expectFillError(browser, text: "trapped", message:
            "Element 3 does not take the focus. No text was sent. Read the page again.")
        #expect(browser.events.count == 1)
    }

    @Test func replaceCustomValue() throws {
        let page = try ScriptBrowser.editingPage(), browser = ProbeBrowser()
        browser.probe = { try page.evaluate($0) }
        _ = try page.evaluate("""
            el.localName = 'my-input'; el.isContentEditable = false; el.value = 'old';
            el.focus = () => { document.activeElement = el; };
            void 0;
            """)
        for value in ["first", "second"] {
            #expect(try browser.fill(3, value) == "filled")
            #expect(try page.evaluate("el.value") as? String == value)
        }
        #expect(browser.events.isEmpty)
    }
}

extension BrowserCallTests {
    /// Three elements: 1 has the focus, 3 is wanted, and the page puts the focus on 7, at once or when the text of 3 is
    /// selected.
    private func redirectingPage(_ focus: String, _ select: String) throws -> (ScriptBrowser, ProbeBrowser) {
        let page = try ScriptBrowser.editingPage(), browser = ProbeBrowser()
        browser.probe = { try page.evaluate($0) }
        _ = try page.evaluate("""
            const first = {localName:'input', getAttribute:()=>'1'}, other = {localName:'input', getAttribute:()=>'7'};
            const proxy = {localName:'textarea', getAttribute:()=>null}, inner = {getAttribute:()=>'8'};
            let scrolls = 0;
            document.activeElement = first;
            el.contains = node => node === el || node === inner;
            el.scrollIntoView = () => { scrolls++; };
            el.focus = () => { document.activeElement = \(focus); };
            el.select = () => { document.activeElement = \(select); };
            """)
        return (page, browser)
    }

    @Test(arguments: [("other", "other"), ("el", "other"), ("first", "first")])
    func fillNeverReachesAnotherField(_ focus: String, _ select: String) throws {
        let (_, browser) = try redirectingPage(focus, select), call = try browser.checkActive()
        let error = #expect(throws: ToolError.self) { try browser.fill(3, "text") }
        let number = focus == "first" ? 1 : 7
        #expect(error?.message.contains("; element \(number) has it. No text was sent.") == true, "mac-R13")
        #expect(browser.events.isEmpty)
        // The focus has moved, or it is where it was.
        let effect = try #require(error.map { call.effect(of: $0) })
        #expect(effect == (focus == "first" ? .refused : .partial))
    }

    /// The person presses Cancel on the debugging bar between the two messages. The focus has moved.
    @Test func aRefusedTextAfterTheFocus() throws {
        let (_, browser) = try redirectingPage("el", "el"), call = try browser.checkActive()
        browser.reply = { _ in throw ToolError("cdp: The user stopped mac-cu in this tab.") }
        let error = #expect(throws: ToolError.self) { try browser.fill(3, "text") }
        #expect(try call.effect(of: #require(error)) == .partial)
    }

    /// The input behind an editor has no number, and a part of the element is the element.
    @Test(arguments: ["el", "proxy", "inner"]) func fillReachesTheField(_ focus: String) throws {
        let (page, browser) = try redirectingPage(focus, focus)
        #expect(try browser.fill(3, "text") == "filled")
        #expect(browser.events.compactMap { $0.str("text") } == ["text"])
        #expect(try page.evaluate("scrolls") as? Int == 1)
    }

    @Test func aRefusedKindDoesNotScroll() throws {
        let (page, browser) = try redirectingPage("el", "el")
        _ = try page.evaluate("el.type = 'checkbox'")
        for engine: BrowserEngine in [page, browser] {
            #expect(throws: ToolError.self) { try engine.fill(3, "text") }
        }
        #expect(try page.evaluate("scrolls") as? Int == 0)
        _ = try page.evaluate("el.type = 'text'")
        #expect(try page.fill(3, "text") == "filled")
        #expect(try page.evaluate("scrolls") as? Int == 1)
    }

    /// Only the question for the tab had no answer. The call itself was not sent.
    @Test func anUnansweredQuestionSentNothing() throws {
        final class Silent: BrowserEngine {
            override func currentTab() throws -> String? {
                throw ToolError("The browser did not answer.", reason: .partialExecution)
            }
        }
        let call = MacCall(AgentSession())
        let error = #expect(throws: ToolError.self) { try tabInUse(Silent(appName: "test", call: call)) }
        #expect(error?.reason == .resourceBusy && error?.message.contains("Nothing else was sent") == true)
        #expect(try call.effect(of: #require(error)) == .refused)
    }
}
