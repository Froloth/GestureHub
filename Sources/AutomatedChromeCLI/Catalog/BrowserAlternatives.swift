import BrowserKit
import HubCatalog

extension BrowserCatalog {
    /// These limits concern the browser tool, even if an app has a menu or its own developer tools.
    static let tabsElsewhere = ["browser", "web", "Chrome", "Safari"]
    static let otherEngines = ["Chrome", "Safari", "signed", "personal", "own", "existing",
                               "extension", "apple", "webkit", "devtools"]
    static let gaps: [Entry] = [
        .unsupported("browser", "modifier_click", "Hold a modifier key while clicking a browser element.",
                     because: "Click takes no modifier. Key sends a complete keystroke. In Chromium, command select "
                        + "can choose multiple options in an HTML multi-select. Otherwise ask the person to click.",
                     nearest: .call(Call("browser", #"{"action":"page","engine":"chromium"}"#)))
            .with { entry in
                entry.keywords = ["shift click", "command click", "cmd click", "control click", "ctrl click",
                                  "option click", "alt click"]
                entry.phrases = ["shift click several items"]
                entry.about = [.new]
            },
        .unsupported("browser", "firefox", "Use Apple Events or an automation engine on Firefox tabs.",
                     because: "The browser tool cannot drive Firefox. Its engines open other browsers. "
                        + "For a separate page in Chromium start with tabs.",
                     nearest: .call(Call("browser", #"{"action":"tabs","engine":"chromium"}"#)))
            .with { $0.keywords = ["Mozilla", "Gecko", "control Firefox", "run js", "open url"] },
        .unsupported("browser", "safari_script", "Run arbitrary JavaScript in a Safari tab.",
                     because: "Safari exposes the page world to Apple Events. Only built-in reads can use it. "
                        + "WebKit opens a separate view with separate storage.",
                     nearest: .call(Call("browser", #"{"action":"page","engine":"apple_events","browser":"Safari"}"#)))
            .with { entry in
                entry.keywords = ["Safari js", "eval", "run script", "signed in"]
                entry.scope = ["Safari"]
                entry.places = ["browser", "web", "Safari"]
            },
        .unsupported("browser", "personal_profile", "Open a personal Chrome profile in automated Chromium.",
                     because: "Automation profiles are separate. To use a signed-in Google Chrome tab, "
                        + "connect the extension and select that tab.",
                     nearest: .call(Call("browser", #"{"action":"tabs","engine":"extension"}"#)))
            .with { entry in
                entry.scope = ["Chrome", "personal", "own", "existing", "default", "real", "reuse", "import"]
                entry.places = ["browser", "Chrome", "Chromium", "headless", "web"]
                entry.keywords = ["attach existing browser", "reuse login", "user data directory",
                                  "import cookies", "default profile", "share session", "real Chrome"]
            },
        .unsupported("browser", "browser_data", "Manage bookmarks, saved passwords or browsing history.",
                     because: "Tabs lists open pages. Back and forward move through one tab. "
                        + "Use the browser's own controls for saved data.",
                     nearest: .call(Call("browser", #"{"action":"tabs","engine":"extension"}"#)))
            .with { entry in
                entry.keywords = ["favorites", "clear history", "visited URLs", "autofill", "password manager",
                                  "read extensions", "add-on installation"]
            },
        .unsupported("browser", "proxy", "Set a browser proxy or supply HTTP authentication credentials.",
                     because: "The tool has no proxy, basic auth or client certificate settings. "
                        + "Network can show a failed request.",
                     nearest: .call(Call("browser", #"{"action":"network","engine":"chromium"}"#)))
            .with { $0.keywords = ["SOCKS", "VPN", "proxy server", "authenticate", "HTTP login"] },
        .unsupported("browser", "websocket", "Read or send WebSocket frames or stream server-sent events.",
                     because: "Network lists requests. It has no socket message stream.",
                     nearest: .call(Call("browser", #"{"action":"network","engine":"chromium"}"#)))
            .with { entry in
                entry.keywords = ["web socket messages", "ws", "traffic", "capture frames",
                                  "server sent events", "SSE"]
            },
        .unsupported("browser", "raw_protocol", "Run arbitrary CDP commands or subscribe to protocol events.",
                     because: "The tool accepts only its listed actions and Chromium commands. "
                        + "Use network to see retained HTTP requests.",
                     nearest: .call(Call("browser", #"{"action":"network","engine":"chromium"}"#)))
            .with { entry in
                entry.keywords = ["Chrome DevTools Protocol", "send raw method", "RPC", "debugger", "Selenium",
                                  "Playwright", "WebDriver", "safaridriver"]
            },
        .unsupported("browser", "site_data", "Clear all site data including IndexedDB, caches and service workers.",
                     because: "Cookie and Web Storage commands do not cover all site data. "
                        + "Open a fresh private session for clean storage.",
                     nearest: .call(Call("browser", #"{"action":"open","engine":"chromium","session":"fresh","#
                                         + #""profile":"private","url":"about:blank"}"#)))
            .with { entry in
                entry.keywords = ["reset website", "unregister service worker", "cache storage",
                                  "push notifications", "clear indexedDB"]
            },
        .unsupported("browser", "native_ui", "Operate browser menus or the address bar as page elements.",
                     because: "Page numbers cover web content only. Use tabs for tab selection. "
                        + "Use the Mac tools for the app interface where permitted.",
                     nearest: .call(Call("browser", #"{"action":"tabs","engine":"apple_events"}"#)))
            .with { $0.keywords = ["toolbar", "omnibox", "native chooser", "system dialog", "browser UI"] }
    ]
}

extension BrowserCatalog {
    /// A signed-in tab can support the numbered action without supporting its automation counterpart.
    static let personal: [Entry] = [
        personal("print", "Save a signed-in tab as PDF.", "pdf", ["save as PDF"]),
        personal("image", "Take a full page screenshot of a signed-in tab.", "screenshot",
                 ["capture entire website", "whole page", "long screenshot", "scrolling screenshot"],
                 "Screenshot there captures only the visible view."),
        personal("files", "Upload a file by command in a signed-in tab.", "upload",
                 ["file input", "choose file", "attach a file"]),
        personal("transfers", "List or wait for downloads from a signed-in tab.", "download list", ["save file"]),
        personal("interception", "Block requests or mock an API response in a signed-in tab.", "route add",
                 ["intercept request", "add route", "stub", "block ads"],
                 "Network and response_body only read traffic."),
        personal("archive", "Export signed-in browser traffic as HAR.", "network har", ["save network log"]),
        personal("device", "Emulate a viewport or user agent in a signed-in tab.", "emulate viewport",
                 ["mobile screen", "resize web page", "override UA"]),
        personal("wait", "Wait until a spinner is gone with numbered browser wait.", "wait",
                 ["disappear", "hidden", "vanish"], "Numbered wait checks readiness and CSS presence."),
        personal("alerts", "Accept or dismiss a dialog in a signed-in tab.", "dialog status",
                 ["prompt", "confirm", "alert"], "Ask the person to handle the dialog."),
        personal("performance", "Start a performance trace in a signed-in tab.", "trace start",
                 ["trace browser", "profiling"]),
        personal("replay", "Record automation steps in a signed-in tab.", "record status", ["record actions"]),
        personal("accessibility", "Get a snapshot with accessibility refs for a signed-in tab.", "snapshot",
                 ["accessibility tree"], "Use page there for numbered elements."),
        personal("pointer", "Send a drag, hover, scroll, right click or double click by command.", "hover",
                 ["mouse over", "context menu", "mouse wheel", "double tap an item"],
                 "Numbered click sends one left click."),
        personal("cookies", "Set, delete or clear cookies by command in a signed-in browser.", "cookie list",
                 ["change cookies", "log out of a site"],
                 "Cookies lists names there. Where js is allowed, it can set document.cookie of the page, "
                     + "not HttpOnly ones."),
        personal("storage", "Use a dedicated command for Web Storage outside Chromium.", "eval",
                 ["localStorage", "sessionStorage", "clear storage"],
                 "Where js is available, it can read localStorage for the page origin.")
    ]

    private static func personal(_ name: String, _ task: String, _ command: String, _ words: [String],
                                 _ note: String = "") -> Entry {
        let reason = "This command requires chromium. It cannot act on a tab in another browser."
            + (note.isEmpty ? "" : " " + note)
        guard let alternative = ChromeCommands.all.first(where: { option in
            option.commandName == command && option.guide.access == .page
        }) else {
            preconditionFailure("No example for " + command)
        }
        let next = Nearest.call(Call("browser", alternative.example))
        return .unsupported("browser", "personal_" + name, task, because: reason, nearest: next).with { entry in
            entry.keywords = ["my signed in Chrome", "webkit", "devtools", "Safari", "extension", "apple_events",
                              "existing tab"] + words
            entry.scope = otherEngines
            entry.places = tabsElsewhere
            entry.about = [.new]
        }
    }
}

extension BrowserCatalog {
    static let otherLimits: [Entry] = extra.map { $0.with { $0.about = [.new] } }

    private static let extra: [Entry] = [
        .unsupported("browser", "language", "Override the page locale or Accept-Language.",
                     because: "No action sets it. By default new Chromium sessions use the first language of this Mac. "
                        + "Emulation only changes the viewport and User-Agent. "
                        + "Inspect the effective language where js is allowed.",
                     nearest: .call(Call("browser",
                                         #"{"action":"js","engine":"chromium","code":"navigator.language"}"#)))
            .with { $0.keywords = ["set language", "translate", "change locale", "localization"] },
        .unsupported("browser", "clipboard", "Read or write the system clipboard with a browser action.",
                     because: "No action returns or sets clipboard text. Key with cmd+c, cmd+x or cmd+v copies, "
                        + "cuts or pastes in the focused page. Headless Chromium keeps its own clipboard. Other "
                        + "engines can change the clipboard of the Mac. Use fill to enter text directly.",
                     nearest: command("fill", #"{"target":"@e1","value":"hello"}"#))
            .with { $0.keywords = ["copy text", "paste into page", "pasteboard"] },
        .unsupported("browser", "page_zoom", "Set browser zoom or text size.",
                     because: "Viewport scale changes the device pixel ratio. It does not set page zoom.",
                     nearest: command("emulate viewport", #"{"width":800,"height":600,"scale":2}"#))
            .with { $0.keywords = ["zoom in", "magnify website", "bigger text", "150 percent"] },
        .unsupported("browser", "window_size", "Resize, move, minimize or maximize a browser window.",
                     because: "The browser tool cannot set window frames. Emulation sizes a page in Chromium.",
                     nearest: command("emulate viewport", #"{"width":800,"height":600}"#))
            .with { $0.keywords = ["full screen", "Chrome", "Safari", "signed in", "minimise", "maximise"] },
        .unsupported("browser", "performance_metrics", "Measure Core Web Vitals or run Lighthouse on a page.",
                     because: "Trace collects raw events. There is no speed score, coverage report or CPU throttling.",
                     nearest: command("trace start"))
            .with { entry in
                entry.keywords = ["page speed", "how fast does the page load", "LCP CLS", "slow CPU",
                                  "throttle CPU", "code coverage", "performance score"]
            },
        .unsupported("browser", "accessibility_audit", "Check web page accessibility against WCAG rules.",
                     because: "Snapshot reads the accessibility tree. It does not audit contrast or compliance.",
                     nearest: command("snapshot"))
            .with { $0.keywords = ["a11y audit", "axe", "color contrast", "accessibility violations"] },
        .unsupported("browser", "compare_pages", "Compare two browser screenshots.",
                     because: "The browser can capture images. Inspect compare checks a simulator screen against "
                        + "a baseline, so compare the saved browser images separately.",
                     nearest: command("screenshot"))
            .with { $0.keywords = ["visual regression", "image diff", "compare web pages", "pixel difference"] },
        .unsupported("browser", "ocr", "Recognize text in an image or canvas on a web page.",
                     because: "Page reads document text. Save the image for a separate OCR tool.",
                     nearest: command("screenshot"))
            .with { $0.keywords = ["recognise text", "read picture", "canvas text", "extract text from screenshot"] },
        .unsupported("browser", "resend", "Edit or replay a captured HTTP request.",
                     because: "Network results are records. Route rules affect future requests only.",
                     nearest: command("route list"))
            .with { $0.keywords = ["send again", "repeat API call", "modify response", "resend request"] },
        .unsupported("browser", "save_html", "Save the original HTML source of a page as a file.",
                     because: "Get html reads the current outer HTML of one target with redactions. "
                        + "For a retained HTTP response, use network and response_body.",
                     nearest: command("get", #"{"property":"html","target":"css=html"}"#))
            .with { $0.keywords = ["view source", "page source", "scrape website", "download HTML"] },
        .unsupported("browser", "authenticator", "Provide a virtual WebAuthn authenticator or a two-factor code.",
                     because: "The tool has no passkey or code generator. Ask the person to complete authentication.",
                     nearest: command("request-human"))
            .with { $0.keywords = ["2FA", "MFA", "OTP", "passkey", "one time password", "security key"] }
    ]
}
