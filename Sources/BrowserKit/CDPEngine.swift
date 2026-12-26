// Engines that drive a page through the Chrome DevTools Protocol.
// Moved from mac-pilot 6965390 mac-cu-src/Browser.swift (see THIRD_PARTY_NOTICES.md).
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// What the `browser` tool asks of an engine. `extension` (BH-4) conforms later.
public protocol BrowserEngine: AnyObject {
    /// The browser's name in results, for example "Google Chrome".
    var appName: String { get }
    /// The browser process the engine drives, when it has one.
    var pid: pid_t? { get }
    func evaluate(_ expression: String) throws -> Any?
    func tabs() throws -> String
    /// `open`, `navigate`, `select_tab`, `close_tab`, `back`, `forward` or `reload` with its url or tab id.
    func nav(_ action: String, _ argument: String) throws
    func click(_ element: Int) throws -> String
    func fill(_ element: Int, _ text: String) throws -> String
    func press(_ combination: String) throws -> String
    /// A base64 JPEG in CSS pixels, or nil when there is no picture.
    func screenshot() throws -> String?
    func network(filter: String?, limit: Int) throws -> String
    func responseBody(_ requestID: String) throws -> String
    func console(limit: Int) throws -> String
    func cookies() throws -> String
    func quit() throws
    /// One read of the page as `BrowserPage` takes it. CDP engines run `pageScript` in their isolated world.
    func pageData(textLimit: Int) throws -> [String: Any]
    /// The `js` action: the caller's code. An engine that cannot run it without leaving traces in the page refuses.
    func runJS(_ code: String) throws -> Any?
}
public extension BrowserEngine {
    func runJS(_ code: String) throws -> Any? { try evaluate(code) }
    func pageData(textLimit: Int) throws -> [String: Any] { try evaluate(pageScript(textLimit: textLimit)) as? [String: Any] ?? [:] }
}

/// BrowserHub's isolated world in the selected tab: its execution context and the token set in it when it was made.
public struct IsolatedWorld: Codable, Equatable, Sendable {
    public let context: Int
    public let token: String
    public init(context: Int, token: String) { (self.context, self.token) = (context, token) }
}

/// The browser side of a CDP engine: commands for the selected tab, what was recorded there, and tab management.
/// It never sends `Runtime.enable`, which pages can detect.
public protocol CDPTransport: AnyObject {
    /// The isolated world of the selected tab that this or an earlier BrowserHub process made, if any.
    var world: IsolatedWorld? { get set }
    var appName: String { get }
    var pid: pid_t? { get }
    /// Sends `method` to the selected tab's session. Throws `.missingTab` when the tab is gone.
    func cdp(_ method: String, _ params: [String: Any]) throws -> [String: Any]
    /// Requests seen since the transport attached to the selected tab.
    func requests() throws -> [[String: Any]]
    func tabs() throws -> String
    func nav(_ action: String, _ argument: String) throws
    func quit() throws
}

/// WKWebView knows its window presentation independently of document.visibilityState.
public protocol BrowserWindowFeedback {
    /// Why the page takes no input and what helps, or nil while its window is shown.
    func hidden() throws -> String?
    func settleInput()
    func takeDialogs() -> [String]
}

private let cdpKeys: [String: (String, Int)] = [
    "enter": ("Enter", 13), "return": ("Enter", 13), "tab": ("Tab", 9), "escape": ("Escape", 27), "esc": ("Escape", 27),
    "backspace": ("Backspace", 8), "delete": ("Delete", 46), "space": ("Space", 32), "up": ("ArrowUp", 38), "down": ("ArrowDown", 40),
    "left": ("ArrowLeft", 37), "right": ("ArrowRight", 39), "pageup": ("PageUp", 33), "pagedown": ("PageDown", 34), "home": ("Home", 36), "end": ("End", 35),
]

