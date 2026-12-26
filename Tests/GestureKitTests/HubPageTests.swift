import Foundation
import JavaScriptCore
import Testing
@testable import GestureAutomationServer

@Test func hubPageScriptsParse() async throws {
    let fixture = try HubFixture(HubFixtureDevice())
    let status = fixture.hub.status
    let scripts = try NSRegularExpression(pattern: #"<script\b[^>]*>(.*?)</script>|\bon\w+="([^"]*)""#,
                                         options: [.caseInsensitive, .dotMatchesLineSeparators])
    for authorized in [false, true] {
        let address = "http://127.0.0.1:\(status.port)/" + (authorized ? "?token=fixture" : "")
        let (data, response) = try await URLSession.shared.data(from: #require(URL(string: address)))
        #expect((response as? HTTPURLResponse)?.value(forHTTPHeaderField: "X-Frame-Options") == "DENY")
        let html = String(decoding: data, as: UTF8.self)
        let matches = scripts.matches(in: html, range: NSRange(html.startIndex..., in: html))
        #expect(matches.contains { $0.range(at: 2).location != NSNotFound })
        if authorized { #expect(matches.contains { $0.range(at: 1).location != NSNotFound }) }
        let context = try #require(JSContext())
        let function = try #require(context.objectForKeyedSubscript("Function"))
        for match in matches {
            let group = match.range(at: 1).location == NSNotFound ? 2 : 1
            let range = try #require(Range(match.range(at: group), in: html))
            // Compile the script or event handler without running browser code.
            _ = function.construct(withArguments: [String(html[range])])
            #expect(context.exception == nil)
        }
    }
}

/// Runs the script of the pages of the web hub over a small stand-in for the browser.
struct HubPageTests {
    /// The parts of the DOM that the pages use. Assigning `innerHTML` is an error: a name from outside must stay text.
    private static let browser = """
    var problems = [], timers = [], requests = [], answers = {};
    function element(tag) {
      const names = new Set();
      return { tag, children: [], dataset: {}, style: {}, value: '', text: '', className: '',
        set innerHTML(v) { problems.push('innerHTML: ' + v); },
        get textContent() { return this.text + this.children.map(c => typeof c === 'string' ? c : c.textContent).join(''); },
        set textContent(v) { this.text = String(v); this.children = []; },
        append(...c) { this.children.push(...c); }, appendChild(c) { this.children.push(c); },
        replaceChildren(...c) { this.text = ''; this.children = c; }, click() {},
        classList: { toggle(n, on) { on ? names.add(n) : names.delete(n); }, contains(n) { return names.has(n); } } };
    }
    const elements = {};
    var document = { body: element('body'), createElement: element,
      getElementById(id) { return elements[id] ||= element(id); } };
    var location = { search: '?token=t' }, URL = { createObjectURL: () => 'blob:1', revokeObjectURL() {} };
    var alert = m => problems.push('alert: ' + m), confirm = () => false;
    class URLSearchParams { get() { return 't'; } }
    function setTimeout(f) { timers.push(f); }
    function setInterval() {}
    async function fetch(path, options) {
      const name = path.split('?')[0], body = options && options.body ? JSON.parse(options.body) : {};
      requests.push(name + ' ' + (body.op || body.cmd || ''));
      const a = answers[body.cmd] || answers[name] || {ok: true};
      if (a === 'down') throw new Error('offline');
      return { ok: a.ok, status: a.ok ? 200 : 500, json: async () => a, blob: async () => ({}) };
    }
    """

    private func page(_ answers: String) throws -> JSContext {
        let context = try #require(JSContext())
        context.evaluateScript(Self.browser)
        context.evaluateScript("answers = \(answers);")
        let html = GestureWebHub.consoleHTML
        let script = try #require(html.firstMatch(of: #/<script>([\s\S]*)<\/script>/#))
        context.evaluateScript(String(script.1))
        #expect(context.exception == nil, "\(String(describing: context.exception))")
        return context
    }

    private func devices(readOnly: Bool) -> String {
        """
        {'/api/devices': {ok: true, readOnly: \(readOnly), runningCount: 1, totalMemory: '1 GB', devices: [
          {udid: 'A', name: '<b>Phone</b>', runtime: 'iOS', booted: true, memoryLabel: '<i>1</i>', cpuLabel: '2%',
           uptime: '1 m', processes: 3, in_use: true, holder: '<u>agent</u>', purpose: '<s>'}]},
         '/api/frame': {ok: false, error: 'No framebuffer'}}
        """
    }

    @Test func everyHandlerCallsAFunctionOfThePage() throws {
        let context = try page(devices(readOnly: false))
        let handlers = GestureWebHub.consoleHTML.matches(of: #/\son[a-z]+="([^"]*)"/#).map { String($0.1) }
        #expect(!handlers.isEmpty)
        for name in handlers.flatMap({ $0.matches(of: #/(?:^|[;)])([a-zA-Z]\w*)\(/#) }).map({ String($0.1) }) where name != "if" {
            #expect(context.evaluateScript("typeof \(name)")?.toString() == "function", "\(name)")
        }
    }

    @Test func namesFromOutsideStayText() throws {
        let context = try page(devices(readOnly: false))
        #expect(context.evaluateScript("problems.join()")?.toString() == "")
        #expect(context.evaluateScript("elements.devs.textContent")?.toString()
            .contains("<b>Phone</b>In use by <u>agent</u> <s>") == true)
        #expect(context.evaluateScript("elements.kv.textContent")?.toString().hasPrefix("Memory<i>1</i>CPU2%") == true)
    }

    @Test func aFailedStreamSaysWhy() throws {
        let context = try page(devices(readOnly: false))
        #expect(context.evaluateScript("elements.streamErr.textContent")?.toString().hasSuffix(": No framebuffer") == true)
        context.evaluateScript("answers['/api/frame'] = {ok: true}; timers.splice(0).forEach(f => f());")
        #expect(context.evaluateScript("elements.streamErr.textContent")?.toString() == "")
        context.evaluateScript("answers['/api/frame'] = 'down'; timers.splice(0).forEach(f => f());")
        #expect(context.evaluateScript("elements.streamErr.textContent")?.toString().isEmpty == false)
    }

    @Test func clearingMocksShowsTheAnswer() throws {
        let context = try page(devices(readOnly: false))
        context.evaluateScript("answers.net_mock_clear = {ok: false, error: 'Simulator is in use'}; clearMocks();")
        #expect(context.evaluateScript("elements.diagOut.textContent")?.toString() == "Simulator is in use")
        context.evaluateScript("answers.net_mock_clear = {ok: true}; clearMocks();")
        #expect(context.evaluateScript("elements.diagOut.textContent")?.toString() != "Simulator is in use")
    }

    /// Every element that needs control is hidden, and a click on the picture sends nothing.
    @Test func aReadOnlyLinkShowsNoActions() throws {
        for readOnly in [true, false] {
            let context = try page(devices(readOnly: readOnly))
            #expect(context.evaluateScript("document.body.classList.contains('read-only')")?.toBool() == readOnly)
            context.evaluateScript("act('button', {button: 'home'})")
            #expect(context.evaluateScript("requests.includes('/api/action button')")?.toBool() == !readOnly)
        }
        let html = GestureWebHub.consoleHTML
        #expect(html.contains(#"<body class="read-only">"#) && html.contains("body.read-only .control{display:none}"))
        // What stays visible on a read-only link asks only for reads.
        let shown = html
            .replacing(#/\n( *)<div class="(?:[^"]* )?control"[^>]*>[\s\S]*?\n\1<\/div>/#, with: "")
            .replacing(#/<button class="btn control"[^>]*>/#, with: "")
        let calls = shown.matches(of: #/\sonclick="([^"]*)"/#).map { String($0.1) }
        #expect(calls == ["runOCR()", "runPS()"])
    }
}
