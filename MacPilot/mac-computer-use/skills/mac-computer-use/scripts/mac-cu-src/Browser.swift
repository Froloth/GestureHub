#if canImport(HubCore)
import HubCore
#endif
#if canImport(HubInput)
import HubInput
#endif
#if canImport(HubIPC)
import HubIPC
#endif
// Browser tool: apple_events (user's browser), devtools (separate Chrome via CDP),
// extension (user's Chrome via native messaging + CDP), and shared Unix socket helpers.
import AppKit

private var extensionSockets: URL { macConfiguration.sockets }
var extensionFolder: URL { macConfiguration.chromeExtension }

/// The separate Chrome of the devtools engine, as a test puts it in place.
protocol FakeDebugger: AnyObject {
    var pid: pid_t? { get }
    /// The whole reply of Chrome, with `result` or `error`. `event` takes what Chrome sends on its own.
    func answer(_ method: String, _ params: [String: Any], event: ([String: Any]) -> Void) throws -> [String: Any]
}

/// The connections of the three engines to the browsers, in one place that a test can replace. The app never sets it.
/// Ambient for the thread of the call, as `MacDesktop`.
struct BrowserHost: @unchecked Sendable {
    typealias Failure = (message: String, number: Int)
    @TaskLocal static var current = BrowserHost()

    /// Bundle ID and source. Nil: `NSAppleScript`.
    var script: ((String, String) -> (text: String, failure: Failure?))?
    /// The sockets of the hosts that run, and one message to a host with its reply. Nil: the real sockets.
    var sockets: (() -> [URL])?
    var exchange: ((_ socket: URL, _ method: String, _ params: [String: Any], _ seconds: Int) -> [String: Any])?
    /// Nil: a real Chrome.
    var debugger: FakeDebugger?
    fileprivate let ownChrome = OwnChrome()
    var app: (pid_t) -> NSRunningApplication? = { NSRunningApplication(processIdentifier: $0) }
    var running: (String) -> NSRunningApplication? = {
        NSRunningApplication.runningApplications(withBundleIdentifier: $0).first
    }
    var now: () -> Double = { ProcessInfo.processInfo.systemUptime }
    var rest: (UInt32) -> Void = { usleep($0) }
}

private final class OwnChrome {
    var connection: DevTools?
}

class BrowserEngine {
    let appName: String
    var pid: pid_t? { nil }
    fileprivate var context: MacCall?
    init(appName: String, call: MacCall) {
        self.appName = appName
        context = call
    }
    @discardableResult final func checkActive() throws -> MacCall {
        guard let context else { throw ToolError("Desktop input cancelled.") }
        try context.checkActive()
        return context
    }
    /// Counts what the browser was told to do, for the word of a later error. Not counted: what it refused before it
    /// did anything, and an answer that says so.
    final func changing<T>(unless refused: (T) -> Bool = { _ in false }, _ body: () throws -> T) throws -> T {
        do {
            let value = try body()
            if !refused(value) { context?.willChange() }
            return value
        } catch let error as ToolError {
            if error.target == .reached { context?.willChange() }
            throw error
        }
    }
    func evaluate(_ expression: String) throws -> Any? { fatalError() }
    /// The ID, as in `tabs`, of the tab that a call works on now.
    func currentTab() throws -> String? { nil }
    /// Whether the last answer of `currentTab` is about another window than the one before.
    var isInAnotherWindow: Bool { false }
    /// The tab that `open` made. The other engines have a tab of their own, and it is that one.
    func openedTab() throws -> String? { try currentTab() }
    func screenshot(call: MacCall) throws -> String? { nil }
    func tabs() throws -> String { fatalError() }
    func nav(_ action: String, _ arg: String) throws { fatalError() }
    func network(filter: String?, limit: Int) throws -> String { fatalError() }
    func console(limit: Int) throws -> String { fatalError() }
    func cookies() throws -> String { fatalError() }
    private func inPage(_ script: String, done: String) throws -> String {
        let result = json(try changing(unless: { json($0) != done }) { try evaluate(script) })
        guard result == done else { throw pageRefusal(result) }
        return result
    }
    func click(_ index: Int) throws -> String {
        try inPage(elementScript(index, "el.focus(); el.click(); return 'clicked';"), done: "clicked")
    }
    func fill(_ index: Int, _ text: String) throws -> String { try inPage(fillScript(index, text), done: "filled") }
    func press(_ combination: String) throws -> String { throw ToolError(OtherEngine.key) }
    func responseBody(_ requestID: String) throws -> String { throw ToolError(OtherEngine.responseBody) }
    func quit() throws { throw ToolError(OtherEngine.quit) }
}

/// Why an engine cannot do an action, and what the caller can do.
enum OtherEngine {
    static let key = "key needs engine extension or devtools. With apple_events, use act press_key on the browser window."
    static let responseBody = "response_body needs \"engine\": \"extension\" (the user's Chrome) or \"devtools\" (a separate Chrome that mac-cu starts)."
    static let quit = "quit is for the devtools engine. mac-cu does not close the user's browser."
}

/// Chrome answers a command with an error. These say that the page went away or the tab was closed while it ran.
private func chromeError(_ method: String, _ text: String) -> ToolError {
    let gone = ["navigated or closed", "context was destroyed", "Promise was collected", "Detached while handling"]
    return ToolError("\(method): \(text)", target: gone.contains(where: text.contains) ? .reached : .unknown)
}

/// What the scripts of `click` and `fill` say when they do nothing.
private func pageRefusal(_ text: String) -> ToolError {
    ToolError(text, target: text.hasPrefix("No element ") ? .missing : .unknown)
}

private func listing(_ header: String, _ lines: [String]) -> String { header + "\n" + (lines.isEmpty ? "none" : lines.joined(separator: "\n")) }
private func tabList(_ tabs: [[String: Any]], current: ([String: Any]) -> Bool, empty: String? = "No open tabs.") -> String {
    let lines = tabs.map { "\($0["id"] ?? "")\(current($0) ? " *" : "") \($0["title"] ?? "") — \($0["url"] ?? "")" }
    return lines.isEmpty && empty != nil ? empty! : "Tabs (id, * = the tab mac-cu works on):\n" + lines.joined(separator: "\n")
}
private func writeJSONLine(_ fd: Int32, _ obj: [String: Any]) -> Bool { encodeJSON(obj).map { writeAll(fd, $0 + Data([0x0a])) } ?? false }

// MARK: - CDP base

private let cdpKeys: [String: (String, Int)] = [
    "enter": ("Enter", 13), "return": ("Enter", 13), "tab": ("Tab", 9), "escape": ("Escape", 27), "esc": ("Escape", 27),
    "backspace": ("Backspace", 8), "delete": ("Delete", 46), "space": ("Space", 32), "up": ("ArrowUp", 38), "down": ("ArrowDown", 40),
    "left": ("ArrowLeft", 37), "right": ("ArrowRight", 39), "pageup": ("PageUp", 33), "pagedown": ("PageDown", 34), "home": ("Home", 36), "end": ("End", 35),
]

/// The event for a key such as `cmd+a`. It needs no browser, so a call with a wrong key starts none.
func browserKeyEvent(_ combination: String) throws -> [String: Any] {
    var parts = combination.components(separatedBy: "+")
    if combination == "+" || combination.hasSuffix("++") { parts = parts.dropLast(2) + ["+"] }
    let name = parts.removeLast(), lower = name.lowercased().replacingOccurrences(of: "arrow", with: "")
    let modBits = ["alt": 1, "option": 1, "ctrl": 2, "control": 2, "cmd": 4, "command": 4, "meta": 4, "shift": 8]
    var mods = 0
    for m in parts where !m.isEmpty {
        guard let b = modBits[m.lowercased()] else { throw ToolError("Unknown modifier \"\(m)\" in \"\(combination)\". Use cmd, ctrl, alt or shift.", reason: .invalidCall) }
        mods |= b
    }
    var ev: [String: Any] = ["modifiers": mods]
    if let (code, kc) = cdpKeys[lower] {
        ev.merge(["key": code == "Space" ? " " : code, "code": code, "windowsVirtualKeyCode": kc]) { $1 }
        if let t = code == "Enter" ? "\r" : code == "Space" ? " " : nil { ev["text"] = t }
    } else if name.count == 1 {
        let key = mods & 8 != 0 ? name.uppercased() : name, up = name.uppercased()
        ev.merge(["key": key, "windowsVirtualKeyCode": Int(up.unicodeScalars.first!.value)]) { $1 }
        if let ch = up.first, ch.isLetter, ch.isASCII { ev["code"] = "Key\(up)" }
        if let ch = name.first, ch.isNumber, ch.isASCII { ev["code"] = "Digit\(name)" }
        if mods & 6 == 0 { ev["text"] = key }
    } else {
        throw ToolError("Unknown key \"\(name)\". Use Enter, Tab, Escape, Backspace, Delete, Space, ArrowUp/Down/Left/Right, PageUp, PageDown, Home, End, or one character.", reason: .invalidCall)
    }
    if mods & 4 != 0, let cmd = ["a": "selectAll", "c": "copy", "x": "cut", "v": "paste", "z": "undo"][lower] { ev["commands"] = [cmd] }
    ev["type"] = ev["text"] == nil ? "rawKeyDown" : "keyDown"
    return ev
}

// Travels with one pair only. After the transport hands off the press, even a lost
// reply or a cancellation must leave one attempt to release it.
final class CDPPress {
    var sent = false
    fileprivate var recovering = false

    // The cancellation boundary is the same for the WebSocket and the extension socket.
    static func transmit(_ press: CDPPress?, timeout: Int, check: () throws -> Void,
                         write: () throws -> Void) rethrows -> Int {
        if press?.sent != true { try check() }
        try write()
        press?.sent = true
        return press?.recovering == true ? 2 : timeout
    }
}

private let requestHeader = "Requests since mac-cu connected to this tab (request id first; use it with response_body):"
private let sinceConnected = "\nWhat the page did before that is not recorded. Use reload, then read again."

