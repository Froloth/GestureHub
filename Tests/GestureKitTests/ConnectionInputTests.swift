import Foundation
import GestureAutomationServer
import GestureCore
import SimulatorCoordination
import SimulatorEngine
import Testing
@testable import PhysicalDeviceKit

private final class ConnectionSink: InputSink, @unchecked Sendable {
    let began = DispatchSemaphore(value: 0)
    let proceed = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var events: [String] = []
    var recorded: [String] { lock.withLock { events } }
    var onLift: () -> Bool = { true }
    var pause = false

    func willSend(_ event: InputEvent) throws -> Bool {
        guard case .touch(let sample) = event else { return false }
        switch sample.phase {
        case .began:
            lock.withLock { events.append("began") }
            began.signal()
            if pause { _ = proceed.wait(timeout: .now() + 30) }
        case .moved: break
        case .ended:
            let stillHeld = onLift()
            lock.withLock { events.append(stillHeld ? "lift" : "released before lift") }
        }
        return false
    }

    func acquired() { lock.withLock { events.append("acquired") } }
}

private func recordingServer(_ store: LeaseStore, sink: ConnectionSink, pid: Int32 = getpid()) -> GestureMCPServer {
    let identity = AgentIdentity(agentName: "same", provider: "test", sessionID: "shared")
    return GestureMCPServer(hub: nil, owner: "same", list: .simulator, store: store, physicalCallLimit: 0.5, connection: .init(pid: pid, identity: identity),
                            controllerFactory: { udid in
        DeviceController(session: InputFakeSession(udid: udid), developerDir: "", sink: sink)
    })
}

private func begin(_ token: String) -> [String: Any] {
    ["action": "touch", "phase": "began", "points": [["x": 0.5, "y": 0.5]], "token": token]
}

