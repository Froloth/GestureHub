import Foundation
import GestureAutomationServer
import SimulatorCoordination
import SimulatorEngine
import Testing

private let identity = AgentIdentity(agentName: "same", provider: "test", sessionID: "shared")

func connectionController(_ udid: String) -> DeviceController {
    DeviceController(session: InputFakeSession(udid: udid), developerDir: "", sink: nil)
}

func connectionServer(_ store: LeaseStore, pid: Int32 = getpid()) -> GestureMCPServer {
    GestureMCPServer(hub: nil, owner: "same", list: .simulator, store: store, connection: .init(pid: pid, identity: identity),
                     controllerFactory: connectionController)
}

func connectionCall(_ server: GestureMCPServer, _ args: [String: Any], tool: String = "device", id: Int = 1) -> [String: Any] {
    let reply = server.handleRequest(["id": id, "method": "tools/call", "params": ["name": tool, "arguments": args]])
    return reply?["result"] as? [String: Any] ?? [:]
}

func connectionAcquire(_ server: GestureMCPServer, _ udid: String, wait: Int = 0) -> String? {
    let result = connectionCall(server, ["action": "acquire", "udid": udid, "boot": false, "wait_seconds": wait])
    return (result["structuredContent"] as? [String: Any])?["token"] as? String
}

func connectionStore() -> LeaseStore {
    LeaseStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
}

