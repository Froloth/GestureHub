import Foundation
import GestureAutomationServer
@testable import HubCatalog
import HubList
import HubMCP
import MacControl
import Testing

/// One catalog with the entries of the simulator and of the Mac tools, as the server of all areas has it.
struct JoinedCatalogTests {
    private struct Question: Decodable, Sendable, CustomTestStringConvertible {
        let query: String
        let name: String
        let list: String
        var testDescription: String { "\(list): \(query)" }

        static let all: [Self] = {
            let root = URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .deletingLastPathComponent()
            let file = root.appendingPathComponent("scripts/checks/4c-questions.jsonl")
            do {
                return try String(contentsOf: file, encoding: .utf8).split(separator: "\n")
                    .map { try JSONDecoder().decode(Self.self, from: Data($0.utf8)) }
            } catch {
                fatalError("\(file.lastPathComponent): \(error)")
            }
        }()
    }

    private static let catalog: Catalog = {
        do {
            return try HostedList.make(appVersion: "9.9").served.catalog
        } catch { fatalError("Joined catalog collision: \(error)") }
    }()
    private static let old = Catalog(MacCatalog.entries, appVersion: "9.9", summaries: MacCatalog.summaries)

    @Test func entriesAreCorrect() { #expect(Self.catalog.problems.isEmpty, "\(Self.catalog.problems)") }

    /// The heads of the pages, or of the short lines when no entry has every word.
    private static func heads(_ query: String, on list: ToolList) -> [String] {
        let answer = (list == .macCU ? old : catalog).help(query: query, on: list)
        let parts = answer.components(separatedBy: "Closest entries:\n")
        guard parts.count == 1 else { return parts[1].components(separatedBy: "\n") }
        return answer.components(separatedBy: "\n\n").flatMap { page in
            page.hasPrefix("More hits:") ? page.components(separatedBy: "\n") : [page]
        }
    }

    private static func isAbout(_ name: String, _ head: String, on list: ToolList) -> Bool {
        let source = list == .macCU ? old : catalog
        guard let entry = source.entries.first(where: { $0.name == name }) else { return false }
        let names = [name] + entry.names(on: list).map(\.name)
        let ends = [":", " (", "\n"] + (entry.shape.selector.map { [" \($0.name) "] } ?? [])
        return names.contains { name in ends.contains { head.hasPrefix(name + $0) } }
    }

    /// A caller of `mac-cu` gets the answer that it had without the simulator. On the list of all areas the words can
    /// mean a simulator too, so there the entry is among the answers.
    /// Each question makes a search index. At the same time they take every thread that other tests wait for.
    @Test(.serialized, arguments: Question.all) private func question(_ question: Question) {
        let list = question.list == "mac-cu" ? ToolList.macCU : .new
        let heads = Self.heads(question.query, on: list)
        let found = heads.firstIndex { Self.isAbout(question.name, $0, on: list) }
        #expect(list == .macCU ? found == 0 : found != nil, "\(heads.map { $0.prefix(80) })")
    }

    /// Compare every row on both lists. Some row targets belong to only one caller.
    /// Record changes to the entire ranked answer, including the suggestions on a miss.
    @Test func buttonDoesNotDisplaceAnotherAnswer() {
        for list in [ToolList.macCU, .new] {
            let entries = (list == .macCU ? Self.old : Self.catalog).entries
            let before = Search(entries.map { entry in
                guard entry.name == "act hover" else { return entry }
                return entry.with { $0.keywords.removeAll { $0 == "button" } }
            }, on: list)
            let after = Search(entries, on: list)
            func names(_ query: String, in search: Search) -> [String] {
                switch search.find(query) {
                case .hits(let hits): hits.map(\.entry.name)
                case .none(let closest, _, _): closest.prefix(5).map(\.entry.name)
                }
            }
            for (offset, question) in Question.all.enumerated() {
                let previous = names(question.query, in: before)
                let current = names(question.query, in: after)
                if previous != current {
                    print("HOVER \(offset + 1) \(list.name) \(question.query) \(previous) -> \(current)")
                }
                guard question.name != "act hover", let index = previous.prefix(3).firstIndex(of: question.name)
                else { continue }
                #expect(current.prefix(index + 1).contains(question.name), "\(list.name) \(question.query): \(current)")
            }
        }
    }

    /// Entries of another program do not push out those of the caller's own list.
    @Test func theOwnListIsFirst() {
        for query in ["screenshot", "scroll", "drag", "wait", "click"] {
            for list in [ToolList.macCU, .simulator] {
                let head = Self.heads(query, on: list).first ?? ""
                let own = (list == .macCU ? Self.old : Self.catalog).entries.contains { entry in
                    !entry.names(on: list).isEmpty && Self.isAbout(entry.name, head, on: list)
                }
                #expect(own, "\(query) on \(list.name): \(head.prefix(80))")
            }
        }
    }
}

extension JoinedCatalogTests {
    @Test func oldMacSearchSize() {
        let index = Search(Self.old.entries, on: .macCU)
        for entry in Self.old.entries {
            let found = index.find(entry.name)
            let text = Self.old.search(found, on: .macCU)
            #expect(text.utf8.count <= 16_000, "\(entry.name) has \(text.utf8.count) bytes")
            if case let .hits(hits) = found, let hit = hits.first {
                let first = Self.old.pages(hit, on: .macCU).joined(separator: "\n\n")
                #expect(text.hasPrefix(first), "\(entry.name)")
            }
        }
    }
}
