import Foundation
@testable import HubCatalog
@testable import MacControl
import Testing

/// The entries of the Mac tools, compared with the recorded calls and with the code that they describe.
struct MacCatalogTests {
    static let catalog = Catalog(MacCatalog.entries, appVersion: "9.9", summaries: MacCatalog.summaries,
                                 common: MacCatalog.common)
    private var catalog: Catalog { Self.catalog }

    static let sources = OldMacCall.file
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("MacPilot/mac-computer-use/skills/mac-computer-use/scripts/mac-cu-src")

    static func source(_ file: String) throws -> String {
        try String(contentsOf: sources.appendingPathComponent(file), encoding: .utf8)
    }

    /// Every example, nearest call, command and default goes through the parser.
    @Test func entriesAreCorrect() { #expect(catalog.problems.isEmpty, "\(catalog.problems.joined(separator: "\n"))") }

    @Test func eachToolHasASummary() {
        #expect(Set(catalog.served(on: .new).map(\.1.tool)) == Set(MacCatalog.summaries.keys))
    }

    // MARK: The calls before the catalog

    @Test(arguments: OldMacCall.all) func oldCallsAreAccepted(_ old: OldMacCall) throws {
        _ = try Self.parse(old.tool, OldMacCall.object(old.arguments), on: .macCU)
    }

    static func parse(_ tool: String, _ input: [String: Any], on list: ToolList) throws -> (Entry, Arguments) {
        let (entry, name) = try catalog.resolve(tool, input["action"], on: list)
        return (entry, try catalog.arguments(input, for: entry, as: name, on: list))
    }

    /// What the code of the tools gets, and what the answer must tell the caller.
    static func routed(_ tool: String, _ input: [String: Any], on list: ToolList) throws -> MacArguments.Routed {
        try MacConfigurationSlot.process.install(hostedConfiguration(AreaTests.areaURL))
        return try MacCatalog.routed(tool, input, on: list)
    }

    /// The calls of both recordings.
    private static let recorded = OldMacCall.all + MacAnswer.all.map { call in
        OldMacCall(id: call.id, tool: call.tool, arguments: call.arguments)
    }

    @Test func everyOldParameterIsRecorded() throws {
        #expect(try Self.unrecorded(Self.recorded).isEmpty)
        let less = Self.recorded.filter { !$0.id.hasPrefix("act drag") }
        let names = ["x_px", "y_px", "to_x_px", "to_y_px", "capture_id"]
        #expect(try Self.unrecorded(less) == Set(names.map { "act actions.drag.\($0)" }))
    }

    private static func unrecorded(_ calls: [OldMacCall]) throws -> Set<String> {
        var sent: Set<String> = []
        for old in calls {
            let input = try OldMacCall.object(old.arguments)
            let (entry, name) = try catalog.resolve(old.tool, input["action"], on: .macCU)
            sent.insert(name.name)
            let paths = MacPaths.sent(input, in: entry.shape)
            sent.formUnion(paths.map { MacPaths.reader(of: $0, as: name) })
        }
        return MacPaths.declared(by: catalog).subtracting(sent)
    }

    // MARK: Examples and answers against the code

    @Test func tutorTakesTheExamples() throws {
        let start = try OldMacCall.object(#require(TutorAction.start.entry.examples.first))
        let steps = try #require(start["steps"] as? [[String: Any]])
        var engine = try TutorEngine.start(id: "S", title: nil, app: "A", bundleID: nil, steps: steps)
        #expect(engine.state.steps.compactMap(\.expect).count == 2)
        for example in TutorAction.update.entry.examples {
            let update = try OldMacCall.object(example)
            try engine.update(step: update["step"] as? Int, patch: update["step_patch"] as? [String: Any] ?? [:],
                              title: update["title"] as? String)
        }
        #expect(engine.state.steps[1].expect == nil)
    }

    /// The document takes what the code answers with, for every reason and every effect.
    @Test(arguments: MacResult.reasons) func resultsAreDescribed(_ reason: RecoveryReason) throws {
        let next = SafeNextCall.getAppState(app: "A", screenshot: false)
        for (caller, list) in [(CallerList.old, ToolList.macCU), (.new, .new)] {
            let refused = refusalResult(ToolError("x", reason: reason), on: caller, next: next)
            for effect in ActionEffect.allCases {
                let answer = withRecovery(withEffect(refused, effect, on: caller), reason: reason)
                let content = try #require(answer["structuredContent"] as? [String: Any])
                #expect(throws: Never.self) { try Arguments(content, for: MacResult.entry, on: list) }
                let more = content.merging(["new": 1]) { $1 }
                #expect(throws: InputError.self) { try Arguments(more, for: MacResult.entry, on: list) }
            }
        }
        let page = catalog.help(tool: MacResult.name)
        #expect(page.contains(reason.rawValue) && page.contains(reason.instruction.hint))
    }

    // MARK: Names that an entry takes from the code

    /// Fields of the answer of tutor that need no word: the call or the person gave them, or their name says it.
    private static let plain: Set<String> = [
        "sessionId", "title", "app", "bundleId", "totalSteps", "protectedSurface", "tone", "offscreenEdge", "expect"
    ]

    @Test func everyFieldOfTheTutorAnswerIsNamed() throws {
        let files = try [Self.source("TutorModel.swift"), Self.source("TutorRuntime.swift")]
        let model = try #require(files[0].components(separatedBy: "func snapshot(").last)
            .components(separatedBy: "var summary")[0]
        let view = try #require(files[1].components(separatedBy: "private struct View {").last)
            .components(separatedBy: "private func view(")[0]
        let own = model.matches(of: #/"(\w+)": state\.|o\["(\w+)"\] =/#).compactMap { $0.1 ?? $0.2 }
        let more = view.matches(of: #/x\["(\w+)"\] =|"(\w+)": (?:front|ownerID)/#).compactMap { $0.1 ?? $0.2 }
        let fields = (own + more).map { String($0) }
        #expect(Set(fields).isSuperset(of: ["status", "expectRefusal", "ownedBySession", "targetFrame", "timedOut"]))
        let page = catalog.help(tool: "tutor", action: "wait")
        let unnamed = Set(fields).subtracting(Self.plain).filter { !page.contains($0) }
        #expect(unnamed.isEmpty, "\(unnamed)")
    }

    /// The forms of the fields that take only one kind of text.
    @Test func everyFormOfAFieldIsNamed() throws {
        let source = try Self.source("Browser.swift")
        let start = try #require(source.range(of: "const format = kind === 'input' && ({"))
        let end = try #require(source.range(of: "})[el.type]", range: start.upperBound..<source.endIndex))
        let forms = source[start.upperBound..<end.lowerBound].matches(of: #/([\w-]+)'?: '([^']+)'/#)
        #expect(forms.count == 7)
        let page = catalog.help(tool: "browser", action: "fill", on: .macCU)
        for form in forms { #expect(page.contains("\(form.1) is \(form.2)") || page.contains("\(form.1) \(form.2)")) }
    }

    // MARK: Limits

    /// The extension has its own copy of these.
    @Test func theExtensionHasTheSameLimits() throws {
        let source = try Self.source("../../chrome-extension/background.js")
        let copies = [
            "log.requests.size > \(MacLimits.keptRequests))", "log.console.length > \(MacLimits.keptMessages))",
            "IDLE_MS = \(MacLimits.extensionIdleMinutes) * 60 * 1000"
        ]
        for code in copies {
            #expect(source.ranges(of: code).count == 1, "\(code)")
        }
    }

    /// An entry must not show a limit that the code does not read.
    @Test func theCodeReadsEachLimit() throws {
        let names = try Self.source("MacLimits.swift").matches(of: #/static let (\w+)/#).map { String($0.1) }
        #expect(names.count > 35)
        let files = ["Accessibility", "Browser", "DesktopFocus", "Guides", "MCPHandler", "MacArea", "MacWorker",
                     "PermissionRequests", "SecurityBroker", "TutorModel", "TutorRuntime"]
        let code = try files.map { try Self.source($0 + ".swift") }.joined()
        let used = Set(code.matches(of: #/MacLimits\.(\w+)/#).map { String($0.1) })
        // No limit, the range of `mostSteps`, and one of the extension.
        #expect(Set(names).subtracting(used) == ["open", "steps", "extensionIdleMinutes"])
    }
}
