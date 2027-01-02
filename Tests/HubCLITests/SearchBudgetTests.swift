@testable import AutomatedChromeCLI
import Foundation
import GestureAutomationServer
@testable import HubCatalog
import HubList
import HubMCP
import Testing

struct SearchBudgetTests {
    @Test func indexesFollowTheListAndIgnoreLiveState() throws {
        let joined = try HostedList.make(appVersion: "test")
        let catalog = joined.searchable
        let index = catalog.index(on: .new)
        #expect(index === joined.searchable.index(on: .new))
        let copy = catalog.with { _ in .unknown }
        #expect(index === copy.index(on: .new))
        #expect(index !== catalog.index(on: .browserHub))
        #expect(index !== GestureMCPServer.catalog.index(on: .new))
    }

    @Test func namesAndQuestions() throws {
        let joined = try HostedList.make(appVersion: "test").served.catalog
        let questions = ["row", "audit", "question"].flatMap(BrowserQuestion.all)
        #expect(questions.count == 50)
        let simulator = GestureMCPServer.catalog
        let lists: [(ToolList, Catalog)] = [
            (.new, joined), (.browserHub, BrowserHelp.catalog), (.simulator, simulator), (.legacy, simulator)
        ]
        var longest = 0
        for (list, catalog) in lists {
            let index = Search(catalog.entries, on: list)
            var checked = Set<String>()
            var queries = catalog.entries.map(\.name)
            let prompts = questions.filter { $0.list == list.name }
            queries += prompts.map(\.query)
            if list == .new {
                queries += ["browser", "page", "take over browser", "browserctl", "list", "device",
                            "answer an alert on the Mac"]
            }
            for query in queries {
                let found = index.find(query)
                let text = catalog.search(found, on: list)
                let size = text.utf8.count
                longest = max(longest, size)
                #expect(size <= 16_000, "\(list.name) \(query) has \(size) bytes")
                guard case let .hits(hits) = found else {
                    if prompts.contains(where: { $0.query == query }) { print("5b closest on \(list.name): \(query)") }
                    continue
                }
                let parts = text.components(separatedBy: "\n\nMore hits:\n")
                let (lines, omitted) = Self.summaryLines(parts.dropFirst().flatMap { $0.split(separator: "\n") })
                let count = hits.count - lines.count - omitted
                guard (1...3).contains(count) else {
                    Issue.record("\(query) gave \(count) full hits")
                    continue
                }
                for question in prompts where question.query == query {
                    let fullNames = hits.prefix(count).flatMap { hit in
                        [hit.entry.name] + hit.entry.names(on: list, for: hit.variants).map(\.name)
                    }
                    #expect(fullNames.contains(question.name), "\(question)")
                }
                let expected = hits.prefix(count).flatMap { catalog.pages($0, on: list) }.joined(separator: "\n\n")
                #expect(parts.first == expected, "\(query) lost a page or changed the order")
                for (line, hit) in zip(lines, hits.dropFirst(count)) {
                    try check(String(line), hit: hit, list: list, catalog: catalog, checked: &checked)
                }
            }
        }
        print("Longest search answer bytes \(longest)")
    }

    private static func summaryLines(_ rawLines: [Substring]) -> ([Substring], Int) {
        var omitted = 0
        let lines = rawLines.filter { line in
            if let match = line.wholeMatch(of: /(\d+) more had no room\. Search with more exact words/),
               let count = Int(match.1) {
                omitted += count
                return false
            }
            return true
        }
        return (lines, omitted)
    }

    private func check(_ line: String, hit: Search.Hit, list: ToolList,
                       catalog: Catalog, checked: inout Set<String>) throws {
        let names = hit.entry.names(on: list, for: hit.variants)
        let name = names.first?.name ?? hit.entry.name
        #expect(line.hasPrefix(name), "\(name) expected in \(line)")
        let calls = line.components(separatedBy: " help {").dropFirst().map { "{" + $0 }
        let links: [String]
        if hit.entry.hasVariantIndex(on: list), let variants = hit.variants {
            links = variants.map { hit.entry.variantHelp($0.value.name) }
        } else {
            links = names.isEmpty ? [hit.entry.helpCall] : names.map(\.helpCall)
        }
        #expect(line.hasSuffix(links.joined(separator: " ")), "\(line) lacks the help calls of \(name)")
        for call in calls where checked.insert(hit.entry.name + " " + call).inserted {
            guard let args = try? JSONDecoder().decode([String: String].self, from: Data(call.utf8)) else {
                Issue.record("Invalid help call in \(line)")
                continue
            }
            let page = try catalog.help(args, on: list)
            let first = String(page.prefix { $0 != "\n" })
            let titles = [hit.entry.name] + hit.entry.names(on: list).map(\.name)
            #expect(titles.contains { first.hasPrefix($0 + ":") || first.hasPrefix($0 + " (") },
                    "\(hit.entry.name) \(call) returned \(first)")
        }
    }
}