class CDPEngine: BrowserEngine {
    private func pair(_ method: String, _ down: [String: Any], up: String) throws {
        try checkActive()
        let press = CDPPress()
        var release = down
        release["type"] = up
        release["text"] = nil
        do { _ = try sendCDP(method, down, press: press); context?.willChange() }
        catch {
            if press.sent {
                context?.willChange()
                press.recovering = true
                _ = try? sendCDP(method, release, press: press)
            }
            throw error
        }
        _ = try sendCDP(method, release, press: press)
        try checkActive()
    }

    final func cdp(_ method: String, _ params: [String: Any]) throws -> [String: Any] {
        try checkActive()
        return try sendCDP(method, params, press: nil)
    }
    func sendCDP(_ method: String, _ params: [String: Any], press: CDPPress?) throws -> [String: Any] { fatalError() }
    func records() throws -> (requests: [[String: Any]], console: [String]) { ([], []) }
    override func evaluate(_ expression: String) throws -> Any? {
        let r = try cdp("Runtime.evaluate", ["expression": expression, "returnByValue": true, "awaitPromise": true, "replMode": true, "userGesture": true])
        if let d = r.dict("exceptionDetails") { throw ToolError("JavaScript error: \(d.dict("exception")?["description"] ?? d["text"] ?? "")", target: .reached) }
        return r.dict("result")?["value"]
    }
    override func screenshot(call: MacCall) throws -> String? {
        let dpr = (try? evaluate("window.devicePixelRatio")) as? Double ?? 1
        guard let jpeg = try cdp("Page.captureScreenshot", ["format": "jpeg", "quality": 70]).str("data") else { return nil }
        guard dpr.isFinite, dpr > 1.05,
              let data = Data(base64Encoded: jpeg),
              let image = NSBitmapImageRep(data: data)?.cgImage else { return jpeg }
        let size = CGSize(width: max(1, (Double(image.width) / dpr).rounded()),
                          height: max(1, (Double(image.height) / dpr).rounded()))
        return try jpegBase64(image, size: size)
    }
    override func responseBody(_ requestID: String) throws -> String {
        let r = try cdp("Network.getResponseBody", ["requestId": requestID]), body = r.str("body") ?? ""
        if r.bool("base64Encoded") == true {
            let padding = body.hasSuffix("==") ? 2 : body.hasSuffix("=") ? 1 : 0
            return "Binary body, \(body.count * 3 / 4 - padding) bytes."
        }
        return body.count > MacLimits.bodyText ? String(body.prefix(MacLimits.bodyText)) + "\n… (first \(MacLimits.bodyText) of \(body.count) characters)" : body
    }
    override func network(filter: String?, limit: Int) throws -> String {
        let all = try records().requests
        guard !all.isEmpty else { return listing(requestHeader, []) + sinceConnected }
        let rows = all.filter { filter == nil || ($0.str("url") ?? "").localizedCaseInsensitiveContains(filter!) }
        return listing(requestHeader, rows.suffix(limit).map { r in
            "\(r["id"] ?? "") \(r["method"] ?? "") \(r["status"] ?? r["failed"].map { "failed: \($0)" } ?? "pending") \(r["type"] ?? "") \(r["url"] ?? "")\(r["mime"].map { " (\($0))" } ?? "")"
        })
    }
    override func console(limit: Int) throws -> String {
        let all = try records().console
        return listing("Console messages since mac-cu connected to this tab:", Array(all.suffix(limit))) + (all.isEmpty ? sinceConnected : "")
    }
    override func cookies() throws -> String {
        listing("Cookies of this tab:", (try cdp("Network.getCookies", [:]).dicts("cookies") ?? []).map { c in
            let v = "\(c["value"] ?? "")"
            let fl = [c.bool("httpOnly") == true ? "HttpOnly" : nil, c.bool("secure") == true ? "Secure" : nil].compactMap { $0 }.joined(separator: " ")
            return "\(c["name"] ?? "")=\(v.count > MacLimits.cookieText ? v.prefix(MacLimits.cookieText) + "…" : v) domain=\(c["domain"] ?? "") \(fl)"
        })
    }
    override func click(_ index: Int) throws -> String {
        func hitTest(afterMove: Bool = false) throws -> [String: Any] {
            let result = try changing(unless: { ($0 as? [String: Any])?.bool("scriptClick") != true }) { try evaluate(elementScript(index, """
                \(centerCheck(index))
                const point = center();
                if (typeof point === 'string' || document.visibilityState !== 'hidden') return point;
                if (\(afterMove)) return 'The tab was hidden after hover.';
                el.focus();
                const focused = center();
                if (typeof focused === 'string') return focused;
                el.click(); return {scriptClick:true};
                """, scroll: !afterMove)) }
            guard let point = result as? [String: Any] else { throw pageRefusal(result as? String ?? "Could not hit-test element \(index).") }
            return point
        }
        let point = try hitTest()
        if point.bool("scriptClick") == true { return "clicked by script: the tab is not shown, so it takes no mouse events" }
        guard let x = point.dbl("x"), let y = point.dbl("y"), x.isFinite, y.isFinite, let document = point.str("documentID")
        else { throw ToolError("Could not identify the click target. Read the page again.") }
        _ = try changing { try cdp("Input.dispatchMouseEvent", ["type": "mouseMoved", "x": x, "y": y]) }
        let afterHover = try hitTest(afterMove: true)
        guard afterHover.dbl("x") == x, afterHover.dbl("y") == y, afterHover.str("documentID") == document else {
            throw ToolError("Could not confirm the click target after hover.")
        }
        try pair("Input.dispatchMouseEvent", ["type": "mousePressed", "x": x, "y": y, "button": "left", "clickCount": 1], up: "mouseReleased")
        return String(format: "clicked at (%.0f, %.0f)", x.rounded(.towardZero), y.rounded(.towardZero))
    }
    override func fill(_ index: Int, _ text: String) throws -> String {
        // `astray`: what to say when another element has the focus. One that the page puts there without a number, such as
        // the input behind an editor, is the way of the page to take the text.
        // 'focused' has moved the focus or the selection already, and so may a script whose answer is lost.
        let s = try changing(unless: { $0 as? String != "focused" }) { try evaluate(elementScript(index, """
            \(fieldCheck(index))
            if (kind === 'select' || (!form && !edit) || \(text.isEmpty) || format) return 'script';
            const before = document.activeElement;
            let selected = false;
            const astray = () => {
              const now = document.activeElement;
              if (now === el || el.contains?.(now) || (edit && now?.isContentEditable && now.contains(el))) return null;
              const n = state?.ids?.get(now) ?? now?.getAttribute?.('data-mcu'), moved = selected || now !== before;
              if (/^[0-9]+$/.test(n))
                return {moved, refused: 'Element \(index) does not take the focus; element ' + n + ' has it. No text was sent. Read the page; fill element ' + n + ' only if it is the field you want.'};
              return now !== before ? null : {moved, refused: 'Element \(index) does not take the focus. No text was sent. Read the page again.'};
            };
            \(scrolling)
            \(coverCheck(index))
            el.focus();
            if (edit) {
              let host = el;
              while (host.parentElement?.isContentEditable) host = host.parentElement;
              if (host !== el && document.activeElement === before && before !== el) host.focus();
              getSelection().selectAllChildren(el); selected = true;
            } else if (el.select) {
              const wrong = astray();
              if (wrong) return wrong;
              el.select(); selected = true;
            }
            return astray() ?? 'focused';
            """, scroll: false)) }
        if s as? String == "script" { return try super.fill(index, text) }
        if let wrong = s as? [String: Any], let refusal = wrong.str("refused") {
            if wrong.bool("moved") == true { context?.willChange() }
            throw pageRefusal(refusal)
        }
        guard s as? String == "focused" else { throw pageRefusal(json(s)) }
        _ = try changing { try cdp("Input.insertText", ["text": text]) }
        return "filled"
    }
    override func press(_ combination: String) throws -> String {
        try pair("Input.dispatchKeyEvent", try browserKeyEvent(combination), up: "keyUp")
        return "pressed \(combination)"
    }
}

// MARK: - Page JS helpers

private let consoleHook = """
    if (!window.__mcuLog) { window.__mcuLog = []; for (const k of ['log','info','warn','error']) { const o = console[k];
      console[k] = function (...a) { try { window.__mcuLog.push(k + ': ' + a.map(x => typeof x === 'string' ? x : JSON.stringify(x)).join(' '));
        if (window.__mcuLog.length > \(MacLimits.keptMessages)) window.__mcuLog.shift(); } catch (e) {} return o.apply(this, a); }; }
      addEventListener('error', e => window.__mcuLog.push('exception: ' + e.message)); }
    """
