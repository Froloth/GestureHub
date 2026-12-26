import HubCatalog

package extension BrowserCatalog {
    /// Use the same choices as the reader. The summary also appears on short search hits.
    static func availability(_ action: String, engines offered: [Choice]) -> String {
        let available = offered.map(\.name)
        let absent = engines.filter { $0 != "automated_chrome" && !available.contains($0) }
        guard !absent.isEmpty else { return "" }
        let names = absent.joined(separator: ", ")
        let use = switch action {
        case "quit": "Use close_tab for one tab or quit the app yourself."
        case "network", "response_body":
            "For Google Chrome use extension on that tab. Else use a separate chromium session. Read network for IDs."
        case "control": "Use a session in chromium or webkit for handoff."
        case "command": "Use a separate chromium session. It cannot act on a signed-in browser tab."
        default: "Use " + available.joined(separator: " or ") + "."
        }
        return " Unavailable on \(names). " + use
    }

    /// How an agent on the new list waits for the handback of a chromium session. No other engine has this command.
    static let chromiumHandback = "In chromium, browser command wait with for human-done waits for it."

    static let limitWords = [
        "set session limits", "limit browser session", "restrict allowed hosts", "block websites",
        "allow deny domains", "allowlist denylist", "disable javascript eval", "no eval", "session policy",
        "BROWSERHUB_ALLOW_DOMAINS", "BROWSERHUB_DENY_DOMAINS", "BROWSERHUB_NO_EVAL"
    ]
}
