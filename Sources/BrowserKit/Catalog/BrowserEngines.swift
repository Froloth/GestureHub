import ABCore
import HubCatalog

extension BrowserOperation {
    static let browser = Parameter(
        "browser", .string,
        "Chrome, Safari, Chromium, Brave, Edge, Vivaldi, Arc, Opera, a local app name or a compatible bundle ID. "
            + "Firefox cannot execute JavaScript through Apple Events.").with { value in
                value.fallback = "chrome"
                value.command = [.option("--browser")]
    }
    static let oldExtensionProfile = Parameter(
        "profile", .string,
        "Connected Chrome extension profile ID. Omit to get IDs in the error if several are connected.").with { value in
            value.command = [.option("--profile")]
    }

    static let extensionProfile = Parameter("extension_profile", .string, oldExtensionProfile.description)
        .with { $0.old = ["profile"] }

    var backendFields: [Parameter] {
        var fields = [BrowserCatalog.session]
        if action != "control" {
            fields.append(BrowserCatalog.profile.with { field in
                if action == "capabilities" { field.description = "Accepted for compatibility. Ignored for capabilities." }
            })
            fields.append(BrowserCatalog.presentation)
        }
        if element {
            fields.append(Parameter(
                "ref", .string,
                "Paste the page ref. It binds the backend, session, control generation and document. "
                    + "Without it, the same connection must have read this page.").with { value in
                        value.command = [.option("--ref")]
            })
        }
        return fields
    }

    func variant(_ engine: String) -> Variant {
        var fields: [Parameter] = switch engine {
        case "extension": [Self.extensionProfile]
        case "apple_events": [Self.browser]
        case "devtools": []
        default: backendFields
        }
        if engine == "webkit", element || action == "key" {
            fields = fields.map { field in
                field.name == "presentation" ? field.with { $0.type = .choice(["visible"]) } : field
            }
        }
        if element, !BrowserCatalog.routed.contains(engine) {
            fields.append(Parameter("ref", .string, "Use the ref from page to reject another document."))
        }
        let choice = engine == "chromium" ? BrowserCatalog.chromium : Choice(engine)
        return Variant(choice, detail(engine, old: false), fields).with { value in
            value.needs = [.engine([engine])] + requirements(engine)
            value.keywords = Self.synonyms[engine] ?? []
            if engine == "extension", action == "tabs" { value.keywords += ["logged in session", "existing Chrome tabs"] }
        }
    }

    private static let synonyms = [
        "chromium": ["pinned Chromium", "headless"],
        "webkit": ["WKWebView", "offscreen", "visible window"],
        "apple_events": ["Apple Events", "Safari", "real keyboard", "signed in"],
        "extension": ["signed in Chrome", "Chrome extension"],
        "devtools": ["dedicated Chrome", "debug port"]
    ]

    /// Without it only tabs, navigation and the switch of tabs work through Apple Events.
    private var scripted: Bool {
        !["tabs", "open", "navigate", "select_tab", "close_tab", "reload", "back", "forward"].contains(action)
    }

    func requirements(_ engine: String, old: Bool = false) -> [Requirement] {
        var needs = old ? [] : [BrowserNeed.approvals[engine]].compactMap(\.self)
        if engine == "apple_events" {
            needs.append(BrowserNeed.automation)
            if scripted { needs.append(BrowserNeed.script) }
            if action == "fill", !old {
                needs += [BrowserNeed.typing, BrowserNeed.typingWindow]
            } else if element || action == "key" {
                needs += [BrowserNeed.accessibility, BrowserNeed.uncovered]
            }
            if action == "screenshot" { needs += [BrowserNeed.accessibility, BrowserNeed.recording, BrowserNeed.shown] }
        }
        if engine == "devtools" { needs.append(BrowserNeed.chrome) }
        if engine == "extension" { needs.append(BrowserNeed.connected) }
        // These two look at the build and at the lease. They start no browser.
        if engine == "chromium", !BackendActions.backendOnly.contains(action) { needs.append(BrowserNeed.chromium) }
        if engine == "automated_chrome", action != "quit" { needs.append(BrowserNeed.anyChrome) }
        let existing = ["quit", "control"].contains(action) || (engine == "webkit" && action == "tabs")
        if managed(engine), existing { needs.append(BrowserNeed.session) }
        if engine == "webkit", element || (action == "key" && !old) { needs.append(BrowserNeed.visible) }
        if managed(engine), writing || BackendActions.privateReads.contains(action) { needs.append(BrowserNeed.control) }
        return needs
    }