private func pageScript(textLimit: Int) -> String {
    """
    (() => { const out = [];
      const prefix = (s, n) => s.slice(0, n).replace(/[\\ud800-\\udbff]$/, '');
      const cut = (s, n) => s.length > n ? prefix(s, n) + '…' : s;
      const clean = s => cut(String(s || '').replace(/\\s+/g, ' ').trim(), \(MacLimits.pageLabel));
      const sel = 'a[href],button,input,select,textarea,summary,[role=button],[role=link],[role=checkbox],[role=radio],[role=tab],[role=menuitem],[role=option],[role=switch],[role=textbox],[contenteditable=""],[contenteditable=true],[onclick]';
      let state = window.__mcuPage;
      if (!state) {
        document.querySelectorAll('[data-mcu]').forEach(e => e.removeAttribute('data-mcu'));
        state = window.__mcuPage = {id: crypto.getRandomValues(new Uint32Array(4)).join('.'), ids: new WeakMap(), marked: new Map()};
        window.__mcuNextId = 0;
      }
      let next = window.__mcuNextId ?? 0;
      const marked = new Map(), onScreen = [], offScreen = [];
      let total = 0;
      for (const el of document.querySelectorAll(sel)) {
        const r = el.getBoundingClientRect(), st = getComputedStyle(el);
        if (!r.width || !r.height || st.visibility === 'hidden' || st.display === 'none') continue;
        const visible = r.bottom > 0 && r.top < innerHeight && r.right > 0 && r.left < innerWidth;
        const group = visible ? onScreen : offScreen;
        if (group.length < \(MacLimits.pageElements)) group.push({el, visible, order: total});
        total++;
      }
      const selected = onScreen.concat(offScreen.slice(0, \(MacLimits.pageElements) - onScreen.length));
      for (const {el, visible} of selected.sort((a, b) => a.order - b.order)) {
        const n = state.ids.get(el) ?? next++;
        state.ids.set(el, n); marked.set(n, el);
        if (el.getAttribute('data-mcu') !== String(n)) el.setAttribute('data-mcu', n);
        const field = /^(textarea|select)$/.test(el.localName) || (el.localName === 'input' && !/^(submit|button|reset|image|checkbox|radio)$/.test(el.type));
        const label = clean(el.getAttribute('aria-label') || (field ? '' : el.innerText || (el.type === 'password' ? '' : el.value)) || el.title || el.alt);
        const value = el.localName === 'select' ? el.selectedOptions[0]?.text : el.value;
        let line = n + ' ' + el.tagName.toLowerCase() + (el.type && el.tagName !== 'BUTTON' ? '[' + el.type + ']' : '');
        if (el.getAttribute('role')) line += ' role=' + el.getAttribute('role'); if (label) line += ' "' + label + '"';
        if (field && value) line += el.type === 'password' ? ' value=(hidden)' : ' value="' + clean(value) + '"';
        if (el.placeholder) line += ' placeholder="' + clean(el.placeholder) + '"'; if (el.href) line += ' href=' + cut(String(el.href), \(MacLimits.pageAddress));
        if (el.checked) line += ' checked'; if (el.disabled) line += ' disabled'; if (!visible) line += ' offscreen';
        out.push(line); }
      for (const [id, el] of state.marked) if (!marked.has(id)) el.removeAttribute('data-mcu');
      state.marked = marked;
      window.__mcuNextId = next;
      const text = (document.body ? document.body.innerText : '').replace(/\\n{3,}/g, '\\n\\n');
      let hash = 0x811c9dc5, secondHash = 5381;
      for (let i = 0; i < text.length; i++) {
        const c = text.charCodeAt(i); hash = Math.imul(hash ^ c, 0x01000193); secondHash = Math.imul(secondHash, 33) ^ c;
      }
      return {documentID: state.id, title: document.title, url: location.href, ready: document.readyState,
              elements: out, total, truncated: total > out.length, text: prefix(text, \(textLimit)), textLength: text.length, textHash: hash + ':' + secondHash};
    })()
    """
}
func jsString(_ text: String) -> String { String(String(decoding: encodeJSON([text])!, as: UTF8.self).dropFirst().dropLast()) }
private let scrolling = "el.scrollIntoView({block: 'center', behavior: 'instant'});"
private func elementScript(_ index: Int, _ body: String, scroll: Bool = true) -> String {
    "(() => { const state = window.__mcuPage, el = state ? state.marked.get(\(index)) : document.querySelector('[data-mcu=\"\(index)\"]'); if (!el?.isConnected || el.ownerDocument !== document) return 'No element \(index). Read the page again with the page action.'; \(scroll ? scrolling : "") \(body) })()"
}
/// `center()` gives the middle of `el`, or the sentence that says why a hand does not reach it there. `own` names what
/// may lie over it.
private func centerCheck(_ index: Int) -> String {
    """
    function center(own = () => false) {
      if (!el.isConnected || el.ownerDocument !== document) return 'Element \(index) is detached.';
      const r = el.getBoundingClientRect(), x = r.left + r.width / 2, y = r.top + r.height / 2;
      if (!r.width || !r.height || !el.checkVisibility({checkOpacity:true, checkVisibilityCSS:true}))
        return 'Element \(index) is hidden or has no size.';
      const hit = document.elementFromPoint(x, y);
      if (!hit) return 'No hit at the center of element \(index).';
      if (hit !== el && !el.contains(hit) && !own(hit))
        return 'Element \(index) is covered by ' + hit.tagName.toLowerCase() + (hit.id ? '#' + hit.id : '') +
          ' "' + (hit.getAttribute('aria-label') || hit.textContent || '').trim().slice(0, 40).replace(/[\\ud800-\\udbff]$/, '') + '".';
      return {x, y, documentID:state?.id};
    }
    """
}
/// Before `fill` changes anything. A label of the field may lie over it, and a press on it reaches the field.
private func coverCheck(_ index: Int) -> String {
    """
    \(centerCheck(index))
    const place = center(hit => hit.closest('label')?.control === el);
    if (typeof place === 'string') return place + ' Nothing was changed.';
    """
}
private func fieldCheck(_ index: Int) -> String {
    """
    const kind = el.localName;
    const form = /^(input|textarea|select|button)$/.test(kind);
    const edit = !form && el.isContentEditable;
    const field = kind === 'input' ? !/^(submit|button|reset|image|checkbox|radio|file)$/.test(el.type)
                : kind === 'textarea' || kind === 'select' || edit || (!form && kind.includes('-') && 'value' in el);
    if (!field)
      return 'Element \(index) is not a text field.';
    if (el.matches(':disabled')) return 'Element \(index) is disabled. No text was sent.';
    if (form && el.readOnly && el.type !== 'range' && el.type !== 'color')
      return 'Element \(index) is read-only. No text was sent.';
    const format = kind === 'input' && ({
      date: 'YYYY-MM-DD', time: 'HH:MM', 'datetime-local': 'YYYY-MM-DDTHH:MM',
      month: 'YYYY-MM', week: 'YYYY-Www', range: 'a number inside min, max and step', color: '#rrggbb'
    })[el.type];
    """
}
private func fillScript(_ index: Int, _ text: String) -> String {
    elementScript(index, """
        \(fieldCheck(index))
        const v = \(jsString(text)); if (format && v !== '') {
          const probe = el.cloneNode();
          probe.value = v;
          const invalid = el.type === 'range' ? Number(probe.value) !== Number(v)
                        : el.type === 'color' ? probe.value !== v.toLowerCase() : probe.value === '';
          if (invalid) return 'Element \(index) (' + el.type + ') does not take this value. Use ' + format + '. The old value stays.';
        }
        if (kind === 'select') {
          const options = [...(el.options ?? [])];
          if (!options.some(o => o.value === v)) {
            const cut = s => s.length > 80 ? s.slice(0, 80).replace(/[\\ud800-\\udbff]$/, '') + '…' : s;
            const shown = options.slice(0, 50).map(o => JSON.stringify(cut(o.value)) + (o.text && o.text !== o.value ? ' (' + cut(o.text) + ')' : ''));
            return 'Element \(index) has no option with this value. The old choice stays. The values are ' + (shown.join(', ') || 'none') +
              (options.length > shown.length ? ' and ' + (options.length - shown.length) + ' more' : '') + '.';
          }
        }
        \(scrolling)
        \(coverCheck(index))
        el.focus();
        if (edit) el.textContent = v;
        else {
          const d = Object.getOwnPropertyDescriptor(Object.getPrototypeOf(el), 'value');
          if (d && d.set) d.set.call(el, v); else el.value = v;
        }
        el.dispatchEvent(new Event('input', {bubbles: true}));
        el.dispatchEvent(new Event('change', {bubbles: true}));
        return 'filled';
        """, scroll: false)
}
func json(_ value: Any?) -> String {
    guard let value, !(value is NSNull) else { return "null" }
    if let text = value as? String { return text }
    guard JSONSerialization.isValidJSONObject([value]), let data = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .prettyPrinted, .withoutEscapingSlashes]) else { return "\(value)" }
    return String(decoding: data, as: UTF8.self)
}
func waitForPage(_ engine: BrowserEngine, selector: String?, seconds: Double,
                 now: () -> Double = BrowserHost.current.now,
                 sleep: (UInt32) -> Void = BrowserHost.current.rest) throws -> String {
    let ready = "document.readyState === 'complete'"
    let check = selector.map {
        "(() => { try { return !!document.querySelector(\(jsString($0))) && \(ready); } catch (e) { return String(e); } })()"
    } ?? ready
    let start = now(), duration = MacLimits.within(MacLimits.pageWait, seconds)
    var lastError: String?
    sleep(300_000)
    while now() - start < duration {
        try engine.checkActive()
        var answer: Any?
        do { answer = try engine.evaluate(check); lastError = nil }
        catch let e as ToolError where [missingTab, closedWindow].contains(e.message) { throw e }
        catch let e as ToolError where e.message.contains("does not allow JavaScript") {
            return "done; mac-cu cannot check the page because \(engine.appName) does not allow JavaScript from Apple Events"
        } catch { lastError = (error as? ToolError)?.message ?? error.localizedDescription }
        if let selector, let error = answer as? String { throw ToolError("Invalid selector \(selector): \(error)") }
        if answer as? Bool == true { return "ready" }
        sleep(250_000)
    }
    let elapsed = String(format: "%.1f", now() - start)
    throw ToolError("The page was not ready after \(elapsed) seconds" + (selector.map { " (selector \($0))" } ?? "") + "."
        + (lastError.map { " " + $0 } ?? ""))
}

// MARK: - apple_events engine

/// A caller may withdraw a queued script without waiting for the run loop. A running script
/// keeps its connection grants until its actual reply, even after its caller has left.
private final class ScriptFlight<Value>: @unchecked Sendable {
    private enum State { case waiting, running, left }
    private let lock = NSLock()
    private var state = State.waiting
    private let group: DispatchGroup
    private var answer: Result<Value, Error>?
    private var isSent = false
    let started = DispatchSemaphore(value: 0)
    let done = DispatchSemaphore(value: 0)

    init(_ group: DispatchGroup) {
        self.group = group
        group.enter()
    }

    func execute(_ operation: () throws -> Value) {
        guard lock.withLock({
            guard state == .waiting else { return false }
            state = .running
            return true
        }) else { return }
        started.signal()
        let value = Result { try operation() }
        lock.withLock { answer = value; state = .left }
        group.leave()
        done.signal()
    }

    var isWaiting: Bool { lock.withLock { state == .waiting } }

    func withdrawIfWaiting() -> Bool {
        let withdrawn = lock.withLock {
            guard state == .waiting else { return false }
            state = .left
            return true
        }
        if withdrawn { group.leave() }
        return withdrawn
    }

    func withdraw() {
        let queued = lock.withLock {
            let queued = state == .waiting
            state = .left
            return queued
        }
        if queued { group.leave() }
        started.signal()
        done.signal()
    }

    func result() -> Result<Value, Error>? { lock.withLock { answer } }

