import BrowserKit
import Foundation
import HubCore
@testable import HubServer
@testable import MacControl
import Testing

struct JoinedTurnTests {
    @Test func browserSharesTheDesktopAndHonorsMacRelease() throws {
        try MacConfigurationSlot.process.install(MacListenerTests().config)
        var desktop = MacDesktop()
        desktop.watchBrowserTurn = { _ in nil }
        try MacDesktop.$current.withValue(desktop) { try verify(desktop) }
    }

    private func verify(_ desktop: MacDesktop) throws {
        let identity = AgentIdentity(agentName: "same", provider: "same", sessionID: "same")
        let client = ClientConnection(pid: getpid(), identity: identity)
        let another = ClientConnection(pid: getpid(), identity: identity)
        let chain = AgentSession().coordinationHolder(tool: "act")
        let queue = desktop.coordinator
        let first = BrowserDesktop(isolated: false, client: client, macSessionID: chain.sessionID)
        let second = BrowserDesktop(isolated: false, client: another)
        guard case .acquired = queue.acquire(resource: .desktopFocus, holder: chain, waitSeconds: 0) else {
            Issue.record("Could not hold the desktop")
            return
        }
        let busy = #expect(throws: BrowserError.self) {
            _ = try first.enter(.app("test.app"), call: 1, seconds: 0) { false }
        }
        #expect(busy?.kind == .busy)
        // A running act holds a turn. Only a kept focus outlives that call and
        // requires an explicit end. BrowserChainTests covers that with a fake app.
        #expect(busy?.message.contains("End the foreground interaction") == false)
        queue.releaseAll(sessionID: chain.sessionID)
        let grant = try first.enter(.foreground, call: 2, seconds: 0) { false }
        defer { grant.release() }
        #expect(grant.notice == macConfiguration.inputMonitoringHelp)
        #expect(queue.holder(for: .desktopFocus)?.sessionID == client.id.string + "/2")
        let app = try first.enter(.app("test.app"), call: 2, seconds: 0) { false }
        defer { app.release() }
        let blocked = #expect(throws: BrowserError.self) {
            _ = try second.enter(.app("test.app"), call: 2, seconds: 0) { false }
        }
        #expect(blocked?.kind == .busy)
        try grant.check()
        HostedMac.stopBrowser(chain.sessionID)
        try grant.check() // A stale act row cannot stop a later browser turn.
        HostedMac.stopBrowser(client.id.string + "/2")
        #expect(throws: BrowserError.self) { try grant.check() }
    }
}
