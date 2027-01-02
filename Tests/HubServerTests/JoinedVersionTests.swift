import AutomatedChromeCLI
import BrowserKit
import Foundation
import GestureAutomationServer
@testable import HubCatalog
import HubList
import HubMCP
@testable import HubServer
import MacControl
import Testing

struct JoinedVersionTests {
    private let joined: CombinedList

    init() throws {
        joined = try HostedList.make(areas: Set(CombinedList.Area.allCases), appVersion: "9.9")
    }

    @Test func everyPublishedEntryHasItsPage() throws {
        let entries = GestureMCPServer.catalog.entries + MacCatalog.entries + BrowserCatalog.entries
        let served = Set(joined.served.catalog.entries.map(\.name))
        for entry in entries {
            switch entry.kind {
            case .action where !entry.lists.contains(.new), .internal: continue
            case .unsupported where entry.about?.contains(.new) == false: continue
            default: #expect(served.contains(entry.name), "\(entry.name)")
            }
        }
        #expect(try joined.help(["tool": "mac_result"]).contains("effect"))
        #expect(try joined.help(["tool": "act", "action": "clipboard"]).contains("clipboard"))
    }

    @Test func noHitDescribesOnlyTheServedList() {
        for list in [ToolList.new, .legacy, .simulator] {
            let answer = GestureMCPServer.catalog.help(query: "unicorn", on: list)
            #expect(answer.contains("simulator tools only"))
            #expect(answer.contains("gesturectl mcp"))
        }
        for list in [ToolList.new, .macCU, .browserHub] {
            let answer = joined.served.catalog.help(query: "unicorn", on: list)
            #expect(!answer.contains("simulator tools only"))
            #expect(!answer.contains("does not exist in this version"))
        }
    }

    @Test func versionCountsHostedContent() throws {
        let shape = try JSONSerialization.data(withJSONObject: joined.tools, options: .sortedKeys)
        let digest = try joined.served.catalog.digest(with: [shape, Data(joined.instructions.utf8)])
        #expect(Catalog.joinedDigest == digest, "joined-digest=\(digest)")
        #expect(Catalog.version.hasSuffix("-" + digest))
    }

    @Test func sharedBrowserQuestions() throws {
        let catalog = joined.served.catalog
        let search = Search(catalog.entries, on: .new)
        let shared = [
            ("browser drag and drop", "browser drag"),
            ("drag and drop on a web page", "browser drag"), ("Pinch zoom", "browser touch"),
            ("How do I mock a response?", "browser route"), ("Hover over a button", "browser hover"),
            ("Can I read localStorage?", "browser storage"),
            ("chain blocks the browser", "act"),
            ("Read the accessibility tree of a web page", "browser read")
        ]
        for (query, name) in shared {
            guard case let .hits(hits) = search.find(query) else {
                Issue.record("Missing \(query)")
                continue
            }
            let first = hits.prefix(3).map(\.entry.name)
            #expect(first.contains(name), "\(query) returned \(first)")
        }
        let questions = [
            "Read the accessibility tree": ["inspect describe", "get_app_state", "browser read"],
            "How do I drag and drop?": ["gesture drag", "act", "browser drag"]
        ]
        for (query, expected) in questions {
            guard case let .hits(hits) = search.find(query) else {
                Issue.record("No answers for \(query)")
                continue
            }
            #expect(Set(hits.prefix(3).map(\.entry.name)) == Set(expected))
            let served = hits.prefix { !$0.entry.names(on: .new).isEmpty }
            #expect(hits.dropFirst(served.count).allSatisfy { $0.entry.names(on: .new).isEmpty })
        }
        for action in ["tabs", "open", "read", "fill", "click", "screenshot"] {
            let text = try joined.help(["query": "browser " + action])
            #expect(text.hasPrefix("browser " + action), "\(action) returned \(text.prefix(90))")
        }
        #expect(joined.area(for: "browser", action: "read") == .browser)
        #expect(joined.area(for: "browser", action: "command") == nil)
    }

    @Test func exactServedNamesWinOnEveryList() {
        let all = GestureMCPServer.catalog.entries + MacCatalog.entries + BrowserCatalog.entries
        for list in [ToolList.new, .simulator, .legacy, .macCU, .browserHub] {
            let entries = list == .new ? joined.served.catalog.entries : all
            let search = Search(entries, on: list)
            for entry in entries {
                for name in entry.names(on: list) {
                    guard case let .hits(hits) = search.find(name.name) else {
                        Issue.record("Missing \(name.name) on \(list.name)")
                        continue
                    }
                    #expect(hits.first?.entry.name == entry.name, "\(name.name) on \(list.name)")
                }
            }
        }
    }
}
