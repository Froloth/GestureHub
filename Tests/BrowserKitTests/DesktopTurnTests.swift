import Foundation
import HubCatalog
import HubCore
import Synchronization
import Testing
@testable import BrowserKit

private let agent = SessionIdentity(agent: "Codex", session: "thread-1", project: "app", pid: getpid(), processStart: nil)

/// The shared desktop as the host grants it. It records who takes what, in order.
private final class Desk: Sendable {
    let log = Mutex<[String]>([])
    let refused: String?
    let entering: @Sendable (String) -> Void
    init(refusing refused: String? = nil, entering: @escaping @Sendable (String) -> Void = { _ in }) {
        (self.refused, self.entering) = (refused, entering)
    }

    func note(_ line: String) { log.withLock { $0.append(line) } }
    var lines: [String] { log.withLock { $0 } }

    var context: BrowserContext {
        BrowserContext(owner: "connection-1", list: .new, policy: .permissive, enter: { turn, _ in
            let name = Self.name(turn)
            self.entering(name)
            if name == self.refused { throw BrowserError(.busy, "The desktop is held.") }
            self.note("+" + name)
            return BrowserGrant(check: {}, release: { self.note("-" + name) })
        }, cancelled: { false })
    }

    private static func name(_ turn: BrowserTurn) -> String {
        switch turn {
        case .foreground: "foreground"
        case let .app(bundle): "app " + bundle
        case let .appSection(bundle): "section " + bundle
        case .frontSection: "front"
        }
    }
}

/// One free browser turn that writes into the same record.
private final class DeskQueue: BrowserCoordination {
    let desk: Desk
    init(_ desk: Desk) { self.desk = desk }
    func acquire(_ resource: String, by caller: BrowserCaller, purpose: String, seconds: Double) throws -> Double {
        desk.note("+turn")
        return 0
    }
    func release(_ resource: String, by key: String) { desk.note("-turn") }
    func waiting(behind key: String) -> [CoordinationWait] { [] }
}

private final class StoppedEngine: HostedEngine {
    let desk: Desk
    init(_ desk: Desk) { self.desk = desk }
    func resource(_ args: [String: Any]) -> String { "browser:fixture" }
    func engine(action: String, args: [String: Any]) throws -> BrowserEngine {
        desk.note("engine")
        throw BrowserError(.browser, "The fixture has no browser.")
    }
    func finished(action: String, args: [String: Any]) throws {}
    func label(_ args: [String: Any]) -> String? { nil }
    func quitText(_ args: [String: Any]) -> String { "" }
}

@Suite struct DesktopTurnOrder {
    private static let chrome = "com.google.Chrome"
    private static let section = ["+section " + chrome, "engine", "-section " + chrome]

    private func run(_ arguments: [String: Any], on desk: Desk) -> [String: Any] {
        let engine = StoppedEngine(desk)
        let tool = BrowserTool(home: BrowserHome(folder: URL(fileURLWithPath: "/nonexistent")),
                               hosted: ["apple_events": engine, "extension": engine, "devtools": engine], list: .new)
        return BrowserSession(identity: agent, tool: tool, coordination: DeskQueue(desk), context: desk.context).call(arguments)
    }

    @Test(arguments: ["click", "fill", "key"])
    func physicalInputTakesTheDesktopBeforeTheBrowser(action: String) {
        let desk = Desk()
        var arguments: [String: Any] = ["engine": "apple_events", "action": action, "browser": "chrome"]
        arguments[action == "key" ? "key" : "ref"] = action == "key" ? "Enter" : "apple_events/1"
        if action != "key" { arguments["element"] = 1 }
        if action == "fill" { arguments["text"] = "Ada" }
        _ = run(arguments, on: desk)
        #expect(desk.lines == ["+foreground", "+app " + Self.chrome, "+turn"] + Self.section
            + ["-turn", "-app " + Self.chrome, "-foreground"])
    }

    @Test func aScriptedWriteTakesOnlyTheApp() {
        for arguments: [String: Any] in [
            ["action": "fill", "element": 1, "ref": "apple_events/1", "option": "Two"], ["action": "navigate", "url": "https://example.test/"]
        ] {
            let desk = Desk()
            _ = run(arguments.merging(["engine": "apple_events", "browser": "chrome"]) { $1 }, on: desk)
            #expect(desk.lines == ["+app " + Self.chrome, "+turn"] + Self.section + ["-turn", "-app " + Self.chrome])
        }
    }

    @Test func aReadTakesOnlyTheSharedSection() {
        for engine in ["apple_events", "extension"] {
            let desk = Desk()
            _ = run(["engine": engine, "action": "tabs"], on: desk)
            #expect(desk.lines == Self.section)
        }
        let desk = Desk()
        _ = run(["engine": "devtools", "action": "tabs"], on: desk)
        #expect(desk.lines == ["engine"], "the devtools Chrome is not the person's browser")
    }

    @Test func aRefusedDesktopReachesNoBrowserAndHoldsNothing() {
        let desk = Desk(refusing: "app " + Self.chrome)
        let reply = run(["engine": "apple_events", "action": "key", "browser": "chrome", "key": "Enter"], on: desk)
        #expect((reply["structuredContent"] as? [String: Any])?["kind"] as? String == "busy")
        #expect(desk.lines == ["+foreground", "-foreground"])
    }

    /// The Mac area takes the app section and then the section of its own extension. A read here that held the private
    /// section while it waits for the app would close a circle once the two areas meet in one process.
    @Test func anExtensionReadWaitsForTheAppWithoutItsPrivateSection() async {
        let home = BrowserHome(folder: URL(fileURLWithPath: "/nonexistent"))
        let extensions = ExtensionEngines(home: home), free = Atomic(false)
        nonisolated(unsafe) let section = extensions.section  // NSRecursiveLock serves every thread.
        let desk = Desk { name in
            guard name.hasPrefix("section") else { return }
            let tried = DispatchSemaphore(value: 0)
            Thread.detachNewThread {
                if section.lock(before: Date(timeIntervalSinceNow: 1)) {
                    free.store(true, ordering: .releasing)
                    section.unlock()
                }
                tried.signal()
            }
            tried.wait()
        }
        let tool = BrowserTool(devTools: DevToolsEngines(home: home), extensions: extensions,
                               hosted: ["extension": StoppedEngine(desk)], list: .new)
        let session = BrowserSession(identity: agent, tool: tool, coordination: DeskQueue(desk), context: desk.context)
        _ = session.call(["engine": "extension", "action": "tabs"])
        let seenFree = free.load(ordering: .acquiring)
        #expect(seenFree)
        #expect(desk.lines == Self.section)
    }
}
