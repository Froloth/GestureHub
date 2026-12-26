import AppKit
import MacPanel
import SimulatorPanel
import SwiftUI
import Testing
@testable import GestureHub

/// The settings window of a coordinator of its own. Nothing is ordered in and the app is not activated.
@MainActor
@Suite(.serialized)
struct SettingsTabTests {
    /// A window that says it is on the screen, so that views which look at their window work as in the app.
    private final class ShownWindow: NSWindow {
        override var isVisible: Bool { true }
    }

    private final class Steps { var all: [String] = [] }

    private func withCoordinator(
        saved: String? = nil, _ body: (WorkspaceCoordinator, UserDefaults, Steps) async throws -> Void
    ) async throws {
        let name = "SettingsTabTests-\(UUID().uuidString)", steps = Steps()
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(saved, forKey: SettingsTab.storageKey)
        let permissions = PermissionsModel(fixture: PermissionsState(), application: URL(fileURLWithPath: "/tmp/Test.app"))
        try await body(WorkspaceCoordinator(permissions: permissions, defaults: defaults, activation: .init(
            show: { steps.all.append("show") }, bringToFront: { steps.all.append("front") }
        )), defaults, steps)
    }

    private func eventually(_ holds: () -> Bool) async -> Bool {
        for _ in 0..<150 where !holds() { try? await Task.sleep(for: .milliseconds(20)) }
        return holds()
    }

    @Test func theTabIsKept() async throws {
        try await withCoordinator { coordinator, defaults, _ in
            #expect(coordinator.selectedSettingsTab == .general)
            coordinator.selectedSettingsTab = .theme
            #expect(defaults.string(forKey: SettingsTab.storageKey) == "theme")
        }
        try await withCoordinator(saved: "permissions") { coordinator, _, _ in
            #expect(coordinator.selectedSettingsTab == .permissions)
        }
    }

    @Test func theArgumentNamesATab() {
        #expect(SettingsTab.requested(arguments: ["GestureHub"]) == nil)
        for tab in SettingsTab.allCases {
            #expect(SettingsTab.requested(arguments: ["GestureHub", "--open-settings", tab.rawValue]) == tab)
        }
        #expect(SettingsTab.requested(arguments: ["GestureHub", "--open-settings"]) == .theme)
        #expect(SettingsTab.requested(arguments: ["GestureHub", "--open-settings", "x"]) == .theme)
    }

    /// The window comes before the app does: an app without a window does not get the keyboard.
    @Test func thePermissionsOpenAndThenComeToTheFront() async throws {
        try await withCoordinator { coordinator, _, steps in
            coordinator.openPermissions()
            #expect(coordinator.selectedSettingsTab == .permissions && steps.all.isEmpty)
            coordinator.selectedSettingsTab = .theme
            // The action of SwiftUI comes when the menu bar item appears.
            coordinator.use(settings: { steps.all.append("settings \(coordinator.selectedSettingsTab)") })
            #expect(await eventually { steps.all.count == 3 })
            #expect(steps.all == ["show", "settings permissions", "front"])
            coordinator.use(settings: { steps.all.append("again") })
            try await Task.sleep(for: .milliseconds(50))
            #expect(steps.all.count == 3)
        }
    }

    /// The settings window stays in memory after its first use. The tab must change in it, and a tab that is
    /// not shown must not watch the permissions.
    @Test func aLivingSettingsWindowChangesItsTab() async throws {
        try await withCoordinator(saved: "general") { coordinator, _, _ in
            let window = ShownWindow(contentRect: NSRect(x: -6000, y: -6000, width: 700, height: 760),
                                     styleMask: [.titled], backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: SettingsView()
                .environmentObject(coordinator).environmentObject(ThemeStore.shared))
            window.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(200))
            #expect(coordinator.permissions.visibleScope == .menu)
            coordinator.openPermissions()
            #expect(await eventually { coordinator.permissions.visibleScope == .everything })
            coordinator.selectedSettingsTab = .theme
            #expect(await eventually { coordinator.permissions.visibleScope == .menu })
            coordinator.openPermissions()
            #expect(await eventually { coordinator.permissions.visibleScope == .everything })
            window.contentView = nil
            #expect(await eventually { coordinator.permissions.visibleScope == .menu })
        }
    }
}