/// Page actions over CDP. Scripts run only in an isolated world, so the page's own scripts cannot see them, and input
/// goes only through `Input.*`, so every event the page gets is trusted. Nothing is dispatched or clicked by script.
public final class CDPEngine: BrowserEngine {
    public let transport: CDPTransport
    private let afterInteraction: (() throws -> Void)?
    var expectedDocument: String?
    private var dispatched = false {
        didSet { if dispatched { hasSent = true } }
    }
    /// The action of the caller on the new list, for the text of a refusal. The old names keep the text of the engine.
    private var action: String?
    /// Whether input, the caller's script or its navigation went out in this call.
    private var hasSent = false
    /// What a click or a fill sent so far, and whether its last input went out: the button of a click, the text of a
    /// fill. An action that stopped before it did only a part.
    private var steps: [String] = []
    private var finished = false
    public init(_ transport: CDPTransport, afterInteraction: (() throws -> Void)? = nil) {
        self.transport = transport
        self.afterInteraction = afterInteraction
    }

    func begin(_ action: String?) { (self.action, hasSent) = (action, false) }

    /// A transport refuses with `stale_ref` only when control changed hands. It sees one command, so it cannot know
    /// what the caller asked for and what went out before.
    private func sending<T>(_ body: () throws -> T) throws -> T {
        do { return try body() }
        catch let error as BrowserError where error.code == "stale_ref" && !error.commandDispatched && action != nil {
            let what = hasSent ? "during this \(action ?? ""). Nothing more was sent." : "while this \(action ?? "") waited. Nothing was sent."
            throw BrowserError(error.kind, "Control of this session changed hands " + what + " Read the page again and decide anew.",
                               sent: error.sent, code: error.code)
        }
    }

    /// A script or input may navigate even when it fails. Check before returning its value or reading the page.
    private func interaction<T>(_ action: String, menu: Bool = false, _ body: () throws -> T) throws -> T {
        (dispatched, finished, steps) = (false, false, [])
        let result = Result { try body() }
        do {
            if case let .failure(error as BrowserError) = result, error.code == "human_required" { throw error }
            try afterInteraction?()
            return try result.get()
        } catch let error as BrowserError {
            if expectedDocument != nil, !finished, !steps.isEmpty { throw error.afterSteps(action, steps) }
            guard dispatched else { throw error }
            var note: String?
            if case let .success(value) = result, action != "js" { note = value as? String }
            throw error.afterDispatch(action, result: note, menu: menu)
        }
    }

    /// A successful send or a lost reply counts. A lease, policy or target refusal before send does not.
    private func input(_ method: String, _ params: [String: Any]) throws {
        do {
            _ = try cdp(method, params)
            dispatched = true
        } catch let error as BrowserError {
            dispatched = dispatched || error.commandDispatched || !error.sent.isEmpty
            throw error
        }
    }

    public func runJS(_ code: String) throws -> Any? {
        try interaction("js") { try evaluate(code, script: true) }
    }

    public var appName: String { transport.appName }
    public var pid: pid_t? { transport.pid }
    private func cdp(_ method: String, _ params: [String: Any]) throws -> [String: Any] {
        try BrowserContext.current.checkConnected()
        let reply = try sending { try transport.cdp(method, params) }
        if method.hasPrefix("Input.") { hasSent = true }
        return reply
    }

    public func tabs() throws -> String {
        try BrowserContext.current.checkConnected()
        return try transport.tabs()
    }
    public func nav(_ action: String, _ argument: String) throws {
        try BrowserContext.current.checkConnected()
        try sending { try transport.nav(action, argument) }
        hasSent = true
    }
    public func quit() throws {
        try BrowserContext.current.checkConnected()
        try sending { try transport.quit() }
    }

    /// Sends a press and its release. The release belongs to this press alone: it goes out once when the press went
    /// out, also when its reply was lost or the caller left, and never without it.
    private func pair(_ method: String, down: [String: Any], up: [String: Any]) throws {
        let caller = BrowserContext.current
        do { try input(method, down) }
        catch let error as BrowserError {
            if error.commandDispatched || !error.sent.isEmpty { _ = try? caller.releasing { try cdp(method, up) } }
            throw error
        }
        try caller.releasing { try input(method, up) }
        try caller.checkConnected()
    }

    /// Thrown first in a context that is not BrowserHub's world, before anything else runs. A thrown primitive calls no
    /// page constructor. Context ids can be reused after the tab changes process, so every call checks.
    private static let otherWorld = "BrowserHub: not its world"

