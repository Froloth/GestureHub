import CoreGraphics
import Foundation
import SimBridge
import Testing
@testable import GestureCore
@testable import SimulatorEngine
@testable import SimulatorCoordination
@testable import GestureAutomationServer
@testable import GestureKit

private func tempCoordDir(_ tag: String = "sqw") -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gesturehub-\(tag)-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

private final class PoolDeviceFixture: GHSimDeviceInfo {
    private let fakeUDID: String
    private let fakeBooted: Bool

    init(_ udid: String, booted: Bool) {
        self.fakeUDID = udid
        self.fakeBooted = booted
        super.init()
    }

    override var udid: String { fakeUDID }
    override var name: String { "Fixture \(fakeUDID)" }
    override var runtimeName: String { "iOS 27.0" }
    override var deviceTypeName: String { "iPhone Fixture" }
    override var isBooted: Bool { fakeBooted }
}

private final class SynchronizedCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Int] = []

    func append(_ value: Int) {
        lock.lock()
        values.append(value)
        lock.unlock()
    }

    var all: [Int] {
        lock.lock()
        defer { lock.unlock() }
        return values
    }
}

private final class SynchronizedBool: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false

    func set(_ value: Bool) {
        lock.lock()
        flag = value
        lock.unlock()
    }

    func get() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return flag
    }
}

@Test func agentIdentityDetectsOrcaAlongsideOtherTools() {
    let orcaOnly = AgentIdentity.detectedFromEnvironment(
        env: ["ORCA_AGENT_ID": "orca-1", "ORCA_WORKTREE": "/tmp/Worktrees/GestureHub"],
        cwd: "/"
    )
    #expect(orcaOnly.agentName == "Orca")
    #expect(orcaOnly.sessionID == "orca-1")
    #expect(orcaOnly.project == "GestureHub")

    let claudeInOrca = AgentIdentity.detectedFromEnvironment(
        env: ["CLAUDECODE": "1", "CLAUDE_CODE_SESSION_ID": "c-1", "ORCA_AGENT_ID": "orca-2", "ORCA_WORKTREE": "/tmp/Repos/mac-pilot"],
        cwd: "/"
    )
    #expect(claudeInOrca.agentName == "Claude Code via Orca")
    #expect(claudeInOrca.sessionID == "c-1")
    #expect(claudeInOrca.project == "mac-pilot")
}

@Test func sessionPresenceStoreTracksAndPrunesDeadAndStaleSessions() {
    let dir = tempCoordDir("presence")
    defer { try? FileManager.default.removeItem(at: dir) }

    let ended = SynchronizedBool()
    let store = SessionPresenceStore(directory: dir, isAlive: { pid, _ in
        pid == 101 || (pid == 102 && !ended.get())
    })

    let now = Date()
    let s1 = AgentSessionRecord(
        identity: AgentIdentity(agentName: "Claude Code", provider: "Anthropic", project: "GestureHub", sessionID: "sess/one"),
        owner: "claude",
        pid: 101,
        processStart: nil,
        startedAt: now.addingTimeInterval(-30),
        lastSeenAt: now,
        state: .busy(tool: "gesture", action: "tap", udid: "UDID-1"),
        leasedUDIDs: ["UDID-1"]
    )
    let s2 = AgentSessionRecord(
        identity: AgentIdentity(agentName: "Codex", provider: "OpenAI", project: "mac-pilot", sessionID: "sess-two"),
        owner: "codex",
        pid: 102,
        processStart: nil,
        startedAt: now.addingTimeInterval(-20),
        lastSeenAt: now,
        state: .waitingDevice(udid: "UDID-1", position: 1, purpose: "UI check"),
        leasedUDIDs: []
    )
    let stale = AgentSessionRecord(
        identity: AgentIdentity(agentName: "Antigravity", provider: "Google", project: "app", sessionID: "sess-stale"),
        owner: "agy",
        pid: 101,
        processStart: nil,
        startedAt: now.addingTimeInterval(-300),
        lastSeenAt: now.addingTimeInterval(-(SessionPresenceStore.staleTimeout + 10)),
        state: .idle,
        leasedUDIDs: []
    )

    store.update(s1)
    store.update(s2)
    store.update(stale)

    let active1 = store.activeSessions(now: now, pruneDead: true)
    #expect(active1.map(\.id) == [s1.id, s2.id])
    #expect(active1[0].state.kind == "busy")
    #expect(active1[1].state.kind == "waiting_device")

    // Dead PID is pruned automatically on next read.
    ended.set(true)
    let active2 = store.activeSessions(now: now, pruneDead: true)
    #expect(active2.map(\.id) == [s1.id])

    store.remove(sessionID: s1.identity.sessionID, pid: s1.pid)
    #expect(store.activeSessions(now: now, pruneDead: true).isEmpty)
}

