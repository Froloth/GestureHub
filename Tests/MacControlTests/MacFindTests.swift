import Foundation
@testable import HubCatalog
@testable import MacControl
import Testing

/// Words of an agent, and the entry that `help` must give first.
///
/// A row of KNOWLEDGE.md is a direct hit, and the answer to the words has what the row asks for. For the others the
/// closest entry is enough, because a sentence of an agent often has a word that no entry knows. The questions are in a
/// file, because the test of the joined catalog in HubServerTests asks them too.
struct MacQuestion: Sendable, CustomTestStringConvertible {
    let testDescription: String
    let query: String
    let name: String
    /// What the answer about the entry must say.
    var says: [String] = []
    var list = ToolList.new

    init(row: String? = nil, _ query: String, _ name: String, _ says: [String] = [], on list: ToolList = .new) {
        testDescription = row.map { $0 + " find" } ?? query
        (self.query, self.name, self.says, self.list) = (query, name, says, list)
    }

    private struct Line: Decodable {
        /// `row` and `fact` are of KNOWLEDGE.md, `audit` is word for word from the audit, `question` is one more.
        let kind: String
        let row: String?
        let query: String
        let name: String
        let says: [String]?
        let list: String
    }

    static func all(_ kinds: String...) -> [Self] {
        let file = OldMacCall.file.deletingLastPathComponent().appendingPathComponent("4c-questions.jsonl")
        do {
            return try String(contentsOf: file, encoding: .utf8).split(separator: "\n")
                .map { try JSONDecoder().decode(Line.self, from: Data($0.utf8)) }
                .filter { kinds.contains($0.kind) }
                .map { Self(row: $0.row, $0.query, $0.name, $0.says ?? [], on: $0.list == "mac-cu" ? .macCU : .new) }
        } catch {
            fatalError("\(file.lastPathComponent): \(error)")
        }
    }

    /// The same words for another kind of proof.
    init(_ question: Self, kind: String) {
        (query, name, says, list) = (question.query, question.name, question.says, question.list)
        testDescription = question.testDescription.replacingOccurrences(of: " find", with: " " + kind)
    }
}

struct MacFindTests {
    private static let catalog = MacCatalogTests.catalog

    @Test("rows of KNOWLEDGE.md", arguments: MacQuestion.all("row", "fact")) func row(_ question: MacQuestion) {
        #expect(Self.problems(question, isDirect: true).isEmpty)
    }

    @Test("questions of the audit", arguments: MacQuestion.all("audit")) func audit(_ question: MacQuestion) {
        #expect(Self.problems(question).isEmpty)
    }

    @Test("questions of an agent", arguments: MacQuestion.all("question")) func question(_ question: MacQuestion) {
        #expect(Self.problems(question).isEmpty)
    }

    @Test func noQuestionIsLost() {
        #expect(["row", "fact", "audit", "question"].map { MacQuestion.all($0).count } == [25, 11, 8, 29])
    }

    /// Without the right entry, or with one that says less, each kind of question fails.
    @Test func defectsAreFound() {
        let withoutHold = Catalog(MacCatalog.entries.filter { $0.name != "act hold" }, appVersion: "9.9")
        #expect(!Self.problems(.init("long press the mouse button", "act hold"), withoutHold).isEmpty)
        #expect(!Self.problems(.init("read the clipboard", "act")).isEmpty)
        #expect(!Self.problems(.init("scroll", "act", ["8 visible heights"])).isEmpty)
        // The closest entry is the right one, but no entry has every word.
        let closest = MacQuestion("scroll a zebra in a Mac window", "act")
        #expect(Self.problems(closest).isEmpty)
        #expect(!Self.problems(closest, isDirect: true).isEmpty)
        // The page of act says it, the short line of a closest entry does not.
        #expect(!Self.problems(.init("scroll a zebra in a Mac window", "act", ["visible heights"])).isEmpty)
    }

    /// The right entry is the first hit, or the first of the closest, and the answer says there what it must.
    private static func problems(_ question: MacQuestion, _ catalog: Catalog = Self.catalog,
                                 isDirect: Bool = false) -> [String] {
        let answer = catalog.help(query: question.query, on: question.list)
        let parts = answer.components(separatedBy: "Closest entries:\n")
        guard let entry = catalog.entries.first(where: { $0.name == question.name }) else {
            return ["No entry \(question.name)"]
        }
        let isHit = parts.count == 1 && !answer.hasPrefix("No entry covers")
        // The first page or the first line alone, so that another hit cannot give the words.
        let first = isHit ? answer.components(separatedBy: "\n\n")[0]
            : parts[parts.count - 1].components(separatedBy: "\n")[0]
        let names = [entry.name] + entry.names(on: question.list).map(\.name)
        let ends = [":", " (", "\n"] + (entry.shape.selector.map { [" \($0.name) "] } ?? [])
        let isFirst = names.contains { name in ends.contains { first.hasPrefix(name + $0) } }
        let missing = question.says.filter { !first.contains($0) }.map { "\($0) is not in \(first)" }
        let isDenied = first.prefix { $0 != "\n" }.contains("does not exist")
        let isRight = isDenied == (entry.kind == .unsupported)
        return (isFirst && isRight ? [] : ["Another entry is first: \(answer.prefix(500))"])
            + (isHit || !isDirect ? [] : ["No direct hit: \(answer.prefix(200))"]) + missing
    }
}