@Test(.watchdog, arguments: ["drag", "scenario", "touch"])
func connectionClientDeathLiftsBeforeNextAcquire(_ action: String) throws {
    let store = connectionStore(), sink = ConnectionSink()
    defer { try? FileManager.default.removeItem(at: store.directory) }
    let child = InputChild("/bin/cat")
    let client = child.task
    client.standardInput = Pipe()
    try client.run()
    defer { if client.isRunning { client.terminate(); #expect(child.end()) } }
    let server = recordingServer(store, sink: sink, pid: client.processIdentifier)
    let next = ConnectionLeases(client: .init(pid: getpid(), identity: server.identity), store: store)
    let ticket = DispatchSemaphore(value: 0), cancelled = CancellationFlag()
    let group = DispatchGroup()
    defer {
        cancelled.cancel()
        sink.proceed.signal()
        server.closeConnection()
        _ = group.wait(timeout: .now() + 60)
        next.releaseAll()
    }
    let token = try #require(connectionAcquire(server, "SIM-A"))
    sink.onLift = { store.lease(for: "SIM-A")?.token == token }
    group.enter()
    Thread.detachNewThread {
        defer { group.leave() }
        // Use the store's enqueue event. A waiter needs no simulator discovery or HID session.
        var request = LeaseStore.Request(udid: "sim-a", owner: "same", pid: getpid(), wait: 180)
        request.ownership = next
        do {
            _ = try store.acquire(request, cancel: cancelled, onWait: { position in
                if position == 1 { ticket.signal() }
            })
            sink.acquired()
        } catch {
            Issue.record("Waiter failed: \(error)")
        }
    }
    try #require(ticket.wait(timeout: .now() + 60) == .success)
    try #require(store.waiting(for: "SIM-A") == 1)

    if action == "touch" {
        let response = connectionCall(server, begin(token), tool: "gesture")
        try #require(response["isError"] as? Bool == false)
    } else {
        var drag = GestureSpec(kind: .drag)
        drag.duration = 5
        let path = store.directory.appendingPathComponent("test.json")
        try Scenario(name: "hold", steps: [.init(.gesture(drag)), .init(.wait(60))]).save(to: path)
        sink.pause = true
        group.enter()
        Thread.detachNewThread {
            defer { group.leave() }
            let result = action == "drag"
                ? connectionCall(server, ["action": "drag", "token": token, "seconds": 5,
                                          "x": 0.2, "y": 0.3, "x2": 0.8, "y2": 0.4], tool: "gesture")
                : connectionCall(server, ["action": "scenario", "token": token, "path": path.path], tool: "app")
            #expect(result["isError"] as? Bool == true)
        }
    }
    try #require(sink.began.wait(timeout: .now() + 20) == .success)
    kill(client.processIdentifier, SIGKILL)
    try #require(child.end())
    // Another reader arrives before the EOF handler. It must not prune the dead client's lease yet.
    #expect(store.lease(for: "SIM-A")?.token == token)
    sink.proceed.signal()
    server.closeConnection()
    try #require(group.wait(timeout: .now() + 20) == .success)
    #expect(sink.recorded == ["began", "lift", "acquired"])
    #expect(store.lease(for: "SIM-A")?.connection == next.client.id)
}

@Test(.watchdog) func connectionAXBaselinesAreIndependent() throws {
    let store = connectionStore()
    defer { try? FileManager.default.removeItem(at: store.directory) }
    let a = recordingServer(store, sink: ConnectionSink()), b = recordingServer(store, sink: ConnectionSink())
    defer { a.closeConnection(); b.closeConnection() }
    let size = CGSize(width: 390, height: 844)
    let element = SimulatorAXElement(index: 0, role: "Button", label: "Continue",
                                     frame: CGRect(x: 0, y: 0, width: 90, height: 40), screenSize: size)
    let tree = SimulatorAXSnapshot(udid: "SIM-A", screenSize: size, elements: [element])
    for server in [a, b] {
        server.snapshot = { _ in tree }
        let token = try #require(connectionAcquire(server, "SIM-A"))
        func describe() -> String? {
            let reply = connectionCall(server, ["action": "describe", "token": token], tool: "inspect")
            return (reply["content"] as? [[String: Any]])?.first?["text"] as? String
        }
        #expect(describe() == tree.fullText)
        #expect(describe() == SimulatorAXDeltaStore.noChange)
        let offered = try server.yieldForHandoff()
        try #require(try server.resumeLocally(tokens: offered))
        #expect(describe() == tree.fullText)
        _ = connectionCall(server, ["action": "release", "token": token])
    }
}

@Test(.watchdog) func connectionCancelIsScopedToOneRequest() throws {
    let store = connectionStore(), sink = ConnectionSink()
    defer { try? FileManager.default.removeItem(at: store.directory) }
    let server = recordingServer(store, sink: sink)
    defer { server.closeConnection() }
    let token = try #require(connectionAcquire(server, "SIM-A"))
    let done = DispatchSemaphore(value: 0)
    Thread.detachNewThread {
        let result = connectionCall(server, ["action": "drag", "seconds": 30, "token": token,
                                             "x": 0.1, "y": 0.2, "x2": 0.3, "y2": 0.4], tool: "gesture", id: 42)
        #expect(result["isError"] as? Bool == true)
        done.signal()
    }
    try #require(sink.began.wait(timeout: .now() + 20) == .success)
    _ = server.handleRequest(["method": "notifications/cancelled", "params": ["requestId": 42]])
    try #require(done.wait(timeout: .now() + 15) == .success)
    #expect(sink.recorded == ["began", "lift"])
    #expect(connectionCall(server, begin(token), tool: "gesture")["isError"] as? Bool == false)
    server.closeConnection()
    #expect(sink.recorded == ["began", "lift", "began", "lift"])
}

@Test(.watchdog) func connectionFencesAnUnresponsiveWorker() throws {
    let store = connectionStore(), sink = ConnectionSink()
    defer { try? FileManager.default.removeItem(at: store.directory) }
    let server = recordingServer(store, sink: sink)
    let blocked = DispatchSemaphore(value: 0), resume = DispatchSemaphore(value: 0)
    let finished = DispatchSemaphore(value: 0), drained = DispatchSemaphore(value: 0)
    defer { resume.signal(); server.closeConnection() }
    let token = try #require(connectionAcquire(server, "SIM-A"))
    let down = connectionCall(server, begin(token), tool: "gesture")
    try #require(down["isError"] as? Bool == false)
    server.snapshot = { controller in
        blocked.signal()
        _ = resume.wait(timeout: .now() + 60)
        #expect(controller.isInputClosed)
        #expect(throws: (any Error).self) {
            try controller.send(TouchSample(t: 0, phase: .began, points: [.center]))
        }
        return SimulatorAXSnapshot(udid: controller.udid, screenSize: controller.pixelSize, elements: [])
    }
    Thread.detachNewThread {
        let result = connectionCall(server, ["action": "describe", "token": token], tool: "inspect")
        #expect(result["isError"] as? Bool == true)
        finished.signal()
    }
    try #require(blocked.wait(timeout: .now() + 20) == .success)
    Thread.detachNewThread { server.closeConnection(); drained.signal() }
    try #require(drained.wait(timeout: .now() + 20) == .success)
    #expect(store.lease(for: "SIM-A")?.token == token)
    let other = connectionServer(store)
    defer { other.closeConnection() }
    #expect(connectionAcquire(other, "SIM-A") == nil)
    #expect(sink.recorded == ["began", "lift"])
    #expect(!server.finishForExit(runners: PhysicalRunnerProcesses()))
    resume.signal()
    try #require(finished.wait(timeout: .now() + 20) == .success)
    #expect(sink.recorded == ["began", "lift"])
    #expect(connectionAcquire(other, "SIM-A", wait: 2) != nil)
    other.closeConnection()
    #expect(SessionPresenceStore(directory: store.directory).activeSessions().isEmpty)
}

@Test(.watchdog) func connectionReleasesInputEvenAfterForcedLeaseRemoval() throws {
    let store = connectionStore(), sink = ConnectionSink()
    defer { try? FileManager.default.removeItem(at: store.directory) }
    let server = recordingServer(store, sink: sink)
    defer { server.closeConnection() }
    let token = try #require(connectionAcquire(server, "SIM-A"))
    let marker = store.directory.appendingPathComponent(".lease-" + token.uppercased())
    try #require(FileManager.default.fileExists(atPath: marker.path))
    try #require(connectionCall(server, begin(token), tool: "gesture")["isError"] as? Bool == false)
    _ = try store.forceRelease(udid: "SIM-A")
    let reply = connectionCall(server, ["action": "release", "token": token])
    #expect((reply["structuredContent"] as? [String: Any])?["released"] as? Bool == false)
    #expect(sink.recorded == ["began", "lift"])
    #expect(!FileManager.default.fileExists(atPath: marker.path))
}

@Test(.watchdog, arguments: [false, true]) func connectionCancelsAnAcquireWhilePreparingItsReply(_ renew: Bool) throws {
    let store = connectionStore(), server = recordingServer(store, sink: ConnectionSink())
    defer { try? FileManager.default.removeItem(at: store.directory) }
    defer { server.closeConnection() }
    let prior = renew ? connectionAcquire(server, "SIM-A") : nil
    if renew { try #require(prior != nil) }
    // Hold the notices lookup between the registry commit and delivery of the token.
    try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
    let fd = open(store.directory.appendingPathComponent("handoffs.lock").path, O_RDWR | O_CREAT, 0o600)
    try #require(fd >= 0)
    defer { close(fd) }
    try #require(flock(fd, LOCK_EX) == 0)
    let done = DispatchSemaphore(value: 0)
    Thread.detachNewThread {
        let reply = connectionCall(server, ["action": "acquire", "udid": "SIM-A", "boot": false, "purpose": "second"], id: 42)
        #expect(reply["isError"] as? Bool == true)
        #expect(store.lease(for: "SIM-A")?.token == prior)
        done.signal()
    }
    let deadline = ContinuousClock.now + .seconds(20)
    while store.lease(for: "SIM-A")?.purpose != "second" && ContinuousClock.now < deadline {
        Thread.sleep(forTimeInterval: 0.01)
    }
    try #require(store.lease(for: "SIM-A")?.purpose == "second")
    _ = server.handleRequest(["method": "notifications/cancelled", "params": ["requestId": 42]])
    flock(fd, LOCK_UN)
    try #require(done.wait(timeout: .now() + 20) == .success)
}

@Test(.watchdog) func connectionRefusedRequestsRetainTheirID() throws {
    let store = connectionStore(), sink = ConnectionSink()
    defer { try? FileManager.default.removeItem(at: store.directory) }
    let server = recordingServer(store, sink: sink)
    defer { sink.proceed.signal(); server.closeConnection() }
    let token = try #require(connectionAcquire(server, "SIM-A"))
    sink.pause = true
    Thread.detachNewThread { _ = connectionCall(server, begin(token), tool: "gesture", id: 12) }
    try #require(sink.began.wait(timeout: .now() + 20) == .success)
    func checkRefused() {
        let response = server.handleRequest(["method": "ping", "id": 12])
        #expect(response?["id"] as? Int == 12)
        #expect((response?["error"] as? [String: Any])?["code"] as? Int == -32600)
    }
    checkRefused()
    sink.proceed.signal()
    server.closeConnection()
    checkRefused()
}

@Test(.watchdog) func connectionDeviceCommandsRejectClosedInput() throws {
    let store = connectionStore(), sink = ConnectionSink()
    defer { try? FileManager.default.removeItem(at: store.directory) }
    let app = store.directory.appendingPathComponent("fixture.app")
    try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
    try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: app.appendingPathComponent("fixture"))
    let server = GestureMCPServer(hub: nil, owner: "same", list: .simulator, store: store, controllerFactory: { udid in
        let device = DeviceController(session: InputFakeSession(udid: udid), developerDir: "", sink: sink)
        device.closeInput()
        return device
    })
    defer { server.closeConnection() }
    let token = try #require(connectionAcquire(server, "SIM-A"))
    func refused(_ tool: String, _ args: [String: Any]) -> Bool {
        var args = args
        args["token"] = token
        let response = connectionCall(server, args, tool: tool)
        let text = (response["content"] as? [[String: String]])?.first?["text"]
        return response["isError"] as? Bool == true && text?.contains("is closed") == true
    }
    // A no-op environment change is enough to distinguish the controller from the UDID overload.
    try #require(refused("app", ["action": "env"]))
    #expect(refused("input", ["action": "biometric", "mode": "enroll"]))
    #expect(refused("input", ["action": "trackpad"]))
    #expect(refused("app", ["action": "install", "path": app.path]))
    #expect(refused("app", ["action": "app_cache", "op": "install", "path": app.path, "enabled": false]))
    #expect(refused("app", ["action": "net", "op": "capture", "bundle_id": "fixture", "grant": true]))
    #expect(refused("app", ["action": "fidelity"]))
}

@Test(.watchdog) func connectionCancellationStopsBeforeBootStatus() throws {
    let flag = CancellationFlag()
    var commands: [[String]] = []
    #expect(throws: CancellationError.self) {
        try DevicePool.boot(udid: "SIM-A", cancel: flag) { args in
            commands.append(args)
            flag.cancel()
        }
    }
    #expect(commands == [["simctl", "boot", "SIM-A"]])
}

