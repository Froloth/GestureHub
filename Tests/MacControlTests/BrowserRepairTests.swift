import Foundation
import JavaScriptCore
@testable import MacControl
import Testing

final class ProbeBrowser: CDPEngine {
    var probe: (String) throws -> Any? = { _ in false }
    var limits: [Int] = []
    var events: [[String: Any]] = []
    var reply: (String) throws -> [String: Any] = { _ in [:] }

    init() { super.init(appName: "fixture", call: MacCall(AgentSession())) }
    override func evaluate(_ expression: String) throws -> Any? { try probe(expression) }
    override func sendCDP(_ method: String, _ params: [String: Any], press: CDPPress?) throws -> [String: Any] {
        let limit = try CDPPress.transmit(press, timeout: 20, check: { _ = try checkActive() }, write: {
            events.append(params)
        })
        limits.append(limit)
        return try reply(params.str("type") ?? method)
    }
}

struct BrowserRepairTests {
    @Test func limitsAndRows() throws {
        for action in ["console", "network"] {
            for limit in [-1, 0] {
                #expect(throws: ToolError.self) { try validateBrowserRequest(["limit": limit], action: action) }
            }
            do {
                let args: [String: Any] = ["action": action, "engine": "offline", "limit": 0]
                _ = try browserTool(args, call: MacCall(AgentSession()))
                Issue.record("Invalid limit was ignored")
            } catch let error as ToolError {
                #expect(error.message == "limit must be 1 to 500.")
            }
            try validateBrowserRequest(["limit": 1], action: action)
            try validateBrowserRequest([:], action: action)
        }
        for filter in [nil, "url"] {
            #expect(throws: ToolError.self) { try performanceRows([[]], filter: filter, limit: 1) }
            let list = try performanceRows([["type", 200, 50, 4, "url"]], filter: filter, limit: 1)
            #expect(list.contains("type status=200 50ms 4B url"))
        }
    }

    @Test("mac-R11 error") func exactTabs() throws {
        let (window, index) = try appleTab("1.2")
        #expect(window == 1 && index == 2)
        for action in ["select", "select_tab", "close_tab"] {
            for bad in ["1.bad.2", "1..2", "1.2.", "1.-1", "0.1", "1.2 * Title", "1.+1"] {
                #expect(throws: ToolError.self) { try validateBrowserRequest(["tab": bad], action: action) }
            }
            #expect(throws: ToolError.self) { try validateBrowserRequest(["tab": 1.10], action: action) }
            for engine in ["extension", "devtools"] {
                #expect(throws: ToolError.self) {
                    try validateBrowserRequest(["engine": engine, "tab": 1.1], action: action)
                }
                try validateBrowserRequest(["engine": engine, "tab": 7], action: action)
                try validateBrowserRequest(["engine": engine, "tab": "abc"], action: action)
            }
        }
    }

    @Test("mac-R14 error") func plusKey() throws {
        let browser = ProbeBrowser()
        #expect(throws: ToolError.self) { try browser.press("cmd+") }
        #expect(browser.events.isEmpty)
        for combination in ["+", "cmd++"] { _ = try browser.press(combination) }
        #expect(browser.events.compactMap { $0.int("modifiers") } == [0, 0, 4, 4])
    }

    @Test("mac-R16 error") func waitCauseAndClock() throws {
        let browser = ProbeBrowser()
        var time = 0.0
        func wait(_ seconds: Double, selector: String? = nil) throws -> String {
            time = 0
            do {
                return try waitForPage(browser, selector: selector, seconds: seconds,
                                       now: { time }, sleep: { time += Double($0) / 1e6 })
            } catch let error as ToolError { return error.message }
        }
        browser.probe = { expression in
            #expect(expression.contains("catch (e)"))
            return "SyntaxError"
        }
        #expect(try wait(10, selector: "[") == "Invalid selector [: SyntaxError")
        #expect(time == 0.3)
        browser.probe = { _ in throw ToolError("Permission denied") }
        let result = try wait(0.5)
        #expect(result.contains("Permission denied") && !result.contains("after 0 seconds"))
        browser.probe = { _ in false }
        let timeout = try wait(1e30)
        #expect(time >= 30 && time < 30.25)
        #expect(timeout == String(format: "The page was not ready after %.1f seconds.", time))
    }
}