@Suite(.serialized)
struct SessionQueueTimingTests {
    @Test func leaseStoreQueuesPreserveFIFOMetadataAndReportWaitPosition() throws {
        let dir = tempCoordDir("lease-queue")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = LeaseStore(directory: dir)

        let holderID = AgentIdentity(agentName: "Claude Code", provider: "Anthropic", project: "app", sessionID: "holder-sess")
        let waiter1ID = AgentIdentity(agentName: "Codex", provider: "OpenAI", project: "app", sessionID: "waiter-1-sess")
        let waiter2ID = AgentIdentity(agentName: "Antigravity", provider: "Google", project: "app", sessionID: "waiter-2-sess")

        let holder = try store.acquire(.init(udid: "SIM-1", owner: "holder", purpose: "smoke", kind: .agent, ttl: 60, pid: getpid(), identity: holderID))
        defer { _ = try? store.release(token: holder.token) }

        let waitPositions = SynchronizedCounter()
        let acquiredOrderLock = NSLock()
        var acquiredOrder: [String] = []
        let group = DispatchGroup()
        let waiter1Queued = DispatchSemaphore(value: 0)
        let waiter2Queued = DispatchSemaphore(value: 0)

        group.enter()
        Thread.detachNewThread {
            defer { group.leave() }
            guard let lease = try? store.acquire(
                .init(udid: "SIM-1", owner: "w1", purpose: "tap-test", kind: .agent, ttl: 60, pid: getpid(), wait: 15, identity: waiter1ID),
                onWait: { pos in
                    waitPositions.append(pos)
                    if pos == 1 { waiter1Queued.signal() }
                }
            ) else { return }
            acquiredOrderLock.withLock { acquiredOrder.append("w1") }
            _ = try? store.release(token: lease.token)
        }
        #expect(waiter1Queued.wait(timeout: .now() + 10) == .success)

        group.enter()
        Thread.detachNewThread {
            defer { group.leave() }
            guard let lease = try? store.acquire(
                .init(udid: "SIM-1", owner: "w2", purpose: "scroll-test", kind: .agent, ttl: 60, pid: getpid(), wait: 15, identity: waiter2ID),
                onWait: { pos in
                    if pos == 2 { waiter2Queued.signal() }
                }
            ) else { return }
            acquiredOrderLock.withLock { acquiredOrder.append("w2") }
            _ = try? store.release(token: lease.token)
        }
        #expect(waiter2Queued.wait(timeout: .now() + 10) == .success)

        let q = store.queue(for: "SIM-1")
        #expect(q.count == 2)
        #expect(q.map(\.position) == [1, 2])
        #expect(q.map(\.owner) == ["w1", "w2"])
        #expect(q.map { $0.identity?.agentName } == ["Codex", "Antigravity"])
        #expect(q.map(\.purpose) == ["tap-test", "scroll-test"])
        #expect(store.allQueues()["SIM-1"]?.count == 2)

        try store.release(token: holder.token)
        #expect(group.wait(timeout: .now() + 10) == .success)
        #expect(acquiredOrder == ["w1", "w2"])
        #expect(waitPositions.all.contains(1))
        #expect(store.queue(for: "SIM-1").isEmpty)
    }

    @Test func devicePoolRetriesBudgetUntilClear() throws {
        let dir = tempCoordDir("pool-budget")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = LeaseStore(directory: dir)
        let devices = [PoolDeviceFixture("OFF-1", booted: false)]
        let cleared = SynchronizedBool()
        let waitedBudget = SynchronizedCounter()

        Thread.detachNewThread {
            Thread.sleep(forTimeInterval: 0.25)
            cleared.set(true)
        }

        let options = DevicePool.Options(
            boot: true,
            create: false,
            enforceBudget: true,
            budgetCheck: { _, _ in
                if !cleared.get() {
                    throw LeaseError.budgetExceeded(booted: 1, limit: 1, detail: "busy")
                }
            }
        )

        let lease = try DevicePool.acquire(
            listDevices: { devices },
            bootDevice: { _ in },
            store: store,
            query: DeviceQuery(name: "Fixture"),
            template: .init(udid: "", owner: "pool-waiter", ttl: 60, pid: getpid(), wait: 10),
            options: options,
            onWaitBudget: { pos in waitedBudget.append(pos) }
        )
        #expect(lease.udid == "OFF-1")
        #expect(waitedBudget.all == [1])
    }

