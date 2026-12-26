import Foundation
@testable import HubCatalog
import HubIPC
import HubList
import HubMCP
import Testing

extension JoinedCommandTests {
    @Test func variantPages() throws {
        let list = try HostedList.make(appVersion: "5")
        let entry = try #require(list.served.catalog.entries.first { $0.name == "browser command" })
        let index = try list.help(["tool": "browser", "action": "command"])
        let reference = list.served.catalog.reference
        print("Command index bytes \(index.utf8.count)")
        #expect(index.utf8.count < 10_000)
        #expect(entry.shape.variants.count == 52)
        #expect(index.contains("CLI-only commands") && index.contains("session list"))
        #expect(index.contains("HAR 1.2."))
        for variant in entry.shape.variants {
            let name = variant.value.name
            let call = #"help {"tool":"browser","action":"command \#(name)"}"#
            #expect(index.contains(call), "\(name)")
            let detail = try list.help(["tool": "browser", "action": "command " + name])
            let marker = "  With command \(name):"
            #expect(detail.contains(marker) && reference.contains(marker), "\(name)")
            #expect(detail.contains("Example:") && detail.contains("Now:") && detail.contains("engine"), "\(name)")
            #expect(detail.components(separatedBy: "  With command ").count == 2, "\(name)")
            #expect(detail.utf8.count < 10_000, "\(name)")
        }
        let unknown = try list.help(["tool": "browser", "action": "command nothing"])
        #expect(unknown.hasPrefix("No entry has this name") && unknown.contains("Nearest:"))
        let wrong = try list.help(["tool": "browser", "action": "command tab swtch"])
        #expect(wrong.contains("No entry has this name") && wrong.contains(#""action":"command tab switch""#))
    }

    @Test func variantRefusals() throws {
        let host = try JoinedFixture()
        let peer = try host.peer()
        defer { peer.close() }
        for command in ["tab switch", "tab swtch"] {
            let text = try host.call(peer, ["action": "command", "engine": "chromium", "command": command])
            let reply = try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
            let result = try #require(reply["result"] as? [String: Any])
            let parts = try #require(result["content"] as? [[String: String]])
            #expect(parts.first?["text"]?.contains(#"help {"tool":"browser","action":"command tab switch"}"#) == true)
        }
    }
}

extension JoinedCommandTests {
    @Test func sessionLimitsInHelp() throws {
        let list = try HostedList.make(appVersion: "5")
        for query in ["limit browser session", "set session limits", "restrict allowed hosts", "disable browser eval"] {
            let answer = try list.help(["query": query])
            #expect(answer.hasPrefix("browser open"), "\(query): \(answer.prefix(90))")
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
        let missing = [
            "quit": ["extension", "apple_events"], "network": ["webkit"],
            "response_body": ["webkit", "apple_events"], "control": ["devtools", "extension", "apple_events"],
            "command": ["webkit", "devtools", "extension", "apple_events"]
        ]
        for (action, names) in missing {
            let page = try list.help(["tool": "browser", "action": action])
            let notice = "Unavailable on " + names.joined(separator: ", ") + "."
            #expect(page.prefix(300).contains(notice), "\(action): \(page.prefix(300))")
            for name in names {
                let answer = try list.help(["query": name + " " + action])
                #expect(answer.contains(notice), "\(name) \(action): \(answer.prefix(120))")
            }
        }
    }

    @Test func alternativesInHelp() throws {
        let list = try HostedList.make(appVersion: "5")
        let examples = [
            "read websocket frames": "websocket", "Safari upload file": "personal_files",
            "print PDF in signed in Chrome": "personal_print", "mock response extension": "personal_interception",
            "WebKit full page screenshot": "personal_image", "Safari hover": "personal_pointer",
            "dedicated localStorage command in extension": "personal_storage", "Firefox": "firefox",
            "browser zoom": "page_zoom", "browser WCAG audit": "accessibility_audit",
            "browser clipboard": "clipboard", "browser geolocation": "geolocation"
        ]
        let read = try list.help(["query": "read localStorage in extension"])
        #expect(read.contains("browser js") && read.contains("read localStorage for this origin"))
        for (query, name) in examples {
            let answer = try list.help(["query": query])
            #expect(answer.contains("browser " + name + " (does not exist)") && answer.contains("Nearest:"),
                    "\(query): \(answer.prefix(160))")
        }
    }
}
