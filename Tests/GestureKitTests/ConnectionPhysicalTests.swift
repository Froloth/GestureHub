import SimulatorCoordination
import Foundation
@testable import GestureAutomationServer
@testable import PhysicalDeviceKit
import Testing

@Test(.watchdog) func connectionRunnerFallbackIsScopedToProcessExit() throws {
    let store = connectionStore()
    defer { try? FileManager.default.removeItem(at: store.directory) }
    let runner = Process(), runners = PhysicalRunnerProcesses()
    runner.executableURL = URL(fileURLWithPath: "/bin/cat")
    let input = Pipe()
    runner.standardInput = input
    try runner.run()
    runners.add(runner)
    defer { runners.terminateAll() }

    let blocked = DispatchSemaphore(value: 0), resume = DispatchSemaphore(value: 0)
    let server = GestureMCPServer(hub: nil, owner: "physical", list: .simulator, store: store, physicalDevicectl: { _, _ in
        blocked.signal()
        _ = resume.wait(timeout: .now() + 60)
        return ["devices": []]
    }, physicalCallLimit: 0.5, controllerFactory: connectionController)
    defer { resume.signal(); server.closeConnection() }
    _ = try #require(connectionAcquire(server, "SIM-A"))
    let reply = connectionCall(server, ["action": "list"], tool: "physical")
    try #require(blocked.wait(timeout: .now() + 20) == .success)
    try #require(reply["isError"] as? Bool == true)
    #expect(server.physicalStopLimit == 0)
    server.closeConnection()
    #expect(store.leases().isEmpty)
    #expect(runner.isRunning)
    server.finishForExit(runners: runners)
    #expect(!runner.isRunning)
}

@Test(.watchdog) func hostedRunnersEndOnlyWithTheirOwnConnection() throws {
    let store = connectionStore()
    defer { try? FileManager.default.removeItem(at: store.directory) }
    let first = PhysicalRunnerProcesses(), second = PhysicalRunnerProcesses()
    let left = GestureMCPServer(hub: nil, owner: "same", list: .simulator, store: store, runners: first)
    let right = GestureMCPServer(hub: nil, owner: "same", list: .simulator, store: store, runners: second)
    defer { left.closeConnection(); right.closeConnection(); first.terminateAll(); second.terminateAll() }
    for runners in [first, second] {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sleep")
        child.arguments = ["60"]
        try child.run()
        runners.add(child)
    }
    left.closeConnection()
    try awaitRunners(first)
    #expect(first.running.isEmpty)
    #expect(second.running.count == 1)
    right.closeConnection()
    try awaitRunners(second)
    #expect(second.running.isEmpty)
}

@Test func staleServerIsGoneBeforeClientOrHeartbeatExpires() throws {
    let store = connectionStore()
    defer { try? FileManager.default.removeItem(at: store.directory) }
    let server = GestureMCPServer(hub: nil, owner: "active", list: .simulator, store: store)
    defer { server.closeConnection() }
    try server.resume(tokens: [])
    let presence = SessionPresenceStore(directory: store.directory)
    var record = try #require(presence.activeSessions().first)
    #expect(record.serverPID == getpid())
    #expect(record.serverStart != nil)
    record.serverStart = 0
    presence.update(record)
    #expect(presence.activeSessions().isEmpty)
}

private func awaitRunners(_ runners: PhysicalRunnerProcesses) throws {
    let deadline = DispatchTime.now() + 10
    while !runners.running.isEmpty && DispatchTime.now() < deadline {
        Thread.sleep(forTimeInterval: 0.01)
    }
    try #require(runners.running.isEmpty)
}

@Test(.watchdog) func sealingRunnersAllowsGracefulStop() throws {
    let runners = PhysicalRunnerProcesses()
    let child = Process()
    child.executableURL = URL(fileURLWithPath: "/bin/sleep")
    child.arguments = ["60"]
    try child.run()
    runners.add(child)
    defer { runners.terminateAll() }
    runners.close()
    #expect(child.isRunning)
    let late = Process()
    late.executableURL = child.executableURL
    late.arguments = child.arguments
    try late.run()
    defer { if late.isRunning { late.terminate() } }
    runners.add(late)
    #expect(!late.isRunning)
}

@Test(.watchdog) func shutdownWaitsForPhysicalCleanupAfterRunnerExit() throws {
    let store = connectionStore()
    defer { try? FileManager.default.removeItem(at: store.directory) }
    let runner = Process(), runners = PhysicalRunnerProcesses()
    let exited = DispatchSemaphore(value: 0), cleaned = DispatchSemaphore(value: 0)
    let started = DispatchSemaphore(value: 0)
    runner.executableURL = URL(fileURLWithPath: "/bin/sleep")
    runner.arguments = ["60"]
    runner.terminationHandler = { _ in exited.signal() }
    try runner.run()
    runners.add(runner)
    defer { runners.terminateAll() }

    let server = GestureMCPServer(hub: nil, owner: "physical", store: store, physicalDevicectl: { _, _ in
        started.signal()
        if exited.wait(timeout: .now() + 30) == .success { cleaned.signal() }
        return ["devices": []]
    }, physicalCallLimit: 0.5, runners: runners)
    defer { exited.signal(); server.closeConnection() }
    _ = connectionCall(server, ["action": "list"], tool: "physical")
    try #require(started.wait(timeout: .now() + 10) == .success)
    server.shutdown(until: .now() + 2)
    #expect(!runner.isRunning)
    #expect(cleaned.wait(timeout: .now()) == .success)
}

