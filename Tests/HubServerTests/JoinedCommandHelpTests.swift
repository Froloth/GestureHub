import Foundation
@testable import HubCatalog
import HubIPC
import HubList
import HubMCP
import Testing

extension JoinedCommandTests {
    @Test func variantPages() throws {
        let list = try HostedList.make(appVersion: "5")
        let v4Actions = list.served.catalog.entries.filter { $0.tool == "browser" && $0.kind == .action }
        #expect(v4Actions.count == 50)
        for entry in v4Actions {
            let detail = try list.help(["tool": "browser", "action": entry.action])
            #expect(detail.contains("Example:") && detail.contains("Now:"), "\(entry.action)")
            #expect(detail.utf8.count < 10_000, "\(entry.action)")
        }
        let unknown = try list.help(["tool": "browser", "action": "nothing"])
        #expect(unknown.hasPrefix("No entry has this name"))
        let wrong = try list.help(["tool": "browser", "action": "slect_tab"])
        #expect(wrong.contains("No entry has this name") && wrong.contains("select_tab"))
    }

    @Test func variantRefusals() throws {
        let host = try JoinedFixture()
        let peer = try host.peer()
        defer { peer.close() }
        let text = try host.call(peer, ["action": "command", "engine": "chromium", "command": "tab switch"])
        let reply = try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        let result = try #require(reply["result"] as? [String: Any])
        let parts = try #require(result["content"] as? [[String: String]])
        #expect(parts.first?["text"]?.contains(#"help {"tool":"browser"}"#) == true)
    }
}

extension JoinedCommandTests {
    @Test func sessionLimitsInHelp() throws {
        let list = try HostedList.make(appVersion: "5")
        for query in ["limit browser session", "set session limits", "restrict allowed hosts", "disable browser eval"] {
            let answer = try list.help(["query": query])
            #expect(answer.contains("browser session_open") || answer.contains("BROWSERHUB_ALLOW_DOMAINS"),
                    "\(query): \(answer.prefix(120))")
        }
        for entry in list.served.catalog.entries where entry.tool == "browser" && entry.kind == .action {
            let page = try list.help(["tool": "browser", "action": entry.action])
            for word in ["BROWSERHUB_ALLOW_DOMAINS", "BROWSERHUB_DENY_DOMAINS", "BROWSERHUB_NO_EVAL",
                         "browserctl session open", "--allow-domain", "--deny-domain", "--no-eval"] {
                #expect(page.contains(word), "\(entry.action) lacks \(word)")
            }
        }
    }

    @Test func enginesInHelp() throws {
        let list = try HostedList.make(appVersion: "5")
        let read = try list.help(["tool": "browser", "action": "read"])
        #expect(read.contains("chromium") && read.contains("Values are hidden for password fields"))
        let network = try list.help(["tool": "browser", "action": "network"])
        #expect(network.contains("cross-site iframes"))
    }

    @Test func alternativesInHelp() throws {
        let list = try HostedList.make(appVersion: "5")
        let examples = [
            "read websocket frames": "websocket", "Safari upload file": "personal_files",
            "print PDF in signed in Chrome": "personal_print", "mock response extension": "personal_interception",
            "WebKit full page screenshot": "personal_image", "Safari hover": "personal_pointer",
            "dedicated localStorage command in extension": "personal_storage", "Firefox": "firefox",
            "browser zoom": "page_zoom", "browser WCAG audit": "accessibility_audit"
        ]
        for (query, name) in examples {
            let answer = try list.help(["query": query])
            #expect(answer.contains("browser " + name + " (does not exist)") && answer.contains("Nearest:"),
                    "\(query): \(answer.prefix(160))")
        }
        let clipboard = try list.help(["tool": "browser", "action": "clipboard"])
        #expect(clipboard.contains("browser clipboard:") && !clipboard.contains("does not exist"))
        let permissions = try list.help(["tool": "browser", "action": "permissions"])
        #expect(permissions.contains("geolocation") && !permissions.contains("does not exist"))
    }
}
