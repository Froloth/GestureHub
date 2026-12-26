import BrowserKit
import HubCatalog

extension BrowserCatalog {
    /// The way of the new list. `browserctl mcp` has no `command` and gets the words of `shellWays` instead.
    static func command(_ name: String, _ options: String? = nil) -> Nearest {
        let more = options.map { #","options":"# + $0 } ?? ""
        let start = #"{"action":"command","engine":"chromium","command":""#
        return .call(Call("browser", start + name + "\"" + more + "}"))
    }

    static let shellWays = [
        "signed_in_console": ["console", "capture", "on"], "network_settings": ["network", "list"],
        "permissions_media": ["emulate", "viewport", "390", "844"], "certificates_cache": ["session", "open"],
        "touch": ["click", "@e1"], "timezone": ["emulate", "viewport", "390", "844"],
        "geolocation": ["emulate", "viewport", "390", "844", "--mobile"], "video": ["screenshot"],
        "page_globals": ["eval", "window.appState", "--main-world"]
    ]

    static let unavailable: [Entry] = [
        .unsupported("browser", "signed_in_console", "Read console logs of the signed-in browser.",
                     because: "Only an automation session collects console logs on this list. Enable capture "
                        + "and reload there. In signed-in Google Chrome, the separate mac-cu MCP list "
                        + "has browser console with engine extension. Reload after its first call. "
                        + "Pages can detect capture.",
                     nearest: command("console capture", #"{"state":"on"}"#))
            .with { entry in
                entry.scope = otherEngines
                entry.places = tabsElsewhere
                entry.keywords = [
                    "Chrome extension", "Safari", "Apple Events", "personal profile", "WebKit", "devtools",
                    "JavaScript console errors",
                    "my own signed-in Chrome", "signed in"
                ]
            },
        .unsupported("browser", "network_settings", "Throttle browser network or add extra request headers.",
                     because: "Routes can block or mock requests. Network list reports observed traffic only.",
                     nearest: command("network list"))
            .with { $0.keywords = ["network throttling", "offline mode", "extra HTTP headers", "slow connection"] },
        .unsupported("browser", "permissions_media", "Grant browser permissions or emulate CSS media.",
                     because: "Emulation controls viewport and User-Agent only.",
                     nearest: command("emulate viewport", #"{"width":390,"height":844}"#))
            .with { entry in
                entry.keywords = ["media emulation", "dark mode", "camera", "microphone", "notifications",
                                  "prefers color scheme", "light mode", "reduced motion", "print style",
                                  "allow camera", "location permission"]
            },
        .unsupported("browser", "certificates_cache", "Ignore certificate errors or clear the browser cache.",
                     because: "Neither setting is exposed. A fresh temporary session starts with separate storage.",
                     nearest: .call(Call("browser", #"{"action":"open","engine":"chromium","session":"fresh","#
                                         + #""profile":"private","url":"https://example.org/"}"#)))
            .with { $0.keywords = ["disable cache", "TLS", "SSL", "insecure certificates"] },
        .unsupported("browser", "touch", "Send a touch or pinch gesture to a web page.",
                     because: "Mobile emulation changes the viewport. Click dispatches mouse input.",
                     nearest: command("click", #"{"target":"@e1"}"#))
            .with { $0.keywords = ["tap", "multi touch", "pinch zoom", "pinchZoom", "swipe"] },
        .unsupported("browser", "timezone", "Emulate another time zone in a browser page.",
                     because: "Browser emulation covers viewport and User-Agent. Simulator time zones are separate.",
                     nearest: command("emulate viewport", #"{"width":390,"height":844}"#))
            .with { $0.keywords = ["change timezone", "override timezone", "chromium"] },
        .unsupported("browser", "geolocation", "Emulate a browser location.",
                     because: "There is no browser GPS override. Mobile emulation adjusts the viewport only.",
                     nearest: command("emulate viewport", #"{"width":390,"height":844,"mobile":true}"#))
            .with { entry in
                entry.keywords = [
                    "fake GPS", "mock location", "latitude longitude", "chromium", "fake country",
                    "make a site believe", "headless session"
                ]
            },
        .unsupported("browser", "video", "Record video of a browser tab.",
                     because: "Record saves actions for replay. The interactive screencast has no movie writer. "
                        + "Use a still screenshot for visual evidence.",
                     nearest: command("screenshot"))
            .with { $0.keywords = ["film", "screen recording", "movie", "save mp4", "record headless browser video"] },
        .unsupported("browser", "cdp_function_keys", "Send function keys to a CDP tab.",
                     because: "The CDP key map has Delete but no forwarddelete spelling or F1 through F12. "
                        + "Apple Events uses the actual foreground keyboard and requires permission.",
                     nearest: .call(Call("browser", #"{"action":"key","engine":"apple_events","key":"F1"}"#)))
            .with { item in
                item.places = ["browser", "web", "Chromium", "headless", "Chrome"]
                item.scope = ["CDP", "Chrome", "devtools", "extension", "chromium", "automated", "headless"]
                item.keywords = ["press", "devtools extension chromium automated chrome", "F1 F2 F3 F4 F5 F6",
                                 "F7 F8 F9 F10 F11 F12", "forwarddelete"]
            },
        .unsupported("browser", "await_promise", "Await a Promise in WebKit or Apple Events js.",
                     because: "WebKit and Apple Events cannot return the resolved value. Safari refuses arbitrary "
                        + "js through Apple Events. Use extension for signed-in Chrome or chromium otherwise.",
                     nearest: .call(Call("browser",
                                         #"{"action":"js","engine":"chromium","code":"await Promise.resolve(1)"}"#)))
            .with { entry in
                entry.keywords = ["Safari", "async JavaScript", "resolve promise", "apple_events"]
                entry.scope = ["Safari", "apple", "webkit"]
                entry.places = tabsElsewhere
            },
        .unsupported("browser", "apple_events_httponly", "Read HttpOnly cookies through Apple Events.",
                     because: "Only document.cookie is visible there. For signed-in Chrome, "
                        + "engine extension lists HttpOnly names.",
                     nearest: .call(Call("browser", #"{"action":"cookies","engine":"extension"}"#)))
            .with { entry in
                entry.keywords = ["Safari", "Chrome", "HTTP only cookies"]
                entry.scope = ["Safari", "apple"]
                entry.places = tabsElsewhere
            },
        .unsupported("browser", "page_globals", "Read page variables through js.",
                     because: "js uses an isolated world. In a chromium session, command eval can explicitly "
                        + "enter the page's main world if policy permits. The page can observe script effects.",
                     nearest: command("eval", #"{"expression":"window.appState","main_world":true}"#))
            .with { $0.keywords = ["window variables", "page JavaScript globals", "js", "window.appState"] }
    ]
}