    private func isolatedWorld(renew: Bool) throws -> IsolatedWorld {
        if !renew, let world = transport.world { return world }
        guard let frame = try cdp("Page.getFrameTree", [:]).dict("frameTree")?.dict("frame")?.str("id"),
              let context = try cdp("Page.createIsolatedWorld", ["frameId": frame, "worldName": "BrowserHub"]).int("executionContextId")
        else { throw BrowserError(.browser, "Could not make an isolated world in the page.") }
        let world = IsolatedWorld(context: context, token: UUID().uuidString)
        _ = try cdp("Runtime.evaluate", ["expression": "globalThis.__bhWorld = \(jsString(world.token)); 0", "contextId": context, "returnByValue": true])
        transport.world = world
        return world
    }

    /// Evaluates `expression` in BrowserHub's isolated world of the selected tab and returns its JSON value.
    /// The world shares the DOM with the page but none of its JavaScript globals.
    public func evaluate(_ expression: String) throws -> Any? {
        try evaluate(expression, script: false)
    }

    private func evaluate(_ expression: String, script: Bool) throws -> Any? {
        for attempt in 0..<2 {
            let world = try isolatedWorld(renew: attempt > 0)
            let r: [String: Any]
            do {
                r = try cdp("Runtime.evaluate", ["expression": "if (globalThis.__bhWorld !== \(jsString(world.token))) throw \(jsString(Self.otherWorld));\n" + expression,
                                                 "contextId": world.context, "returnByValue": true, "awaitPromise": true, "replMode": true])
            } catch let error as BrowserError {
                // A navigation can destroy the context after the script changed the page.
                if error.contextMissing && !error.commandDispatched && error.sent.isEmpty { continue }
                if script && error.commandDispatched { dispatched = true }
                throw error
            }
            if r.dict("exceptionDetails")?.dict("exception")?.str("value") == Self.otherWorld { continue }
            if script { dispatched = true }
            if let d = r.dict("exceptionDetails") {
                throw BrowserError(.javascript, "JavaScript error: \(d.dict("exception")?["description"] ?? d["text"] ?? "")")
            }
            return r.dict("result")?["value"]
        }
        throw BrowserError(.browser, "Could not reach BrowserHub's isolated world in the page. Read the page again.")
    }
    public func screenshot() throws -> String? {
        let dpr: Double
        do { dpr = try evaluate("window.devicePixelRatio") as? Double ?? 1 }
        catch let error as BrowserError where error.code == "policy_blocked" { throw error }
        catch { dpr = 1 }
        guard let jpeg = try cdp("Page.captureScreenshot", ["format": "jpeg", "quality": 70]).str("data") else { return nil }
        guard dpr.isFinite, dpr > 1.05, let data = Data(base64Encoded: jpeg) else { return jpeg }
        return scaledJPEG(data, by: 1 / dpr) ?? jpeg
    }
    public func responseBody(_ requestID: String) throws -> String {
        let r = try cdp("Network.getResponseBody", ["requestId": requestID]), body = r.str("body") ?? ""
        if r.bool("base64Encoded") == true { return "Binary body, \(body.count * 3 / 4) bytes." }
        return body.count > 20_000 ? String(body.prefix(20_000)) + "\n… (first 20000 of \(body.count) characters)" : body
    }
    static func validateNetworkLimit(_ limit: Int?) throws {
        guard let limit, (1...500).contains(limit) else {
            throw BrowserError(.invalidRequest, "Give network a limit from 1 to 500.", code: "invalid_arguments")
        }
    }
    public func network(filter: String?, limit: Int) throws -> String {
        try Self.validateNetworkLimit(limit)
        let rows = try transport.requests().filter { filter == nil || ($0.str("url") ?? "").localizedCaseInsensitiveContains(filter!) }
        return listing("Requests since BrowserHub connected to this tab (request id first; use it with response_body):", rows.suffix(limit).map { r in
            "\(r["id"] ?? "") \(r["method"] ?? "") \(r["status"] ?? r["failed"].map { "failed: \($0)" } ?? "pending") \(r["type"] ?? "") \(r["url"] ?? "")\(r["mime"].map { " (\($0))" } ?? "")"
        })
    }
    /// Console messages need `Runtime.enable`, which pages can detect, so BrowserHub does not collect them.
    public func console(limit: Int) throws -> String {
        throw BrowserError(.unsupported, "console needs Runtime.enable, which pages can detect. BrowserHub does not read console messages; use js to read page state.")
    }
    /// The cookies of this tab without their values, for routes whose results an agent reads.
    public func cookieNames() throws -> String {
        listing("Cookies of this tab (values hidden):", (try cdp("Network.getCookies", [:]).dicts("cookies") ?? []).map { c in
            let fl = [c.bool("httpOnly") == true ? "HttpOnly" : nil, c.bool("secure") == true ? "Secure" : nil].compactMap { $0 }.joined(separator: " ")
            return "\(c["name"] ?? "") domain=\(c["domain"] ?? "") \(fl)"
        })
    }
    public func cookies() throws -> String {
        listing("Cookies of this tab:", (try cdp("Network.getCookies", [:]).dicts("cookies") ?? []).map { c in
            let v = "\(c["value"] ?? "")"
            let fl = [c.bool("httpOnly") == true ? "HttpOnly" : nil, c.bool("secure") == true ? "Secure" : nil].compactMap { $0 }.joined(separator: " ")
            return "\(c["name"] ?? "")=\(v.count > 60 ? v.prefix(60) + "…" : v) domain=\(c["domain"] ?? "") \(fl)"
        })
    }

