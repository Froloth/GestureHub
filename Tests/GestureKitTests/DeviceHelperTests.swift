import Darwin
import Foundation
import GestureAutomationServer
import SimulatorCoordination
@testable import SimulatorEngine
import GestureCore
import Testing

private final class CrashedHelper: DeviceHelper {
    let ended = DispatchSemaphore(value: 0)

    func execute(_ request: Data, cancellation: Data, cancelled: @Sendable () -> Bool) throws -> Data {
        throw CocoaError(.fileReadUnknown)
    }

    func end(force: Bool) { ended.signal() }
}

@Test(.watchdog) func helperFailureKeepsTokenAndReleaseEndsChild() throws {
    let store = connectionStore()
    defer { try? FileManager.default.removeItem(at: store.directory) }
    let server = connectionServer(store)
    defer { server.closeConnection() }
    let child = CrashedHelper()
    server.makeHelper = { _ in child }
    let first = try #require(connectionAcquire(server, "SIM-A"))
    let second = try #require(connectionAcquire(server, "SIM-B"))
    let result = connectionCall(server, ["token": first, "action": "tap", "x": 0.5, "y": 0.5], tool: "gesture")
    #expect(result["isError"] as? Bool == true)
    #expect(GestureMCPServer.compactJSON(result).contains("unverifiable"))
    #expect(child.ended.wait(timeout: .now() + 3) == .success)
    #expect(store.lease(token: first) != nil)
    _ = connectionCall(server, ["token": second, "action": "release"])
    #expect(child.ended.wait(timeout: .now() + 3) == .success)
    #expect(store.lease(token: second) == nil)
    #expect(store.lease(token: first) != nil)
}

@Test(.watchdog) func orphanedAcquireDoesNotBlockReconnect() throws {
    let store = connectionStore()
    defer { try? FileManager.default.removeItem(at: store.directory) }
    let first = connectionServer(store), live = connectionServer(store), next = connectionServer(store)
    defer { first.closeConnection(); live.closeConnection(); next.closeConnection() }
    let known = try #require(connectionAcquire(first, "SIM-A"))
    let unknown = try #require(connectionAcquire(first, "SIM-B"))
    let busy = try #require(connectionAcquire(live, "SIM-C"))
    let oneShot = try store.acquire(.init(udid: "SIM-D", owner: "same", pid: getpid()))
    first.closeConnection(keepingLeases: true)
    #expect(store.lease(token: unknown) != nil)
    #expect(try next.resume(tokens: [known]).map(\.token) == [known])
    #expect(store.lease(token: unknown) == nil)
    #expect(store.lease(token: busy) != nil)
    #expect(store.lease(token: oneShot.token) != nil)
    #expect(connectionAcquire(next, "SIM-B") != nil)
}

private final class EchoHelper: DeviceHelper {
    let ended = DispatchSemaphore(value: 0)
    let forced = DispatchSemaphore(value: 0)