@Test(.watchdog) func deviceRepairProtectionAllowsOnlyLift() throws {
    let store = connectionStore(), sink = ConnectionSink()
    defer { try? FileManager.default.removeItem(at: store.directory) }
    let server = recordingServer(store, sink: sink)
    defer { server.closeConnection() }
    let token = try #require(connectionAcquire(server, "SIM-A"))
    var event = begin(token)
    _ = connectionCall(server, event, tool: "gesture")
    try store.protect(udid: "SIM-A", note: nil)
    #expect(connectionCall(server, event, tool: "gesture")["isError"] as? Bool == true)
    event["phase"] = "ended"
    _ = connectionCall(server, event, tool: "gesture")
    #expect(sink.recorded == ["began", "lift"])
}

// The process-wide job list must be empty for this specific handoff guard.
@Test(.watchdog) func heldTouchPreventsHandoff() async {
    await #expect(processExitsWith: .exitCode(0)) {
        let store = connectionStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let server = recordingServer(store, sink: ConnectionSink())
        defer { server.closeConnection() }
        guard let token = connectionAcquire(server, "SIM-A"), server.mayYield,
              connectionCall(server, begin(token), tool: "gesture")["isError"] as? Bool == false,
              !server.mayYield else { throw CocoaError(.fileReadUnknown) }
    }
}
