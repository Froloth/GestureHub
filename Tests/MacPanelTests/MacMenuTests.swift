import Foundation
import MacControl
@testable import MacPanel
import Testing

@MainActor
struct MacMenuTests {
    private struct Row {
        let title: String
        var action: MacPanelAction?
        var isOn = false
    }

    private func rows(_ items: [MacMenuItem]) -> [Row] {
        items.flatMap { item in
            switch item {
            case .text(let title): [Row(title: title)]
            case let .button(title, action): [Row(title: title, action: action)]
            case let .choice(title, isOn, action): [Row(title: title, action: action, isOn: isOn)]
            case let .menu(title, inner): [Row(title: title)] + rows(inner)
            }
        }
    }

    private func actions(_ state: MacPanelState) -> [MacPanelAction] { rows(state.menuItems).compactMap(\.action) }

    @Test func busyAreaOffersEveryAction() {
        let found = actions(.busy())
        #expect(found.contains(.releaseFocus(session: "one")))
        #expect(found.contains(.showTutor) && found.contains(.endTutor))
        #expect(found.contains(.setMode(name: "input", value: "auto")))
        #expect(found.contains(.setMode(name: "show", value: "off")))
    }

    @Test func sessionsAndQueueAreNamed() {
        let titles = rows(MacPanelState.busy().menuItems).map(\.title)
        #expect(titles.contains { $0.hasPrefix("Codex · notes · ") })
        #expect(titles.contains { $0.hasPrefix("Claude · site · ") && $0.contains("#1") })
        #expect(titles.contains { $0.contains("#1") && $0.hasSuffix("Claude · site") })
        #expect(titles.contains { $0.contains("TextEdit · 1/3") })
    }

    @Test func onlyTheCurrentModeIsOn() {
        let chosen = rows(MacPanelState.busy().menuItems).filter(\.isOn).compactMap(\.action)
        #expect(chosen == [.setMode(name: "input", value: "background"), .setMode(name: "show", value: "glow")])
    }

    @Test func idleAreaOffersOnlyModes() {
        #expect(actions(.idle).count == 6)
        #expect(actions(.idle).allSatisfy { action in
            if case .setMode = action { true } else { false }
        })
    }

    @Test func aHeldAppIsTheTargetBeforeARunningCall() {
        var state = MacPanelState.busy()
        #expect(state.target == "com.apple.textedit")
        state.occupancy = []
        #expect(state.target == "com.apple.TextEdit")
        let browsing = MacSession.Activity.running(tool: "browser", target: "page", since: .now)
        state.sessions = [.init(id: "web", label: "Web", pid: 9, activity: browsing)]
        #expect(state.target == nil)
    }

    /// The turn of a browser call ends with that call. No button can end it, and the menu says who has it.
    @Test func aBrowserTurnOffersNoRelease() {
        var state = MacPanelState.busy()
        let browser = MacOccupancy.Party(session: "client/3", label: "Codex · shop", pid: 501, since: .now)
        state.occupancy = [.init(resource: .focus, holder: browser)]
        #expect(state.releasableSession(of: state.occupancy[0]) == nil)
        #expect(!actions(state).contains { if case .releaseFocus = $0 { true } else { false } })
        #expect(rows(state.menuItems).contains { $0.title.contains("Codex · shop") })
    }
}