    func execute(_ request: Data, cancellation: Data, cancelled: @Sendable () -> Bool) throws -> Data {
        Data(#"{"id":1,"result":{"helper":true}}"#.utf8)
    }

    func end(force: Bool) {
        if force { forced.signal() }
        ended.signal()
    }
}

@Test(.watchdog) func deviceQueriesAndRevocationUseTheLeasedChild() throws {
    let store = connectionStore()
    defer { try? FileManager.default.removeItem(at: store.directory) }
    let server = connectionServer(store), child = EchoHelper()
    defer { server.closeConnection() }
    server.makeHelper = { _ in child }
    let token = try #require(connectionAcquire(server, "SIM-A"))
    for action in ["displays", "caps"] {
        #expect(connectionCall(server, ["action": action, "token": token])["helper"] as? Bool == true)
    }
    #expect(child.ended.wait(timeout: .now()) == .timedOut)
    _ = try store.forceRelease(udid: "SIM-A")
    #expect(child.ended.wait(timeout: .now() + 10) == .success)
    let deadline = DispatchTime.now() + 10
    while !server.heldTokens.isEmpty && DispatchTime.now() < deadline { Thread.sleep(forTimeInterval: 0.01) }
    #expect(server.heldTokens.isEmpty)
}

@Test(.watchdog) func borrowedInputKeepsNoticesAndParentPresence() throws {
    let store = connectionStore()
    defer { try? FileManager.default.removeItem(at: store.directory) }
    let parent = connectionServer(store), peer = connectionServer(store)
    defer { parent.closeConnection(); peer.closeConnection() }
    let token = try #require(connectionAcquire(parent, "SIM-A"))
    let worker = GestureMCPServer(hub: nil, owner: parent.owner, list: .simulator, store: store, connection: parent.connection,
                                  controllerFactory: connectionController)
    worker.recordsPresence = false
    worker.borrowedToken = token
    let request = connectionCall(peer, ["action": "handoff_request", "udid": "SIM-A"])
    try #require(request["isError"] as? Bool == false)
    let finished = DispatchSemaphore(value: 0)
    Thread.detachNewThread {
        _ = connectionAcquire(peer, "SIM-A", wait: 30)
        finished.signal()
    }
    defer {
        peer.closeConnection()
        #expect(finished.wait(timeout: .now() + 10) == .success)
    }
    let deadline = DispatchTime.now() + 10
    while store.waiting(for: "SIM-A") == 0 && DispatchTime.now() < deadline { Thread.sleep(forTimeInterval: 0.01) }
    let args: [String: Any] = ["action": "tap", "token": token, "x": 0.5, "y": 0.5]
    let reply = GestureMCPServer.compactJSON(connectionCall(worker, args, tool: "gesture"))
    #expect(reply.contains("Handoff:"))
    #expect(reply.contains("Queue:"))
    worker.closeConnection()
    let records = SessionPresenceStore(directory: store.directory).activeSessions()
    #expect(records.contains { $0.connection == parent.connection.id })
    #expect(store.lease(token: token) != nil)
}

private final class StuckHelper: DeviceHelper {
    let started = DispatchSemaphore(value: 0)
    let fenced = DispatchSemaphore(value: 0)