extension BrowserRepairTests {
    @Test func releaseOnce() throws {
        for failure in ["mousePressed", "mouseReleased", "mouseMoved"] {
            let browser = ProbeBrowser()
            browser.probe = { _ in ["x": 4.0, "y": 2.0, "documentID": "test"] }
            browser.reply = { event in
                if event == failure { throw ToolError("Lost reply") }
                return [:]
            }
            #expect(throws: ToolError.self) { try browser.click(0) }
            let expected = failure == "mouseMoved" ? ["mouseMoved"] : ["mouseMoved", "mousePressed", "mouseReleased"]
            #expect(browser.events.compactMap { $0.str("type") } == expected)
        }
        let keyboard = ProbeBrowser()
        let call = try keyboard.checkActive()
        keyboard.reply = { _ in call.closeInput(); return [:] }
        #expect(throws: ToolError.self) { try keyboard.press("x") }
        #expect(keyboard.events.compactMap { $0.str("type") } == ["keyDown", "keyUp"])
        #expect(keyboard.events.last?["text"] == nil)
    }
}

final class ScriptBrowser: BrowserEngine {
    let js = JSContext()
    override func evaluate(_ expression: String) throws -> Any? {
        let context = try #require(js)
        let result = context.evaluateScript(expression)
        if let exception = context.exception { throw ToolError(exception.toString()) }
        return result?.toObject()
    }
}

extension ScriptBrowser {
    static func editingPage() throws -> ScriptBrowser {
        let page = ScriptBrowser(appName: "test", call: MacCall(AgentSession()))
        _ = try page.evaluate("""
            const window = {}, document = {querySelector: () => el, activeElement: {}, elementFromPoint: () => el};
            const el = {ownerDocument: document, isConnected:true, scrollIntoView(){}, matches:()=>false,
                        focus(){}, dispatchEvent(){}, contains:()=>false, checkVisibility:()=>true,
                        getBoundingClientRect:()=>({width:1,height:1,left:0,top:0}),
                        localName:'input', type:'text', isContentEditable:true, value:''};
            let selected = null;
            const getSelection = () => ({selectAllChildren(e){ selected = e; }});
            class Event {}
            """)
        return page
    }
}

extension BrowserRepairTests {
    @Test("mac-R13 error") func fillGuards() throws {
        let page = ScriptBrowser(appName: "test", call: MacCall(AgentSession()))
        _ = try page.evaluate("""
            const window = {}, document = {querySelector: () => el, activeElement: {}, elementFromPoint: () => el};
            const el = {ownerDocument:document, isConnected:true, scrollIntoView(){}, matches:()=>false,
                        focus(){}, dispatchEvent(){}, checkVisibility:()=>true,
                        getBoundingClientRect:()=>({width:1,height:1,left:0,top:0})};
            class Event {}
            """)
        let browser = ProbeBrowser()
        browser.probe = { try page.evaluate($0) }
        for engine: BrowserEngine in [page, browser] {
            for kind in ["BUTTON", "A", "INPUT"] {
                _ = try page.evaluate("el.localName = '\(kind)'.toLowerCase(); el.type = 'checkbox';")
                do {
                    _ = try engine.fill(3, "secret")
                    Issue.record("Unexpected fill")
                } catch let error as ToolError {
                    #expect(error.message == "Element 3 is not a text field.")
                }
            }
        }
        _ = try page.evaluate("el.type='text'")
        do {
            _ = try browser.fill(3, "secret")
            Issue.record("Unexpected insert")
        } catch let error as ToolError {
            #expect(error.message == "Element 3 does not take the focus. No text was sent. Read the page again.")
        }
        #expect(browser.events.isEmpty)
        _ = try page.evaluate("el.focus = () => { document.activeElement = {}; }")
        #expect(try browser.fill(3, "overlay") == "filled")
        #expect(browser.events.first?.str("text") == "overlay")
        #expect(try page.fill(3, "test") == "filled")
    }

