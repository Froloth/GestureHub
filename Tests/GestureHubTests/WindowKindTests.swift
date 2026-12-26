import AppKit
import BrowserKit
import BrowserPanel
import MacPanel
import SimulatorPanel
import Testing
@testable import GestureHub

@MainActor
@Suite(.serialized)
struct WindowKindTests {
    private func window() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: -6000, y: -6000, width: 300, height: 300),
                              styleMask: [.titled, .closable], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        return window
    }

    @Test func everyKindHasItsOwnNames() {
        #expect(Set(WindowKind.allCases.map(\.sceneID)).count == WindowKind.allCases.count)
        #expect(Set(WindowKind.allCases.map(\.tabbingIdentifier)).count == WindowKind.allCases.count)
    }

    @Test func theKindUsedLastIsKept() throws {
        let name = "WindowKindTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(WindowKind.lastUsed(in: defaults) == .simulator)
        WindowKind.mac.saveAsLastUsed(in: defaults)
        #expect(WindowKind.lastUsed(in: defaults) == .mac)
        #expect(WindowKind.first(arguments: ["GestureHub"], defaults: defaults) == .mac)
        #expect(WindowKind.first(arguments: ["GestureHub", "--menubar"], defaults: defaults) == nil)
        #expect(WindowKind.first(arguments: ["GestureHub", "--ui-selftest"], defaults: defaults) == .simulator)
        #expect(WindowKind.restores(arguments: ["GestureHub"]) && !WindowKind.restores(arguments: ["GestureHub", "--menubar"]))
        defaults.set("gone", forKey: "lastWindowKind")
        #expect(WindowKind.lastUsed(in: defaults) == .simulator)
    }

    /// The app that comes back after a reset opens the permissions and nothing else. Every other start is as before.
    @Test func showPermissionsWinsOverTheMenuBar() throws {
        let name = "WindowKindTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let plain = ["GestureHub"], menu = plain + ["--menubar"]
        let show = plain + ["--show-permissions"], both = menu + ["--show-permissions"]
        #expect([plain, menu, show, both].map { WindowKind.showsPermissions(arguments: $0) } == [false, false, true, true])
        #expect([plain, menu, show, both].map { WindowKind.isMenuBarOnly(arguments: $0) } == [false, true, false, false])
        #expect([plain, menu, show, both].map { WindowKind.first(arguments: $0, defaults: defaults) } == [.simulator, nil, nil, nil])
        #expect(PermissionRelaunch.script.contains(" --args --show-permissions "))
    }

    /// Runs with a fresh set of defaults that has the deadline of a reset, if `due`.
    private func afterReset(due: Bool = true, _ body: (UserDefaults) throws -> Void) throws {
        let name = "WindowKindTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        if due { defaults.set(Date().timeIntervalSince1970 + 60, forKey: PermissionReturn.key) }
        try body(defaults)
    }

    /// A client can start the app before the helper does, without the argument.
    @Test func aResetShowsThePermissionsHoweverTheAppStarts() throws {
        for arguments in [["GestureHub"], ["GestureHub", "--menubar"], ["GestureHub", "--show-permissions"]] {
            try afterReset { defaults in
                #expect(WindowKind.first(arguments: arguments, defaults: defaults) == nil)
                var route = LaunchRoute(defaults: defaults)
                #expect(route.launch(arguments: arguments) == .permissions)
                #expect(defaults.object(forKey: PermissionReturn.key) == nil)
                // The deadline counts once: the next start is a usual one.
                var next = LaunchRoute(defaults: defaults)
                #expect(next.launch(arguments: ["GestureHub", "--menubar"]) == .menuBar)
            }
        }
        try afterReset(due: false) { defaults in
            var route = LaunchRoute(defaults: defaults)
            #expect(route.launch(arguments: ["GestureHub"]) == .windows && !route.reopensPermissions())
        }
    }

    /// `open --args` gives a running app no arguments: it only asks to reopen.
    @Test func aReopenAfterAResetShowsThePermissions() throws {
        func reopen(_ delegate: AppDelegate, visible: Bool = false) -> [String] {
            var opened: [String] = []
            delegate.openPermissions = { opened.append("permissions") }
            delegate.openLastUsed = { opened.append("last") }
            let answer = delegate.applicationShouldHandleReopen(.shared, hasVisibleWindows: visible)
            #expect(answer == (opened.isEmpty && visible))
            return opened
        }
        for visible in [false, true] {
            try afterReset { defaults in
                let delegate = AppDelegate()
                delegate.route = LaunchRoute(defaults: defaults)
                #expect(reopen(delegate, visible: visible) == ["permissions"])
                #expect(reopen(delegate) == ["last"] && reopen(delegate, visible: true).isEmpty)
            }
        }
        // A client started the app first and used the deadline. The `open` of the helper still comes.
        try afterReset { defaults in
            let delegate = AppDelegate()
            delegate.route = LaunchRoute(defaults: defaults)
            #expect(delegate.route.launch(arguments: ["GestureHub", "--menubar"]) == .permissions)
            #expect(reopen(delegate) == ["permissions"] && reopen(delegate) == ["last"])
        }
        // The helper started the app itself: no reopen is on its way.
        try afterReset { defaults in
            let delegate = AppDelegate()
            delegate.route = LaunchRoute(defaults: defaults)
            #expect(delegate.route.launch(arguments: ["GestureHub", "--show-permissions"]) == .permissions)
            #expect(reopen(delegate) == ["last"])
        }
    }

    /// The permissions list has the browsers of the apple_events engine, by the same bundle IDs.
    @Test(arguments: ["safari", "chrome", "arc", "brave", "edge", "vivaldi", "opera", "chromium"])
    func everyBrowserOfTheEngineHasARow(name: String) throws {
        #expect(PermissionBrowser.supported.contains(try AppleBrowser.resolve(name).bundleID))
        #expect(PermissionBrowser.supported.count == 8)
    }

    @Test func closingOneKindLeavesTheOther() {
        let simulators = WindowKindController(kind: .simulator), mac = WindowKindController(kind: .mac)
        let first = window(), second = window(), panel = window()
        let ids = [UUID(), UUID(), UUID()]
        simulators.register(id: ids[0], window: first, model: nil)
        simulators.register(id: ids[1], window: second, model: nil)
        mac.register(id: ids[2], window: panel, model: nil)
        #expect(first.tabbingIdentifier == second.tabbingIdentifier && first.tabbingIdentifier != panel.tabbingIdentifier)
        #expect(simulators.owns(second) && !simulators.owns(panel) && mac.owns(panel))

        var closed: [NSWindow] = []
        let token = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: nil) { note in
            MainActor.assumeIsolated { if let window = note.object as? NSWindow { closed.append(window) } }
        }
        defer { NotificationCenter.default.removeObserver(token) }
        simulators.closeAll()
        #expect(closed.contains(first) && closed.contains(second) && !closed.contains(panel))

        simulators.unregister(id: ids[0])
        #expect(simulators.entries.map(\.id) == [ids[1]] && mac.entries.map(\.id) == [ids[2]])
    }

    @Test func registeringAgainKeepsTheOrder() {
        let controller = WindowKindController(kind: .simulator)
        let ids = [UUID(), UUID()]
        let first = window(), second = window(), moved = window()
        controller.register(id: ids[0], window: first, model: nil)
        controller.register(id: ids[1], window: second, model: nil)
        controller.register(id: ids[0], window: moved, model: nil)
        #expect(controller.entries.map(\.id) == ids)
        #expect(controller.owns(moved) && !controller.owns(first))
    }

    @Test func oneAgentInTwoAreasIsOneSession() {
        var mac = MacPanelState()
        mac.sessions = [.init(id: "a", label: "Codex", pid: 7, activity: .idle), .init(id: "b", label: "Claude", pid: 8, activity: .idle)]
        let party = MacOccupancy.Party(session: "a", label: "Codex", pid: 7, since: .now)
        mac.occupancy = [.init(resource: .focus, holder: party, waiters: [party])]
        let counts = HubCounts(simulatorPIDs: [7, 9], leases: 1, waiting: 2, mac: mac)
        #expect(counts.sessions == 3 && counts.held == 2 && counts.waiting == 3)
        #expect(HubCounts(simulatorPIDs: [7], leases: 0, waiting: 0, mac: nil).sessions == 1)
    }
}