    @Test func mcpServerReportsSessionsAndQueueNoticesWithoutAutoLaunch() throws {
        #expect(!GestureHubLauncher.shouldAutoLaunch(environment: ["XCTestConfigurationFilePath": "/tmp/x.xctestconfiguration"]))
        #expect(!GestureHubLauncher.shouldAutoLaunch(environment: ["GESTUREHUB_NO_AUTO_LAUNCH": "1"]))
        #expect(!GestureHubLauncher.shouldAutoLaunch(environment: ["GESTUREHUB_STATE_DIR": "/tmp/custom-state"]))
        #expect(!GestureHubLauncher.shouldAutoLaunch(environment: ["CI": "1"]))

        let dir = tempCoordDir("mcp-sessions")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = LeaseStore(directory: dir)

        let holderID = AgentIdentity(agentName: "Claude Code", provider: "Anthropic", project: "mac-pilot", sessionID: "s-holder")
        let waiterID = AgentIdentity(agentName: "Codex", provider: "OpenAI", project: "GestureHub", sessionID: "s-waiter")

        let holderServer = GestureMCPServer(hub: nil, owner: "holder-mcp", list: .simulator, store: store, identity: holderID)
        let waiterServer = GestureMCPServer(hub: nil, owner: "waiter-mcp", list: .simulator, store: store, identity: waiterID,
                                            controllerFactory: connectionController)
        waiterServer.fixtureDeviceExists = { $0 == "SIM-X" }

        _ = holderServer.handleRequest(["jsonrpc": "2.0", "id": 1, "method": "initialize", "params": ["protocolVersion": "2025-06-18"]])
        _ = waiterServer.handleRequest(["jsonrpc": "2.0", "id": 1, "method": "initialize", "params": ["protocolVersion": "2025-06-18"]])

        let lease = try store.acquire(.init(udid: "SIM-X", owner: "holder-mcp", purpose: "ux-test", kind: .agent, ttl: 60, pid: getpid(), identity: holderID))
        defer { _ = try? store.release(token: lease.token) }

        let queued = DispatchSemaphore(value: 0)
        let bgGroup = DispatchGroup()
        bgGroup.enter()
        Thread.detachNewThread {
            defer { bgGroup.leave() }
            if let acquired = try? store.acquire(
                .init(udid: "SIM-X", owner: "waiter-mcp", purpose: "next-run", kind: .agent, ttl: 60, pid: getpid(), wait: 15, identity: waiterID),
                onWait: { pos in if pos == 1 { queued.signal() } }
            ) {
                _ = try? store.release(token: acquired.token)
            }
        }
        #expect(queued.wait(timeout: .now() + 10) == .success)

        let sessionsReply = holderServer.handleRequest([
            "jsonrpc": "2.0", "id": 2, "method": "tools/call",
            "params": ["name": "device", "arguments": ["action": "sessions"]],
        ])
        let result = sessionsReply?["result"] as? [String: Any]
        let summary = ((result?["content"] as? [[String: Any]])?.first?["text"] as? String) ?? ""
        #expect(!summary.isEmpty && summary.count <= GestureMCPServer.summaryLimit)
        let sc = result?["structuredContent"] as? [String: Any]
        #expect((sc?["sessions"] as? [[String: Any]])?.count == 2)
        #expect((sc?["leases"] as? [[String: Any]])?.count == 1)
        #expect((sc?["queues"] as? [[String: Any]])?.count == 1)
        #expect((sc?["queue_waiters"] as? [[String: Any]])?.count == 1)

        let leaseStatusReply = waiterServer.handleRequest([
            "jsonrpc": "2.0", "id": 3, "method": "tools/call",
            "params": ["name": "device", "arguments": ["action": "lease_status", "udid": "SIM-X"]],
        ])
        let lsContent = (leaseStatusReply?["result"] as? [String: Any])?["structuredContent"] as? [String: Any]
        #expect(lsContent?["waiting"] as? Int == 1)
        #expect((lsContent?["queue"] as? [[String: Any]])?.count == 1)

        #expect(holderServer.queueWaitersForMyLeases().count == 1)
        _ = try? store.release(token: lease.token)
        #expect(bgGroup.wait(timeout: .now() + 10) == .success)
    }
}

@Test func windowArrangerKeepsTileAndCascadeFramesInsideVisibleBounds() {
    let visible = CGRect(x: 0, y: 25, width: 1512, height: 920)
    for count in [1, 2, 3, 4, 6] {
        let tiles = WindowArranger.tileFrames(
            count: count,
            aspectRatios: Array(repeating: CGFloat(0.85), count: count),
            in: visible
        )
        #expect(tiles.count == count, "tile count \(count)")
        for (i, frame) in tiles.enumerated() {
            #expect(visible.contains(frame), "tile \(i) of \(count) outside visibleFrame: \(frame)")
            for j in (i + 1)..<tiles.count {
                #expect(!frame.intersects(tiles[j]), "tiles \(i) and \(j) overlap for count \(count)")
            }
        }

        let cascades = WindowArranger.cascadeFrames(
            count: count,
            windowSize: CGSize(width: 960, height: 760),
            in: visible
        )
        #expect(cascades.count == count, "cascade count \(count)")
        for (i, frame) in cascades.enumerated() {
            #expect(visible.contains(frame), "cascade \(i) of \(count) outside visibleFrame: \(frame)")
        }
        if count > 1 {
            #expect(cascades[0].origin != cascades[1].origin)
        }
    }
}