    /// Runs what the browser gets, after the last check. From then on nobody can say that nothing was sent.
    func send(_ check: () throws -> Void, _ operation: () throws -> Value) throws -> Value {
        lock.withLock { isSent = true }
        do { try check() }
        catch {
            lock.withLock { isSent = false }
            throw error
        }
        return try operation()
    }

    /// The caller leaves. The script can have run, or it runs on.
    func checkActive(_ call: MacCall) throws {
        do { try call.checkActive() }
        catch let error as ToolError where lock.withLock({ isSent }) {
            throw ToolError(error.message, reason: error.reason, target: .reached)
        }
    }
}

/// One script at a time in this process, also beside those of the other browser code. The thread that runs the script
/// has the turn, so a job whose caller has left keeps it until the browser answers. Without a turn nothing runs.
private func inBrowserSection(until start: ContinuousClock.Instant, cancelled: @Sendable () -> Bool, _ body: () -> Void) {
    #if canImport(HubCore)
    try? BrowserScriptSection.run(until: start, cancelled: cancelled, body)
    #else
    body()
    #endif
}

func scriptBusy() -> ToolError {
    ToolError("Apple Events is busy. Wait for the previous browser command to finish.", reason: .resourceBusy)
}

/// NSAppleScript needs a live run loop for replies. Dispatch workers may stop waiting while
/// a sent Apple event completes. The connection retains its grants through that completion.
final class MacScriptThread: Thread {
    static let shared: MacScriptThread = {
        let thread = MacScriptThread()
        thread.name = "mac-cu AppleScript"
        thread.start()
        return thread
    }()
    private let ready = DispatchGroup()
    private var loop: CFRunLoop?
    // Only on this thread.
    private var isRunning = false
    private var held: [() -> Void] = []

    override init() {
        ready.enter()
        super.init()
    }

    override func main() {
        loop = CFRunLoopGetCurrent()
        var context = CFRunLoopSourceContext()
        CFRunLoopAddSource(loop, CFRunLoopSourceCreate(nil, 0, &context), .defaultMode)
        ready.leave()
        CFRunLoopRun()
    }

    /// A script that waits for its reply can run this loop. The next one would wait on top of it for the turn that the
    /// first one has, and keep it from its end.
    private func inOrder(_ job: @escaping () -> Void) {
        held.append(job)
        guard !isRunning else { return }
        isRunning = true
        defer { isRunning = false }
        while !held.isEmpty { held.removeFirst()() }
    }

    func runScript<T>(call: MacCall, startLimit: Double = 35, replyLimit: Double = 35,
                      queued: (() -> Void)? = nil, operation: @escaping () throws -> T) throws -> T {
        try call.checkActive()
        guard ready.wait(timeout: .now() + 5) == .success, let loop else { throw scriptBusy() }
        let flight = ScriptFlight<T>(call.client.scripts)
        call.approvalCancellation.setHandler { flight.withdraw() }
        let start = ContinuousClock.now + .seconds(startLimit)
        CFRunLoopPerformBlock(loop, CFRunLoopMode.defaultMode.rawValue) { [self] in
            inOrder {
                // The turn comes first: a script that waits for it is still a queued one, and its caller can withdraw it.
                inBrowserSection(until: start, cancelled: { !flight.isWaiting }) {
                    flight.execute { try flight.send(call.checkActive, operation) }
                }
            }
        }
        CFRunLoopWakeUp(loop)
        queued?()
        if flight.started.wait(timeout: .now() + startLimit) == .timedOut {
            // If execution won the race with the start deadline, it now owns the full reply budget.
            if flight.withdrawIfWaiting() { try call.checkActive(); throw scriptBusy() }
        }
        try flight.checkActive(call)
        _ = flight.done.wait(timeout: .now() + replyLimit)
        try flight.checkActive(call)
        guard let answer = flight.result() else {
            throw ToolError("The browser did not answer. The effect is uncertain.", reason: .partialExecution)
        }
        return try answer.get()
    }
}

private let closedWindow = "The window of the tab was closed during the call. Use tabs, then select_tab."
private final class AppleEventsBrowser: BrowserEngine {
    let bundleID: String, safari: Bool
    override var pid: pid_t? { BrowserHost.current.running(bundleID)?.processIdentifier }
    /// The tab of this call: the ID of its window, and its place there. The person can show another tab or window after
    /// the question for it. The call stays here, so the answer names the tab that it used.
    private var used: (window: String, tab: Int)?
    private(set) var hasNewWindow = false
    override var isInAnotherWindow: Bool { hasNewWindow }
    private var curTab: String { used.map { "tab \($0.tab) of window n" } ?? "\(safari ? "current" : "active") tab of front window" }
    /// The window in front and the tab that it shows.
    private var front: String {
        "(id of front window as text) & \" \" & (\(safari ? "index of current tab" : "active tab index") of front window as text)"
    }
    /// Before each script with `curTab`: `n` is the place that its window has now. An ID is a number in Safari and any
    /// text in others, so the script compares texts.
    private var findWindow: String {
        guard let used else { return "" }
        return """
            set n to 0
            repeat with i from 1 to count of windows
              if (id of window i as text) is \(q(used.window)) then set n to i
            end repeat
            if n is 0 then error "closed" number 9001

            """
    }
    init(name: String, call: MacCall) throws {
        let b = try session(for: name, call: call)
        guard let bid = b.app.bundleIdentifier else { throw ToolError("\(name) has no bundle ID.") }
        if bid.hasPrefix("org.mozilla.") { throw ToolError("Firefox cannot run JavaScript through Apple Events. Use \"engine\": \"devtools\", or get_app_state and act.") }
        try call.checkAutomation(bid)
        (bundleID, safari) = (bid, bid.hasPrefix("com.apple.Safari")); super.init(appName: b.name, call: call)
    }
    private func script(_ body: String) throws -> String {
        let src = "with timeout of 30 seconds\ntell application id \"\(bundleID)\"\n\(body)\nend tell\nend timeout"
        let fake = BrowserHost.current.script
        let (out, fail): (String, BrowserHost.Failure?) = try MacScriptThread.shared.runScript(call: checkActive()) { [bundleID] () -> (String, BrowserHost.Failure?) in
            if let fake { return fake(bundleID, src) }
            var err: NSDictionary?
            let res = PermissionGate.shared.perform(.automation(bundleID.lowercased())) {
                NSAppleScript(source: src)?.executeAndReturnError(&err)
            }
            return err.map { ("", ($0[NSAppleScript.errorMessage] as? String ?? "\($0)", $0[NSAppleScript.errorNumber] as? Int ?? 0)) } ?? (res?.stringValue ?? "", nil)
        }
        guard let (msg, num) = fail else { return out }
        if num == 9001 { throw ToolError(closedWindow, target: .missing) }
        if num == -1743 { throw ToolError("macOS did not allow Apple Events to \(appName). In System Settings > Privacy & Security > Automation, the user turns on \(appName) under \(macConfiguration.displayName).") }
        if msg.contains("JavaScript") || num == 12 {
            let menu = safari ? "Safari > Settings > Advanced > Show features for web developers, then Develop > Allow JavaScript from Apple Events"
                              : "View > Developer > Allow JavaScript from Apple Events"
            throw ToolError("\(appName) does not allow JavaScript from Apple Events. The user turns it on: \(menu). Ask the user first; it is a browser setting. Or use \"engine\": \"devtools\". (\(msg))")
        }
        // -1712: the browser took the event and did not answer in time. -609: the connection ended, perhaps after that.
        throw ToolError("\(appName): \(msg) (\(num))", target: [-1712, -609].contains(num) ? .reached : .unknown)
    }
    private func q(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\"" }
    override func tabs() throws -> String {
        let raw = try script("""
            set out to ""
            -- Inside a browser's tell block, the word tab names its tab class, not the character.
            set sep to character id 9
            repeat with w from 1 to count of windows
              try
                set a to \(safari ? "index of current tab of window w" : "active tab index of window w")
                repeat with t from 1 to count of tabs of window w
                  set out to out & (w as text) & "." & (t as text) & sep & ((t = a) as text) & sep & (\(safari ? "name" : "title") of tab t of window w) & sep & (URL of tab t of window w) & linefeed
                end repeat
              end try
            end repeat
            out
            """)
        let lines = raw.split(separator: "\n").map { l -> String in
            let f = l.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            return f.count >= 4 ? "\(f[0])\(f[1] == "true" ? " *" : "") \(f[2]) — \(f[3])" : String(l)
        }
        return lines.isEmpty ? "No open tabs." : "Tabs (window.tab, * = shown in its window; window 1 is the front window):\n" + lines.joined(separator: "\n")
    }
    override func currentTab() throws -> String? {
        // The question alone would start the browser.
        guard pid != nil else { return nil }
        guard let place = Self.place(try script(front)) else { return nil }
        hasNewWindow = used.map { $0.window != place.window } ?? false
        used = place
        return "1.\(place.tab)"
    }
    /// The answer of `front`. The ID of a window can have spaces.
    private static func place(_ text: String) -> (window: String, tab: Int)? {
        guard let cut = text.lastIndex(of: " "), cut > text.startIndex,
              let tab = Int(text[text.index(after: cut)...]) else { return nil }
        return (String(text[..<cut]), tab)
    }
    override func openedTab() -> String? { used.map { "1.\($0.tab)" } }
    override func nav(_ action: String, _ arg: String) throws { try changing { try go(action, arg) } }
    private func go(_ action: String, _ arg: String) throws {
        switch action {
        case "open":
            // The same script says which tab it made. After it the person can show another one.
            used = Self.place(try script((safari
                ? "if (count of documents) = 0 then make new document\ntell front window to set current tab to (make new tab with properties {URL:\(q(arg))})"
                : "if (count of windows) = 0 then make new window\ntell front window to make new tab with properties {URL:\(q(arg))}") + "\n" + front))
        case "navigate": _ = try script(findWindow + "set URL of \(curTab) to \(q(arg))")
        case "select_tab":
            let (w, t) = try appleTab(arg)
            let show = safari ? "set current tab of window \(w) to tab \(t) of window \(w)" : "set active tab index of window \(w) to \(t)"
            let window = try script("set k to id of window \(w) as text\n\(show)\nset index of window \(w) to 1\nk")
            used = window.isEmpty ? nil : (window, t)
        case "close_tab": let (w, t) = try appleTab(arg); _ = try script("close tab \(t) of window \(w)")
        default:
            if safari { _ = try evaluate(action == "reload" ? "location.reload()" : "history.\(action)()") }
            else { _ = try script(findWindow + "tell \(curTab) to \(action == "back" ? "go back" : action == "forward" ? "go forward" : "reload")") }
        }
    }
    override func evaluate(_ expr: String) throws -> Any? {
        let w = "(() => { \(consoleHook)\n try { const v = eval(\(jsString(expr))); return JSON.stringify({v: v === undefined ? null : v}); } catch (e) { return JSON.stringify({error: String(e)}); } })()"
        let raw = try script(findWindow + (safari ? "do JavaScript \(q(w)) in \(curTab)" : "execute \(curTab) javascript \(q(w))"))
        guard let res = parseJSONDict(Data(raw.utf8)) else { throw ToolError("No result from the page (\(raw.isEmpty ? "empty" : raw)). Pages such as chrome:// do not run JavaScript.") }
        if let err = res.str("error") { throw ToolError("JavaScript error: \(err)", target: .reached) }
        return res["v"]
    }
    override func screenshot(call: MacCall) throws -> String? { let b = try session(for: appName, call: call); return frontWindow(of: b).flatMap { capture(session: b, window: $0) } }
    override func network(filter: String?, limit: Int) throws -> String {
        let rows = try evaluate("performance.getEntries().filter(e => e.entryType === 'navigation' || e.entryType === 'resource').map(e => [e.entryType === 'navigation' ? 'document' : e.initiatorType, e.responseStatus || '', Math.round(e.duration), e.transferSize, e.name])") as? [[Any]] ?? []
        return try performanceRows(rows, filter: filter, limit: limit)
    }
    override func console(limit: Int) throws -> String {
        listing("Console messages since mac-cu first ran JavaScript in this page:", Array((try evaluate("window.__mcuLog || []") as? [String] ?? []).suffix(limit)))
    }
    override func cookies() throws -> String {
        listing("Cookies that the page can read (not HttpOnly; use engine devtools for all):",
                (try evaluate("document.cookie") as? String ?? "").split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) })
    }
}

