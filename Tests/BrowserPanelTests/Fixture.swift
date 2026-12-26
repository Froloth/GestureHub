import ABCore
@testable import ABPortal
import ABProtocol
import AppKit
@testable import BrowserPanel
import Foundation
import Synchronization
import Testing

/// Records what the window asks of its session. The test plays the session.
final class FakeLink: PortalLink {
    let options: PortalOptions
    let display: any PortalDisplay
    private struct Log {
        var isStarted = false
        var sent: [PortalInput] = []
        var endings: [PortalEnding] = []
    }
    private let log = Mutex(Log())

    init(options: PortalOptions, display: any PortalDisplay) {
        self.options = options
        self.display = display
    }

    func start() { log.withLock { $0.isStarted = true } }
    func send(_ input: PortalInput) { log.withLock { $0.sent.append(input) } }
    func end(_ ending: PortalEnding) { log.withLock { $0.endings.append(ending) } }

    var isStarted: Bool { log.withLock { $0.isStarted } }
    var sent: [PortalInput] { log.withLock { $0.sent } }
    var endings: [PortalEnding] { log.withLock { $0.endings } }
}

@MainActor
final class FakeSessions {
    private(set) var links: [FakeLink] = []
    private let area = Area()
    let panel: BrowserPanelModel

    /// What the browser area answers, and the calls of `browser` that it got.
    var state: BrowserPanelState? {
        get { area.state.withLock { $0 } }
        set { area.state.withLock { $0 = newValue } }
    }
    var isRefusing: Bool {
        get { area.isRefusing.withLock { $0 } }
        set { area.isRefusing.withLock { $0 = newValue } }
    }
    /// While it is true, the answer of `browser` stays away.
    var isHolding: Bool {
        get { area.isHolding.withLock { $0 } }
        set { area.isHolding.withLock { $0 = newValue } }
    }
    /// While it is true, no link comes to be.
    var makesLinksLate = false
    /// What the area answers after the next successful `take`. The next read shows it.
    var stateAfterTake: BrowserPanelState?? {
        get { area.stateAfterTake.withLock { $0 } }
        set { area.stateAfterTake.withLock { $0 = newValue } }
    }
    var operations: [String?] { calls.map { $0["op"] } }
    var calls: [[String: String]] { area.calls.withLock { $0 } }

    private final class Area: Sendable {
        let calls = Mutex<[[String: String]]>([])
        let state = Mutex<BrowserPanelState?>(BrowserPanelState())
        let isRefusing = Mutex(false)
        let isHolding = Mutex(false)
        let stateAfterTake = Mutex<BrowserPanelState??>(nil)

        /// The rows name the person as the area does.
        func note(_ arguments: [String: String]) {
            if arguments["op"] == "take", let next = stateAfterTake.withLock({ $0 }) {
                state.withLock { $0 = next }
                return
            }
            guard let backend = arguments["backend"].flatMap(BrowserSession.Backend.init),
                  let name = arguments["session"] else { return }
            let owner = arguments["op"] == "take" ? arguments["owner"] : nil
            let controller = owner.map(BrowserSession.Controller.person) ?? .nobody
            state.withLock { state in
                state?.sessions.removeAll { $0.id == .init(backend: backend, name: name) }
                state?.sessions.append(
                    BrowserSession(id: .init(backend: backend, name: name), detail: "", controller: controller))
            }
        }
    }

    init() {
        panel = BrowserPanelModel(source: BrowserSource { [area] in
            area.state.withLock { $0 }
        } call: { [area] arguments in
            area.calls.withLock { $0.append(arguments) }
            while area.isHolding.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(2)) }
            if area.isRefusing.withLock({ $0 }) { throw ABError(.humanRequired, "someone controls it") }
            area.note(arguments)
            return "done"
        } home: {
            FileManager.default.temporaryDirectory
        })
    }

    func link(_ options: PortalOptions, _ display: any PortalDisplay) async throws -> any PortalLink {
        while makesLinksLate { try await Task.sleep(for: .milliseconds(2)) }
        let link = FakeLink(options: options, display: display)
        links.append(link)
        return link
    }

    func page(_ name: String = "default", _ backend: BrowserSession.Backend = .chromium) -> BrowserPageModel {
        BrowserPageModel(id: .init(backend: backend, name: name), panel: panel, link: link)
    }

    func windows() -> BrowserWindows { BrowserWindows(panel: panel, link: link) }

    /// The link with this number comes, and its session is open.
    func open(_ index: Int, _ control: PortalControl = .agent) async throws {
        try #require(await eventually { links.count > index })
        links[index].display.portalDidOpen(Self.status(control))
    }

    /// The link with this number settled its end.
    func settle(_ index: Int, _ ending: PortalEnding) async throws {
        try #require(await eventually { links.count > index })
        links[index].display.portalDidEnd(ending)
    }

    /// The window asked this link to end so, and the link did.
    func end(_ index: Int, _ ending: PortalEnding) async throws {
        try #require(await eventually { endings(index) == [ending] })
        links[index].display.portalDidEnd(ending)
    }

    func endings(_ index: Int) -> [PortalEnding] { links.indices.contains(index) ? links[index].endings : [] }
    func isWatching(_ index: Int) -> Bool? { links.indices.contains(index) ? links[index].options.isWatching : nil }

    static func status(_ control: PortalControl, label: PortalGateLabel = .page) -> PortalStatus {
        PortalStatus(control: control, label: label, host: "example.com")
    }
}

extension BrowserSession.Key {
    static let main = Self(backend: .chromium, name: "default")
    static let web = Self(backend: .webkit, name: "docs")
}

extension PortalEnding {
    static let gone = Self.failed(ABError(.sessionNotFound, "no session default"))
    static let refused = Self.failed(ABError(.humanRequired, "another person controls session default"))
}

/// Gives the work of the main actor time to do what it must not do.
@MainActor
func quiet() async { try? await Task.sleep(for: .milliseconds(40)) }

/// Waits for work that the main actor still has to run.
@MainActor
func eventually(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<200 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return condition()
}
