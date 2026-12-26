import ABCDP
@testable import ABChromium
import ABCore
@testable import ABDaemon
import ABProtocol
import Testing

/// A window that only looks takes nothing: no idle time, no stream of another viewer, no turn of the queue.
struct WatchingTests {
    private static func screencast(
        _ action: String, watching: Bool = true, on daemon: HostedDaemon
    ) async throws -> ScreencastResult {
        var params: [String: JSONValue] = ["session": "default", "action": .string(action)]
        if watching { params["watching"] = true }
        return try await daemon.command(.pageScreencast, params).decode(ScreencastResult.self)
    }

    private static func isActive(
        after action: String, watching: Bool = true, on daemon: HostedDaemon
    ) async throws -> Bool {
        try await screencast(action, watching: watching, on: daemon).active
    }

    private static func starts(_ transport: ScriptedTransport) -> Int {
        transport.sentCommands.count { $0.method == "Page.startScreencast" }
    }

    private static func stops(_ transport: ScriptedTransport) -> Int {
        transport.sentCommands.count { $0.method == "Page.stopScreencast" }
    }

    @Test func lookingIsNoUseOfTheSession() async throws {
        try await NavigationPolicyTests.withBrowser(limited: false) { _, daemon, _, _ in
            let used = try #require(await daemon.sessions.sessions[.default]?.lastUsed)
            for action in ["start", "frame", "frame", "stop"] { _ = try await Self.screencast(action, on: daemon) }
            _ = try await daemon.command(.tabList, ["session": "default", "watching": true])
            _ = try await daemon.command(.controlStatus, ["session": "default", "owner": "GestureHub"])
            #expect(await daemon.sessions.sessions[.default]?.lastUsed == used)
            // The same read of an old client counts as before.
            _ = try await Self.screencast("frame", watching: false, on: daemon)
            let later = try #require(await daemon.sessions.sessions[.default]?.lastUsed)
            #expect(later > used)
        }
    }

    /// The mark is no parameter: no other command takes it.
    @Test func onlyReadsCarryTheMark() async throws {
        try await NavigationPolicyTests.withBrowser(limited: false) { _, daemon, _, _ in
            await #expect(throws: ABError.self) {
                _ = try await daemon.command(.dialogStatus, ["session": "default", "watching": true])
            }
            await #expect(throws: ABError.self) {
                _ = try await daemon.command(.tabList, ["session": "default", "watching": "yes"])
            }
        }
    }

    @Test func aWatcherLeavesTheStreamOfAnotherViewer() async throws {
        try await NavigationPolicyTests.withBrowser(limited: false) { _, daemon, _, transport in
            let isStarted = try await Self.isActive(after: "start", watching: false, on: daemon)
            #expect(isStarted)
            let isJoined = try await Self.isActive(after: "start", on: daemon)
            #expect(isJoined)
            #expect(Self.starts(transport) == 1 && Self.stops(transport) == 0, "it joins the stream that runs")
            let isLeftRunning = try await Self.isActive(after: "stop", on: daemon)
            #expect(isLeftRunning)
            #expect(Self.stops(transport) == 0)
            let isStillActive = try await Self.isActive(after: "stop", watching: false, on: daemon)
            #expect(!isStillActive)
        }
    }

    @Test func theLastWatcherStopsTheStreamOfTheWatchers() async throws {
        try await NavigationPolicyTests.withBrowser(limited: false) { _, daemon, _, transport in
            for _ in 0..<2 { _ = try await Self.screencast("start", on: daemon) }
            #expect(Self.starts(transport) == 1)
            let isShared = try await Self.isActive(after: "stop", on: daemon)
            #expect(isShared, "another window still looks")
            let isUsed = try await Self.isActive(after: "stop", on: daemon)
            #expect(!isUsed)
            #expect(Self.stops(transport) == 1)
        }
    }

    /// A viewer with its own size starts the stream again. From then on it is that viewer's.
    @Test func aStreamThatAnotherViewerTookOverStays() async throws {
        try await NavigationPolicyTests.withBrowser(limited: false) { _, daemon, _, _ in
            _ = try await Self.screencast("start", on: daemon)
            _ = try await Self.screencast("start", watching: false, on: daemon)
            let isLeftRunning = try await Self.isActive(after: "stop", on: daemon)
            #expect(isLeftRunning)
        }
    }

    /// No frame ever comes from this page. A viewer waits two seconds for it, a watcher does not.
    @Test func aWatcherHoldsNoQueueForTheFirstFrame() async throws {
        try await NavigationPolicyTests.withBrowser(limited: false) { _, daemon, _, _ in
            let clock = ContinuousClock()
            let time = try await clock.measure { _ = try await Self.screencast("start", on: daemon) }
            #expect(time < BrowserPage.firstFrameWait)
        }
    }

    @Test func theLeaseSaysWhoHoldsIt() async throws {
        try await NavigationPolicyTests.withBrowser(limited: false) { _, daemon, _, _ in
            #expect(await daemon.leaseEpoch(session: .default).owner == nil)
            _ = try await daemon.command(.controlTakeover, ["session": "default", "owner": "GestureHub"])
            #expect(await daemon.leaseEpoch(session: .default).owner == "GestureHub")
        }
    }
}