// MARK: - devtools engine (separate Chrome via CDP)

func ownedDebuggerURL(_ address: String, port: Int) throws -> URL {
    guard (1...65535).contains(port), let parts = URLComponents(string: address),
          parts.scheme == "ws", ["127.0.0.1", "localhost", "[::1]"].contains(parts.percentEncodedHost?.lowercased()),
          parts.port == port, parts.user == nil, parts.password == nil, parts.fragment == nil, let url = parts.url
    else { throw ToolError("Refused a debugger WebSocket outside the owned loopback endpoint.") }
    return url
}

private let missingTab = "The selected Chrome tab is unavailable. Use tabs, open, or select_tab."
func selectedDevToolsPage(_ targetID: String?, in pages: [[String: Any]]) throws -> [String: Any] {
    guard let targetID, let page = pages.first(where: { $0.str("targetId") == targetID }) else { throw ToolError(missingTab) }
    return page
}

private final class LocalDebuggerSession: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

/// URLSession reports a ws:// request as http://, so the parts that name the owned listener are compared.
func isListener(_ sent: URL?, _ endpoint: URL) -> Bool {
    guard let sent else { return false }
    return sent.host == endpoint.host && sent.port == endpoint.port && sent.path == endpoint.path
}

final class DevTools: CDPEngine {
    // A single owned Chrome/profile. Serialize the entire command including its follow-up page read.
    static let commandLock = NSLock()
    private static var shared: DevTools? {
        get { BrowserHost.current.ownChrome.connection }
        set { BrowserHost.current.ownChrome.connection = newValue }
    }
    private let fake = BrowserHost.current.debugger
    private var isRunning: Bool { fake.map { $0.pid != nil } ?? process.isRunning }
    private let process = Process(), profile = macConfiguration.browserProfile
    private var started: [UInt64]?, endpoint: URL?, targetID: String?, sessionID: String?, socket: URLSessionWebSocketTask?
    private let transport: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]
        return URLSession(configuration: config, delegate: LocalDebuggerSession(), delegateQueue: nil)
    }()
    private let lock = NSLock()
    private var nextID = 0, waiters: [Int: DispatchSemaphore] = [:], replies: [Int: [String: Any]] = [:]
    private var requestOrder: [String] = [], requests: [String: [String: Any]] = [:], consoleLines: [String] = []
    private init(call: MacCall) { super.init(appName: "Google Chrome", call: call) }
    deinit { transport.invalidateAndCancel() }

    private func startIdentity() -> [UInt64]? {
        guard process.isRunning else { return nil }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(process.processIdentifier, PROC_PIDTBSDINFO, 0, &info, size) == size, info.pbi_start_tvsec > 0 else { return nil }
        return [info.pbi_start_tvsec, info.pbi_start_tvusec]
    }
    override var pid: pid_t? {
        if let fake { return fake.pid }
        guard let started, startIdentity() == started else { return nil }
        return process.processIdentifier
    }
    static func command<T>(authorize: () throws -> Void, run: () throws -> T) rethrows -> T {
        try authorize()
        return try commandLock.withLock {
            defer { shared?.context = nil }
            return try run()
        }
    }

    fileprivate static func connect(action: String, call: MacCall) throws -> DevTools {
        let management = ["tabs", "open", "select_tab", "close_tab", "quit"].contains(action)
        let dt: DevTools
        if let existing = shared, existing.isRunning {
            dt = existing
            dt.context = call
        } else {
            if action == "quit" { throw ToolError("There is no running devtools Chrome owned by mac-cu.") }
            if shared != nil && !management { throw ToolError(missingTab) }
            dt = DevTools(call: call)
            try launch(call: call) { try dt.launchAndRestore(selectInitialTab: shared == nil) }
            shared = dt
        }
        if !management {
            _ = try selectedDevToolsPage(dt.targetID, in: dt.pages())
            guard dt.lock.withLock({ dt.sessionID != nil }) else { throw ToolError(missingTab) }
        }
        return dt
    }
    static func launch(call: MacCall, sections: CoordinationSections = macSections,
                       queued: ((Int) -> Void)? = nil, _ launchAndRestore: () throws -> Void) throws {
        try call.withFrontSection(sections: sections, queued: queued, launchAndRestore)
    }

    private func launchAndRestore(selectInitialTab: Bool) throws {
        if fake != nil {
            context?.willChange()
            if selectInitialTab, let id = try pages().first?.str("targetId") { try attach(id) }
            return
        }
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.Chrome"),
              let exe = Bundle(url: app)?.executableURL else { throw ToolError("Google Chrome is not installed.") }
        var front = LaunchReturn(front: frontmostPID)
        process.executableURL = exe
        process.arguments = ["--remote-debugging-port=0", "--remote-debugging-address=127.0.0.1",
                             "--user-data-dir=\(profile.path)", "--no-first-run", "--no-default-browser-check", "about:blank"]
        process.standardInput = FileHandle.nullDevice; process.standardOutput = FileHandle.nullDevice; process.standardError = FileHandle.nullDevice
        try checkActive()
        try process.run()
        context?.willChange()
        started = startIdentity()
        defer {
            if let pid, let back = front.look(launched: pid),
               let previous = NSRunningApplication(processIdentifier: back) {
                _ = restoreFrontApp(previous)
            }
        }
        do {
            let file = profile.appendingPathComponent("DevToolsActivePort")
            for _ in 0..<60 {
                try checkActive()
                guard let pid else { throw ToolError("The launched Chrome exited or changed identity. Its devtools profile may already be in use.") }
                front.look(launched: pid)
                let lines = (try? String(contentsOf: file, encoding: .utf8))?.split(separator: "\n") ?? []
                if lines.count == 2, let port = Int(lines[0]), (1...65535).contains(port),
                   lines[1].hasPrefix("/devtools/browser/"), UUID(uuidString: String(lines[1].dropFirst("/devtools/browser/".count))) != nil {
                    // A previous Chrome can leave DevToolsActivePort behind. Verify the listener against this child.
                    let listener = shell("/usr/sbin/lsof", ["-nP", "-a", "-p", "\(pid)", "-iTCP@127.0.0.1:\(port)", "-sTCP:LISTEN", "-Fn"], timeout: 2)
                    if listener.status == 0, listener.output.split(separator: "\n").contains("n127.0.0.1:\(port)"), self.pid == pid {
                        let url = try ownedDebuggerURL("ws://127.0.0.1:\(port)\(lines[1])", port: port)
                        endpoint = url
                        let task = transport.webSocketTask(with: url); task.maximumMessageSize = 64 * 1024 * 1024
                        try checkActive()
                        socket = task; task.resume(); receive(task)
                        if selectInitialTab, let page = try pages().first, let id = page.str("targetId") { try attach(id) }
                        return
                    }
                }
                usleep(250_000)
            }
            throw ToolError("The launched Chrome did not publish an owned devtools listener in \(profile.path).")
        } catch {
            if pid != nil { process.terminate() }
            if process.isRunning { DevTools.shared = self }
            throw error
        }
    }
    private func pages() throws -> [[String: Any]] {
        (try send("Target.getTargets").dicts("targetInfos") ?? []).filter { $0.str("type") == "page" }
    }
    private func attach(_ id: String) throws {
        if let previous = lock.withLock({ sessionID }) { _ = try? send("Target.detachFromTarget", ["sessionId": previous]) }
        targetID = id
        lock.withLock { sessionID = nil; requestOrder.removeAll(); requests.removeAll(); consoleLines.removeAll() }
        guard let session = try send("Target.attachToTarget", ["targetId": id, "flatten": true]).str("sessionId") else { throw ToolError(missingTab) }
        lock.withLock { sessionID = session }
        _ = try cdp("Network.enable", [:]); _ = try cdp("Runtime.enable", [:])
    }
    private func receive(_ task: URLSessionWebSocketTask) {
        task.receive { [weak self] res in
            guard let self else { return }
            guard case .success(let msg) = res else {
                self.lock.withLock { self.sessionID = nil; self.waiters.values.forEach { $0.signal() } }
                return
            }
            if case .string(let text) = msg, let obj = parseJSONDict(Data(text.utf8)) { self.handle(obj) }
            self.receive(task)
        }
    }
    private func send(_ method: String, _ params: [String: Any] = [:], session: String? = nil, timeout: Int = 20, press: CDPPress? = nil) throws -> [String: Any] {
        if let fake {
            var answer: [String: Any] = [:]
            _ = try CDPPress.transmit(press, timeout: timeout, check: { _ = try checkActive() }) {
                answer = try fake.answer(method, params, event: handle)
            }
            return try Self.result(answer, of: method)
        }
        guard pid != nil, let endpoint, let socket, isListener(socket.originalRequest?.url, endpoint) else { throw ToolError("Not connected to the devtools Chrome.") }
        let waiter = DispatchSemaphore(value: 0), id = lock.withLock { nextID += 1; return nextID }
        var command: [String: Any] = ["id": id, "method": method, "params": params]
        command["sessionId"] = session
        let message = try JSONSerialization.data(withJSONObject: command)
        let text = String(decoding: message, as: UTF8.self)
        lock.withLock { waiters[id] = waiter }
        defer { lock.withLock { waiters[id] = nil; replies[id] = nil } }
        let limit = try CDPPress.transmit(press, timeout: timeout, check: { _ = try checkActive() }) {
            socket.send(.string(text)) { _ in }
        }
        let ok = waiter.wait(timeout: .now() + .seconds(limit)) == .success
        let reply = lock.withLock { replies[id] }
        guard ok, let reply else { throw ToolError("\(method): no answer from the devtools Chrome.", target: .reached) }
        return try Self.result(reply, of: method)
    }
    private static func result(_ reply: [String: Any], of method: String) throws -> [String: Any] {
        if let err = reply.dict("error") { throw chromeError(method, "\(err["message"] ?? err)") }
        return reply.dict("result") ?? [:]
    }
    private func handle(_ msg: [String: Any]) {
        lock.withLock {
            if let id = msg.int("id") { if let waiter = waiters[id] { replies[id] = msg; waiter.signal() }; return }
            let p = msg.dict("params") ?? [:]
            if msg.str("method") == "Target.detachedFromTarget", p.str("sessionId") == sessionID { sessionID = nil; return }
            guard let sessionID, msg.str("sessionId") == sessionID else { return }
            switch msg.str("method") {
            case "Network.requestWillBeSent":
                guard let id = p.str("requestId"), let req = p.dict("request") else { return }
                if requests[id] == nil { requestOrder.append(id) }
                requests[id] = ["id": id, "method": req["method"] ?? "", "url": req["url"] ?? "", "type": p["type"] ?? ""]
                if requestOrder.count > MacLimits.keptRequests { requests[requestOrder.removeFirst()] = nil }
            case "Network.responseReceived":
                guard let id = p.str("requestId"), let res = p.dict("response") else { return }
                requests[id]?["status"] = res["status"]; requests[id]?["mime"] = res["mimeType"]
            case "Network.loadingFailed": if let id = p.str("requestId") { requests[id]?["failed"] = p["errorText"] }
            case "Runtime.consoleAPICalled":
                consoleLines.append("\(p["type"] ?? "log"): " + (p.dicts("args") ?? []).map { "\($0["value"] ?? $0["description"] ?? $0["type"] ?? "")" }.joined(separator: " "))
            case "Runtime.exceptionThrown":
                let d = p.dict("exceptionDetails") ?? [:]; consoleLines.append("exception: \(d.dict("exception")?["description"] ?? d["text"] ?? "")")
            default: return
            }
            if consoleLines.count > MacLimits.keptMessages { consoleLines.removeFirst(consoleLines.count - MacLimits.keptMessages) }
        }
    }
    override func sendCDP(_ method: String, _ params: [String: Any], press: CDPPress?) throws -> [String: Any] {
        guard let session = lock.withLock({ sessionID }) else { throw ToolError(missingTab) }
        do { return try send(method, params, session: session, press: press) }
        catch let error as ToolError {
            if lock.withLock({ sessionID != session }) || error.message.contains("Session with given id not found") {
                throw ToolError(missingTab, target: error.target)
            }
            throw error
        }
    }
    override func records() throws -> (requests: [[String: Any]], console: [String]) {
        try lock.withLock {
            guard sessionID != nil else { throw ToolError(missingTab) }
            return (requestOrder.compactMap { requests[$0] }, consoleLines)
        }
    }
    override func tabs() throws -> String {
        let rows = try pages().map { page -> [String: Any] in var row = page; row["id"] = page["targetId"]; return row }
        return tabList(rows, current: { $0.str("id") == targetID }, empty: nil)
    }
    override func currentTab() throws -> String? { targetID }
    override func nav(_ action: String, _ arg: String) throws {
        switch action {
        case "open":
            guard let id = try changing({ try send("Target.createTarget", ["url": arg]) }).str("targetId") else { throw ToolError("The devtools Chrome did not open a tab.") }
            try attach(id)
        case "navigate": if let err = try changing({ try cdp("Page.navigate", ["url": arg]) }).str("errorText") { throw ToolError("Could not open \(arg): \(err)") }
        case "select_tab", "close_tab":
            _ = try selectedDevToolsPage(arg, in: pages())
            if action == "select_tab" { _ = try changing { try send("Target.activateTarget", ["targetId": arg]) }; try attach(arg) }
            else {
                _ = try changing { try send("Target.closeTarget", ["targetId": arg]) }
                if arg == targetID { targetID = nil; lock.withLock { sessionID = nil } }
            }
        default: try changing { _ = action == "reload" ? try cdp("Page.reload", [:]) : try evaluate("history.\(action)()") }
        }
    }
    override func quit() throws {
        guard pid != nil else { throw ToolError("Could not verify the owned devtools Chrome PID.") }
        _ = try? send("Browser.close", timeout: 2)
        context?.willChange()
        for _ in 0..<20 where isRunning { BrowserHost.current.rest(50_000) }
        if isRunning {
            guard pid != nil else { throw ToolError("The devtools Chrome PID changed before termination.") }
            try checkActive()
            process.terminate()
            for _ in 0..<40 where process.isRunning { usleep(50_000) }
        }
        guard !isRunning else { throw ToolError("The owned devtools Chrome is still running after the quit request.") }
        socket?.cancel(with: .goingAway, reason: nil); DevTools.shared = nil
    }
}