    /// Clicks the center of element `index` with real mouse events. Refuses, before any input, an element that is
    /// detached, hidden, sizeless or covered, one whose target changes on hover, and any element of a tab that is not
    /// shown (it takes no mouse events, and a script click would be an untrusted event). An element of a same-origin
    /// frame is hit-tested in every document from the page down to it. A tab the click opened is named in the result.
    public func click(_ index: Int) throws -> String {
        try interaction("click") { try clickAndReportTabs(index) }
    }

    private func clickAndReportTabs(_ index: Int) throws -> String {
        let before = tabIDs()
        let (text, link) = try finishing { try clickElement(index) }
        guard let before else { return text }
        // Only a link waits for its tab, at most 200 ms; other clicks look once.
        var opened = Set<String>()
        for attempt in 0..<(link ? 5 : 1) {
            if attempt > 0 { usleep(50_000) }
            opened = (tabIDs() ?? before).subtracting(before)
            if !opened.isEmpty { break }
        }
        return opened.isEmpty ? text : text + " (opened tab \(opened.sorted().joined(separator: ", ")); use select_tab to switch)"
    }

    /// The tab ids of the tab list, or nil when the engine has none to give.
    private func tabIDs() -> Set<String>? {
        guard let list = try? transport.tabs(), list.hasPrefix("Tabs") else { return nil }
        return Set(list.split(separator: "\n").dropFirst().compactMap { $0.split(separator: " ").first.map(String.init) })
    }

    /// Why the page of a browser that knows its window takes no input, or nil. A covered window counts as shown for
    /// the window but not for its page. The old lists ask only the window.
    func unseen() throws -> String? {
        if let reason = try (transport as? BrowserWindowFeedback)?.hidden() { return reason }
        guard action != nil else { return nil }
        return try evaluate("document.visibilityState === 'hidden'") as? Bool == true ? UnseenPage.webKit : nil
    }

