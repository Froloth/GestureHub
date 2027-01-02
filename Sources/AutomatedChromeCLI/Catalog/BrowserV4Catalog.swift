import ABCore
import ABProtocol
import BrowserKit
import HubCatalog

/// Unified v4 `browser` MCP tool catalog served on `ToolList.new`.
///
/// Legacy `ToolList.browserHub` continues to serve `BrowserOperation.legacy` from `BrowserKit`,
/// while `ToolList.new` exposes a single `@eN`-based contract backed directly by `ABDaemon` (Chromium).
enum BrowserV4Catalog {
    static let summary = "Unified Chromium browser with persistent profiles. Read structured JSON and @eN refs; "
        + "control media, transcripts, frames, feeds, and downloads; hand off gates."

    static let actions: [Entry] = sessionActions + navigationActions + interactionActions + richActions

    static let session = Parameter("session", .limited(bytes: SessionID.maxLength),
                                   "Session name (default: default or resolved profile session).")
    static let profile = Parameter("profile", .limited(bytes: 32),
                                   "Persistent named profile (e.g. shop, youtube). Auto-resumes if idle-closed.")
    static let tab = Parameter("tab", .string, "Tab id such as t1. Defaults to the active tab.")
    static let target = Parameter("target", .string, "@eN from read, css=..., text=..., or role=....")
    static let timeoutMs = Parameter("timeout_ms", .integer(1...600_000), "Timeout in milliseconds.")
    static let headless = Parameter("headless", .boolean, "Run headless (true) or show a Chromium window (false).")
    static let url = Parameter("url", .string, "HTTP/HTTPS URL or about:blank.")
    static let gen = Parameter("expected_generation", .integer(1 ... .infinity), "Expected read generation for @eN.")
    static let snap = Parameter("include_snapshot", .boolean, "Include post-action snapshot.")