    func execute(_ request: Data, cancellation: Data, cancelled: @Sendable () -> Bool) throws -> Data {
        started.signal()
        _ = fenced.wait(timeout: .now() + 25)
        return Data(#"{"id":1,"result":{}}"#.utf8)
    }

    func end(force: Bool) {
        #expect(force)
        fenced.signal()
    }
}

@Test(.watchdog) func onlyAnExecutingHelperIsForced() throws {
    let store = connectionStore()
    defer { try? FileManager.default.removeItem(at: store.directory) }
    let server = connectionServer(store), stuck = StuckHelper(), idle = EchoHelper()
    defer { stuck.fenced.signal(); server.closeConnection() }
    server.makeHelper = { _ in stuck }
    let token = try #require(connectionAcquire(server, "SIM-A"))
    server.makeHelper = { _ in idle }
    _ = try #require(connectionAcquire(server, "SIM-B"))
    let finished = DispatchSemaphore(value: 0)
    Thread.detachNewThread {
        _ = connectionCall(server, ["action": "tap", "token": token, "x": 0.5, "y": 0.5], tool: "gesture")
        finished.signal()
    }
    try #require(stuck.started.wait(timeout: .now() + 10) == .success)
    server.shutdown(until: .now() + 5)
    #expect(finished.wait(timeout: .now() + 10) == .success)
    #expect(idle.ended.wait(timeout: .now()) == .success)
    #expect(idle.forced.wait(timeout: .now()) == .timedOut)
    #expect(store.leases().count == 2)
}

@Test(.watchdog) func unreadableRegistryDoesNotRevokeLease() throws {
    let store = connectionStore()
    let files = FileManager.default
    defer { try? files.removeItem(at: store.directory) }
    let server = connectionServer(store), child = EchoHelper()
    defer { server.closeConnection() }
    server.makeHelper = { _ in child }
    let token = try #require(connectionAcquire(server, "SIM-A"))
    let registry = store.directory.appendingPathComponent("registry.json")
    let saved = try Data(contentsOf: registry)
    let lock = store.directory.appendingPathComponent("registry.lock")
    let invalid = store.directory.appendingPathComponent("bad-lock")
    try files.createSymbolicLink(at: invalid, withDestinationURL: store.directory)
    try #require(rename(invalid.path, lock.path) == 0)
    for action in ["displays", "release"] {
        #expect(connectionCall(server, ["action": action, "token": token])["isError"] as? Bool == true)
        #expect(server.heldTokens == [token])
    }
    try files.removeItem(at: lock)
    try Data("bad registry".utf8).write(to: registry, options: .atomic)
    #expect(connectionCall(server, ["action": "caps", "token": token])["isError"] as? Bool == true)
    try saved.write(to: registry, options: .atomic)
    #expect(child.ended.wait(timeout: .now()) == .timedOut)
    #expect(connectionCall(server, ["action": "displays", "token": token])["helper"] as? Bool == true)
    #expect(server.heldTokens == [token])
}

private func duplicateMarker(_ token: String) -> Int32? {
    var path = [CChar](repeating: 0, count: Int(MAXPATHLEN))
    for fd in 0..<getdtablesize() where fcntl(fd, F_GETPATH, &path) == 0 {
        let name = path.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
        if URL(fileURLWithPath: name).lastPathComponent == ".lease-\(token.uppercased())" {
            return fcntl(fd, F_DUPFD_CLOEXEC, 0)
        }
    }
    return nil
}

@Test(.watchdog) func resumeWhileAnotherDescriptorKeepsTheMarkerOpen() throws {
    let store = connectionStore()
    defer { try? FileManager.default.removeItem(at: store.directory) }
    let app = connectionServer(store)
    let local = GestureMCPServer(hub: nil, owner: app.owner, store: store, controllerFactory: connectionController)
    defer { app.closeConnection(); local.closeConnection() }
    let token = try #require(connectionAcquire(app, "SIM-A"))
    let duplicate = try #require(duplicateMarker(token))
    try #require(duplicate >= 0)
    defer { close(duplicate) }
    app.closeConnection(keepingLeases: true)
    #expect(try local.resumeLocally(tokens: [token]))
    #expect(local.heldTokens == [token])
}

@Test(.watchdog) func localFallbackResumesOnlyUnfencedTokens() throws {
    let store = connectionStore()
    defer { try? FileManager.default.removeItem(at: store.directory) }
    let app = connectionServer(store)
    let local = GestureMCPServer(hub: nil, owner: app.owner, store: store, controllerFactory: connectionController)
    defer { app.closeConnection(); local.closeConnection() }
    let token = try #require(connectionAcquire(app, "SIM-A"))
    let gone = try #require(connectionAcquire(app, "SIM-B"))
    _ = try store.forceRelease(udid: "SIM-B")
    let tokens = [token, gone]
    #expect(try !local.resumeLocally(tokens: tokens))
    #expect(local.heldTokens.isEmpty)
    app.closeConnection(keepingLeases: true)
    #expect(try local.resumeLocally(tokens: tokens))
    #expect(local.heldTokens == [token])
    #expect(connectionCall(local, ["action": "release", "token": token])["isError"] as? Bool == false)
    #expect(store.lease(token: token) == nil)
    #expect(try local.resumeLocally(tokens: tokens))
    #expect(local.heldTokens.isEmpty)
}

@Test(.watchdog) func revokedLeaseRejectsControllerStillOpening() throws {
    let store = connectionStore()
    defer { try? FileManager.default.removeItem(at: store.directory) }
    let controller = connectionController("SIM-A")
    let opening = DispatchSemaphore(value: 0), proceed = DispatchSemaphore(value: 0)
    let finished = DispatchSemaphore(value: 0)
    let server = GestureMCPServer(hub: nil, owner: "same", store: store,
                                  connection: .init(pid: getpid(), identity: .detectedFromEnvironment()),
                                  controllerFactory: { _ in
        opening.signal()
        try #require(proceed.wait(timeout: .now() + 25) == .success)
        return controller
    })
    defer { proceed.signal(); server.closeConnection() }
    let token = try #require(connectionAcquire(server, "SIM-A"))
    Thread.detachNewThread {
        defer { finished.signal() }
        _ = connectionCall(server, ["action": "displays", "token": token])
    }
    try #require(opening.wait(timeout: .now() + 10) == .success)
    _ = try store.forceRelease(udid: "SIM-A")
    let deadline = DispatchTime.now() + 10
    while !server.heldTokens.isEmpty && DispatchTime.now() < deadline { Thread.sleep(forTimeInterval: 0.01) }
    try #require(server.heldTokens.isEmpty)
    proceed.signal()
    try #require(finished.wait(timeout: .now() + 10) == .success)
    #expect(throws: (any Error).self) { try controller.requireOpenInput() }
}

@Test(.watchdog) func missingRegistryMeansUnknownTokenAndDropsMarker() throws {
    let store = connectionStore(), files = FileManager.default
    defer { try? files.removeItem(at: store.directory) }
    let server = connectionServer(store), child = EchoHelper()
    defer { server.closeConnection() }
    server.makeHelper = { _ in child }
    let registry = store.directory.appendingPathComponent("registry.json")
    let stale = UUID().uuidString
    try #require(!files.fileExists(atPath: registry.path))
    let reply = connectionCall(server, ["action": "displays", "token": stale])
    let content = reply["content"] as? [[String: String]]
    #expect(content?.first?["text"] == "Error: " + LeaseError.unknownToken(stale).localizedDescription)

    let token = try #require(connectionAcquire(server, "SIM-A"))
    let marker = store.directory.appendingPathComponent(".lease-" + token.uppercased())
    try #require(files.fileExists(atPath: marker.path))
    try Data().write(to: registry, options: .atomic)
    #expect(throws: LeaseError.self) { try store.checkedLease(token: token) }
    let dangling = store.directory.appendingPathComponent("dangling")
    try files.createSymbolicLink(at: dangling, withDestinationURL: store.directory.appendingPathComponent("missing"))
    try #require(rename(dangling.path, registry.path) == 0)
    #expect(throws: LeaseError.self) { try store.checkedLease(token: token) }
    #expect(server.heldTokens == [token])

    try files.removeItem(at: registry)
    let deadline = DispatchTime.now() + 10
    while files.fileExists(atPath: marker.path) && DispatchTime.now() < deadline {
        Thread.sleep(forTimeInterval: 0.01)
    }
    #expect(!files.fileExists(atPath: marker.path))
    #expect(server.heldTokens.isEmpty)
    #expect(child.ended.wait(timeout: .now()) == .success)
}

@Test func helperMovementDeadline() {
    let now = DispatchTime.now()
    #expect(HelperMovement.deadline(HelperMovement.starting(25), now: now) == now + 35)
    for seconds in [Double.infinity, Double.nan, -1, 3601] {
        #expect(HelperMovement.deadline(HelperMovement.starting(seconds)) == nil)
    }
    #expect(HelperMovement.deadline(Data(#"{"result":"hinge 30"}"#.utf8)) == nil)
}

@Test(.watchdog) func commandDescriptorsStayBounded() async throws {
    // Descriptor counts are process-wide. Run apart from parallel tests opening pipes.
    for path in ["shell", "gate", "processes"] {
        let report = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: report) }
        await #expect(processExitsWith: .exitCode(0)) { [path = path as String, report = report as URL] in
            let gate = SpawnGate(name: "fixture")
            try autoreleasepool {
                func count() throws -> Int { try FileManager.default.contentsOfDirectory(atPath: "/dev/fd").count }
                let before = try count()
                for _ in 0..<200 {
                    switch path {
                    case "shell": _ = try Shell.run("/usr/bin/true", [], timeout: 10)
                    case "gate": _ = try gate.run("/usr/bin/true", [], timeout: 10)
                    default:
                        guard SimulatorBudgetInspector.readProcesses() != nil else { throw CocoaError(.fileReadUnknown) }
                    }
                }
                let after = try count()
                try JSONEncoder().encode([before, after]).write(to: report)
            }
        }
        let counts = try JSONDecoder().decode([Int].self, from: Data(contentsOf: report))
        print("Command descriptors path=\(path) before=\(counts[0]) after=\(counts[1])")
        #expect(counts[1] - counts[0] < 12)
    }
}