    @Test("mac-R15 result") func pageCuts() throws {
        let page = ScriptBrowser(appName: "test", call: MacCall(AgentSession()))
        _ = try page.evaluate("""
            const window = {}, document = {body:{innerText:'😀'}, querySelectorAll:s => s[0] === '[' ? [] : [el]};
            const location = {}, innerHeight = 1, innerWidth = 1, crypto = {getRandomValues:a => a};
            const getComputedStyle = () => ({});
            const el = {tagName:'INPUT', localName:'input', type:'text', value:'b'.repeat(81), href:'c'.repeat(119)+'😀',
              getAttribute:k => k === 'aria-label' ? 'a'.repeat(79)+'😀' : null,
              matches:()=>false, setAttribute(){}, getBoundingClientRect:()=>({width:1,height:1})};
            """)
        let full = try readPage(page, textLimit: 2)
        #expect(!full.text.contains("first ") && full.text.hasSuffix("😀"))
        let line = try #require(full.elements.first)
        #expect(line.contains(String(repeating: "a", count: 79) + "…"))
        #expect(line.contains(String(repeating: "b", count: 80) + "…"))
        #expect(line.contains(String(repeating: "c", count: 119) + "…"))
        let partial = try readPage(page, textLimit: 1)
        #expect(partial.text.contains("first 0 of 2") && partial.text.hasSuffix("…"))
    }

    @Test("mac-H11 result") func aCutBodyIsNamed() throws {
        let browser = ProbeBrowser()
        for (count, isCut) in [(MacLimits.bodyText, false), (MacLimits.bodyText + 1, true)] {
            browser.reply = { _ in ["body": String(repeating: "a", count: count)] }
            let text = try browser.responseBody("id")
            #expect(text.contains("(first 20000 of \(count) characters)") == isCut)
        }
    }

    @Test func binaryPadding() throws {
        let browser = ProbeBrowser()
        for (index, body) in ["QQ==", "QUI=", "QUJD"].enumerated() {
            browser.reply = { _ in ["base64Encoded": true, "body": body] }
            #expect(try browser.responseBody("id") == "Binary body, \(index + 1) bytes.")
        }
    }
}

extension BrowserRepairTests {
    @Test("mac-H2 same, mac-s5 error") func formKinds() throws {
        let page = try ScriptBrowser.editingPage()
        for type in ["checkbox", "button", "radio", "submit", "reset", "image", "file"] {
            _ = try page.evaluate("el.type = '\(type)'")
            #expect(throws: ToolError.self) { try page.fill(3, "x") }
        }
        _ = try page.evaluate("el.localName = 'button'")
        #expect(throws: ToolError.self) { try page.fill(3, "x") }
        for kind in ["input", "textarea", "select"] {
            _ = try page.evaluate("""
                el.localName = '\(kind)'; el.type = 'text'; el.value = '';
                el.options = [{value:'', text:'Choose'}, {value:'inside', text:'Inside'}];
                """)
            _ = try page.fill(3, "inside")
            #expect(try page.evaluate("el.value") as? String == "inside")
        }
        _ = try page.evaluate("el.localName = 'select'")
        do {
            _ = try page.fill(3, "Inside")
            Issue.record("mac-s5: the words of an option are not its value")
        } catch let error as ToolError {
            #expect(error.message.contains("no option with this value"))
            #expect(error.message.contains(#""inside" (Inside)"#))
        }
        #expect(try page.evaluate("el.value") as? String == "inside")
        _ = try page.evaluate("el.localName = 'my-input'; el.isContentEditable = false")
        _ = try page.fill(3, "custom")
        #expect(try page.evaluate("el.value") as? String == "custom")
        _ = try page.evaluate("delete el.value")
        #expect(throws: ToolError.self) { try page.fill(3, "x") }
    }

    @Test func scriptedControls() throws {
        let page = try ScriptBrowser.editingPage(), browser = ProbeBrowser()
        browser.probe = { try page.evaluate($0) }
        _ = try page.evaluate("el.cloneNode = () => ({})")
        let inputs = [("date", "2026-01-03"), ("time", "12:30"), ("datetime-local", "2026-01-03T12:30"),
                      ("month", "2026-01"), ("week", "2026-W01"), ("range", "42"), ("color", "#abcdef")]
        for (kind, value) in inputs {
            _ = try page.evaluate("el.type = '\(kind)'; el.readOnly = ['range','color'].includes(el.type)")
            #expect(try browser.fill(3, value) == "filled")
            #expect(try page.evaluate("el.value") as? String == value)
        }
        _ = try page.evaluate("el.readOnly = false")
        #expect(browser.events.isEmpty)
        _ = try page.evaluate("el.type = 'text'; el.focus = () => { document.activeElement = el; }")
        _ = try browser.fill(3, "text")
        #expect(try page.evaluate("selected === null") as? Bool == true)
    }

