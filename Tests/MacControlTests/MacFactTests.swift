@testable import HubCatalog
import Testing

/// The checks of `FactTests` over the entries of the Mac tools: what an entry declares is on each of its pages.
struct MacFactTests {
    private static let catalog = MacCatalogTests.catalog

    @Test func pagesHaveEveryFact() {
        let missing = Self.catalog.leftOut { $0.page(in: Self.catalog) }
        #expect(missing.isEmpty, "\(missing)")
    }

    /// The Mac tools have no lease, none of their words holds several fields, and what the values of a parameter mean
    /// stands in its description. No Mac entry wraps a tool of Apple and leaves a part of it out.
    private static let absent: Set<Fact.Kind> = [.lease, .word, .choice, .omission]

    /// One fact of each kind is taken from the page of the first entry that has it.
    @Test(arguments: Fact.Kind.allCases) func aDroppedFactIsFound(_ kind: Fact.Kind) {
        let found = Self.catalog.subjects.lazy.filter { !$0.list.isCommand }.compactMap { subject in
            subject.facts.first { $0.kind == kind }.map { (subject, $0) }
        }.first
        guard let (subject, fact) = found else {
            #expect(Self.absent.contains(kind), "No entry has a \(kind.rawValue)")
            return
        }
        #expect(!Self.absent.contains(kind))
        let missing = Self.catalog.leftOut { other in
            let page = other.page(in: Self.catalog)
            return other.title == subject.title ? page.replacingOccurrences(of: fact.text, with: "") : page
        }
        #expect(missing.contains("\(subject.title) leaves out the \(kind.rawValue): \(fact.text)"), "\(missing)")
    }

    /// An error about a choice names the values alone, without what help says about each.
    @Test func errorsStayShort() throws {
        var count = 0
        for list in [ToolList.new, .macCU] {
            for (entry, name) in Self.catalog.served(on: list) where entry.kind == .action {
                let input = try OldMacCall.object(#require(entry.examples.first))
                let selector = entry.shape.selecting(on: list)
                let fields = ([selector].compactMap(\.self) + entry.shape.fields).filter { !$0.type.choices.isEmpty }
                for field in fields where field.type.shapes.isEmpty && field.isTaken(on: list) {
                    let isSelector = field.name == selector?.name
                    let purposes = field.type.choices.map(\.purpose) + (isSelector ? entry.shape.variants : [])
                        .map(\.purpose)
                    let wrong = input.merging([field.label(on: list): "no such value"]) { $1 }
                    let error = #expect(throws: InputError.self, "\(name.name) \(field.name)") {
                        try MacCatalogTests.routed(name.tool, wrong, on: list)
                    }
                    let message = error?.message ?? ""
                    #expect(field.type.choices.allSatisfy { message.contains($0.name) }, "\(message)")
                    #expect(purposes.allSatisfy { $0.isEmpty || !message.contains($0) }, "\(message)")
                    #expect(message.count < 400, "\(message)")
                    count += 1
                }
            }
        }
        #expect(count > 20)
    }

    /// A distinction names the other entry as the reader of the page calls it, and each command of it.
    @Test func distinctionsNameEveryCommand() {
        var count = 0
        for subject in Self.catalog.subjects {
            let page = subject.page(in: Self.catalog)
            for distinction in subject.entry.distinctions(on: subject.list) {
                let line = page.split(separator: "\n").first { $0.hasSuffix(", which " + distinction.text) }
                let other = Self.catalog.entries.first { $0.name == distinction.entry }
                let names = subject.list.isCommand
                    ? other?.commands.filter { $0.list == subject.list }.map(\.name)
                    : other?.names(on: subject.list).map(\.name)
                let expected = names.flatMap { $0.isEmpty ? nil : $0 } ?? [distinction.entry]
                #expect(line?.hasPrefix("Not to be confused with ") == true, "\(subject.title)")
                #expect(expected.allSatisfy { line?.contains($0) == true }, "\(subject.title): \(expected)")
                count += 1
            }
        }
        #expect(count >= 6)
    }
}
