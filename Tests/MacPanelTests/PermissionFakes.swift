import Foundation
import MacControl
@testable import MacPanel
import os

/// A Mac whose permissions the test sets. It counts everything that would ask the person or change something.
final class FakeMac: Sendable {
    struct Values {
        var accessibility = false
        var screen = false
        var newProcessScreen = false
        var automation: [String: Int32] = [:]
        var answer: Int32 = 0
        var opensSettings = true
        var automationReads = 0
        var screenProbes = 0
        /// Browsers whose read blocks until `slowBrowser` is signaled, as a browser that does not answer.
        var stuck: Set<String> = []
        /// In order.
        var acts: [String] = []
    }

    static let safari = PermissionBrowser(id: "com.apple.Safari", name: "Safari")
    static let chrome = PermissionBrowser(id: "com.google.Chrome", name: "Chrome")

    private let lock = OSAllocatedUnfairLock(initialState: Values())
    /// Holds the answer of macOS back until the test lets it go.
    let person = DispatchSemaphore(value: 0)
    let slowBrowser = DispatchSemaphore(value: 0)

    var values: Values { lock.withLock(\.self) }
    func set(_ change: @Sendable (inout Values) -> Void) { lock.withLock { change(&$0) } }
    private func act(_ name: String) { set { $0.acts.append(name) } }

    var system: PermissionSystem {
        PermissionSystem(
            accessibility: { self.values.accessibility },
            screenRecording: { self.values.screen },
            newProcessScreenRecording: {
                {
                    self.set { $0.screenProbes += 1 }
                    return self.values.newProcessScreen
                }
            },
            browsers: { [Self.safari, Self.chrome] },
            automation: { browser in
                self.set { $0.automationReads += 1 }
                if self.values.stuck.contains(browser.id) { self.slowBrowser.wait() }
                return self.values.automation[browser.id] ?? -600
            },
            ask: { self.act("ask \($0)") },
            requestAutomation: { browser in
                self.act("automation \(browser.id)")
                await offMain { self.person.wait() }
                return self.values.answer
            },
            open: { pane in
                self.act("open \(pane)")
                return self.values.opensSettings
            },
            reveal: { self.act("reveal") },
            relaunch: { self.act("relaunch \($0.map(\.rawValue))") }
        )
    }

    @MainActor
    func model() -> PermissionsModel { PermissionsModel(system: system, application: URL(filePath: "/tmp/Test.app")) }
}

/// Waits for a value that arrives from another thread. False after five seconds.
@MainActor
func eventually(_ holds: () -> Bool) async -> Bool {
    for _ in 0..<250 {
        if holds() { return true }
        try? await Task.sleep(for: .milliseconds(20))
    }
    return holds()
}

extension PermissionsState {
    static func fixture(
        _ accessibility: AccessStatus?, _ screen: AccessStatus?, _ browsers: [AutomationStatus?] = []
    ) -> Self {
        var state = Self()
        state.access[.accessibility] = accessibility
        state.access[.screenRecording] = screen
        let names = [
            ("com.apple.Safari", "Safari"), ("com.google.Chrome", "Google Chrome"),
            ("company.thebrowser.Browser", "Arc"),
            ("com.brave.Browser", "Brave Browser"), ("com.microsoft.edgemac", "Microsoft Edge")
        ]
        state.browsers = zip(names, browsers).map { .init(PermissionBrowser(id: $0.0, name: $0.1), status: $1) }
        return state
    }
}
