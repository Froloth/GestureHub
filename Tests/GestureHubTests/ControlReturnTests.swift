import AppKit
import Foundation
@testable import GestureHub
import GestureKit
import Testing

@MainActor
struct ControlReturnTests {
    /// Runs the loop of the main thread as AppKit does after `terminateLater`.
    private func spin(until condition: () -> Bool, limit: TimeInterval = 5) {
        let end = Date(timeIntervalSinceNow: limit)
        while !condition(), Date() < end { RunLoop.main.run(mode: .modalPanel, before: Date(timeIntervalSinceNow: 0.02)) }
    }

    /// A link that never settles must not hold the quit.
    @Test func aReturnThatNeverEndsStopsAtTheLimit() {
        let never = Task<Void, Never> { await withCheckedContinuation { Self.kept = $0 } }
        var answers = 0
        _ = ControlReturn(of: never, limit: 0.2) { answers += 1 }
        #expect(answers == 0)
        spin(until: { answers > 0 })
        #expect(answers == 1)
        Self.kept?.resume()
        Self.kept = nil
    }

    private static var kept: CheckedContinuation<Void, Never>?

    /// The person asks to quit again and again. The control goes back once, and AppKit gets one answer.
    @Test func quittingAgainStartsNoSecondReturn() {
        let order = QuitOrder()
        var returns = 0, finishes = 0, answers = 0
        func ask() -> NSApplication.TerminateReply {
            order.request(returning: {
                returns += 1
                return Task.detached {}
            }, finish: {
                finishes += 1
                return .terminateNow
            }, reply: { answers += 1 })
        }
        #expect(ask() == .terminateLater && ask() == .terminateLater && finishes == 0)
        spin(until: { answers > 0 })
        #expect(answers == 1 && finishes == 1)
        #expect(ask() == .terminateNow && returns == 1 && answers == 1)
    }

    /// The answer to AppKit is one, also when the limit passes after the return.
    @Test func theEndIsToldOnce() {
        var answers = 0
        _ = ControlReturn(of: Task.detached {}, limit: 0.1) { answers += 1 }
        spin(until: { false }, limit: 0.4)
        #expect(answers == 1)
    }
}

@MainActor
struct YieldTests {
    /// "Yield" gives away what the person holds, never the lease of an agent.
    @Test(arguments: [LeaseKind.agent, .human])
    func onlyThePersonsLeaseEnds(kind: LeaseKind) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let leases = LeaseStore(directory: folder)
        let handoffs = HandoffStore(directory: folder, leases: leases)
        let held = try leases.acquire(.init(udid: "DEVICE", owner: "holder", kind: kind, pid: getpid()))
        let asker = AgentIdentity(agentName: "Codex", provider: "openai", sessionID: "asker")
        let request = try handoffs.requestHandoff(udid: "DEVICE", from: asker)
        WorkspaceCoordinator.yield(request, leases: leases, handoffs: handoffs)
        #expect((leases.lease(for: "DEVICE")?.token == held.token) == (kind == .agent))
        // The person holds nothing now: a late click does nothing.
        WorkspaceCoordinator.yield(request, leases: leases, handoffs: handoffs)
        #expect((leases.lease(for: "DEVICE") != nil) == (kind == .agent))
    }
}
