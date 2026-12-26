import AppKit
import BrowserKit
import Foundation
@testable import HubCatalog
import HubCore
import HubList
import HubMCP
@testable import MacControl
import Testing

/// The live states stand on the same page as the texts, and a Mac can have many of them.
@Suite(.serialized)
struct LongStateTests {
    private static let budget = 16_000
    private static let names = (10...40).map { "\($0) " + String(repeating: "긴 이름 ", count: 40) }

    /// Every app name and session name is long, and there are many of each.
    private static func longest(protected: Bool) throws -> CombinedList {
        try MacConfigurationSlot.process.install(MacListenerTests().config)
        var mac = MacProbe()
        mac.hasAccessibility = { true }
        mac.hasScreen = { false }
        mac.wasAsked = { _ in true }
        mac.automation = { _ in Int32(errAEEventWouldRequireUserConsent) }
        mac.allowed = { Set(names) }
        mac.front = { protected ? (names[0], "com.apple.systempreferences", 1) : (names[0], nil, 1) }
        mac.hasSheet = { _ in true }
        mac.isRunning = { _ in false }
        mac.isInstalled = { _ in true }
        mac.hasExtension = { false }
        let state = MacState(AgentSession(), mac)
        var web = BrowserProbe()
        web.sessions = {
            names.flatMap { name in
                ["chromium", "webkit"].map { backend in
                    BackendSessionRow(backend: backend, session: name, detail: "offscreen", person: "a person")
                }
            }
        }
        web.extensions = { names.map { .init(id: $0, compatible: true) } }
        web.hasChrome = { true }
        let browser = BrowserState(web, on: .new) { state.live([$0]) ?? .unknown }
        return try HostedList.make(appVersion: "9.9", browserHelp: { browser.live($0) },
                                   macHelp: { state.live($0) ?? .unknown })
    }

    @Test(arguments: [true, false]) func everyAnswerFits(protected: Bool) throws {
        let list = try Self.longest(protected: protected), catalog = list.served.catalog
        let act = try list.help(["query": "act"])
        #expect(act.contains("allowed are 10 "))
        #expect(act.contains("The person is asked for another app at its first use"))
        #expect(act.contains(protected ? "is protected: only tutor" : "asks for a password"))
        for entry in catalog.entries {
            let page = catalog.help(tool: entry.tool, action: entry.action.isEmpty ? nil : entry.action, on: .new)
            #expect(page.utf8.count <= Self.budget, "\(entry.name) has \(page.utf8.count) bytes")
        }
        check(catalog)
    }

    /// No code gives such a state today. The page of the first hit is whole all the same.
    @Test func aStateWithoutEndIsCut() throws {
        let text = String(repeating: "끝없는 말 ", count: 5_000)
        let endless: @Sendable ([Requirement]) -> LiveState = { _ in .partly(text) }
        try check(HostedList.make(appVersion: "9.9", simulatorHelp: endless, browserHelp: endless, macHelp: endless)
            .served.catalog)
    }

    private func check(_ catalog: Catalog) {
        let index = catalog.index(on: .new), bare = catalog.with { _ in .unknown }
        for query in catalog.entries.map(\.name) + ["quit an app on the Mac", "answer an alert on the Mac"] {
            let found = index.find(query), text = catalog.search(found, on: .new)
            #expect(text.utf8.count <= Self.budget, "\(query) has \(text.utf8.count) bytes")
            guard case let .hits(hits) = found, let first = hits.first else { continue }
            let whole = bare.pages(first, on: .new)[0].components(separatedBy: "\nNow")[0]
            #expect(text.hasPrefix(whole), "\(query) lost a part of its first page")
        }
    }
}