    /// The click of `click`, and whether the element is in a link (which may open a tab).
    private func clickElement(_ index: Int) throws -> (text: String, link: Bool) {
        let window = transport as? BrowserWindowFeedback, isNew = action != nil
        let hidden = !isNew ? UnseenPage.earlierClick : window == nil ? UnseenPage.tab : UnseenPage.webKit
        func hitTest(afterMove: Bool = false) throws -> [String: Any] {
            // The page cannot see that its window left the screen before WebKit tells it.
            if isNew, let reason = try window?.hidden() { throw BrowserError(.refused, reason) }
            let result = try evaluate(elementScript(index, """
                const covered = hit => 'Element \(index) is covered by ' + hit.localName + classHint(hit) +
                  ' "' + cut(String(hit.getAttribute('aria-label') || hit.textContent || '').replace(/\\s+/g, ' ').trim(), 40) + '".' +
                  (inOverlay(hit) ? ' Dismiss the overlay first (click its close control or press Escape).' : '');
                function center() {
                  const chain = frameChain(el);
                  if (!el.isConnected || !chain) return 'Element \(index) is detached.';
                  const r = el.getBoundingClientRect();
                  if (!r.width || !r.height || !el.checkVisibility({checkOpacity:true, checkVisibilityCSS:true}))
                    return 'Element \(index) is hidden or has no size.';
                  let x = r.left + r.width / 2, y = r.top + r.height / 2;
                  const points = [[el.ownerDocument, x, y, el]];
                  for (const frame of chain) {
                    const b = frame.getBoundingClientRect();
                    x += b.left + (frame.clientLeft || 0); y += b.top + (frame.clientTop || 0);
                    points.push([frame.ownerDocument, x, y, frame]);
                  }
                  for (let i = points.length - 1; i >= 0; i--) {
                    const [doc, px, py, target] = points[i], hit = doc.elementFromPoint(px, py);
                    if (!hit) return 'No hit at the center of element \(index).';
                    if (hit !== target && !target.contains(hit)) return covered(hit);
                  }
                  return {x, y, documentID:state?.id, link: !!(el.closest && el.closest('a[href],area[href]'))};
                }
                if (document.visibilityState === 'hidden') return \(jsString(hidden));
                return center();
                """, scroll: !afterMove, document: expectedDocument))
            guard let point = result as? [String: Any] else { throw elementRefusal(result as? String ?? "Could not hit-test element \(index).") }
            return point
        }
        let point = try hitTest()
        guard let x = point.dbl("x"), let y = point.dbl("y"), x.isFinite, y.isFinite, let document = point.str("documentID")
        else { throw BrowserError(.refused, "Could not identify the click target. Read the page again.") }
        try step("moved the pointer to element \(index)") {
            _ = try cdp("Input.dispatchMouseEvent", ["type": "mouseMoved", "x": x, "y": y])
        }
        let afterHover = try hitTest(afterMove: true)
        guard afterHover.dbl("x") == x, afterHover.dbl("y") == y, afterHover.str("documentID") == document else {
            throw BrowserError(.refused, "Could not confirm the click target after hover.")
        }
        func button(_ type: String) -> [String: Any] { ["type": type, "x": x, "y": y, "button": "left", "clickCount": 1] }
        try step("clicked element \(index)") {
            try pair("Input.dispatchMouseEvent", down: button("mousePressed"), up: button("mouseReleased"))
        }
        return (String(format: "clicked at (%.0f, %.0f)", x.rounded(.towardZero), y.rounded(.towardZero)), point.bool("link") == true)
    }

    /// Replaces the text of a text field the way a person does: a real click on it (refused when covered), cmd+a, then
    /// the text as one trusted insertion, or Backspace for empty text. Select menus are refused: choosing an option
    /// needs the native menu or a script change, and a script change is not trusted input.
    public func fill(_ index: Int, _ text: String) throws -> String {
        try interaction("fill") { try fillField(index, text) }
    }

    func choose(_ index: Int, _ option: String) throws -> String {
        try interaction("fill", menu: true) {
            let expression = elementScript(index, optionScript(option), scroll: false, document: expectedDocument)
            let value = try evaluate(expression, script: true)
            do { return try selectionResult(value) }
            catch { dispatched = false; throw error }
        }
    }

