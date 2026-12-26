import AppKit
@testable import HubCatalog
import HubInput
@testable import MacControl
import Testing

/// Whole calls of the tools before the catalog, with what each one did and its answer. This test wrote them down on the
/// unchanged code with `GESTUREHUB_RECORD_OLD_CALLS=1`. They see what `OldMacCallTests` cannot: elements, windows,
/// foreground input, each engine of the browser by itself, and the walkthrough of the runtime.
@Suite(.serialized) @MainActor
struct MacAnswerTests {
    @Test(.enabled(if: !OldMacCallTests.records), arguments: MacAnswer.all)
    func sameAsBefore(_ old: MacAnswer) throws {
        KeyboardLayoutCache.shared.refresh()
        let effects = try #require(old.effects, "Not recorded yet: record it on the code before the change")
        let now = try MacRun(old).recorded()
        #expect(now.effects == effects)
        #expect(now.answer == old.answer)
    }

    @Test func everyOldCallIsThere() {
        #expect(MacAnswer.all.map(\.id).sorted() == macAnswerIDs.sorted())
        let calls = Dictionary(uniqueKeysWithValues: MacAnswer.all.map { ($0.id, $0) })
        for old in OldMacCall.all {
            #expect(calls[old.id]?.arguments == old.arguments && calls[old.id]?.tool == old.tool, "\(old.id)")
        }
    }

    /// Both the call and the one without the key are an error here, and the two texts prove the key.
    private static let toldByErrors: Set<String> = ["browser wait seconds"]

    /// Without each key something else happens or another answer comes, in the whole call or in the run of
    /// `OldMacRun`, which sees each field of a step. Two different errors prove nothing.
    @Test(.enabled(if: !OldMacCallTests.records)) func droppedKeysAreSeen() throws {
        KeyboardLayoutCache.shared.refresh()
        var sent: Set<String> = [], seen: Set<String> = []
        for old in MacAnswer.all {
            for (path, call) in try OldMacCall(id: old.id, tool: old.tool, arguments: old.arguments).shorter() {
                sent.insert(path)
                guard !seen.contains(path) else { continue }
                let less = MacAnswer(id: old.id, tool: old.tool, arguments: call.arguments, before: old.before,
                                     isBusy: old.isBusy, setup: old.setup)
                let now = try MacRun(less).recorded(), areErrors = Self.isError(old) && Self.isError(now)
                guard !areErrors || Self.toldByErrors.contains(path) else { continue }
                if now.effects != old.effects || now.answer != old.answer { seen.insert(path) }
            }
        }
        for old in OldMacCall.all {
            for (path, call) in try old.shorter() where !seen.contains(path) {
                let now = try? OldMacRun(call).recorded()
                if now?.effects != old.effects || now?.result != old.result { seen.insert(path) }
            }
        }
        let unseen = sent.subtracting(seen).sorted()
        #expect(unseen.isEmpty, "\(unseen.joined(separator: "\n"))")
    }

    private static func isError(_ call: MacAnswer) -> Bool { call.answer?.contains(#""isError":true"#) == true }

    /// Writes the file only when asked. Otherwise it checks that the file has the bytes that a recording writes;
    /// `sameAsBefore` compares what they say.
    @Test func record() throws {
        KeyboardLayoutCache.shared.refresh()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let calls = OldMacCallTests.records ? try MacAnswer.all.map { try MacRun($0).recorded() } : MacAnswer.all
        let lines = try calls.map { try #require(String(bytes: encoder.encode($0), encoding: .utf8)) }
        let text = lines.joined(separator: "\n") + "\n"
        for path in ["/Users/", "/var/", "/tmp/"] { try #require(!text.contains(path), "A call names a local path") }
        if OldMacCallTests.records {
            try Data(text.utf8).write(to: MacAnswer.file)
        } else {
            #expect(try String(contentsOf: MacAnswer.file, encoding: .utf8) == text)
        }
    }
}
