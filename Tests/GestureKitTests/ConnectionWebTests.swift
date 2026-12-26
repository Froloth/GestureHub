import Foundation
@testable import GestureAutomationServer
import Testing
import SimulatorEngine
import SimulatorCoordination

@Test(.watchdog) func connectionHTTPHeadersOwnIndependentLeasesUntilStop() async throws {
    let store = connectionStore()
    defer { try? FileManager.default.removeItem(at: store.directory) }
    let hub = GestureWebHub(store: store)
    hub.controllerFactory = connectionController
    let status = try hub.start(port: 0, token: "fixture")
    defer { hub.stopAndWait() }
    let endpoint = try #require(URL(string: "http://127.0.0.1:\(status.port)/api/mcp"))
    func request(_ owner: String?, _ args: [String: Any]) async throws -> [String: Any] {
        var http = URLRequest(url: endpoint)
        http.httpMethod = "POST"
        http.setValue("fixture", forHTTPHeaderField: "X-GestureHub-Token")
        http.setValue(owner, forHTTPHeaderField: "X-GestureHub-Owner")
        http.setValue("application/json", forHTTPHeaderField: "Content-Type")
        http.httpBody = try JSONSerialization.data(withJSONObject: [
            "id": 1, "method": "tools/call", "params": ["name": "device", "arguments": args]
        ])
        let (data, _) = try await URLSession.shared.data(for: http)
        let response = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        return try #require(response?["result"] as? [String: Any])
    }
    for owner in ["a", "b"] {
        let result = try await request(owner, ["action": "acquire", "udid": "sim-" + owner, "boot": false, "wait_seconds": 0])
        #expect(result["isError"] as? Bool == false)
    }
    #expect(hub.mcpServers.count == 2)
    #expect(hub.mcpServers.values.allSatisfy { $0.heartbeatTimer == nil })
    let generation = try #require(hub.generation)
    let leases = store.leases()
    #expect(leases.count == 2)
    #expect(Set(leases.compactMap(\.connection)).count == 2)
    #expect(leases.allSatisfy { $0.pid == getpid() })
    let token = try #require(store.lease(for: "SIM-A")?.token)
    let steal = try await request("b", ["action": "release", "token": token])
    #expect(steal["isError"] as? Bool == true)
    #expect(store.lease(for: "sim-a")?.token == token)
    let args: [String: Any] = ["action": "acquire", "udid": "other", "boot": false, "wait_seconds": 0]
    _ = try await request(nil, args)
    let again = try await request("remote-mcp", args)
    #expect(again["isError"] as? Bool == false)
    try verifyStop(hub, store)
    #expect(generation.isCancelled)
}

private func verifyStop(_ hub: GestureWebHub, _ store: LeaseStore) throws {
    let fd = open(store.directory.appendingPathComponent("registry.lock").path, O_RDWR)
    try #require(fd >= 0)
    defer { close(fd) }
    try #require(flock(fd, LOCK_EX) == 0)
    let returned = DispatchSemaphore(value: 0)
    final class Timing: @unchecked Sendable {
        var started = ContinuousClock.now
        var stopped = Duration.zero
    }
    let timing = Timing()
    Thread.detachNewThread {
        timing.started = .now
        hub.stop()
        timing.stopped = timing.started.duration(to: .now)
        returned.signal()
    }
    let outcome = returned.wait(timeout: .now() + 30)
    let raw = try Data(contentsOf: store.directory.appendingPathComponent("registry.json"))
    flock(fd, LOCK_UN)
    try #require(outcome == .success)
    let registry = try JSONSerialization.jsonObject(with: raw) as? [String: Any]
    #expect((registry?["leases"] as? [String: Any])?.count == 3)
    hub.stopAndWait()
    let drained = timing.started.duration(to: .now)
    var loads = [Double](repeating: 0, count: 3)
    _ = getloadavg(&loads, 3)
    print("Web hub stop \(timing.stopped), drained \(drained), load \(loads)")
    #expect(timing.stopped < .milliseconds(100))
    #expect(drained < .seconds(6))
    #expect(store.leases().isEmpty)
}

@Test(.watchdog) func connectionWebCommandsDiscardOldBootAndRejectCancellation() async throws {
    let store = connectionStore()
    defer { try? FileManager.default.removeItem(at: store.directory) }
    let hub = GestureWebHub(store: store)
    hub.controllerFactory = connectionController
    let status = try hub.start(port: 0, token: "fixture")
    defer { hub.stopAndWait() }
    let generation = try #require(hub.generation)
    let old = try hub.controller(for: "SIM-A")
    let cached = try hub.controller(for: "SIM-A")
    try #require(cached === old)
    hub.discardController(for: "SIM-A", generation: generation)
    #expect(old.isInputClosed)
    let replacement = try hub.controller(for: "SIM-A")
    #expect(replacement !== old)

    // Cancel between dispatch and the first event without disconnecting the HTTP client.
    hub.controllerFactory = { udid in
        generation.cancel()
        return connectionController(udid)
    }
    let url = try #require(URL(string: "http://127.0.0.1:\(status.port)/api/action"))
    var request = URLRequest(url: url)
    request.httpMethod = "POST"
    request.setValue("fixture", forHTTPHeaderField: "X-GestureHub-Token")
    request.httpBody = try JSONSerialization.data(withJSONObject: ["udid": "SIM-B", "op": "tap"])
    let (body, response) = try await URLSession.shared.data(for: request)
    #expect((response as? HTTPURLResponse)?.statusCode == 500)
    let result = try JSONSerialization.jsonObject(with: body) as? [String: Any]
    #expect(result?["ok"] as? Bool == false)
}