    private func fillField(_ index: Int, _ text: String) throws -> String {
        let kind = try evaluate(elementScript(index, "return el.localName === 'select' ? 'select' : el.isContentEditable || el.localName === 'textarea' || (el.localName === 'input' && !/^(submit|button|reset|image|checkbox|radio|file|range|color|hidden)$/.test(el.type)) ? 'field' : 'other';", scroll: false, document: expectedDocument))
        switch kind as? String {
        case "field": break
        case "select": throw BrowserError(.unsupported, "fill cannot choose an option of a select menu with trusted input. Click it and use key (ArrowDown, Enter).")
        case "other": throw BrowserError(.invalidRequest, "Element \(index) is not a text field.")
        default: throw elementRefusal(kind as? String ?? "Could not identify element \(index). Read the page again.")
        }
        _ = try clickElement(index)
        try confirmDocument()
        try step("pressed cmd+a") { _ = try sendKey("cmd+a") }
        try confirmDocument()
        try finishing {
            if text.isEmpty { _ = try sendKey("Backspace") } else {
                try input("Input.insertText", ["text": text])
            }
        }
        return "filled"
    }

    /// Records a step whose input went out, also when it failed after that.
    private func step(_ name: String, _ body: () throws -> Void) throws {
        let before = dispatched
        dispatched = false
        defer { dispatched = before || dispatched }
        do { try body() }
        catch let error as BrowserError {
            if dispatched || error.commandDispatched { steps.append(name) }
            throw error
        }
        steps.append(name)
    }

    /// Runs the last step of an action. The action is whole when input of this step went out.
    private func finishing<T>(_ body: () throws -> T) rethrows -> T {
        let before = dispatched
        dispatched = false
        defer { (finished, dispatched) = (dispatched, before || dispatched) }
        return try body()
    }

    /// The click or the shortcut can move the page. The rest of a fill must not reach the next document.
    private func confirmDocument() throws {
        guard let expectedDocument else { return }
        guard try evaluate(currentDocumentScript) as? String == expectedDocument else { throw elementRefusal(documentChanged) }
    }

    public func press(_ combination: String) throws -> String {
        try interaction("key") { try sendKey(combination) }
    }

    private func sendKey(_ combination: String) throws -> String {
        let down = try Self.keyDown(combination)
        var up = down
        up["type"] = "keyUp"
        up["text"] = nil
        try pair("Input.dispatchKeyEvent", down: down, up: up)
        return "pressed \(combination)"
    }

    /// The event that presses `combination`. Throws for a name that no engine of this kind has.
    static func keyDown(_ combination: String) throws -> [String: Any] {
        var parts = combination.components(separatedBy: "+")
        if combination.hasSuffix("+") { parts = parts.dropLast(2) + ["+"] }
        let name = parts.removeLast(), lower = name.lowercased().replacingOccurrences(of: "arrow", with: "")
        let modBits = ["alt": 1, "option": 1, "ctrl": 2, "control": 2, "cmd": 4, "command": 4, "meta": 4, "shift": 8]
        var mods = 0
        for m in parts where !m.isEmpty {
            guard let b = modBits[m.lowercased()] else { throw BrowserError(.invalidRequest, "Unknown modifier \"\(m)\" in \"\(combination)\". Use cmd, ctrl, alt or shift.") }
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
            throw BrowserError(.invalidRequest, "Unknown key \"\(name)\". Use Enter, Tab, Escape, Backspace, Delete, Space, ArrowUp/Down/Left/Right, PageUp, PageDown, Home, End, or one character.")
        }
        let edits = ["a": "selectAll", "c": "copy", "x": "cut", "v": "paste", "z": mods & 8 == 0 ? "undo" : "redo"]
        if mods & 4 != 0, let cmd = edits[lower] { ev["commands"] = [cmd] }
        ev["type"] = ev["text"] == nil ? "rawKeyDown" : "keyDown"
        return ev
    }
}

/// Scales a JPEG by `factor` and encodes it again at quality 0.7.
private func scaledJPEG(_ data: Data, by factor: Double) -> String? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
    let width = max(1, Int((Double(image.width) * factor).rounded())), height = max(1, Int((Double(image.height) * factor).rounded()))
    guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
    context.interpolationQuality = .high
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    let out = NSMutableData()
    guard let scaled = context.makeImage(),
          let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
    CGImageDestinationAddImage(dest, scaled, [kCGImageDestinationLossyCompressionQuality: 0.7] as CFDictionary)
    return CGImageDestinationFinalize(dest) ? (out as Data).base64EncodedString() : nil
}