@MainActor
@Suite(.serialized)
struct BrowserWindowKindTests {
    private func window(_ identifier: String? = nil) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: -6000, y: -6000, width: 300, height: 300),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.identifier = identifier.map { NSUserInterfaceItemIdentifier($0) }
        return window
    }

    /// The window that WebKit made counts as one browser window, however often it is found.
    @Test func aWebKitWindowIsABrowserWindowOnce() {
        let controller = WindowKindController(kind: .browser)
        let session = window("GestureHub.WebKit.docs"), other = window("GestureHub.WebKit.shop")
        #expect(WebKitWindow.owns(session) && !WebKitWindow.owns(window()) && !WebKitWindow.owns(window("GestureHub.MacApproval")))
        controller.adopt([session])
        controller.adopt([session, other])
        #expect(controller.entries.count == 2 && controller.owns(session) && controller.owns(other))
    }

    /// It belongs to its session: the app counts it, and "Arrange" and "Close All" leave it alone.
    @Test func aWebKitWindowIsLeftAlone() {
        let controller = WindowKindController(kind: .browser)
        let session = Shown(contentRect: NSRect(x: -6000, y: -6000, width: 300, height: 300),
                            styleMask: [.titled], backing: .buffered, defer: true)
        session.isReleasedWhenClosed = false
        controller.adopt([session])
        #expect(controller.visible.count == 1 && controller.ownVisible.isEmpty)
        let frame = session.frame
        controller.arrange(.tile)
        controller.closeAll()
        #expect(session.frame == frame && !session.hasClosed)
    }

    /// It says that it is on the screen without being there.
    private final class Shown: NSWindow {
        var hasClosed = false
        override var isVisible: Bool { true }
        override func close() { hasClosed = true }
    }

    @Test func theMenuBarCountsTheBrowserArea() {
        var browser = BrowserPanelState()
        browser.agents = [.init(label: "Codex", pid: 7), .init(label: "Claude", pid: 8)]
        browser.sessions = [
            .init(id: .init(backend: .chromium, name: "a"), detail: "", controller: .agent("Codex"), waiters: ["Claude"]),
            .init(id: .init(backend: .chromium, name: "b"), detail: "", controller: .nobody)
        ]
        let counts = HubCounts(simulatorPIDs: [7], leases: 1, waiting: 0, mac: nil, browser: browser)
        #expect(counts.sessions == 2 && counts.held == 2 && counts.waiting == 1)
    }
}