@Test(.watchdog) func partialResumeKeepsClaimedLease() throws {
    let store = connectionStore()
    defer { try? FileManager.default.removeItem(at: store.directory) }
    let left = connectionServer(store), next = connectionServer(store)
    defer { left.closeConnection(); next.closeConnection() }
    let first = try #require(connectionAcquire(left, "SIM-A"))
    let busy = try #require(connectionAcquire(left, "SIM-B"))
    try store.registerPool(.init(udid: "SIM-B", name: "Phone", createdAt: Date(), createdBy: "test"))
    left.closeConnection(keepingLeases: true)
    let path = store.directory.appendingPathComponent(".lease-" + busy.uppercased()).path
    let fd = open(path, O_RDONLY | O_EXLOCK | O_NONBLOCK)
    try #require(fd >= 0)
    defer { flock(fd, LOCK_UN); close(fd) }
    #expect(try next.resume(tokens: [first, busy]).map(\.token) == [first])
    #expect(next.heldTokens == [first])
    let answer = connectionCall(next, ["action": "sessions"])
    let text = GestureMCPServer.compactJSON(answer["content"] ?? [])
    #expect(text.contains("Phone SIM-B") && text.contains("after 5 seconds"))
    #expect(!text.contains(first) && !text.contains(busy))
    #expect(!GestureMCPServer.compactJSON(connectionCall(next, ["action": "sessions"])).contains("Could not resume"))
}