@Test(.watchdog) func connectionOwnershipSurvivesOldWriter() throws {
    let store = connectionStore()
    defer { try? FileManager.default.removeItem(at: store.directory) }
    let a = connectionServer(store), b = connectionServer(store)
    defer { a.closeConnection(); b.closeConnection() }
    let token = try #require(connectionAcquire(a, "sim-a"))
    let cli = try store.acquire(.init(udid: "sim-cli", owner: "same"))
    let registry = store.directory.appendingPathComponent("registry.json")
    let old = String(decoding: try Data(contentsOf: registry), as: UTF8.self)
        .replacingOccurrences(of: #""connection"\s*:\s*"[^"]+",?"#, with: "", options: .regularExpression)
        .replacingOccurrences(of: "SIM-A", with: "sim-a")
    try Data(old.utf8).write(to: registry)
    #expect(store.lease(for: "SIM-A")?.connection == nil)
    #expect(connectionAcquire(b, "sim-A") == nil)
    #expect(connectionAcquire(a, "SIM-A") == token)
    #expect(try b.resume(tokens: [token, cli.token, "wrong"]).isEmpty)
    for other in [token, cli.token] {
        let result = connectionCall(b, ["action": "release", "token": other])
        #expect(result["isError"] as? Bool == true)
    }
    _ = try #require(connectionAcquire(b, "SIM-B"))
    let sessions = connectionCall(a, ["action": "sessions"])["structuredContent"] as? [String: Any]
    let rows = try #require(sessions?["sessions"] as? [[String: Any]])
    #expect(rows.count == 2)
    #expect(Set(rows.compactMap { ($0["leased_udids"] as? [String])?.first }) == ["SIM-A", "SIM-B"])
    a.closeConnection()
    #expect(store.lease(for: "sim-a") == nil)
    #expect(store.lease(for: "sim-B") != nil)
    b.closeConnection()
    #expect(store.leases().map(\.token) == [cli.token])
}

@Test(.watchdog) func connectionCanonicalizesProtectionPoolAndHandoffs() throws {
    let store = connectionStore()
    defer { try? FileManager.default.removeItem(at: store.directory) }
    try store.protect(udid: "SIM-A", note: nil)
    try store.registerPool(.init(udid: "SIM-A", name: "pool", createdAt: Date(), createdBy: "test"))
    let registry = store.directory.appendingPathComponent("registry.json")
    let old = String(decoding: try Data(contentsOf: registry), as: UTF8.self).replacingOccurrences(of: "SIM-A", with: "sim-a")
    try Data(old.utf8).write(to: registry)
    #expect(throws: LeaseError.self) { try store.acquire(.init(udid: "Sim-a", owner: "same")) }
    #expect(store.poolDevices().first?.udid == "SIM-A")
    try store.unregisterPool(udid: "Sim-a")
    #expect(store.poolDevices().isEmpty)
    try store.unprotect(udid: "Sim-a")
    let a = connectionServer(store), b = connectionServer(store)
    defer { a.closeConnection(); b.closeConnection() }
    _ = try #require(connectionAcquire(a, "SIM-A"))
    let request = connectionCall(b, ["action": "handoff_request", "udid": "sim-a"])
    #expect(request["isError"] as? Bool == false)
    let file = store.directory.appendingPathComponent("handoffs.json")
    let lower = String(decoding: try Data(contentsOf: file), as: UTF8.self).replacingOccurrences(of: "SIM-A", with: "sim-a")
    try Data(lower.utf8).write(to: file)
    let notices = connectionCall(a, ["action": "notices"])["structuredContent"] as? [String: Any]
    #expect((notices?["notices"] as? [[String: Any]])?.first?["udid"] as? String == "SIM-A")
}

@Test(.watchdog) func connectionBudgetIgnoresBothProcessFamilies() {
    let processes = [(2, 1), (3, 2), (4, 3), (5, 1), (6, 5), (7, 6), (8, 5)].map {
        SimulatorProcess(pid: Int32($0.0), parent: Int32($0.1), command: "simctl SIM-A")
    }
    let signals = SimulatorBudgetInspector.processSignals(udids: ["SIM-A"], processes: processes, ownPID: 3, clientPID: 6)
    #expect(signals["SIM-A"]?.compactMap(\.pid) == [8])
}

@Test(.watchdog) func connectionKeepsBothLegacySpellingsOnDisk() throws {
    let store = connectionStore()
    defer { try? FileManager.default.removeItem(at: store.directory) }
    let upper = try store.acquire(.init(udid: "SIM-A", owner: "new"))
    let lower = try store.acquire(.init(udid: "SIM-B", owner: "old"))
    let file = store.directory.appendingPathComponent("registry.json")
    let raw = String(decoding: try Data(contentsOf: file), as: UTF8.self).replacingOccurrences(of: "SIM-B", with: "sim-a")
    try Data(raw.utf8).write(to: file)
    let rows = store.leases()
    try #require(rows.count == 1)
    #expect(Dictionary(uniqueKeysWithValues: rows.map { ($0.udid, $0.token) }) == ["SIM-A": upper.token])
    #expect(try store.validate(token: lower.token, udid: "SiM-A", extend: 100).udid == "SIM-A")
    _ = try store.release(token: upper.token)
    #expect(store.lease(for: "SIM-A")?.token == lower.token)
    #expect(throws: LeaseError.self) { try store.acquire(.init(udid: "SIM-A", owner: "new")) }
    let data = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]
    let leases = data?["leases"] as? [String: [String: Any]]
    #expect(leases?["sim-a"]?["udid"] as? String == "sim-a")
}

@Test(.watchdog) func connectionExpiryAndImmediateRenewal() throws {
    let store = connectionStore()
    defer { try? FileManager.default.removeItem(at: store.directory) }
    let server = connectionServer(store)
    defer { server.closeConnection() }
    let expiring = try #require(connectionAcquire(server, "SIM-A"))
    let old = try store.acquire(.init(udid: "SIM-B", owner: "same", pid: getpid()))
    let file = store.directory.appendingPathComponent("registry.json")
    var registry = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
    var leases = try #require(registry["leases"] as? [String: [String: Any]])
    let time = ISO8601DateFormatter()
    leases["SIM-A"]?["expiresAt"] = time.string(from: Date().addingTimeInterval(-5))
    leases["SIM-B"]?["renewedAt"] = time.string(from: Date().addingTimeInterval(-800))
    leases["SIM-B"]?["expiresAt"] = time.string(from: Date().addingTimeInterval(100))
    registry["leases"] = leases
    try JSONSerialization.data(withJSONObject: registry).write(to: file)
    #expect(store.lease(token: expiring) == nil)
    _ = try server.resume(tokens: [old.token])
    #expect((store.lease(token: old.token)?.remaining ?? 0) > 600)
}

