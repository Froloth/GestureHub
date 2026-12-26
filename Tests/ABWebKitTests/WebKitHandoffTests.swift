import ABCore
@testable import ABWebKit
@testable import BrowserKit
import Foundation
import HubCatalog
import Testing
import WebKit

/// A person takes a session, and may give it back, in the middle of a call of an agent. The window of the session stays
/// off the screen: the control changes in the session itself, and nobody brings the app to the front.
@MainActor
@Suite(.serialized)
struct WebKitHandoffTests {
    enum Step: CaseIterable { case taken, returned }

    private let host = WebKitHost(home: "")
    private let name = UUID().uuidString

    private func hand(_ session: WebKitSession, _ step: Step) throws {
        try session.control.take(owner: "person")
        if step == .returned { try session.control.release(owner: "person") }
    }

    /// The agent's calls block, so they have a thread of their own.
    private func agent<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { result in
            Thread.detachNewThread { result.resume(with: Result { try work() }) }
        }
    }

    nonisolated private func transport(_ generation: Int?, _ worlds: WorldStore) -> WebKitTransport {
        WebKitTransport(host: host, session: name, expectedGeneration: generation, worlds: worlds)
    }

    @Test(arguments: Step.allCases) func aScriptOfTheEarlierControlDoesNotRun(step: Step) async throws {
        let session = try host.open(name, presentation: .offscreen, profile: .privateContext)
        defer { try? host.close(name) }
        let admitted = session.control.generation, worlds = WorldStore()
        // The world of the agent is there before the person comes.
        _ = try await agent { [self] in try CDPEngine(transport(admitted, worlds)).evaluate("0") as? Int }
        try hand(session, step)
        let failure = await #expect(throws: BrowserError.self) {
            try await agent { [self] in
                _ = try CDPEngine(transport(admitted, worlds)).runJS("document.title = 'agent'")
            }
        }
        #expect(failure?.code == (step == .taken ? "human_required" : "stale_ref"))
        let selected = try await agent { [self] in
            #expect(throws: BrowserError.self) {
                try CDPEngine(transport(admitted, worlds)).choose(0, "one")
            }
            // A read makes a new world and reads again.
            return try CDPEngine(transport(nil, worlds)).evaluate("document.title") as? String
        }
        #expect(selected?.isEmpty == true)
    }

    /// A person comes in the middle of a call. Nothing waits for the handback of a webkit session, and the refusal
    /// says so on the new list.
    @Test func aRefusalInTheMiddleSaysHowTheSessionComesBack() async throws {
        let session = try host.open(name, presentation: .offscreen, profile: .privateContext)
        defer { try? host.close(name) }
        let admitted = session.control.generation
        try hand(session, .taken)
        for list in [ToolList.new, .browserHub] {
            let caller = BrowserContext(
                owner: nil, list: list, policy: .permissive, enter: BrowserContext.standalone.enter) { false }
            let failure = await #expect(throws: BrowserError.self) {
                try await agent { [self] in
                    try BrowserContext.$current.withValue(caller) {
                        _ = try CDPEngine(transport(admitted, WorldStore())).press("Enter")
                    }
                }
            }
            let text = failure?.message ?? ""
            #expect(text.hasPrefix("person controls session") && !text.contains("browser command"), "\(text)")
            #expect(text.contains(BackendControl.webKitHandback) == (list == .new), "\(text)")
        }
    }

    @Test(arguments: Step.allCases) func aQuitOfTheEarlierControlClosesNothing(step: Step) async throws {
        let session = try host.open(name, presentation: .offscreen, profile: .privateContext)
        defer { try? host.close(name) }
        let admitted = session.control.generation
        try hand(session, step)
        let failure = await #expect(throws: BrowserError.self) {
            try await agent { [self] in try transport(admitted, WorldStore()).quit() }
        }
        #expect(failure?.code == (step == .taken ? "human_required" : "stale_ref"))
        #expect(host.existing(name) === session && session.control.isHuman == (step == .taken))
        if step == .taken { try session.control.release(owner: "person") }
        let now = session.control.generation
        try await agent { [self] in try transport(now, WorldStore()).quit() }
        #expect(host.existing(name) == nil)
    }

    /// The person comes between the navigation and the look at the page. The call ends at once and does not poll on.
    @Test(arguments: Step.allCases) func aNavigationStopsItsLookAtThePage(step: Step) async throws {
        let session = try host.open(name, presentation: .offscreen, profile: .privateContext)
        defer { try? host.close(name) }
        let admitted = session.control.generation
        let failure = await #expect(throws: BrowserError.self) {
            try await agent { [self] in
                let engine = CDPEngine(transport(admitted, WorldStore()))
                engine.begin("reload")
                let tool = BrowserTool(home: BrowserHome(folder: URL(fileURLWithPath: "/nonexistent")), list: .new)
                _ = try tool.navigate(engine, "open", "about:blank") { engine in
                    try DispatchQueue.main.sync { try MainActor.assumeIsolated { try hand(session, step) } }
                    return try waitForPage(engine, selector: nil, seconds: 30)
                }
            }
        }
        #expect(failure?.code == (step == .taken ? "human_required" : "stale_ref"), "\(failure?.message ?? "")")
        #expect(failure?.sent == ["open"] && failure?.message.contains("not sent") == false)
        #expect(failure?.message.hasPrefix("Navigation sent. ") == true)
    }
}