    @Test func nestedEditor() throws {
        let page = try ScriptBrowser.editingPage(), browser = ProbeBrowser()
        browser.probe = { try page.evaluate($0) }
        _ = try page.evaluate("""
            el.localName = 'div';
            document.activeElement = {isContentEditable:true, contains: e => e === selected,
              value:'secret', getAttribute: k => k === 'data-mcu' ? '7' : 'secret'};
            """)
        _ = try browser.fill(3, "inside")
        #expect(browser.events.count == 1)
        _ = try page.evaluate("document.activeElement.contains = () => false")
        do {
            _ = try browser.fill(3, "again")
            Issue.record("Focus trap received text")
        } catch let error as ToolError {
            let message = "Element 3 does not take the focus; element 7 has it. No text was sent. "
                + "Read the page; fill element 7 only if it is the field you want."
            #expect(error.message == message)
        }
        #expect(browser.events.count == 1)
    }

    @Test func passwordLabel() throws {
        let page = try ScriptBrowser.editingPage()
        _ = try page.evaluate("""
            const location = {}, innerHeight = 1, innerWidth = 1, crypto = {getRandomValues:a => a};
            const getComputedStyle = () => ({});
            document.querySelectorAll = s => s === '[data-mcu]' ? [] : [el];
            Object.assign(el, {type:'password', value:'secret', getAttribute:()=>null, setAttribute(){},
              getBoundingClientRect:()=>({width:1,height:1})});
            """)
        for kind in ["input", "my-password"] {
            _ = try page.evaluate("el.tagName = el.localName = '\(kind)'")
            let result = try readPage(page)
            #expect(!result.text.contains("secret"))
            if kind == "input" { #expect(result.text.contains("value=(hidden)")) }
        }
    }

    @Test func coveredEmoji() throws {
        let page = try ScriptBrowser.editingPage(), browser = ProbeBrowser()
        browser.probe = { try page.evaluate($0) }
        _ = try page.evaluate("""
            Object.assign(el, {checkVisibility:()=>true, contains:()=>false,
              getBoundingClientRect:()=>({width:1,height:1,x:0,y:0})});
            document.elementFromPoint = () => ({tagName:'DIV',getAttribute:()=> 'a'.repeat(39)+'😀'});
            """)
        do {
            _ = try browser.click(3)
            Issue.record("Clicked through covering element")
        } catch let error as ToolError {
            #expect(error.message.hasSuffix("\"" + String(repeating: "a", count: 39) + "\"."))
        }
    }

    @Test func resolvedWaitCause() throws {
        let browser = ProbeBrowser()
        var time = 0.0
        browser.probe = { _ in
            if time < 0.5 { throw ToolError("Obsolete") }
            return false
        }
        do {
            _ = try waitForPage(browser, selector: "div", seconds: 1,
                                now: { time }, sleep: { time += Double($0) / 1e6 })
            Issue.record("Page never became ready")
        } catch let error as ToolError {
            #expect(error.message.hasSuffix("(selector div)."))
        }
    }
}

extension BrowserRepairTests {
    @Test func transportRelease() throws {
        for lost in [true, false] {
            let browser = ProbeBrowser()
            let call = try browser.checkActive()
            browser.reply = { type in
                if type == "keyDown" {
                    call.closeInput()
                    if lost { throw ToolError("Lost reply") }
                }
                return [:]
            }
            #expect(throws: ToolError.self) { try browser.press("y") }
            #expect(browser.events.compactMap { $0.str("type") } == ["keyDown", "keyUp"])
            #expect(browser.limits == [20, lost ? 2 : 20])
        }
    }

    /// The task is never started. It shows what this system reports as the request of a WebSocket.
    @Test("mac-R38 error") func theSentRequestIsTheListener() throws {
        let endpoint = try #require(URL(string: "ws://127.0.0.1:9222/devtools/browser/one"))
        let task = URLSession.shared.webSocketTask(with: endpoint)
        defer { task.cancel() }
        #expect(isListener(task.originalRequest?.url, endpoint), "\(String(describing: task.originalRequest?.url))")
        #expect(isListener(URL(string: "http://127.0.0.1:9222/devtools/browser/one"), endpoint))
        let others = ["http://127.0.0.1:9223/devtools/browser/one", "http://127.0.0.1:9222/devtools/browser/two",
                      "http://127.0.0.2:9222/devtools/browser/one", "http://127.0.0.1/devtools/browser/one"]
        for other in others { #expect(!isListener(URL(string: other), endpoint), "\(other)") }
        #expect(!isListener(nil, endpoint))
    }
}