@Test(.watchdog, arguments: [Int32(0), getpid()]) func connectionTokenOwnerAndRequesterReconnect(_ pid: Int32) throws {
    let store = connectionStore()
    defer { try? FileManager.default.removeItem(at: store.directory) }
    let holder = connectionServer(store)
    let peer = AgentIdentity(agentName: "peer", provider: "test", sessionID: "peer-session")
    func client() -> GestureMCPServer {
        GestureMCPServer(hub: nil, owner: "peer", list: .simulator, store: store, connection: .init(pid: getpid(), identity: peer))
    }
    let a = client(), b = client()
    defer { holder.closeConnection(); a.closeConnection(); b.closeConnection() }
    let lease = try store.acquire(.init(udid: "SIM-A", owner: "same", pid: pid, identity: identity))
    let own = connectionCall(holder, ["action": "handoff_request", "udid": lease.udid])
    #expect(own["isError"] as? Bool == true)
    _ = connectionCall(a, ["action": "handoff_request", "udid": lease.udid])
    func notices(_ s: GestureMCPServer) -> [[String: Any]] {
        let payload = connectionCall(s, ["action": "notices"])["structuredContent"] as? [String: Any]
        return payload?["notices"] as? [[String: Any]] ?? []
    }
    let id = try #require(notices(holder).first?["requestID"] as? String)
    let decline = connectionCall(holder, ["action": "handoff_decline", "request_id": id])
    #expect(decline["isError"] as? Bool == false)
    #expect(notices(b).isEmpty)
    a.closeConnection()
    #expect(notices(b).first?["kind"] as? String == "declined")
    let stager = try SensorReplayStager(store: store)
    var requester = SensorReplayStager.Requester(owner: "same")
    requester.ownership = ConnectionLeases(client: holder.connection, store: store)
    if pid == 0 { try stager.checkAccess(device: lease.udid, requester: requester) }
}

@Test(.watchdog) func connectionBudgetPassesClientPIDToInspector() throws {
    let store = connectionStore()
    defer { try? FileManager.default.removeItem(at: store.directory) }
    let environment = SimulatorBudgetEnvironment(
        memoryBytes: { 16 << 30 }, freeDiskBytes: { 100 << 30 },
        processes: { [.init(pid: 42, parent: 1, command: "simctl SIM-A")] },
        claimFiles: { [] }, isProcessAlive: { _ in true }, ownPID: 99)
    let server = GestureMCPServer(hub: nil, owner: "same", list: .simulator, store: store,
                                  budget: .init(directory: store.directory, environment: environment),
                                  budgetDevices: { [.init(udid: "SIM-A", name: "fixture", isBooted: true)] },
                                  connection: .init(pid: 42, identity: identity))
    defer { server.closeConnection() }
    let result = connectionCall(server, ["action": "budget"])["structuredContent"] as? [String: Any]
    let booted = try #require(result?["booted"] as? [[String: Any]])
    #expect(booted.count == 1)
    #expect(booted.first?["owners"] == nil)
}

@Test(.watchdog) func connectionDoesNotRequestItsOwnDeviceAfterAcquiringIt() throws {
    let store = connectionStore(), a = connectionServer(store), b = connectionServer(store)
    defer { a.closeConnection(); b.closeConnection(); try? FileManager.default.removeItem(at: store.directory) }
    let token = try #require(connectionAcquire(a, "SIM-A"))
    let request = connectionCall(b, ["action": "handoff_request", "udid": "SIM-A"])
    try #require(request["isError"] as? Bool == false)
    func pending(_ server: GestureMCPServer) -> Int? {
        let data = connectionCall(server, ["action": "notices"])["structuredContent"] as? [String: Any]
        return (data?["notices"] as? [[String: Any]])?.count
    }
    #expect(pending(a) == 1)
    _ = connectionCall(a, ["action": "release", "token": token])
    _ = try #require(connectionAcquire(b, "SIM-A"))
    #expect(pending(b) == 0)
    b.closeConnection()
    _ = try #require(connectionAcquire(a, "SIM-A"))
    #expect(pending(a) == 0)
}
