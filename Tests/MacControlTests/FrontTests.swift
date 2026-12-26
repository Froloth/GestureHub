import Foundation
import HubCore
@testable import MacControl
import Testing

private final class FrontProbe {
    let ready = DispatchSemaphore(value: 0)
    let done = DispatchSemaphore(value: 0)
    var activated = false

    func activate() {
        activated = true
        ready.signal()
    }

    func report(_ position: Int) {
        if position == 1 { ready.signal() }
    }
}

struct FrontTests {
    private let sections = CoordinationSections()
    private let queue = CoordinationCoordinator()

    @MainActor
    @Test func tutorActivationCompletesInline() {
        var activated = false
        tutorBringFront { activated = true }
        #expect(activated)
    }

    @Test func activationOrder() throws {
        for pair in [("act", "tutor"), ("tutor", "act"), ("act", "devtools"), ("devtools", "act")] {
            let probe = FrontProbe()
            let release = DispatchSemaphore(value: 0)
            let active = DispatchSemaphore(value: 0)
            let ended = DispatchSemaphore(value: 0)
            Thread.detachNewThread {
                defer { ended.signal() }
                do {
                    try run(pair.0, report: nil) {
                        active.signal()
                        #expect(release.wait(timeout: .now() + 10) == .success)
                    }
                } catch { Issue.record(error) }
            }
            try #require(active.wait(timeout: .now() + 10) == .success)
            Thread.detachNewThread {
                defer { probe.done.signal() }
                do { try run(pair.1, report: probe.report, activate: probe.activate) } catch { Issue.record(error) }
            }
            try #require(probe.ready.wait(timeout: .now() + 10) == .success)
            #expect(!probe.activated)
            release.signal()
            try #require(probe.done.wait(timeout: .now() + 10) == .success)
            try #require(ended.wait(timeout: .now() + 10) == .success)
            #expect(probe.activated)
        }
    }

    private func run(_ name: String, report: ((Int) -> Void)?, activate: () -> Void) throws {
        let owner = AgentSession()
        if name == "devtools" {
            try DevTools.launch(call: MacCall(owner), sections: sections, queued: report, activate)
            return
        }
        let args: [String: Any] = ["action": "start", "foreground": true, "app": name]
        let turn = MacTurn(owner, tool: name, args: args, coordinator: queue, sections: sections)
        defer { turn.finish() }
        turn.queued = report
        let resolve: (String) -> String = \.self
        try turn.acquire(args, resolve: resolve)
        if name == "act" {
            try withDesktopInput(MacCall(owner), args: args, mode: "auto", sections: sections, queued: report) { _, _ in
                activate()
            }
        } else {
            activate()
        }
    }

    @Test(arguments: ["foreground", "background"]) func frontAfterApproval(initial: String) throws {
        let owner = AgentSession()
        let args = ["app": "Example"]
        let turn = MacTurn(owner, tool: "act", args: args, coordinator: queue, sections: sections)
        defer { turn.finish() }
        try turn.acquire(args, resolve: { $0.lowercased() }, inputMode: { initial })
        let rival = MacCall(AgentSession())
        try rival.withFrontSection(sections: sections, waitSeconds: 0) {}
        try withDesktopInput(MacCall(owner), args: args, mode: "foreground", sections: sections) { mode, _ in
            #expect(mode == "foreground")
            do {
                try rival.withFrontSection(sections: sections, waitSeconds: 0) {}
                Issue.record("Foreground was unprotected after approval")
            } catch let error as ToolError {
                #expect(error.reason == .resourceBusy)
                #expect(error.message.contains("is held by"))
            }
        }
    }
}