// MARK: - Chrome extension native messaging host & engine

func validateChromeSocketPath(_ url: URL) throws {
    guard url.path.utf8.count < 100 else { throw ToolError("Chrome extension socket path must be under 100 bytes: \(url.path)") }
}

// Exclude stale-socket pruning during the short interval between bind and listen.
private func withChromeSocketDirectory<T>(_ operation: () throws -> T) throws -> T {
    let directory = open(extensionSockets.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
    guard directory >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    defer { close(directory) }
    guard flock(directory, LOCK_EX) == 0 else { throw ToolError("Could not lock the Chrome extension socket directory.") }
    return try operation()
}

/// A running process may outlive replacement of the executable at its path. Keep that
/// same-user path check first. Only the host and its signed link may add another path.
func extensionRefusal(of client: Int32, host: String?, configuration: MacConfiguration) -> String? {
    guard let peer = refusal(of: client, host: host) else { return nil }
    // After an update of the app the host that Chrome started before still runs. Its path is that of the app, and its
    // code is no longer the signed one there.
    for program in [configuration.executable, configuration.helper]
    where refusal(of: client, host: program.path) == nil { return nil }
    #if canImport(HubIPC)
    let trusted = [configuration.executable, configuration.helper]
    if (try? FrameChannel.verifiedPeer(of: client, allowing: trusted)) != nil { return nil }
    #endif
    if configuration.hosted {
        return "The extension host refused \(peer): only \(configuration.displayName) at \(host ?? "its own path") may use the extension. After an update of \(configuration.displayName), the user presses the reload button of the extension in chrome://extensions."
    }
    return "The mac-cu extension host refused \(peer): only mac-cu at \(host ?? "its own path") may use the extension. After a plugin update, run setup.py again and reload mac-cu in chrome://extensions (Chrome then starts the host from the new folder)."
}

/// The native host takes clients until its program is no longer where it was at the start: an update moved or removed the
/// app. Then the new app and this host refuse each other, and Chrome keeps the host. So it goes: the extension starts the
/// new one. A file that was put in the place of the old one keeps the path, and `extensionRefusal` takes that host.
/// `path` tells where the program is now, and `serve` closes its client.
func acceptExtensionClients(_ server: Int32, at endpoint: URL, path: () -> String?, serve: @escaping (Int32) -> Void) {
    let start = path()
    while true {
        guard let client = acceptClient(server) else { continue }
        guard path() == start else {
            close(client)
            unlink(endpoint.path)
            return
        }
        Thread.detachNewThread { serve(client) }
    }
}

func runNativeHost() -> Never {
    signal(SIGPIPE, SIG_IGN)
    let endpoint = extensionSockets.appendingPathComponent("\(UUID().uuidString.prefix(18)).sock")
    let server = socket(AF_UNIX, SOCK_STREAM, 0)
    guard server >= 0 else { exit(1) }
    do {
        try validateChromeSocketPath(endpoint)
        try FileManager.default.createDirectory(at: extensionSockets, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try withChromeSocketDirectory {
            guard withAddress(endpoint, { bind(server, $0, $1) }) == 0 else { throw ToolError("Could not bind extension socket.") }
            guard chmod(endpoint.path, 0o600) == 0, listen(server, 16) == 0 else {
                unlink(endpoint.path); throw ToolError("Could not listen on extension socket.")
            }
        }
    } catch { exit(1) }
    let host = executablePath(of: getpid()), lock = NSLock(); var waiting: [String: Int32] = [:]
    Thread.detachNewThread {
        acceptExtensionClients(server, at: endpoint, path: { executablePath(of: getpid()) }) { client in
            defer { close(client) }
            if let err = extensionRefusal(of: client, host: host, configuration: macConfiguration) {
                readLines(client) { line in
                    _ = writeJSONLine(client, ["id": parseJSONDict(line)?.str("id") ?? "", "error": err]); return false
                }; return
            }
            readLines(client) { line in
                guard let id = parseJSONDict(line)?.str("id") else { return true }
                var len = UInt32(line.count).littleEndian
                lock.withLock { waiting[id] = client; FileHandle.standardOutput.write(Data(bytes: &len, count: 4) + line) }
                return true
            }
            lock.withLock { waiting = waiting.filter { $0.value != client } }
        }
        exit(0)
    }
    let input = FileHandle.standardInput
    while autoreleasepool(invoking: {
        let hdr = input.readData(ofLength: 4); guard hdr.count == 4 else { return false }
        let msg = input.readData(ofLength: Int(hdr.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }.littleEndian))
        if let id = parseJSONDict(msg)?.str("id"), let c = lock.withLock({ waiting.removeValue(forKey: id) }) { _ = writeAll(c, msg + Data([0x0a])) }
        return true
    }) {}
    unlink(endpoint.path); exit(0)
}

/// The app has no setup.py: its extension is there, or this version has none.
func extensionMissing(_ configuration: MacConfiguration) -> String {
    let install = "The mac-cu Chrome extension does not answer. Is it installed? The user installs it once: chrome://extensions > Developer mode on > Load unpacked > the folder \(configuration.chromeExtension.path)"
    let rules = "Ask the user before you change browser settings. If it is installed, it must be on, and Chrome must use the profile where it is installed."
    if configuration.hosted {
        return install + ". If the folder is missing, this engine is not installed: use \"engine\": \"apple_events\" or \"devtools\". " + rules
    }
    return install + " (setup.py copies it there and registers its native messaging host; run setup.py first if the folder is missing). " + rules + " Or use \"engine\": \"apple_events\" or \"devtools\"."
}

private final class ChromeExtension: CDPEngine {
    private let chromePID: pid_t
    override var pid: pid_t? { chromePID }
    private let endpoint: URL
    init(profile: String?, call: MacCall) throws {
        let chrome = try session(for: "com.google.Chrome", call: call)
        chromePID = chrome.app.processIdentifier
        endpoint = try Self.select(profile: profile, call: call)
        super.init(appName: chrome.name, call: call)
    }
    private static func liveSockets() throws -> [URL] {
        if let sockets = BrowserHost.current.sockets { return sockets() }
        return try withChromeSocketDirectory {
            let paths = try FileManager.default.contentsOfDirectory(at: extensionSockets, includingPropertiesForKeys: nil)
            return try paths.filter { path in
                guard path.pathExtension == "sock" else { return false }
                var info = stat()
                guard lstat(path.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFSOCK else { return false }
                try validateChromeSocketPath(path)
                let fd = socket(AF_UNIX, SOCK_STREAM, 0)
                guard fd >= 0 else { throw ToolError("Could not probe Chrome extension sockets.") }
                defer { close(fd) }
                let failure = withAddress(path) { Darwin.connect(fd, $0, $1) == 0 ? 0 : errno }
                switch failure {
                case 0: return true
                case ENOENT: return false
                case ECONNREFUSED: unlink(path.path); return false
                default: throw ToolError("Could not probe Chrome extension socket \(path.lastPathComponent) (errno \(failure)).")
                }
            }
        }
    }
    private static func select(profile: String?, call: MacCall) throws -> URL {
        try validateChromeSocketPath(extensionSockets.appendingPathComponent("00000000-0000-0000.sock"))
        for _ in 0..<20 {
            try call.checkActive()
            let live: [URL]
            do { live = try liveSockets() }
            catch let error as POSIXError where error.code == .ENOENT { BrowserHost.current.rest(250_000); continue }
            if live.count == 1, profile == nil { return live[0] }
            if !live.isEmpty {
                var profiles: [(String, URL)] = [], failure: ToolError?
                for path in live {
                    do {
                        guard let id = try exchange(path, "profile", [:], timeout: 5, call: call) as? String else { throw ToolError("The Chrome extension did not identify its profile.") }
                        profiles.append((id, path))
                    } catch let error as ToolError where error.reason != .cancelled { failure = failure ?? error }
                }
                let matches = profiles.filter { $0.0 == profile }
                if matches.count == 1 { return matches[0].1 }
                if let failure { throw failure }
                throw ToolError("Specify a connected Chrome extension profile with profile. Live profile IDs: " + profiles.map(\.0).sorted().joined(separator: ", "))
            }
            BrowserHost.current.rest(250_000)
        }
        throw ToolError(extensionMissing(macConfiguration))
    }
    private static func exchange(_ path: URL, _ method: String, _ params: [String: Any], timeout: Int, call: MacCall, press: CDPPress? = nil) throws -> Any? {
        try validateChromeSocketPath(path)
        if let fake = BrowserHost.current.exchange {
            var reply: [String: Any] = [:]
            _ = try CDPPress.transmit(press, timeout: timeout, check: { try call.checkActive() }) {
                reply = fake(path, method, params, timeout)
            }
            if let err = reply.str("error") { throw chromeError(method, err) }
            return reply["result"]
        }
        guard let fd = connectSocket(path) else { throw ToolError("The selected Chrome extension host disconnected. Check that its profile is open.") }
        defer { close(fd) }
        #if canImport(HubIPC)
        if let error = extensionRefusal(of: fd, host: executablePath(of: getpid()), configuration: macConfiguration) {
            throw ToolError(error)
        }
        #endif
        let id = UUID().uuidString
        let limit = try CDPPress.transmit(press, timeout: timeout, check: { try call.checkActive() }) {
            guard writeJSONLine(fd, ["id": id, "method": method, "params": params]) else { throw ToolError("Could not send \(method) to the mac-cu Chrome extension.") }
        }
        var tv = timeval(tv_sec: limit, tv_usec: 0); setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var reply: [String: Any]?
        readLines(fd) { data in guard let a = parseJSONDict(data), a.str("id") == id else { return true }; reply = a; return false }
        guard let reply else { throw ToolError("\(method): no answer from the mac-cu Chrome extension in \(limit) seconds.", target: .reached) }
        if let err = reply.str("error") { throw chromeError(method, err) }
        return reply["result"]
    }
    private func call(_ method: String, _ params: [String: Any] = [:], timeout: Int = 30) throws -> Any? {
        try Self.exchange(endpoint, method, params, timeout: timeout, call: checkActive())
    }
    override func sendCDP(_ method: String, _ params: [String: Any], press: CDPPress?) throws -> [String: Any] {
        guard let context else { throw ToolError("Desktop input cancelled.") }
        return try Self.exchange(endpoint, "cdp", ["method": method, "params": params], timeout: 30, call: context, press: press) as? [String: Any] ?? [:]
    }
    override func records() throws -> (requests: [[String: Any]], console: [String]) {
        let log = try call("log") as? [String: Any] ?? [:]; return (log.dicts("requests") ?? [], log["console"] as? [String] ?? [])
    }
    override func tabs() throws -> String { tabList(try call("tabs") as? [[String: Any]] ?? [], current: { $0.bool("current") == true }) }
    override func currentTab() throws -> String? {
        (try call("tabs", timeout: Self.questionLimit) as? [[String: Any]])?.first { $0.bool("current") == true }?["id"].map { "\($0)" }
    }
    /// For what a call asks besides its own work.
    private static let questionLimit = 5
    /// The extension moves a tab without a look at Cancel on the debugging bar. A read of the log looks at it. A page
    /// that takes no debugger, such as chrome://, answers with another error, and it may be left.
    private func checkStopped() throws {
        do { _ = try call("log", timeout: Self.questionLimit) }
        catch let error as ToolError where error.message.contains("The user stopped mac-cu in this tab") { throw error }
        catch { return }
    }
    override func nav(_ action: String, _ arg: String) throws {
        if ["navigate", "back", "forward", "reload"].contains(action) { try checkStopped() }
        let (m, key) = ["open": ("open", "url"), "navigate": ("navigate", "url"), "select_tab": ("select", "tab"), "close_tab": ("close", "tab")][action] ?? (action, nil)
        try changing { _ = try call(m, key.map { [$0: arg] } ?? [:]) }
    }
}

// MARK: - Tool

let browserReads: Set<String> = ["tabs", "page", "screenshot", "network", "response_body", "console", "cookies", "wait"]

private func browserEngine(_ name: String?, call: MacCall, browser: String?, profile: String? = nil, action: String = "page") throws -> BrowserEngine {
    switch name ?? "apple_events" {
    case "apple_events": return try AppleEventsBrowser(name: browser ?? "com.google.Chrome", call: call)
    case "devtools": return try DevTools.connect(action: action, call: call)
    case "extension": return try ChromeExtension(profile: profile, call: call)
    default: throw ToolError("engine is \"apple_events\", \"extension\" or \"devtools\".")
    }
}
private struct BrowserPage {
    let documentID: String?, url: String, header: String, elements: [String]
    let truncated: Bool
    let textHash: String?, textLength: Int, textSection: String, fullPage: String

    init(_ page: [String: Any]) {
        documentID = page.str("documentID")
        url = page.str("url") ?? ""
        header = "Tab: \(page["title"] ?? "") — \(url) (\(page["ready"] ?? ""))"
        elements = page["elements"] as? [String] ?? []
        textHash = page.str("textHash")
        textLength = page.int("textLength") ?? 0
        let shown = page.str("text") ?? ""
        let length = shown.utf16.count
        textSection = "Text\(textLength > length ? " (first \(length) of \(textLength) characters; set text_limit for more)" : ""):\n\(shown)\(textLength > length ? "…" : "")"
        truncated = page.bool("truncated") == true
        let cut = truncated ? "\nThe page elements were cut at \(MacLimits.pageElements)." : ""
        fullPage = "\(header)\n\(elements.count) elements. Use these numbers with click and fill; read the page again after it changes.\n\(elements.joined(separator: "\n"))\(cut)\n\n\(textSection)"
    }

    func compact(since previous: BrowserPage) -> String {
        guard url == previous.url, truncated == previous.truncated else { return fullPage }
        let old = previous.elements.map { ($0.prefix { $0 != " " }, $0) }
        let new = elements.map { ($0.prefix { $0 != " " }, $0) }
        let oldByID = Dictionary(old, uniquingKeysWith: { first, _ in first })
        let newIDs = Set(new.map(\.0))
        guard old.map(\.0).filter(newIDs.contains) == new.map(\.0).filter({ oldByID[$0] != nil }) else { return fullPage }
        var changes = new.compactMap { id, line -> String? in
            guard let prior = oldByID[id] else { return "+ " + line }
            return line == prior ? nil : "~ " + line
        }
        changes += old.compactMap { id, line in newIDs.contains(id) ? nil : "- " + line }
        guard changes.count * 5 <= max(old.count, new.count) * 2 else { return fullPage }
        let sameText = textHash != nil && textHash == previous.textHash && textSection == previous.textSection
        let delta = ([header == previous.header ? "Page changes (tree:\"full\" for whole page):" : header] + changes
                     + [sameText ? "Text unchanged (\(textLength) chars)." : textSection]).joined(separator: "\n")
        return delta.utf8.count < fullPage.utf8.count ? delta : fullPage
    }
}

/// A bounded delta baseline for one connection. Only pages returned to this caller advance it.
final class BrowserPages {
    private struct Key: Hashable { let engine: String, documentID: String }
    private let lock = NSLock()
    private var pages: [Key: BrowserPage] = [:]
    private var order: [Key] = []

    func response(_ engine: BrowserEngine, args: [String: Any]) throws -> String {
        let page = BrowserPage(try engine.evaluate(pageScript(textLimit: args.int("text_limit") ?? MacLimits.pageText)) as? [String: Any] ?? [:])
        guard let documentID = page.documentID else { return page.fullPage }
        let key = Key(engine: args.str("engine") ?? "apple_events", documentID: documentID)
        return lock.withLock {
            let priorTab = order.last { $0.engine == key.engine }
            let previous = pages.updateValue(page, forKey: key)
            order.removeAll { $0 == key }
            order.append(key)
            if order.count > 32 { pages.removeValue(forKey: order.removeFirst()) }
            guard args.str("tree") != "full", priorTab == key, let previous else { return page.fullPage }
            return page.compact(since: previous)
        }
    }
}

func readPage(_ engine: BrowserEngine, textLimit: Int = 4000) throws -> (text: String, elements: [String]) {
    let page = BrowserPage(try engine.evaluate(pageScript(textLimit: textLimit)) as? [String: Any] ?? [:])
    return (page.fullPage, page.elements)
}
func performanceRows(_ rows: [[Any]], filter: String?, limit: Int) throws -> String {
    guard rows.allSatisfy({ $0.count == 5 }) else { throw ToolError("The page gave no usable list of requests.") }
    let lines = rows.map { $0.map { "\($0)" } }.filter { filter == nil || $0.last!.localizedCaseInsensitiveContains(filter!) }.suffix(limit)
        .map { "\($0[0]) status=\($0[1].isEmpty ? "?" : $0[1]) \($0[2])ms \($0[3])B \($0[4])" }
    return listing("Requests of this page from the browser's performance records (no headers or bodies; use engine devtools for those):", lines)
}

func appleTab(_ tab: String) throws -> (Int, Int) {
    let parts = tab.split(separator: ".", omittingEmptySubsequences: false)
    guard parts.count == 2, parts.allSatisfy({ $0.utf8.allSatisfy { (48...57).contains($0) } }),
          let window = Int(parts[0]), window > 0, let index = Int(parts[1]), index > 0 else {
        throw ToolError("tab is \"window.tab\" from the tabs action, for example \"1.2\".", reason: .invalidCall)
    }
    return (window, index)
}

/// Without this a call without a text, or with a number, would clear the field.
private func fillText(_ args: [String: Any]) throws -> String {
    guard let text = args.str("text") else {
        throw ToolError("fill needs \"text\", in quotes. An empty text clears the field.", reason: .invalidCall)
    }
    return text
}

func validateBrowserRequest(_ args: [String: Any], action: String) throws {
    if action == "fill" { _ = try fillText(args) }
    if action == "key", let key = args.str("key"), args.str("engine") ?? "apple_events" != "apple_events" { _ = try browserKeyEvent(key) }
    if ["network", "console"].contains(action), let limit = args["limit"] as? Int, limit < 1 {
        throw ToolError("limit must be 1 to \(Int(MacLimits.rows.upperBound)).", reason: .invalidCall)
    }
    guard ["select_tab", "select", "close_tab"].contains(action), args["tab"] != nil else { return }
    if (args.str("engine") ?? "apple_events") == "apple_events" {
        _ = try appleTab(args.str("tab") ?? "")
    } else if args.str("tab") == nil, args.int("tab") == nil {
        throw ToolError("tab must be text or a whole number.", reason: .invalidCall)
    }
}

func browserTool(_ args: [String: Any], call: MacCall) throws -> [String: Any] {
    try call.checkActive()
    if let action = args.str("action") { try validateBrowserRequest(args, action: action) }
    if args.str("engine") == "devtools", args.str("action") != nil {
        return try DevTools.command {
            try approve("Google Chrome (devtools)", bundleID: "mac-cu.devtools", call: call)
        } run: {
            try browserCommand(args, call: call)
        }
    }
    return try browserCommand(args, call: call)
}

private func browserCommand(_ args: [String: Any], call: MacCall) throws -> [String: Any] {
    try call.checkActive()
    guard let requestedAction = args.str("action") else { throw ToolError("browser needs \"action\".") }
    let action = requestedAction == "select" ? "select_tab" : requestedAction
    let engine = try browserEngine(args.str("engine"), call: call, browser: args.str("browser"), profile: args.str("profile"), action: action)
    func req(_ k: String) throws -> String {
        if let v = args.str(k), !v.isEmpty { return v }
        if let v = args[k] as? NSNumber { return v.stringValue }
        throw ToolError("\(action) needs \"\(k)\".")
    }
    func idx() throws -> Int { guard let v = args["element"] as? Int else { throw ToolError("\(action) needs \"element\" from the page action.") }; return v }
    let limit = args["limit"] as? Int ?? MacLimits.rowsDefault, wait15 = { try waitForPage(engine, selector: nil, seconds: Double(MacLimits.loadSeconds)) }
    var text: String, image: String?
    // Taken before the call: after it another tab can be the current one.
    let named = !["tabs", "quit"].contains(action), given = ["select_tab", "close_tab"].contains(action)
    // This picture is of the window. The question would be the only event that it sends to the browser.
    let isWindow = action == "screenshot" && !(engine is CDPEngine)
    var tab = !named || action == "open" ? nil : given ? try req("tab") : isWindow ? nil : try tabInUse(engine)
    switch action {
    case "tabs": text = try engine.tabs()
    case "open":
        try engine.nav(action, try req("url"))
        // A failure here is none of the call.
        tab = try? engine.openedTab()
        text = "Opened a new tab: " + (try wait15())
    case "navigate": try engine.nav(action, try req("url")); text = "Navigated: " + (try wait15())
    case "select_tab": let t = try req("tab"); try engine.nav(action, t); text = "Selected tab \(t)."
    case "close_tab": let t = try req("tab"); try engine.nav(action, t); text = "Closed tab \(t)."
    case "back", "forward", "reload": try engine.nav(action, ""); text = "\(action): " + (try wait15())
    case "js": let code = try req("code"); text = json(try engine.changing { try engine.evaluate(code) })
    case "page": text = try call.client.pages.response(engine, args: args)
    case "click": text = try engine.click(try idx())
    case "fill": text = try engine.fill(try idx(), try fillText(args))
    case "key": text = try engine.press(try req("key"))
    case "wait": text = try waitForPage(engine, selector: args.str("selector"), seconds: args.dbl("seconds") ?? MacLimits.pageWaitDefault)
        if args["wait"] != nil, args["seconds"] == nil {
            text += "\nThe page had up to 10 seconds. wait is the time in the queue; seconds is the time for the page."
        }
    case "screenshot":
        guard let jpeg = try engine.screenshot(call: call) else {
            let message = "No screenshot of the browser window."
            throw ToolError(engine is CDPEngine ? message : noScreenshot(message, call: call))
        }
        (image, text) = (jpeg, "Screenshot of the \(engine is CDPEngine ? "page" : "browser window").")
    case "network": text = try engine.network(filter: args.str("filter"), limit: limit)
    case "response_body": text = try engine.responseBody(try req("request_id"))
    case "console": text = try engine.console(limit: limit)
    case "cookies": text = try engine.cookies()
    case "quit": try engine.quit(); text = "Closed the devtools Chrome."
    default: throw ToolError("Unknown browser action \"\(action)\".")
    }
    if args.bool("read") == true, ["click", "fill", "key", "navigate", "select_tab"].contains(action) {
        do { text += "\n\n" + (try call.client.pages.response(engine, args: args)) }
        catch { text += "\n\nPage read failed: " + ((error as? ToolError)?.message ?? error.localizedDescription) }
    }
    if action != "quit", let pid = engine.pid, let app = BrowserHost.current.app(pid) {
        let s = call.client.desktop.session(app)
        if let w = frontWindow(of: s) { text = "Window: \"\(string(w, kAXTitleAttribute) ?? "")\", App: \(s.name).\n" + text }
    }
    var content: [[String: Any]] = [["type": "text", "text": text]]
    if let image { content.append(["type": "image", "data": image, "mimeType": "image/jpeg"]) }
    if named {
        // A failure here is none of the call, which is done.
        let after = browserReads.contains(action) ? .success(tab) : Result { try engine.currentTab() }
        var lines = tab.map { ["Tab: \($0)"] } ?? []
        let isElsewhere = engine.isInAnotherWindow
        if case .success(let now) = after, now != tab || isElsewhere {
            lines.append(now.map { "The current tab is \($0)\(isElsewhere ? ", in another window" : "")." } ?? "No tab is selected.")
        }
        if !lines.isEmpty { content.append(["type": "text", "text": lines.joined(separator: "\n")]) }
    }
    return ["content": content]
}

/// The tab for the answer. A browser that cannot name it fails in the call itself, with a better text.
func tabInUse(_ engine: BrowserEngine) throws -> String? {
    do { return try engine.currentTab() }
    catch let error as ToolError where error.reason == .partialExecution {
        throw ToolError("The browser did not answer the question for its current tab. Nothing else was sent.", reason: .resourceBusy)
    } catch let error as ToolError where [.cancelled, .resourceBusy].contains(error.reason) { throw error }
    catch { return nil }
}