    static func entry(
        _ action: String, _ purpose: String, _ params: [Parameter] = [],
        example: String? = nil, keywords: [String] = [], needsSession: Bool = true
    ) -> Entry {
        let base = needsSession ? [session, profile] : []
        let shape = Shape(base + params)
        return Entry("browser", action, purpose, shape).with { item in
            item.lists = [.new]
            item.keywords = keywords
            item.phrases = Self.phrases(for: action)
            item.needs = [.engine(["chromium"]), BrowserNeed.chromium, BrowserNeed.control]
            item.examples = [example ?? #"{"action":"\#(action)"}"#]
            item.effect = Effect(
                changes: "Runs in the target Chromium session (persistent profile auto-resumes when idle-closed).",
                proves: BrowserCatalog.policy + " " + BrowserCatalog.deniedPage
                    + " Session limits: BROWSERHUB_ALLOW_DOMAINS, BROWSERHUB_DENY_DOMAINS, BROWSERHUB_NO_EVAL, "
                    + "or browserctl session open with --allow-domain, --deny-domain, --no-eval.",
                unproved: "Protected password/OTP values and raw cookies are never returned. "
                    + "Values are hidden for password fields at the time of the read. "
                    + "Payment, OTP, login, and CAPTCHA gates return human_required with 3-channel handoff.")
            item.errors = [
                Guide.blocked,
                Failure("human_required", "A person has control or a gate (captcha/auth/otp/payment) is pending",
                        cure: "Use channels (tui/portal/remote) from details.handoff, then wait_human_done.")
            ]
        }
    }

    private static let phraseAliases: [String: [String]] = [
        "read": ["read", "snapshot", "get"],
        "session_open": ["session open"],
        "session_list": ["session list"],
        "session_close": ["session close"],
        "session_resume": ["session resume"],
        "session_relaunch": ["session relaunch"],
        "tabs": ["tab list"],
        "select_tab": ["tab switch"],
        "close_tab": ["tab close"],
        "dialog": ["dialog status", "dialog accept", "dialog dismiss"],
        "download": ["download start", "download list"],
        "cookies": ["cookie list", "cookie delete", "cookie clear"],
        "storage": ["storage list", "storage get", "storage set", "storage delete", "storage clear"],
        "permissions": ["permissions grant", "permissions reset", "permissions geolocation"],
        "clipboard": ["clipboard read", "clipboard write"],
        "emulate": ["emulate viewport", "emulate ua", "emulate reset"],
        "route": ["route add", "route list", "route remove", "route clear"],
        "bookmarks": ["bookmarks list", "bookmarks add", "bookmarks remove"],
        "console": ["console list", "console clear", "console capture"],
        "network": ["network list", "network clear"],
        "har": ["network har"],
        "trace": ["trace start", "trace stop"],
        "js": ["eval"],
        "request_human": ["request-human"]
    ]

    private static let extraPhrases: [String: [String]] = [
        "read": ["accessibility tree", "inspect shadow DOM", "DOM", "web page", "elements",
                 "read web page", "page element numbers"],
        "session_open": BrowserCatalog.limitWords + [
            "set session limits", "restrict allowed hosts", "disable browser eval",
            "limit browser session", "incognito", "private window", "open an incognito window"
        ],
        "tabs": ["list browser tabs"],
        "select_tab": ["switch tabs", "activate tab"],
        "storage": ["localStorage", "sessionStorage", "local storage"],
        "permissions": ["grant browser permissions", "fake GPS location", "allow the camera permission in Chromium"],
        "emulate": ["device scale factor", "pixel density", "show page as it looks on a phone"],
        "network": ["filter network traffic"],
        "cookies": ["which cookies does the web site set in Chromium"],
        "console": ["Chromium console logs"],
        "wait": ["wait for a page condition in Chromium", "wait until the spinner disappears in Chromium"],
        "js": ["window.appState", "page globals", "JavaScript globals", "read page globals through js",
               "run a script in the browser page"],
        "hover": ["hover over a button"],
        "select": ["choose from a select list on a web page", "dropdown option",
                   "choose a menu option by element number"],
        "drag": ["drag and drop on a web page"],
        "screenshot": ["save full page image"],
        "click": ["double click", "right click"],
        "press": ["F5", "F12", "function keys"],
        "fill": ["replace form input", "clear text field"]
    ]

    private static func phrases(for action: String) -> [String] {
        let keys = phraseAliases[action] ?? [action]
        let mapped = keys.flatMap { BrowserCatalog.phrases[$0] ?? [] }
        return mapped + (extraPhrases[action] ?? [])
    }

    static func measured(_ name: String, _ type: ValueType, _ unit: String, _ detail: String) -> Parameter {
        Parameter(name, type, detail).with { $0.unit = unit }
    }

    private static let sessionActions: [Entry] = [
        entry("session_open", "Start or reuse a session with an optional persistent profile and site policy.",
              [Parameter("allow_domains", .list(of: .string), "Allowed host patterns."),
               Parameter("deny_domains", .list(of: .string), "Denied host patterns (win over allow)."),
               Parameter("no_eval", .boolean, "Block js and wait fn."), headless],
              example: #"{"action":"session_open","profile":"shop"}"#,
              keywords: ["persistent profile", "shop", "youtube", "keep sign-in", "open session"]),
        entry("session_list", "List running or crashed Chromium sessions.",
              keywords: ["open sessions", "list browsers"], needsSession: false),
        entry("session_close", "Close a session. Named profiles persist cookies, storage, and journal.",
              keywords: ["quit", "close browser", "stop session"]).with { item in
                  item.needs = [.engine(["chromium"]), BrowserNeed.chromium, BrowserNeed.session]
        },
        entry("session_resume", "Restore a journaled persistent-profile session.", [headless],
              keywords: ["resume", "restore session"]),
        entry("session_relaunch", "Restart a running session browser (e.g. switch headless/headed).", [headless],
              keywords: ["relaunch", "headed", "show window"])
    ]

    private static let navigationActions: [Entry] = [
        entry("open", "Open a URL in the active tab (auto-opens or resumes session/profile).",
              [url, tab, timeoutMs], example: #"{"action":"open","profile":"shop","url":"https://example.org/"}"#,
              keywords: ["visit website", "load page", "goto"]),
        entry("navigate", "Load a URL in the active tab.", [url, tab, timeoutMs],
              example: #"{"action":"navigate","url":"https://example.org/"}"#,
              keywords: ["go to URL", "same tab"]),
        entry("back", "Navigate back in tab history.", [tab, timeoutMs], keywords: ["previous page"]),
        entry("forward", "Navigate forward in tab history.", [tab, timeoutMs], keywords: ["next page"]),
        entry("reload", "Reload the tab.", [tab, timeoutMs], keywords: ["refresh"]),
        entry("tabs", "List tabs with tN ids, URLs, titles, and active selection.",
              example: #"{"action":"tabs"}"#, keywords: ["list tabs", "active tab"]),
        entry("select_tab", "Switch to tab id tN.", [tab],
              example: #"{"action":"select_tab","tab":"t1"}"#, keywords: ["switch tab"]),
        entry("close_tab", "Close tab id tN.", [tab], keywords: ["remove tab"]),
        entry("read", "Read structured Reader/Semantic JSON with @eN refs, scroll state, media, and delta.",
              [tab,
               Parameter("view", .choice(["reader", "semantic", "both"]), "Output view (default reader)."),
               Parameter("focus", .boolean, "Fold header/nav chrome (default true)."),
               Parameter("delta", .boolean, "Return only blocks/rows changed since last read."),
               Parameter("scope", .string, "@eN, @fN, or main."),
               Parameter("max_depth", .integer(1 ... .infinity), "Maximum semantic tree depth."),
               Parameter("max_tokens", .integer(1 ... .infinity), "Approximate token budget."),
               timeoutMs],
              example: #"{"action":"read","view":"reader","focus":true}"#,
              keywords: ["read web page", "reader json", "semantic tree", "element refs", "page"])
    ]

    private static let interactionActions: [Entry] = [
        entry("click", "Click @eN or selector.",
              [target, tab,
               Parameter("button", .choice(["left", "middle", "right"]), "Mouse button."),
               Parameter("double_click", .boolean, "Double click."), gen, snap, timeoutMs],
              example: #"{"action":"click","target":"@e1"}"#,
              keywords: ["press button", "tick checkbox", "link"]),
        entry("fill", "Replace text in an input field.",
              [target, Parameter("value", .text, "Replacement text (empty clears)."), tab, gen, snap, timeoutMs],
              example: #"{"action":"fill","target":"@e2","value":"keyboard"}"#,
              keywords: ["enter text", "clear field"]),
        entry("type", "Type text into a target without clearing first.",
              [target, Parameter("text", .text, "Text to type."), tab, gen, snap, timeoutMs],
              example: #"{"action":"type","target":"@e2","text":"hello"}"#,
              keywords: ["append text"]),
        entry("press", "Press a key or shortcut (supports Enter, Return, Insert, F1-F12, Shift+Tab).",
              [Parameter("key", .string, "Key name or combo."), target, tab, gen, snap, timeoutMs],
              example: #"{"action":"press","key":"Enter"}"#, keywords: ["keyboard shortcut", "F1", "F12", "Enter"]),
        entry("select", "Choose option values/labels in an HTML select.",
              [target, Parameter("values", .list(of: .text, count: 1 ... .infinity), "Options to select."),
               tab, gen, snap, timeoutMs],
              example: #"{"action":"select","target":"@e3","values":["Blue"]}"#,
              keywords: ["dropdown", "option", "variant"]),
        entry("hover", "Hover over a target.", [target, tab, gen, snap, timeoutMs],
              example: #"{"action":"hover","target":"@e1"}"#,
              keywords: ["mouse over"]),
        entry("drag", "Drag from source target to destination target.",
              [Parameter("source", .string, "Start @eN/selector."),
               Parameter("destination", .string, "Drop @eN/selector."), tab, gen, snap, timeoutMs],
              example: #"{"action":"drag","source":"@e1","destination":"@e2"}"#,
              keywords: ["drag and drop"]),
        entry("scroll", "Scroll the viewport or target by CSS pixel deltas.",
              [target, measured("x", .number, "CSS pixels", "Viewport x."),
               measured("y", .number, "CSS pixels", "Viewport y."),
               measured("dx", .number, "CSS pixels", "Horizontal wheel delta."),
               measured("dy", .number, "CSS pixels", "Vertical wheel delta (default 400)."),
               tab, gen, snap, timeoutMs],
              example: #"{"action":"scroll","dy":400}"#, keywords: ["wheel", "page down"]),
        entry("upload", "Set local regular files on a file input.",
              [target, Parameter("files", .list(of: .string, count: 1 ... .infinity), "Absolute file paths."),
               tab, gen, snap, timeoutMs],
              example: #"{"action":"upload","target":"@e1","files":["/tmp/input.txt"]}"#,
              keywords: ["attach file", "file input"]),
        entry("wait", "Wait for target state, text, URL substring, load, JS fn, or download.",
              [target, tab,
               Parameter("state", .choice(["visible", "attached", "hidden", "detached"]), "Target state."),
               Parameter("text", .text, "Visible text substring."),
               url, Parameter("load", .boolean, "Wait for load event."),
               Parameter("fn", .string, "Read-only JS predicate."),
               Parameter("main_world", .boolean, "Run fn in main world."),
               Parameter("download", .boolean, "Wait for download completion."),
               Parameter("save_as", .string, "Destination file path."), timeoutMs],
              example: #"{"action":"wait","target":"css=.spinner","state":"hidden"}"#,
              keywords: ["wait until hidden", "loading spinner", "wait page load"]),
        entry("dialog", "Inspect, accept, or dismiss a pending JS alert/confirm/prompt/beforeunload.",
              [Parameter("op", .choice(["status", "accept", "dismiss"]), "Dialog operation (default status)."),
               Parameter("text", .text, "Prompt text for accept."), tab, timeoutMs],
              keywords: ["alert", "confirm", "prompt"])
    ]
}