@Test(.watchdog) func physicalWritesTakeTurns() throws {
    let store = connectionStore()
    defer { try? FileManager.default.removeItem(at: store.directory) }
    let device = PhysicalDeviceInfo(identifier: UUID(), name: "Phone", platform: .iPhone, connectionState: "connected")
    let a = connectionServer(store), b = connectionServer(store), c = connectionServer(store)
    defer { a.closeConnection(); b.closeConnection(); c.closeConnection() }
    let id = device.identifier.uuidString
    let stop = ["action": "xctest_stop", "device": id]
    for server in [a, b] {
        try server.physicalAllowance.allow(deviceID: id, in: [device])
    }
    #expect(connectionCall(c, stop, tool: "physical")["isError"] as? Bool == true)
    let release = try a.beginDeviceWrite(device.identifier, action: "fixtureWrite")
    defer { release() }
    b.deviceWait = 0
    let blocked = connectionCall(b, stop, tool: "physical")
    let message = GestureMCPServer.compactJSON(blocked["content"] ?? [])
    #expect(message.contains("device:" + id) && message.contains("same (fixtureWrite)"))
    let read = connectionCall(b, ["action": "xctest_status", "device": id], tool: "physical")
    #expect(GestureMCPServer.compactJSON(read["content"] ?? []).contains("No XCTest session"))
    let queued = DispatchSemaphore(value: 0)
    b.deviceWait = 60
    b.queuedDevice = { if $0 == 1 { queued.signal() } }
    let cancelled = InputWorker {
        #expect(connectionCall(b, stop, tool: "physical", id: 9)["isError"] as? Bool == true)
    }
    try #require(queued.wait(timeout: .now() + 5) == .success)
    _ = b.handleRequest(["method": "notifications/cancelled", "params": ["requestId": 9]])
    try #require(cancelled.result(within: 5)).get()
    let waiting = InputWorker {
        #expect(connectionCall(b, stop, tool: "physical")["isError"] as? Bool == false)
    }
    try #require(queued.wait(timeout: .now() + 5) == .success)
    release()
    try #require(waiting.result(within: 5)).get()
}

@Test(.watchdog) func physicalTimeoutKeepsTurnUntilExit() throws {
    let queue = DispatchQueue(label: "fake-device")
    let gate = PhysicalCallGate(queue: queue, limit: 0.2)
    let release = DispatchSemaphore(value: 0), exit = DispatchSemaphore(value: 0)
    defer { exit.signal() }
    #expect(throws: PhysicalDeviceError.self) {
        try gate.run("tap", reserve: { { release.signal() } }) {
            _ = exit.wait(timeout: .now() + 10)
        }
    }
    #expect(release.wait(timeout: .now()) == .timedOut)
    exit.signal()
    #expect(release.wait(timeout: .now() + 5) == .success)
}

@Test(.watchdog) func deviceTurnsArePerCall() throws {
    let store = connectionStore(), device = UUID()
    defer { try? FileManager.default.removeItem(at: store.directory) }
    let a = connectionServer(store), b = connectionServer(store)
    defer { a.closeConnection(); b.closeConnection() }
    a.deviceWait = 0
    b.deviceWait = 0
    let first = try a.beginDeviceWrite(device, action: "tap")
    defer { first() }
    #expect(throws: (any Error).self) { try a.beginDeviceWrite(device, action: "eval")() }
    #expect(throws: (any Error).self) { try b.beginDeviceWrite(device, action: "reload")() }
}

@Test(.watchdog) func deviceSelectionSkipsOtherWriters() throws {
    let store = connectionStore(), id = UUID()
    defer { try? FileManager.default.removeItem(at: store.directory) }
    let a = connectionServer(store)
    let b = GestureMCPServer(hub: nil, owner: "second", list: .simulator, store: store, physicalDevicectl: { _, _ in
        let phone: [String: Any] = [
            "identifier": id.uuidString, "deviceProperties": ["name": "Phone"],
            "connectionProperties": ["tunnelState": "connected", "pairingState": "paired", "transportType": "wired"],
            "hardwareProperties": ["deviceType": "iPhone", "reality": "physical"]
        ]
        return ["devices": [phone]]
    }, controllerFactory: connectionController)
    defer { a.closeConnection(); b.closeConnection() }
    b.deviceWait = 0
    let release = try a.beginDeviceWrite(id, action: "tap")
    defer { release() }
    for action in ["allow", "allow", "release"] {
        let answer = connectionCall(b, ["action": action, "device": id.uuidString], tool: "physical")
        #expect(answer["isError"] as? Bool == false)
    }
    #expect(b.physicalAllowance.allowedDevice == nil)
}
