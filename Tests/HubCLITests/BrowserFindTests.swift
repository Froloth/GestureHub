@testable import AutomatedChromeCLI
@testable import BrowserKit
import Foundation
import HubCatalog
import HubList
import HubMCP
import Testing

/// A question with its answer: which entry `help` gives first, and what that page says.
struct BrowserQuestion: Decodable, CustomTestStringConvertible, Sendable {
    /// `row` is of KNOWLEDGE.md, `audit` is word for word from the audit, `question` is one more.
    let kind: String
    let row: String?
    let query: String
    let name: String
    let says: [String]?
    let list: String

    var testDescription: String { [row, list, query].compactMap(\.self).joined(separator: " ") }

    static func all(_ kind: String) -> [Self] {
        do {
            let data = try BrowserCatalogTests.fixture("scripts/checks/5b-questions.jsonl")
            let lines = data.split(separator: UInt8(ascii: "\n"))
            return try lines.map { try JSONDecoder().decode(Self.self, from: Data($0)) }.filter { $0.kind == kind }
        } catch {
            fatalError("5b-questions.jsonl: \(error)")
        }
    }
}

/// `help` finds what the browser tool can do, on the list of `browserctl mcp` and on the new one.
struct BrowserFindTests {
    private static let hosted = Result { try HostedList.make(appVersion: "test").served.catalog }

    /// `scripts/checks/5b-rows.py` counts each row of the file as found when this passes.
    @Test(arguments: BrowserQuestion.all("row")) func row(_ question: BrowserQuestion) throws {
        let found = try Self.problems(question, isDirect: true)
        #expect(found.isEmpty, "\(found)")
    }

    @Test(arguments: BrowserQuestion.all("audit")) func audit(_ question: BrowserQuestion) throws {
        let found = try Self.problems(question)
        #expect(found.isEmpty, "\(found)")
    }

    @Test(arguments: BrowserQuestion.all("question")) func question(_ question: BrowserQuestion) throws {
        let found = try Self.problems(question)
        #expect(found.isEmpty, "\(found)")
    }

    @Test func noQuestionIsLost() {
        #expect(["row", "audit", "question"].map { BrowserQuestion.all($0).count } == [34, 8, 8])
    }

    /// Without the entry, or with a page that says less, a question fails.
    @Test func defectsAreFound() throws {
        let question = try #require(BrowserQuestion.all("row").first { $0.row == "browser-hidden-fkeys" })
        let without = Catalog(BrowserCatalog.entries.filter { $0.action != "key" }, appVersion: "9")
        #expect(try !Self.problems(question, in: without, isDirect: true).isEmpty)
        let silent = Catalog(BrowserCatalog.entries.map { entry in
            entry.with { $0.shape.fields = $0.shape.fields.filter { $0.name != "engine" } }
        }, appVersion: "9")
        #expect(try !Self.problems(question, in: silent, isDirect: true).isEmpty)
    }

    /// The right entry is the first hit, or the first of the closest ones, and its own page has the words.
    private static func problems(_ question: BrowserQuestion, in given: Catalog? = nil,
                                 isDirect: Bool = false) throws -> [String] {
        let isOld = question.list == "browserctl mcp", list: ToolList = isOld ? .browserHub : .new
        let catalog = try given ?? (isOld ? BrowserHelp.catalog : hosted.get())
        let answer = catalog.help(query: question.query, on: list)
        let parts = answer.components(separatedBy: "Closest entries:\n")
        let isHit = parts.count == 1 && !answer.hasPrefix("No entry covers")
        let first = isHit ? answer.components(separatedBy: "\n\n")[0]
            : parts[parts.count - 1].components(separatedBy: "\n")[0]
        let title = first.prefix { $0 != "\n" }
        let isFirst = [":", " (", " engine "].contains { title.hasPrefix(question.name + $0) }
        let isMissing = catalog.entries.contains { $0.name == question.name && $0.kind == .unsupported }
        let isRight = title.contains("does not exist") == isMissing
        return (isFirst && isRight ? [] : ["Another entry is first: \(answer.prefix(400))"])
            + (isHit || !isDirect ? [] : ["No direct hit"])
            + (question.says ?? []).filter { !first.contains($0) }.map { "Not on the page: \($0)" }
    }
}
