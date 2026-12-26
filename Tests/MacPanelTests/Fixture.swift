import Foundation
import MacControl
@testable import MacPanel

extension MacPanelState {
    /// Two sessions work, one of them waits for the focus, and a walkthrough is open.
    static func busy(now: Date = .now) -> Self {
        let codex = MacOccupancy.Party(session: "one", label: "Codex · notes", pid: 501, since: now - 31)
        let claude = MacOccupancy.Party(session: "two", label: "Claude · site", pid: 502, since: now - 12)
        var state = idle
        state.sessions = [
            .init(id: "one", label: codex.label, pid: codex.pid,
                  activity: .running(tool: "act", target: "com.apple.TextEdit", since: now - 4)),
            .init(id: "two", label: claude.label, pid: claude.pid,
                  activity: .waiting(resource: .focus, position: 1, since: claude.since)),
            .init(id: "three", label: "Gemini · docs", pid: 503, activity: .idle)
        ]
        state.occupancy = [
            .init(resource: .app("com.apple.textedit"), holder: codex),
            .init(resource: .focus, holder: codex, waiters: [claude])
        ]
        state.tutor = "TextEdit · 1/3"
        state.allowedApps = ["com.apple.finder", "com.apple.textedit"]
        return state
    }

    static var idle: Self {
        var state = Self()
        state.modes = [
            .init(name: "input", values: ["auto", "background", "foreground"], value: "background"),
            .init(name: "show", values: ["glow", "steps", "off"], value: "glow")
        ]
        return state
    }
}
