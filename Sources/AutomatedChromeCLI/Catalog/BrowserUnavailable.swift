import BrowserKit
import Foundation
import HubCatalog

extension BrowserCatalog {
    /// v4 nearest-call helper pointing to flat unified `browser` actions.
    static func command(_ name: String, _ options: String? = nil) -> Nearest {
        let actionName = v4ActionName(name)
        let inner = options.map { json -> String in
            let trimmed = json.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("{"), trimmed.hasSuffix("}"), trimmed.count > 2 else { return "" }
            return String(trimmed.dropFirst().dropLast())
        } ?? ""
        let suffix = inner.isEmpty ? "}" : "," + inner + "}"
        return .call(Call("browser", #"{"action":""# + actionName + "\"" + suffix))
    }

    private static let v4ActionNames: [String: String] = [
        "console capture": "console",
        "emulate viewport": "emulate",
        "network list": "network",
        "route list": "route",
        "trace start": "trace",
        "snapshot": "read",
        "get": "read",
        "request-human": "request_human",
        "download list": "download",
        "cookie list": "cookies",
        "route add": "route",
        "network har": "har",
        "record status": "events",
        "dialog status": "dialog",
        "eval": "js"
    ]

    private static func v4ActionName(_ name: String) -> String {
        v4ActionNames[name] ?? name
    }

    static let shellWays = [
        "signed_in_console": ["console", "capture", "on"], "network_settings": ["network", "list"],
        "certificates_cache": ["session", "open"], "touch": ["click", "@e1"],
        "timezone": ["emulate", "viewport", "390", "844"], "video": ["frames", "--count", "4"]
    ]

    static let unavailable: [Entry] = [
        .unsupported("browser", "signed_in_console", "Read console logs of the signed-in browser.",
                     because: "Only a persistent Chromium session collects console logs on this list. "
                        + "Enable capture and reload there. For signed-in personal Chrome, use mac-cu.",
                     nearest: command("console capture", #"{"op":"capture","state":"on"}"#))
            .with { entry in
                entry.scope = otherEngines
                entry.places = tabsElsewhere
                entry.keywords = [
                    "Chrome extension", "Safari", "Apple Events", "personal profile", "WebKit", "devtools",
                    "JavaScript console errors", "my own signed-in Chrome", "signed in"
                ]
            },
        .unsupported("browser", "network_settings", "Throttle browser network or add extra request headers.",
                     because: "Routes can block or mock requests. Network list reports observed traffic only.",
                     nearest: command("network list"))
            .with { $0.keywords = ["network throttling", "offline mode", "extra HTTP headers", "slow connection"] },
        .unsupported("browser", "certificates_cache", "Ignore certificate errors or clear the browser cache.",
                     because: "Neither setting is exposed. A fresh session starts with separate storage.",
                     nearest: .call(Call("browser", #"{"action":"open","session":"fresh","url":"https://example.org/"}"#)))
            .with { $0.keywords = ["disable cache", "TLS", "SSL", "insecure certificates"] },
        .unsupported("browser", "touch", "Send a touch or pinch gesture to a web page.",
                     because: "Mobile emulation changes the viewport. Click dispatches mouse input.",
                     nearest: command("click", #"{"target":"@e1"}"#))
            .with { $0.keywords = ["tap", "multi touch", "pinch zoom", "pinchZoom", "swipe"] },
        .unsupported("browser", "timezone", "Emulate another time zone in a browser page.",
                     because: "Browser emulation covers viewport, User-Agent, and geolocation. "
                        + "Simulator time zones are separate.",
                     nearest: command("emulate viewport", #"{"op":"viewport","width":390,"height":844}"#))
            .with { $0.keywords = ["change timezone", "override timezone", "chromium"] },
        .unsupported("browser", "video", "Record continuous video of a browser tab.",
                     because: "Use frames for timestamped video keyframes or screenshot for a still image.",
                     nearest: command("frames", #"{"count":4}"#))
            .with { $0.keywords = ["film", "screen recording", "movie", "save mp4", "record headless browser video"] },
        .unsupported("browser", "await_promise", "Await a Promise in WebKit or Apple Events js.",
                     because: "Use unified Chromium browser js, which awaits promises natively.",
                     nearest: .call(Call("browser", #"{"action":"js","expression":"await Promise.resolve(1)"}"#)))
            .with { entry in
                entry.keywords = ["Safari", "async JavaScript", "resolve promise", "apple_events"]
                entry.scope = ["Safari", "apple", "webkit"]
                entry.places = tabsElsewhere
            },
        .unsupported("browser", "apple_events_httponly", "Read HttpOnly cookies through Apple Events.",
                     because: "Only document.cookie is visible there. Persistent Chromium profiles track HttpOnly "
                        + "cookies (values stay masked in MCP).",
                     nearest: .call(Call("browser", #"{"action":"cookies","op":"list"}"#)))
            .with { entry in
                entry.keywords = ["Safari", "Chrome", "HTTP only cookies"]
                entry.scope = ["Safari", "apple"]
                entry.places = tabsElsewhere
            }
    ]
}