@Test(.watchdog) func handoffYieldsAndReclaims() throws {
    let store = connectionStore()
    defer { try? FileManager.default.removeItem(at: store.directory) }
    let local = connectionServer(store), host = connectionServer(store)
    defer { local.closeConnection(); host.closeConnection() }
    let token = try #require(connectionAcquire(local, "SIM-A"))
    let offered = try local.yieldForHandoff()
    #expect(offered == [token] && local.heldTokens.isEmpty)
    #expect(try host.resume(tokens: offered).map(\.token) == [token])
    #expect(store.lease(token: token)?.connection == host.connection.id)
    host.closeConnection(keepingLeases: true)
    #expect(try local.resumeLocally(tokens: offered))
    #expect(store.lease(token: token)?.connection == local.connection.id)
    #expect(connectionCall(local, ["action": "release", "token": token])["isError"] as? Bool == false)
}

@Test(.watchdog) func retryBusyMarkerOutsideRegistryLock() throws {
    let store = connectionStore()
    defer { try? FileManager.default.removeItem(at: store.directory) }
    let app = connectionServer(store), next = connectionServer(store)
    defer { app.closeConnection(); next.closeConnection() }
    let first = try #require(connectionAcquire(app, "SIM-A"))
    let busy = try #require(connectionAcquire(app, "SIM-B"))
    app.closeConnection(keepingLeases: true)
    let fd = open(store.directory.appendingPathComponent(".lease-" + busy.uppercased()).path, O_RDONLY | O_EXLOCK | O_NONBLOCK)
    try #require(fd >= 0)
    defer { close(fd) }
    // The first pass met the busy marker. The keeper now starts outside registry.lock.
    next.makeHelper = { token in
        if token == first {
            #expect(store.lease(token: first)?.connection != nil)
            flock(fd, LOCK_UN)
        }
        return CrashedHelper()
    }
    #expect(Set(try next.resume(tokens: [first, busy]).map(\.token)) == [first, busy])
}

@Test(.watchdog) func onlyOneRenewingProcess() throws {
    let store = connectionStore()
    defer { try? FileManager.default.removeItem(at: store.directory) }
    let host = connectionServer(store)
    defer { host.closeConnection() }
    let token = try #require(connectionAcquire(host, "SIM-A"))
    let lease = try #require(store.lease(token: token))
    let before = try store.renew(token: token, ttl: 86_400, detached: true)
    #expect(before.expiresAt == lease.expiresAt)
    host.closeConnection(keepingLeases: true)
    let after = try store.renew(token: token, ttl: 86_400, detached: true)
    #expect(after.expiresAt > lease.expiresAt)
}
