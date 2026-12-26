// Real-web page shapes seen on live sites, run against BrowserKit at its CDP boundary: a post inside a same-origin
// frame (blog.naver.com #mainFrame), a fixed promo modal with an unlabelled close image (AliExpress) and a link that
// opens a new tab. The production page scripts run on a small DOM in JavaScriptCore with frames, stacking and
// scrolling; the test records what Chrome would receive. No browser is started.
import Foundation
import HubCatalog
import JavaScriptCore
import Testing
@testable import BrowserKit

/// A small DOM: elements with attributes, styles and rectangles (in their document, before scrolling), documents with a
/// viewport, `elementFromPoint` by stacking order, and frames whose `contentDocument` is another document or null.
private let miniDOM = #"""
    const window = globalThis, crypto = {getRandomValues: a => a.fill(7)}, location = {href: 'https://top.example/'};
    const innerWidth = 800, innerHeight = 600;
    let writes = 0, pressed = 0, scrolledIntoView = 0;
    const base = {visibility: 'visible', display: 'block', position: 'static', zIndex: 'auto', cursor: 'auto'};
    const getComputedStyle = el => Object.assign({}, base, el.style);
    const matchOne = (el, s) => {
      const m = /^([a-z0-9]*)((?:\[[^\]]*\])*)$/i.exec(s.trim());
      if (!m) throw new Error('unsupported selector ' + s);
      if (m[1] && el.localName !== m[1].toLowerCase()) return false;
      for (const [, k, , v] of m[2].matchAll(/\[([\w-]+)(?:=("?)([^"\]]*)\2)?\]/g)) {
        if (!(k in el.attrs) || (v !== undefined && el.attrs[k] !== v)) return false;
      }
      return true;
    };
    class El {
      constructor(tag, attrs, props, kids) {
        Object.assign(this, {localName: tag.toLowerCase(), tagName: tag.toUpperCase(), attrs, rect: [0, 0, 0, 0], style: {}, isConnected: true, children: []}, props);
        for (const kid of kids) { kid.parentElement = this; this.children.push(kid); }
      }
      get id() { return this.attrs.id || ''; }
      get href() { return this.attrs.href || ''; }
      get type() { return this.attrs.type || ''; }
      get alt() { return this.attrs.alt; }
      get innerText() { return 'text' in this ? this.text : this.children.map(c => c.innerText).filter(Boolean).join(' '); }
      get textContent() { return this.innerText; }
      getAttribute(k) { return k in this.attrs ? this.attrs[k] : null; }
      setAttribute() { writes++; }
      removeAttribute() { writes++; }
      matches(s) { return s.split(',').some(part => matchOne(this, part)); }
      closest(s) { for (let n = this; n; n = n.parentElement) if (n.matches(s)) return n; return null; }
      contains(n) { for (; n; n = n.parentElement) if (n === this) return true; return false; }
      querySelectorAll(s) {
        const out = [], walk = n => { for (const c of n.children) { if (c.matches(s)) out.push(c); walk(c); } };
        walk(this); return out;
      }
      getBoundingClientRect() {
        const [l, t, w, h] = this.rect, top = t - this.ownerDocument.defaultView.scrollY;
        return {left: l, top, width: w, height: h, right: l + w, bottom: top + h};
      }
      checkVisibility() { return true; }
      scrollIntoView() { scrolledIntoView++; }
    }
    class View {
      constructor(w, h) { Object.assign(this, {innerWidth: w, innerHeight: h, scrollY: 0, frameElement: null}); }
      getComputedStyle(el) { return getComputedStyle(el); }
      scrollBy(o) { this.scrollY += o.top || 0; }
    }
    const own = (doc, el) => { el.ownerDocument = doc; el.children.forEach(c => own(doc, c)); };
    class Doc {
      constructor(url, view, html) {
        Object.assign(this, {URL: url, defaultView: view, documentElement: html, body: html.children[0], title: 'fixture',
                             readyState: 'complete', visibilityState: 'visible'});
        html.parentElement = null; own(this, html);
      }
      querySelectorAll(s) { return this.documentElement.querySelectorAll(s); }
      elementFromPoint(x, y) {
        if (x < 0 || y < 0 || x >= this.defaultView.innerWidth || y >= this.defaultView.innerHeight) return null;
        let best = null, bestZ = -Infinity;
        const walk = (n, z) => {
          for (const c of n.children) {
            const cz = Math.max(z, Number(c.style.zIndex) || 0), r = c.getBoundingClientRect();
            if (c.isConnected && r.width && x >= r.left && x < r.right && y >= r.top && y < r.bottom && cz >= bestZ) { best = c; bestZ = cz; }
            walk(c, cz);
          }
        };
        walk(this.documentElement, 0);
        return best;
      }
    }
    const E = (tag, attrs, props, ...kids) => new El(tag, attrs || {}, props || {}, kids);
    const makeDoc = (url, w, h, text, ...kids) =>
      new Doc(url, new View(w, h), E('html', {}, {rect: [0, 0, w, 10000]}, E('body', {}, {rect: [0, 0, w, 10000], text}, ...kids)));
    const frame = (attrs, rect, inner) => {
      const f = E('iframe', attrs, {rect, contentDocument: inner || null});
      if (inner) inner.defaultView.frameElement = f;
      return f;
    };
    const add = (parent, el) => { el.parentElement = parent; parent.children.push(el); own(parent.ownerDocument, el); };
    void 0;
    """#

/// A tab whose page is `miniDOM` plus a scenario script. Runtime.evaluate runs in JavaScriptCore; Input.* is recorded.
private class FramedTab: CDPTransport {
    let appName = "fixture"
    let pid: pid_t? = nil
    var world: IsolatedWorld?
    private let js = JSContext()!
    var input: [String] = []
    var lostReply = ""
    /// The input event at which the page moves to another document.
    var nextDocumentOn = ""
    /// The input event, or the navigation, after which a person took control and gave it back. Only a release goes on.
    var handsOverOn = ""
    private var isHandedOver = false
    /// What a transport of a session says. It sees one command and names it as it can.
    private func note(_ event: String) { if event == handsOverOn { isHandedOver = true } }
    func handOver() { isHandedOver = true }
    private func admit() throws {
        guard isHandedOver else { return }
        throw BrowserError(.refused, "control changed while this click waited; nothing was sent", code: "stale_ref")
    }
    /// The tab ids `tabs()` lists, nil to fail like an engine without a tab list; tabs added when the mouse is pressed,
    /// and tabs that appear only once `tabs()` was called this many times.
    var tabIDs: [String]? = ["A"]
    var tabsOnPress: [String] = []
    var lateTab: (calls: Int, id: String)?
    private(set) var tabCalls = 0

    init(_ scenario: String) {
        page(miniDOM)
        page(scenario)
    }

    @discardableResult func page(_ script: String) -> Any? {
        let value = js.evaluateScript(script)
        if let error = js.exception { js.exception = nil; Issue.record("page script failed: \(error)") }
        return value?.toObject()
    }

    func cdp(_ method: String, _ params: [String: Any]) throws -> [String: Any] {
        if method == lostReply && params["type"] as? String != "mouseMoved" {
            var error = BrowserError(.browser, "No answer")
            error.commandDispatched = true
            throw error
        }
        if !["mouseReleased", "keyUp"].contains(params["type"] as? String) { try admit() }
        defer { note(params["type"] as? String ?? method) }
        switch method {
        case "Page.getFrameTree": return ["frameTree": ["frame": ["id": "main"]]]
        case "Page.createIsolatedWorld": return ["executionContextId": 7]
        case "Runtime.evaluate":
            let value = js.evaluateScript(params["expression"] as? String ?? "")
            if let error = js.exception {
                js.exception = nil
                return ["exceptionDetails": ["exception": ["value": error.toObject() ?? NSNull(), "description": error.toString() ?? ""]]]
            }
            return ["result": ["value": value?.toObject() ?? NSNull()]]
        case "Input.dispatchMouseEvent":
            let type = params["type"] as? String ?? ""
            input.append("\(type) \(params["x"] ?? "") \(params["y"] ?? "")")
            if type == "mouseReleased", dialogOnRelease {
                throw BrowserError(.browser, "Click sent. An alert is open.", sent: ["click"], code: "action_failed")
            }
            if type == "mousePressed" { page("pressed++; void 0"); tabIDs? += tabsOnPress }
            if type == nextDocumentOn { page("globalThis.__bhPage.id = 'next'; void 0") }
            return [:]
        case "Input.dispatchKeyEvent":
            let type = params["type"] as? String ?? ""
            input.append("\(type) \(params["key"] ?? "")")
            if type == nextDocumentOn { page("globalThis.__bhPage.id = 'next'; void 0") }
            return [:]
        case "Input.insertText": input.append("insertText \(params["text"] ?? "")"); return [:]
        default: throw BrowserError(.browser, "Unexpected CDP method \(method)")
        }
    }
    func requests() throws -> [[String: Any]] { [] }
    func tabs() throws -> String {
        tabCalls += 1
        guard var ids = tabIDs else { throw BrowserError(.unsupported, "no tab list") }
        if let late = lateTab, tabCalls >= late.calls { ids.append(late.id) }
        return "Tabs (id, * = the tab BrowserHub works on):\n" + ids.enumerated().map { "\($1)\($0 == 0 ? " *" : "") title — https://x.example/" }.joined(separator: "\n")
    }
    var noHistory = false, dialogOnRelease = false
    /// What `nav` and `quit` throw.
    var failure: (any Error)?
    func nav(_ action: String, _ argument: String) throws {
        if noHistory { throw BrowserError.noHistory(action) }
        if let failure { throw failure }
        try admit()
        note("nav")
    }
    func quit() throws {
        if let failure { throw failure }
        try admit()
    }
}

private func expectRefusal(containing texts: [String], _ operation: () throws -> Void) {
    do { try operation(); Issue.record("expected a refusal containing \(texts)") }
    catch let error as BrowserError {
        #expect(error.kind == .refused)
        for text in texts { #expect(error.message.contains(text), "\(error.message)") }
    } catch { Issue.record("unexpected error \(error)") }
}

/// The number of the element line that contains `text`.
private func number(of text: String, in elements: [String]) -> Int? {
    elements.first { $0.contains(text) }.flatMap { Int($0.prefix { $0 != " " }) }
}

/// blog.naver.com: the post is in a same-origin frame taller than the viewport; an ad is in a cross-origin frame.
private let blogScenario = #"""
    const post = makeDoc('https://blog.example/PostView?logNo=1', 800, 2000, 'Post title\nPost body of the blog',
      E('a', {href: 'https://blog.example/like'}, {rect: [10, 50, 80, 20], text: 'Like'}),
      E('button', {}, {rect: [10, 1500, 80, 20], text: 'Comment'}));
    const mainFrame = frame({id: 'mainFrame', src: 'https://blog.example/PostView?logNo=1'}, [0, 100, 800, 2000], post);
    const document = makeDoc('https://blog.example/', 800, 600, '',
      E('a', {href: 'https://blog.example/home'}, {rect: [0, 0, 100, 20], text: 'Home'}),
      mainFrame,
      frame({src: 'https://ads.example/widget'}, [400, 0, 300, 50]),
      frame({src: 'https://track.example/pixel'}, [0, 0, 0, 0]));
    void 0;
    """#

@Suite struct SameOriginFrames {
    @Test func framesAddTheirTextAndElementsAndNameTheFramesThatCannotBeRead() throws {
        let tab = FramedTab(blogScenario), engine = CDPEngine(tab)
        let page = try readPage(engine)
        #expect(page.elements == [
            "0 a \"Home\" href=https://blog.example/home",
            "1 a \"Like\" href=https://blog.example/like",
            "2 button \"Comment\" offscreen",
        ])
        #expect(page.text.contains("Cross-origin iframes: 1 (https://ads.example/widget); BrowserHub cannot read or number what is inside them.\nText:\n"))
        #expect(page.text.hasSuffix("Text:\n[frame https://blog.example/PostView?logNo=1]\nPost title\nPost body of the blog"))
        #expect(!page.text.contains("track.example"), "a frame without size is not named")
        #expect(tab.page("writes") as? Int == 0)
    }

    @Test func aRereadOfTheSameDocumentKeepsTheNumbersAndIsCompact() throws {
        let tab = FramedTab(blogScenario), engine = CDPEngine(tab)
        let first = BrowserPage(try engine.pageData(textLimit: 4000))
        let second = BrowserPage(try engine.pageData(textLimit: 4000))
        #expect(first.elements == second.elements)
        #expect(second.compact(since: first) == "Page changes (tree:\"full\" for whole page):\nText unchanged (\(first.textLength) chars).")
    }

    @Test func aFrameElementIsClickedAtItsPointInTheViewport() throws {
        let tab = FramedTab(blogScenario), engine = CDPEngine(tab)
        _ = try readPage(engine)
        #expect(try engine.click(1) == "clicked at (50, 160)")
        #expect(tab.input == ["mouseMoved 50.0 160.0", "mousePressed 50.0 160.0", "mouseReleased 50.0 160.0"])
    }

    @Test func anOffscreenFrameElementScrollsThePageAroundTheFrame() throws {
        let tab = FramedTab(blogScenario), engine = CDPEngine(tab)
        _ = try readPage(engine)
        #expect(try engine.click(2) == "clicked at (50, 300)")
        #expect(tab.page("document.defaultView.scrollY") as? Int == 1310)
        #expect(tab.page("pressed") as? Int == 1)
    }

    @Test func anElementCoveredInsideItsFrameIsRefusedWithItsOverlay() throws {
        let tab = FramedTab(blogScenario), engine = CDPEngine(tab)
        _ = try readPage(engine)
        tab.page("add(post.body, E('div', {class: 'cookie-banner consent wide'}, {rect: [0, 40, 800, 60], text: 'We use cookies', style: {position: 'fixed', zIndex: '5'}})); void 0")
        expectRefusal(containing: ["Element 1 is covered by div.cookie-banner.consent \"We use cookies\".",
                                   "Dismiss the overlay first (click its close control or press Escape)."]) { _ = try engine.click(1) }
        #expect(tab.input.isEmpty)
    }

    @Test func aFrameCoveredInThePageIsRefused() throws {
        let tab = FramedTab(blogScenario), engine = CDPEngine(tab)
        _ = try readPage(engine)
        tab.page("add(document.body, E('div', {id: 'gnb'}, {rect: [0, 140, 800, 40], text: 'Menu'})); void 0")
        expectRefusal(containing: ["Element 1 is covered by div#gnb \"Menu\"."]) { _ = try engine.click(1) }
        #expect(tab.input.isEmpty)
    }

    @Test func anElementOfARemovedFrameIsMissing() throws {
        let tab = FramedTab(blogScenario), engine = CDPEngine(tab)
        _ = try readPage(engine)
        tab.page("mainFrame.isConnected = false")
        expectRefusal(containing: ["No element 1."]) { _ = try engine.click(1) }
        #expect(tab.input.isEmpty)
    }
}

/// AliExpress: a fixed promo modal over the page with an unlabelled close image and a pointer icon.
private let modalScenario = #"""
    const document = makeDoc('https://shop.example/', 800, 600, 'Shop',
      E('input', {type: 'text', id: 'search'}, {rect: [10, 10, 200, 20]}),
      E('img', {class: 'logo', src: 'https://shop.example/logo.png'}, {rect: [700, 10, 50, 20], style: {cursor: 'pointer'}}),
      E('div', {class: 'image-poplayer-modal'}, {rect: [0, 0, 800, 600], style: {position: 'fixed', zIndex: '1000'}},
        E('div', {class: 'poplayer-content'}, {rect: [200, 100, 400, 400]},
          E('img', {class: 'pop-close-btn', src: 'https://shop.example/close.png', alt: ''}, {rect: [580, 100, 20, 20]}),
          E('img', {class: 'banner', src: 'https://shop.example/sale.jpg', alt: ''}, {rect: [200, 140, 400, 300]}),
          E('i', {class: 'iconfont next'}, {rect: [560, 460, 20, 20], style: {cursor: 'pointer'}}))));
    void 0;
    """#

@Suite struct OverlayControls {
    @Test func unlabelledCloseControlsOfAFixedModalAreListedWithAName() throws {
        let tab = FramedTab(modalScenario), engine = CDPEngine(tab)
        let page = try readPage(engine)
        #expect(page.elements == [
            "0 input[text]",
            "1 img \"close overlay (.pop-close-btn)\"",
            "2 i \"overlay control (.iconfont.next)\"",
        ])
        #expect(!page.text.contains("logo") && !page.text.contains("banner"), "pointer images outside the overlay and plain images stay out")
        #expect(!page.text.contains("Cross-origin"))
    }

    @Test func aFieldUnderTheModalIsRefusedWithTheModalsClassAndAHint() throws {
        let tab = FramedTab(modalScenario), engine = CDPEngine(tab)
        _ = try readPage(engine)
        do { _ = try engine.fill(0, "phone case"); Issue.record("expected a refusal") }
        catch let error as BrowserError {
            #expect(error.kind == .refused)
            #expect(error.message == "Element 0 is covered by div.image-poplayer-modal \"\". Dismiss the overlay first (click its close control or press Escape).")
        }
        #expect(tab.input.isEmpty)
    }

    @Test func theCloseImageIsClickedWithRealMouseEvents() throws {
        let tab = FramedTab(modalScenario), engine = CDPEngine(tab)
        let page = try readPage(engine)
        let close = try #require(number(of: "pop-close-btn", in: page.elements))
        #expect(try engine.click(close) == "clicked at (590, 110)")
        #expect(tab.page("pressed + writes") as? Int == 1)
    }

    @Test func aPageWithoutOverlaysListsOnlyItsInteractiveElements() throws {
        let tab = FramedTab(modalScenario), engine = CDPEngine(tab)
        tab.page("document.body.children.pop(); void 0")
        #expect(try readPage(engine).elements == ["0 input[text]"])
    }
}

/// A link with target=_blank and a button, for the tab a click opens.
private let linkScenario = #"""
    const document = makeDoc('https://news.example/', 800, 600, 'News',
      E('a', {href: 'https://news.example/story', target: '_blank'}, {rect: [10, 10, 100, 20], text: 'Story'}),
      E('button', {}, {rect: [10, 50, 100, 20], text: 'Share'}));
    void 0;
    """#

@Suite struct NewTabs {
    @Test func aTabTheClickOpenedIsNamed() throws {
        let tab = FramedTab(linkScenario), engine = CDPEngine(tab)
        _ = try readPage(engine)
        tab.tabsOnPress = ["B"]
        #expect(try engine.click(0) == "clicked at (60, 20) (opened tab B; use select_tab to switch)")
    }

    @Test func aLinkWaitsBrieflyForItsTab() throws {
        let tab = FramedTab(linkScenario), engine = CDPEngine(tab)
        _ = try readPage(engine)
        tab.lateTab = (calls: 4, id: "C")
        #expect(try engine.click(0) == "clicked at (60, 20) (opened tab C; use select_tab to switch)")
        #expect(tab.tabCalls == 4)
    }

    @Test func otherClicksLookOnceAndDoNotWait() throws {
        let tab = FramedTab(linkScenario), engine = CDPEngine(tab)
        _ = try readPage(engine)
        tab.lateTab = (calls: 3, id: "C")
        #expect(try engine.click(1) == "clicked at (60, 60)")
        #expect(tab.tabCalls == 2)
    }

    @Test func withoutATabListTheClickIsReportedAsBefore() throws {
        let tab = FramedTab(linkScenario), engine = CDPEngine(tab)
        _ = try readPage(engine)
        tab.tabIDs = nil
        #expect(try engine.click(0) == "clicked at (60, 20)")
        #expect(tab.tabCalls == 1)
    }

    @Test func fillLooksForNoTab() throws {
        let tab = FramedTab(linkScenario), engine = CDPEngine(tab)
        tab.page("add(document.body, E('textarea', {}, {rect: [10, 90, 100, 20]})); void 0")
        let page = try readPage(engine)
        #expect(try engine.fill(try #require(number(of: "textarea", in: page.elements)), "hi") == "filled")
        #expect(tab.tabCalls == 0)
    }
}

@Test("browser-R11 result", arguments: ["INPUT", "input", "h:input", "H:INPUT"])
func pageProtectsPasswordsAndWholeCharacters(tag: String) throws {
    let tab = FramedTab("""
        const performance = {timeOrigin: 1};
        const secret = E('input', {type:'password'}, {tagName:'\(tag)', rect:[5,5,20,20], value:'never-print'});
        const document = makeDoc('https://example.org/', 800, 600, '🎈👩‍💻', secret,
          E('a', {href:'x'.repeat(119)+'🎈'}, {rect:[5,40,20,20], text:'y'.repeat(79)+'🎈'}),
          E('input', {type:'text'}, {rect:[5,80,20,20], value:'z'.repeat(79)+'é'}));
        void 0;
        """)
    let engine = CDPEngine(tab)
    let page = BrowserPage(try engine.pageData(textLimit: 7))
    #expect(page.textSection == "Text:\n🎈👩‍💻")
    #expect(!page.fullPage.contains("never-print"))
    #expect(page.elements.first?.contains("value=(hidden)") == true)
    for (letter, count) in [("x", 119), ("y", 79), ("z", 79)] {
        #expect(page.fullPage.contains(String(repeating: letter, count: count) + "…"))
    }
    tab.page("secret.value = 'changed-password'; secret.attrs['aria-label'] = 'Login'; void 0;")
    let next = BrowserPage(try engine.pageData(textLimit: 5))
    #expect(next.textSection.contains("first 2 of 7 UTF-16 units"))
    #expect(next.textSection.hasSuffix("🎈…"))
    #expect(!next.compact(since: page).contains("changed-password"))
    tab.page("delete secret.attrs['aria-label']; void 0;")
    let apple = try #require(tab.page(applePageScript(textLimit: 1)) as? String)
    #expect(!apple.contains("changed-password"))
    #expect(!apple.contains("�"))
}

final class FixedRoute: HostedEngine {
    let page: BrowserEngine
    init(_ page: BrowserEngine) { self.page = page }
    func resource(_ args: [String: Any]) -> String { "test" }
    func engine(action: String, args: [String: Any]) -> BrowserEngine { page }
    func finished(action: String, args: [String: Any]) {}
    func label(_ args: [String: Any]) -> String? { nil }
    func quitText(_ args: [String: Any]) -> String { "" }
    func generation(_ args: [String: Any]) -> String? { "1" }
    func pageRef(_ args: [String: Any], generation: String?, document: String) -> String? { "g1/" + document }
    func checkRef(_ ref: String, generation: String?, document: String?, args: [String: Any]) throws {
        if let document, ref != "g1/" + document { throw BrowserError(.refused, "stale", code: "stale_ref") }
    }
}

func checkNumberedMenu(engine: BrowserEngine, name: String, change: (String) -> Void, selection: () -> Int?) throws {
    let home = BrowserHome(folder: URL(fileURLWithPath: "/nonexistent"))
    let route = ["chromium", "webkit"].contains(name) ? backendEngineName(name) : name
    let tool = BrowserTool(home: home, hosted: [route: FixedRoute(engine)], list: .new)
    var args: [String: Any] = ["engine": name, "action": "page"]
    if name == "apple_events" { args["browser"] = "test.invalid.Fixture" }
    let page = try tool.call(args).text
    let ref = try #require(page.components(separatedBy: "\nref: ").dropFirst().first)
    args["action"] = "fill"
    args["element"] = 0
    args["option"] = "Blue"
    _ = try tool.call(args)
    #expect(selection() == 1)
    args["ref"] = ref
    args["option"] = "absent"
    let missing = #expect(throws: BrowserError.self) { try tool.call(args) }
    #expect(missing?.message.contains("Blue") == true && missing?.message.contains("Red") == true)
    #expect(selection() == 1)
    args["option"] = "r"
    _ = try tool.call(args)
    #expect(selection() == 0)
    #expect(missing?.sent.isEmpty == true)
    change("""
        menu.options[1].matches = () => true;
        for (let n = 1; n <= 103; n++) menu.options.push({value:'x'.repeat(79)+'🎈', label:'long'+n, matches:()=>false});
        menu.dispatchEvent = () => { menu.selectedIndex = 1; };
        void 0
        """)
    args["option"] = "Blue"
    let disabled = #expect(throws: BrowserError.self) { try tool.call(args) }
    #expect(disabled?.sent.isEmpty == true)
    let reason = try #require(disabled?.message)
    #expect(reason.contains("disabled") && !reason.contains("Blue") && reason.contains("4 more"))
    #expect(reason.contains("x…") && !reason.contains("long100") && selection() == 0)
    args["option"] = "r"
    #expect(try tool.call(args).text.contains(optionChanged))
    #expect(selection() == 1)
    change("menu.selectedIndex = 0")
    change(name == "apple_events" ? "performance.timeOrigin++" : "globalThis.__bhPage.id = 'different'")
    args["option"] = "Blue"
    for action in ["fill", "click"] {
        args["action"] = action
        if action == "click" { args["option"] = nil }
        for supplied in [true, false] {
            args["ref"] = supplied ? ref : nil
            let error = #expect(throws: BrowserError.self) { try tool.call(args) }
            #expect(error?.code == "stale_ref")
        }
    }
    #expect(selection() == 0)
}

let fakeMenu = """
    menu.options = [{value:'r',label:'Red',index:0,matches:()=>false},{value:'b',label:'Blue',index:1,matches:()=>false}];
    menu.selectedIndex = 0;
    menu.getClientRects = () => [1];
    menu.matches = s => s === 'textarea,select' || s.startsWith('a[href]');
    menu.dispatchEvent = e => true;
    menu.ownerDocument.defaultView.Event = class { constructor(name) { this.type = name; } };
    void 0;
    """

@Test(arguments: ["chromium", "webkit", "devtools", "extension"])
func menuChoicesAndDocumentChecks(name: String) throws {
    let tab = FramedTab("""
        const menu = E('select', {}, {rect:[10,10,30,30], selectedOptions:[]});
        const document = makeDoc('https://example.test/', 800, 600, 'Text', menu);
        \(fakeMenu)
        """)
    try checkNumberedMenu(engine: CDPEngine(tab), name: name, change: { _ = tab.page($0) },
                          selection: { tab.page("menu.selectedIndex") as? Int })
    #expect(tab.input.isEmpty)
}

@Test("browser-silent-webkit-key error result, browser-R8 result") func hiddenKeysAndUnverifiedNavigation() throws {
    let tab = FramedTab(blogScenario)
    tab.page("document.visibilityState = 'hidden'; void 0;")
    let engine = CDPEngine(tab)
    let home = BrowserHome(folder: URL(fileURLWithPath: "/nonexistent"))
    let old = BrowserTool(home: home)
    let current = BrowserTool(home: home, list: .new)
    #expect(throws: BrowserError.self) { try current.press("a", on: engine) }
    #expect(tab.input.isEmpty)
    #expect(try old.press("a", on: engine).contains("not checked"))
    #expect(tab.input.count == 2)
    let timedOut: (BrowserEngine) throws -> String = { _ in throw BrowserError(.timeout, "elapsed") }
    let failure = #expect(throws: BrowserError.self) { try old.navigate(engine, "reload", "", readiness: timedOut) }
    #expect(failure?.sent == ["reload"])
    #expect(failure?.message.contains("Navigation sent") == true)
    let result = try current.navigate(engine, "reload", "", readiness: timedOut)
    #expect(result.effect == "sent" && result.text.contains("timed out"))
    let unchecked = try current.navigate(engine, "open", "about:blank") { _ in "done; cannot check" }
    #expect(unchecked.effect == "sent" && unchecked.text.contains("not checked"))
}

@Test("browser-silent-back result") func truthfulEffectForHistoryAndInput() throws {
    let tab = FramedTab(blogScenario)
    tab.noHistory = true
    let tool = BrowserTool(home: BrowserHome(folder: URL(fileURLWithPath: "/nonexistent")),
                           hosted: ["devtools": FixedRoute(CDPEngine(tab))], list: .new)
    let id = SessionIdentity(agent: "test", session: "history", project: "", pid: 1, processStart: nil)
    let caller = BrowserSession(identity: id, tool: tool, coordination: QueueCoordination())
    for action in ["back", "forward"] {
        let result = caller.call(["action": action, "engine": "devtools"])
        #expect(result.dict("structuredContent")?.str("effect") == "none")
        #expect(result.dicts("content")?.first?.str("text")?.contains("nothing changed") == true)
    }
    let key = caller.call(["action": "key", "engine": "devtools", "key": "a"])
    #expect(key.dict("structuredContent")?.str("effect") == "sent")
    let read = caller.call(["action": "page", "engine": "devtools"])
    let info = try #require(read.dict("structuredContent"))
    #expect(info["effect"] == nil)
    tab.page("document.readyState = 'complete'; void 0")
    let ready = caller.call(["action": "wait", "engine": "devtools"])
    #expect(ready.dict("structuredContent")?.str("effect") == "verified")
}

@Test("browser-R9 result") func clickBlockedByAnAlertStillReportsDispatch() {
    for current in [true, false] {
        let tab = FramedTab(linkScenario)
        tab.dialogOnRelease = true
        let tool = BrowserTool(home: BrowserHome(folder: URL(fileURLWithPath: "/nonexistent")),
                               hosted: ["backend:chromium": FixedRoute(CDPEngine(tab))], list: current ? .new : .browserHub)
        let id = SessionIdentity(agent: "test", session: "alert", project: "", pid: 1, processStart: nil)
        let session = BrowserSession(identity: id, tool: tool, coordination: QueueCoordination())
        let selector = current ? "engine" : "backend"
        _ = session.call([selector: "chromium", "action": "page"])
        let reply = session.call([selector: "chromium", "action": "click", "element": 1])
        #expect(reply.dict("structuredContent")?.str("effect") == (current ? "sent" : "partial"))
        #expect(reply.dicts("content")?.first?.str("text")?.contains("alert") == true)
        #expect(tab.input.filter { $0.hasPrefix("mouseReleased") }.count == 1)
    }
}

/// The answer of `call`. With `after`, the caller reads the page first, and `after` runs before the call.
private func outcome(_ tab: FramedTab, _ call: [String: Any], on list: ToolList = .new,
                     after: (() -> Void)? = nil) -> (info: [String: Any], text: String) {
    let tool = BrowserTool(home: BrowserHome(folder: URL(fileURLWithPath: "/nonexistent")),
                           hosted: ["devtools": FixedRoute(CDPEngine(tab))], list: list)
    let id = SessionIdentity(agent: "test", session: "outcome", project: "", pid: 1, processStart: nil)
    let session = BrowserSession(identity: id, tool: tool, coordination: QueueCoordination())
    if let after {
        _ = session.call(["engine": "devtools", "action": "page"])
        after()
    }
    let reply = session.call(call.merging(["engine": "devtools"]) { $1 })
    return (reply.dict("structuredContent") ?? [:], reply.dicts("content")?.first?.str("text") ?? "")
}

private struct Unnamed: Error {}

@Test("browser-R19 result", arguments: [["action": "open", "url": "https://x.example/"], ["action": "navigate", "url": "https://x.example/"],
                  ["action": "reload"], ["action": "back"], ["action": "select_tab", "tab": "A"],
                  ["action": "close_tab", "tab": "A"], ["action": "quit"]])
func aLostAnswerIsUncertainAndNeverRefused(call: [String: String]) {
    var lost = BrowserError(.browser, "No answer.")
    lost.commandDispatched = true
    for failure: any Error in [lost, Unnamed()] {
        let tab = FramedTab(linkScenario)
        tab.failure = failure
        let result = outcome(tab, call)
        #expect(result.info.str("effect") == "sent" && result.info.str("code") == "effect_unknown", "\(call) \(result)")
        #expect(result.info["sent"] as? [String] == [call["action"] ?? ""])
        #expect(result.text.contains("The effect is uncertain."))
    }
    let tab = FramedTab(linkScenario)
    tab.failure = BrowserError(.missingTab, "No such tab.")
    #expect(outcome(tab, call).info.str("effect") == "refused")
}

@Test func anOldNameKeepsItsAnswerWithoutAReply() {
    var lost = BrowserError(.browser, "No answer.")
    lost.commandDispatched = true
    let tab = FramedTab(linkScenario)
    tab.failure = lost
    let result = outcome(tab, ["action": "close_tab", "tab": "A"], on: .browserHub)
    #expect(result.info.str("effect") == "refused" && result.info["code"] == nil && result.text == "No answer.")
}

@Test func aReadHasNoEffectAlsoWhenItFails() {
    for action in browserReadActions.sorted() where action != "wait" {
        let call: [String: Any] = action == "response_body" ? ["action": action, "request_id": "1"] : ["action": action]
        let tab = FramedTab(linkScenario)
        #expect(outcome(tab, call).info["effect"] == nil, "\(action)")
        tab.lostReply = "Runtime.evaluate"
        tab.tabIDs = nil
        let failed = outcome(tab, call).info
        #expect(failed["effect"] == nil && failed["sent"] == nil, "\(action)")
    }
    #expect(outcome(FramedTab(linkScenario), ["action": "page", "sesion": "x"]).info["effect"] == nil)
    #expect(outcome(FramedTab(linkScenario), ["action": "click"]).info.str("effect") == "refused")
}

@Test("browser-R19 result: steps") func aWriteThatStoppedBetweenItsStepsIsPartial() {
    // The page takes the pointer, the click and cmd+a, and then it is another document.
    let tab = FramedTab(linkScenario)
    tab.page("add(document.body, E('textarea', {}, {rect: [10, 90, 100, 20]})); void 0")
    let steps = ["moved the pointer to element 2", "clicked element 2", "pressed cmd+a"]
    let filled = outcome(tab, ["action": "fill", "element": 2, "text": "secret"], after: { tab.nextDocumentOn = "keyUp" })
    #expect(filled.info.str("effect") == "partial" && filled.info["sent"] as? [String] == steps, "\(filled)")
    let stopped = BrowserError(.refused, "The document changed.", sent: ["clicked element 1"])
    let info = errorInfo(stopped, action: "fill", writes: true)
    #expect(info.str("effect") == "partial" && info["sent"] as? [String] == ["clicked element 1"])
}

@Test func lostInputRepliesAndScriptFailures() throws {
    let tab = FramedTab(linkScenario)
    let engine = CDPEngine(tab)
    _ = try readPage(engine)
    tab.lostReply = "Input.dispatchMouseEvent"
    let click = #expect(throws: BrowserError.self) { try engine.click(1) }
    #expect(click?.sent == ["click"] && click?.message.contains("dialog") == true)
    tab.lostReply = "Input.dispatchKeyEvent"
    let key = #expect(throws: BrowserError.self) { try engine.press("Enter") }
    #expect(key?.sent == ["key"])
    let script = #expect(throws: BrowserError.self) { try engine.runJS("pressed++; throw new Error('failed')") }
    #expect(script?.sent == ["js"] && script?.message.contains("JavaScript ran") == true)
    #expect(tab.page("pressed") as? Int == 1)
    let read = #expect(throws: BrowserError.self) { try engine.evaluate("throw new Error('failed')") }
    #expect(read?.sent.isEmpty == true)
}

@Test func menuHandlerInterruptedAfterSelection() throws {
    let tab = FramedTab("""
        const menu = E('select', {}, {rect:[10,10,30,30], selectedOptions:[]});
        const document = makeDoc('https://example.test/', 800, 600, 'Text', menu);
        \(fakeMenu)
        menu.dispatchEvent = e => { if (e.type === 'change') throw new Error('dialog'); };
        void 0;
        """)
    let engine = CDPEngine(tab)
    _ = try readPage(engine)
    let failure = #expect(throws: BrowserError.self) { try engine.choose(0, "Blue") }
    #expect(failure?.sent == ["fill"] && failure?.message.contains("selection may have changed") == true)
    #expect(tab.page("menu.selectedIndex") as? Int == 1)
}

private final class FeedbackTab: FramedTab, BrowserWindowFeedback {
    var dialog: String?
    var noWindow: String?
    func hidden() -> String? { noWindow }
    func settleInput() { dialog = "Dialog after input" }
    func takeDialogs() -> [String] {
        defer { dialog = nil }
        return dialog.map { [$0] } ?? []
    }
}

@Test("browser-silent-webkit-dialog result") func inputDrainsItsOwnDialog() throws {
    let tab = FeedbackTab(linkScenario)
    tab.page("add(document.body, E('textarea', {}, {rect: [10, 90, 100, 20]})); void 0")
    let tool = BrowserTool(home: BrowserHome(folder: URL(fileURLWithPath: "/nonexistent")),
                           hosted: ["backend:webkit": FixedRoute(CDPEngine(tab))], list: .new)
    for input: [String: Any] in [["action": "key", "key": "a"], ["action": "click", "element": 1],
                                ["action": "fill", "element": 2, "text": "abc"]] {
        let page = try tool.call(["engine": "webkit", "action": "page"])
        #expect(!page.text.contains("Dialog after input"))
        let result = try tool.call(input.merging(["engine": "webkit"]) { $1 })
        #expect(result.text.contains("Dialog after input"))
        #expect(tab.takeDialogs().isEmpty)
    }
}

/// What `input` answers in a webkit session whose window or page is not shown.
private func unseenInput(_ list: ToolList, reason: String?, isPageHidden: Bool) throws -> (answers: [String], sent: [String]) {
    let tab = FeedbackTab(linkScenario)
    tab.page("add(document.body, E('textarea', {}, {rect: [10, 90, 100, 20]})); void 0")
    tab.noWindow = reason
    let tool = BrowserTool(home: BrowserHome(folder: URL(fileURLWithPath: "/nonexistent")),
                           hosted: ["backend:webkit": FixedRoute(CDPEngine(tab))], list: list)
    let route: [String: Any] = list.isOld ? ["backend": "webkit"] : ["engine": "webkit"]
    _ = try tool.call(["action": "page"].merging(route) { $1 })
    if isPageHidden { tab.page("document.visibilityState = 'hidden'; void 0") }
    let inputs: [[String: Any]] = [["action": "click", "element": 1], ["action": "fill", "element": 2, "text": "abc"],
                                   ["action": "fill", "element": 2, "option": "Blue"], ["action": "key", "key": "a"]]
    let answers = inputs.filter { !list.isOld || $0["option"] == nil }.map { input in
        do { return try tool.call(input.merging(route) { $1 }).text }
        catch { return (error as? BrowserError)?.message ?? "\(error)" }
    }
    return (answers, tab.input)
}

/// The transport knows why its page has no window, also while the page does not know it yet.
@Test func inputWithoutAWindowSaysWhatHelps() throws {
    for isPageHidden in [true, false] {
        let result = try unseenInput(.new, reason: "Open another session.", isPageHidden: isPageHidden)
        for answer in result.answers { #expect(answer.contains("Open another session."), "\(answer)") }
        #expect(result.sent.isEmpty)
    }
}

/// A covered window is shown for the transport, but not for its page. No tab of the session helps.
@Test func aCoveredWebKitWindowTakesNoInput() throws {
    let result = try unseenInput(.new, reason: nil, isPageHidden: true)
    for answer in result.answers { #expect(answer.contains(UnseenPage.webKit) && !answer.contains("select_tab"), "\(answer)") }
    #expect(result.sent.isEmpty)
}

/// The old list keeps the words and the effects of 2.3.1. The old mac-cu list has its own browser code.
@Test func theOldListKeepsItsWordsForAnUnseenPage() throws {
    let click = "The tab is not shown, so it takes no mouse events. Select it with select_tab and show its window."
    let result = try unseenInput(.browserHub, reason: "Open another session.", isPageHidden: true)
    #expect(result.answers[0].contains(click) && result.answers[1].contains(click))
    #expect(result.answers[2].contains("Sent to a page that is not shown; not checked."))
    let covered = try unseenInput(.browserHub, reason: nil, isPageHidden: true)
    #expect(covered.answers[0].contains(click) && covered.answers[2].contains("pressed a"))
    #expect(!covered.answers.joined().contains("WebKit session"))
}

/// The page moves to another document in the middle of a call. What follows is not sent there.
@Test("browser-R7 error: during a call", arguments: [
    ("click", "mouseMoved", ["mouseMoved"]),
    ("fill", "mouseReleased", ["mouseMoved", "mousePressed", "mouseReleased"]),
    ("fill", "keyUp", ["mouseMoved", "mousePressed", "mouseReleased", "rawKeyDown", "keyUp"])
])
func inputStopsWhenTheDocumentChanges(action: String, event: String, sent: [String]) throws {
    for (engine, route) in [("chromium", "backend:chromium"), ("webkit", "backend:webkit"), ("extension", "extension"), ("devtools", "devtools")] {
        let tab = FramedTab(linkScenario)
        tab.page("add(document.body, E('textarea', {}, {rect: [10, 90, 100, 20]})); void 0")
        let tool = BrowserTool(home: BrowserHome(folder: URL(fileURLWithPath: "/nonexistent")),
                               hosted: [route: FixedRoute(CDPEngine(tab))], list: .new)
        _ = try tool.call(["engine": engine, "action": "page"])
        tab.nextDocumentOn = event
        var call: [String: Any] = ["engine": engine, "action": action, "element": 2]
        if action == "fill" { call["text"] = "secret" }
        let failure = #expect(throws: BrowserError.self) { try tool.call(call) }
        #expect(failure?.code == "stale_ref", "\(engine): \(failure?.message ?? "")")
        #expect(tab.input.map { String($0.prefix { $0 != " " }) } == sent)
        // The page saw the pointer, the click or the shortcut already.
        let steps = ["moved the pointer to element 2", "clicked element 2", "pressed cmd+a"]
        #expect(failure?.sent == Array(steps.prefix(event == "mouseMoved" ? 1 : event == "mouseReleased" ? 2 : 3)))
        #expect(failure.map { errorInfo($0, action: action, writes: true).str("effect") } == "partial")
    }
}

/// A person takes the session and gives it back in the middle of a write. The text says what the effect says, and it
/// names the action of the caller.
@Test(arguments: [
    ("click", "Input.insertText", "none"), ("click", "mouseMoved", "partial"), ("fill", "mouseReleased", "partial"),
    ("fill", "keyUp", "partial"), ("navigate", "nav", "sent"), ("select_tab", "before", "refused"),
    ("quit", "before", "refused"), ("click", "before", "refused")
])
func theTextOfAHandoffAgreesWithTheEffect(action: String, event: String, effect: String) throws {
    for list in [ToolList.new, .browserHub] {
        let tab = FramedTab(linkScenario)
        tab.page("document.readyState = 'complete'; add(document.body, E('textarea', {}, {rect: [10, 90, 100, 20]})); void 0")
        let tool = BrowserTool(home: BrowserHome(folder: URL(fileURLWithPath: "/nonexistent")),
                               hosted: ["backend:webkit": FixedRoute(CDPEngine(tab))], list: list)
        let id = SessionIdentity(agent: "test", session: "handoff", project: "", pid: 1, processStart: nil)
        let session = BrowserSession(identity: id, tool: tool, coordination: QueueCoordination())
        let key = list.isOld ? "backend" : "engine"
        _ = session.call([key: "webkit", "action": "page"])
        tab.handsOverOn = event
        if event == "before" { tab.handOver() }
        var call: [String: Any] = [key: "webkit", "action": action]
        if ["click", "fill"].contains(action) { call["element"] = 2 }
        if action == "fill" { call["text"] = "secret" }
        if action == "navigate" { call["url"] = "https://x.example/" }
        if action == "select_tab" { call["tab"] = "A" }
        let reply = session.call(call), info = reply.dict("structuredContent") ?? [:]
        let text = reply.dicts("content")?.first?.str("text") ?? ""
        if effect == "none" {
            #expect(info["code"] == nil, "no handoff: \(text)")
            continue
        }
        #expect(info.str("code") == "stale_ref", "\(action): \(text)")
        guard !list.isOld else {
            #expect(text.contains("control changed while this click waited; nothing was sent"), "the old text stays")
            continue
        }
        #expect(info.str("effect") == effect, "\(text)")
        #expect(text.contains("Nothing was sent") == (effect == "refused"), "\(text)")
        #expect(text.contains("this \(action)") && (action == "click" || !text.contains("this click")), "\(text)")
        #expect(!text.contains("nothing was sent"))
    }
}

/// A page read of a session whose control changes hands. The leases are answered in this order.
private final class LeasedRoute: HostedEngine {
    let page: BrowserEngine
    var leases: [SessionLease]
    init(_ page: BrowserEngine, _ leases: [SessionLease]) { (self.page, self.leases) = (page, leases) }
    func resource(_ args: [String: Any]) -> String { "test" }
    func engine(action: String, args: [String: Any]) -> BrowserEngine { page }
    func finished(action: String, args: [String: Any]) {}
    func label(_ args: [String: Any]) -> String? { nil }
    func quitText(_ args: [String: Any]) -> String { "" }
    func lease(_ args: [String: Any]) -> SessionLease? { leases.count > 1 ? leases.removeFirst() : leases[0] }
    func generation(_ args: [String: Any]) -> String? { "9" }
    func pageRef(_ args: [String: Any], generation: String?, document: String) -> String? { "g\(generation ?? "")/" + document }
}

@Test("browser-R20 result", arguments: ["page", "js", "wait", "network", "tabs"])
func aReadUnderAPersonShowsNoContent(action: String) {
    func call(_ leases: [SessionLease], list: ToolList) -> (info: [String: Any], text: String) {
        let route = LeasedRoute(CDPEngine(FramedTab(blogScenario)), leases)
        let tool = BrowserTool(home: BrowserHome(folder: URL(fileURLWithPath: "/nonexistent")),
                               hosted: ["backend:chromium": route], list: list)
        let id = SessionIdentity(agent: "test", session: "lease", project: "", pid: 1, processStart: nil)
        let session = BrowserSession(identity: id, tool: tool, coordination: QueueCoordination())
        let reply = session.call([list.isOld ? "backend" : "engine": "chromium", "action": action, "code": "'Post body'"]
            .filter { $0.key != "code" || action == "js" })
        return (reply.dict("structuredContent") ?? [:], reply.dicts("content")?.first?.str("text") ?? "")
    }
    let agent = SessionLease(human: false, generation: "1")
    for list in [ToolList.new, .browserHub] {
        // A person took the session during the read, or took it and gave it back.
        for after in [SessionLease(human: true, generation: "2"), SessionLease(human: false, generation: "3")] {
            let answer = call([agent, after], list: list)
            guard action != "tabs" else { continue }
            #expect(answer.info.str("code") == "human_required", "\(action)")
            #expect(!answer.text.contains("Post"))
        }
        let steady = call([agent], list: list)
        #expect(steady.info["code"] == nil, "\(steady)")
        if action == "page" { #expect(steady.text.contains("ref: g1/"), "the generation from before the read") }
    }
}

@Test func aMalformedStatusReadHasNoEffect() {
    let tab = FramedTab(linkScenario)
    for call: [String: Any] in [["action": "control"], ["action": "control", "op": "status", "force": "x"]] {
        let result = outcome(tab, call)
        #expect(!result.text.isEmpty && result.info["effect"] == nil, "\(result)")
    }
    #expect(outcome(tab, ["action": "control", "op": "take"]).info.str("effect") == "refused")
}

/// A selected tab stays selected, whether the answer was lost or its page is refused.
@Test func aStepThatWentOutIsNeverRefused() {
    let tab = FramedTab(linkScenario)
    tab.failure = BrowserError(.timeout, "Browser did not answer in 5 seconds.", sent: ["select_tab"])
    let lost = outcome(tab, ["action": "select_tab", "tab": "A"])
    #expect(lost.info.str("effect") == "sent" && lost.info.str("code") == "effect_unknown", "\(lost)")
    tab.failure = BrowserError(.refused, "The page is not allowed.", sent: ["select_tab"], code: "policy_blocked")
    let refused = outcome(tab, ["action": "select_tab", "tab": "A"])
    #expect(refused.info.str("effect") == "sent" && refused.info.str("code") == "policy_blocked", "\(refused)")
}