    /// The engines of the old names, each with its own live state. Their entry is flat.
    var ways: [Way] {
        engines.map { engine in
            Way((BrowserCatalog.routed.contains(engine) ? "backend " : "engine ") + engine,
                [.engine([engine])] + requirements(engine, old: true))
        }
    }

    private func managed(_ engine: String) -> Bool {
        BrowserCatalog.routed.contains(engine) || engine == "automated_chrome"
    }

    func detail(_ engine: String, old: Bool) -> String {
        var parts = [context(engine), feature(engine, old: old), tabNote(engine), safety(engine, old: old)]
        if !old, element || action == "key" {
            if engine == "extension" { parts.insert("Connect the extension in the target Chrome profile first.", at: 0) }
            if engine == "webkit" { parts.insert("Input requires a visible WebKit session.", at: 0) }
        }
        if old {
            if action == "js", engine == "extension" {
                parts.append("For signed-in main-world js use mac-cu browser js with engine extension.")
            }
            for need in requirements(engine, old: true) {
                switch need {
                case .permission(let text), .state(let text): parts.append("Needs " + text + ".")
                default: break
                }
            }
        }
        return parts.filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func context(_ engine: String) -> String {
        switch engine {
        case "chromium": "Pinned Chromium shares sessions with legacy automated_chrome and browserctl. "
            + "An open session refuses a different executable, profile or presentation. Both tabs and open start "
            + "a missing session with the requested profile and presentation. Sessions started without a "
            + "profile by automated_chrome or browserctl open are temporary."
        case "automated_chrome": "Opens on demand except quit. Without a named profile a new session is temporary."
        case "webkit": "WKWebView, separate from Safari. With agent control, alerts close, confirms answer false "
            + "and prompts return null. Results include the dialog kind, text and answer. No network inspection."
        case "extension": "Signed-in Chrome. Starts on the active tab of the last used window and stays there "
            + "when the user switches. Check * in tabs and change it with select_tab. If the user cancels "
            + "Chrome's debugging bar, that tab is refused. Tell the user."
        case "apple_events": "Page actions need JavaScript from Apple Events. If off, ask the user to allow it. "
            + "Without it only tabs and navigation work, except back and forward in Safari. Readiness is unchecked "
            + "when off. Input can raise the window and uses real keys and mouse."
        default: "Even tabs opens visible Google Chrome with a separate persistent profile and loopback port. "
            + "Sites can detect automation. If tabs shows no *, use open or select_tab before page commands."
        }
    }

    private func safety(_ engine: String, old: Bool) -> String {
        let chrome = ["chromium", "automated_chrome"].contains(engine)
        var notes = [chrome ? BrowserCatalog.policy : "Cannot enforce client domain or script limits."]
        if managed(engine) { notes.append(BrowserCatalog.idle) }
        if old, !BrowserCatalog.routed.contains(engine), element || action == "page" {
            notes.append("No ref. All clients share the selected tab. Read page directly before click or fill "
                + "and check title and URL. Numbers act on the currently selected tab.")
        }
        if chrome {
            notes.append(automation(old: old))
        } else if engine != "webkit" {
            notes.append("A dialog blocks page calls. After timeout ask a person to close it. Do not repeat input.")
        }
        if !chrome { notes.append("No CAPTCHA detection, file attachment or download tracking. Ask a person.") }
        return notes.joined(separator: " ")
    }

    private func automation(old: Bool) -> String {
        let command = old ? "browserctl " : "chromium command "
        var text = "The launcher disables AutomationControlled. Sites can still detect automation. "
            + "A dialog can block page actions. A click opening one was sent. Do not repeat it. Use "
            + command + "dialog dismiss or, on an allowed page, dialog accept. For files use "
            + command + "upload or download list."
        if ["click", "fill", "key", "js", "page", "open", "navigate", "back", "forward", "reload"].contains(action) {
            text += old ? " human_required means a person has control or the page needs a human check. Ask the user, "
                + "wait for handback and read page again. Either this error or a policy refusal may follow sent "
                + "input. Check the result before retrying."
                : " human_required or a policy refusal may follow sent input. Check the result before retrying."
        }
        let more = ["fill": "select", "page": "snapshot for accessibility and frame refs",
                    "js": old ? "eval --main-world" : "eval with main_world",
                    "screenshot": old ? "screenshot --full" : "screenshot with full"]
        if let next = more[action] { text += " In a pinned session use " + command + next + "." }
        return text
    }

    private func tabNote(_ engine: String) -> String {
        guard ["tabs", "select_tab", "close_tab", "open"].contains(action) else { return "" }
        switch engine {
        case "apple_events": return "Use window.tab positions, e.g. 1.1. Selecting moves that window to the front."
        case "extension": return "Use Chrome's numeric tab ID as a string."
        case "devtools": return "Use the target ID. The marked tab is BrowserHub's selection."
        case "webkit": return "Use wN IDs. A popup may need explicit selection."
        default: return "Use tN IDs. These differ from element and frame refs."
        }
    }

    private func feature(_ engine: String, old: Bool) -> String {
        let apple = engine == "apple_events"
        switch action {
        case "back" where engine == "apple_events", "forward" where engine == "apple_events":
            return "Apple Events does not expose the history index. Check page to see whether it moved."
        case "click", "fill", "key": return inputDetail(engine, old: old)
        case "cookies": return cookieDetail(engine, old: old)
        case "js": return scriptDetail(engine) + (old ? "" : " Where js runs, it can read localStorage for this origin.")
        case "navigate", "open": return managed(engine) ? "Only http, https or about:blank." : ""
        case "network": return apple ? "Performance entries only, without request IDs, headers or bodies."
            : (managed(engine) ? "Uses retained tab traffic. " : Self.attached(engine))
                + "Copy the request ID for response_body. "
                + (managed(engine) ? BrowserCatalog.frameGap : BrowserCatalog.crossSite)
        case "page": return pageDetail(engine, old: old)
        case "screenshot": return apple ? "Captures the browser window." : "Captures the page viewport."
        case "control": return engine == "webkit" ? "Taking control shows the window. Release hides offscreen windows."
            : "Taking control keeps the same page unless a person requests a headed relaunch."
        default: return ""
        }
    }

    private func inputDetail(_ engine: String, old: Bool) -> String {
        if engine == "apple_events" {
            let read = "Read page first in the same front window. "
            if action == "key" { return read + "Also accepts F1-F12 and forwarddelete. Check the keyboard layout." }
            if action == "fill" { return read + "Text needs an ASCII input source. No newline in a one-line field." }
            return read + "A changed window or covered target can stop input."
        }
        if action == "key" {
            let keys = "No F1-F12 or forwarddelete spelling. Delete is supported. "
            if old { return keys + "A hidden page may receive a key without verification." }
            if engine == "webkit" { return keys + "Choose visible." }
            return keys + (managed(engine) ? "The selected tab can receive keys offscreen. Hidden tabs are refused."
                : "Select the tab first. Hidden tabs are refused.")
        }
        if engine == "webkit" { return "Offscreen click and fill are refused. Choose visible." }
        if action == "fill", !old { return "Text uses a hit test. Menu selection uses scripted events." }
        return "Checks visibility and the hit target before and after moving."
    }

    private func cookieDetail(_ engine: String, old: Bool) -> String {
        let scope: String = switch engine {
        case "apple_events": "Only document.cookie. No HttpOnly cookies."
        case "webkit": "Matches the current host and parent domains in this session's data store."
        default: "From the selected tab, including HttpOnly."
        }
        return scope + (old && !BrowserCatalog.routed.contains(engine)
            ? " Values are printed, cut at 60 characters." : " Values hidden.")
            + (!old && engine == "chromium" ? " A shell reads them with browserctl cookie list --show-values." : "")
    }

    private static func attached(_ engine: String) -> String {
        let start = engine == "extension" ? "If needed, network attaches to the tab."
            : "Use a selected tab with DevTools attached."
        return start + " Records up to 500 requests from attachment. "
            + (engine == "extension" ? "A check once a minute ends an attachment that was idle for "
                + "five minutes and clears the record. " : "")
            + "For a page that is already loaded, call network, then reload, then network again. "
    }

    private func scriptDetail(_ engine: String) -> String {
        if engine == "apple_events" {
            return "Safari refuses js. Chrome isolates page globals and cannot await Promises. Several statements "
                + "run as a strict function body. End with return or get null. Adding globals errors after execution."
        }
        let result = "Isolated world. Page globals are invisible. The last expression gives the result. "
            + "Top-level return is a syntax error. "
        return result + (engine == "webkit" ? "No Promise awaiting."
            : "Use await for a Promise. Without it the answer is {}.")
    }

    private func pageDetail(_ engine: String, old: Bool) -> String {
        let scope = old && !BrowserCatalog.routed.contains(engine) ? "" : "Keep the ref for click and fill. "
        let frames = engine == "apple_events"
            ? "Top document only. Frames go unreported. Matches positions and fingerprints again."
            : "Includes same-origin frames four levels deep. Cross-origin frames give a count and up to three URLs."
        return scope + frames + " Hidden and shadow DOM elements get no numbers. Where js is available, "
            + "it can inspect an open shadowRoot."
    }
}

package extension BrowserCatalog {
    static let idle = "Idle sessions close after 1800 seconds by default, losing temporary storage. "
        + "Human control pauses the timer."
    static let crossSite = "Requests inside cross-site iframes can be missing."
    static let frameGap = crossSite + " With domain rules, requests from denied frames "
        + "are omitted without increasing the drop count."
    static let policy = "The opening client sets session limits, even on first use. Conflicting limits refuse reuse. "
        + "Start the MCP server with BROWSERHUB_ALLOW_DOMAINS and BROWSERHUB_DENY_DOMAINS (comma or space lists) "
        + "or BROWSERHUB_NO_EVAL=1. In a shell, browserctl session open accepts --allow-domain and --deny-domain "
        + "(repeatable) and --no-eval. Deny wins. "
        + "No-eval blocks js, eval and wait fn. Domain rules check the main page before and after reads. "
        + "They do not block frames or requests of an allowed page. While a tab has a route rule, frames "
        + "from denied hosts can fail to load. A denied site can receive a request before "
        + "a click or script is rejected. Only pages the call moved or opened can be blanked. In a connected "
        + "browser this includes popups traced to the source tab. Existing denied pages and unrelated tabs stay "
        + "intact. Denied pages refuse reads, reload and input, even from a person, except button release. "
        + "You can still list tabs or open an allowed URL, even with a dialog."

    static let deniedPage = "From a denied page use back or forward to an allowed destination. Tab list and close "
        + "work. Tab new and switch require an allowed destination. Leaving can dismiss dialogs and accept "
        + "beforeunload, losing edits. Dialog dismiss hides the message and prompt default. Dialog status and "
        + "accept are refused. Emulate, route, console capture on or off, console clear, network clear and cookie "
        + "clear still work. Cookie set (CLI only) and delete require a URL or "
        + "domain there. Console rows, requests and events from denied pages are omitted or have no text."
}
