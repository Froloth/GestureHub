import Testing
import HubCatalog
import Foundation
import Darwin
@testable import GestureCore
@testable import SimulatorCoordination
@testable import PhysicalDeviceKit
@testable import WebInspectorKit
@testable import GestureAutomationServer
@testable import GestureKit

// WebInspector `ref` serialization and the MCP `webinspector` access gate (lease / protection / physical allowlist).
// Everything runs on an injected fake backend: no simulator, socket or USB device is touched.

// MARK: - Fixtures

private let simUDID = "AAAAAAAA-1111-2222-3333-444444444444"
private let otherSimUDID = "BBBBBBBB-1111-2222-3333-444444444444"
private let deviceSerial = "00008110-000A1B2C3D4E5F60"
private let deviceUUID = UUID(uuidString: "CCCCCCCC-1111-2222-3333-444444444444")!

private func target(_ connection: String, kind: WebInspectorConnectionKind, app: String = "PID:42", page: Int = 1,
                    title: String = "Home", bundle: String = "com.example.web") -> WebInspectorTarget {
    WebInspectorTarget(connectionID: connection, connectionKind: kind, deviceName: kind == .simulator ? "Sim Phone" : "USB Phone",
                       osVersion: "27.0", appID: app, appName: "Example", bundleID: bundle, appActive: true, pageID: page,
                       title: title, url: "https://example.com/\(title.lowercased())", type: "WebPage", inspectorAttached: false)
}

private let fixtureTargets = [
    target(simUDID, kind: .simulator, title: "Home"),
    target(otherSimUDID, kind: .simulator, title: "Other"),
    target(deviceSerial, kind: .device, title: "Device"),
    target(simUDID, kind: .simulator, page: 2, title: "Twin"),
    target(simUDID, kind: .simulator, page: 3, title: "Twin"),
]

/// Resolves exactly like `WebInspectorClient` and records which pages an action actually ran on.
final class FakeWebInspector: WebInspectorBackend, @unchecked Sendable {
    let targets: [WebInspectorTarget]
    private let lock = NSLock()
    private var log: [String] = []
    private var authorizeCalls = 0
    init(targets: [WebInspectorTarget] = fixtureTargets) { self.targets = targets }

    var ran: [String] { lock.withLock { log } }
    var gateCalls: Int { lock.withLock { authorizeCalls } }

    func perform(_ action: WebInspectorAction, on query: WebInspectorQuery, authorize: WebInspectorAuthorizer?) throws -> WebInspectorResult {
        if case .listTargets = action { return .listing(WebInspectorListing(devices: [], targets: targets)) }
        let pick = try WebInspectorClient.resolve(targets, query: query)
        if let authorize {
            lock.withLock { authorizeCalls += 1 }
            try authorize(pick)
        }
        lock.withLock { log.append("\(action.name) \(pick.ref)") }
        switch action {
        case .readConsole, .readNetwork, .readCookies: return .lines(["line from \(pick.ref)"])
        default: return .text("ran on \(pick.ref)")
        }
    }
}

private func tempStore() -> LeaseStore {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gesturehub-wi-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return LeaseStore(directory: dir)
}

private func server(_ store: LeaseStore, _ backend: FakeWebInspector,
                    allowance: PhysicalDeviceAllowanceStore = PhysicalDeviceAllowanceStore()) -> GestureMCPServer {
    GestureMCPServer(hub: nil, owner: "wi-test", list: .simulator, store: store,
                     identity: AgentIdentity(agentName: "test", provider: "local", sessionID: "wi-test-session"),
                     webInspector: backend, physicalAllowance: allowance)
}

private func call(_ s: GestureMCPServer, _ args: [String: Any]) -> (isError: Bool, text: String, structured: [String: Any]?) {
    let reply = s.handleRequest(["jsonrpc": "2.0", "id": 1, "method": "tools/call",
                                 "params": ["name": "webinspector", "arguments": args]])
    let result = reply?["result"] as? [String: Any] ?? [:]
    let text = ((result["content"] as? [[String: Any]])?.first?["text"] as? String) ?? ""
    return (result["isError"] as? Bool ?? true, text, result["structuredContent"] as? [String: Any])
}

private let gatedActions: [[String: Any]] = [
    ["action": "eval", "code": "1+1"], ["action": "navigate", "url": "https://example.com/next"], ["action": "reload"],
    ["action": "screenshot"], ["action": "console"], ["action": "network"], ["action": "cookies"],
]

private func with(_ base: [String: Any], _ extra: [String: Any]) -> [String: Any] { base.merging(extra) { _, new in new } }

// MARK: - ref serialization

@Test func webInspectorTargetEncodesRefAndRoundTrips() throws {
    let t = target(simUDID, kind: .simulator, app: "PID:7", page: 9)
    let data = try JSONEncoder().encode(t)
    let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(json["ref"] as? String == "\(simUDID)/PID:7/9")
    #expect(json["connectionID"] as? String == simUDID)
    #expect(json["pageID"] as? Int == 9)
    let back = try JSONDecoder().decode(WebInspectorTarget.self, from: data)
    #expect(back == t)
    #expect(back.ref == t.ref)

    // A listing (and therefore MCP structuredContent) carries ref for every target.
    let listing = GestureMCPServer.plain(WebInspectorListing(devices: [], targets: fixtureTargets)) as? [String: Any]
    let refs = (listing?["targets"] as? [[String: Any]])?.compactMap { $0["ref"] as? String } ?? []
    #expect(refs.count == fixtureTargets.count)
    #expect(refs == fixtureTargets.map(\.ref))
}

@Test func webInspectorListIsReadOnlyAndCarriesRef() {
    let backend = FakeWebInspector()
    let r = call(server(tempStore(), backend), ["action": "list"])
    #expect(r.isError == false)
    let targets = r.structured?["targets"] as? [[String: Any]] ?? []
    #expect(targets.count == fixtureTargets.count)
    #expect(targets.allSatisfy { ($0["ref"] as? String)?.isEmpty == false })
    #expect(backend.gateCalls == 0)
    #expect(backend.ran.isEmpty)
}

// MARK: - page resolution

@Test func resolveRefusesMissingAndAmbiguousPages() throws {
    #expect(throws: WebInspectorError.self) { try WebInspectorClient.resolve(fixtureTargets, query: .init(page: "nothing-matches")) }
    #expect(throws: WebInspectorError.self) { try WebInspectorClient.resolve(fixtureTargets, query: .init(device: simUDID, page: "Twin")) }
    #expect(throws: WebInspectorError.self) { try WebInspectorClient.resolve([], query: .init()) }
    // An exact ref beats substring matching and picks one page.
    let twin = fixtureTargets[3]
    #expect(try WebInspectorClient.resolve(fixtureTargets, query: .init(page: twin.ref)) == twin)
    #expect(try WebInspectorClient.resolve(fixtureTargets, query: .init(device: "aaaaaaaa", page: "Home")).ref == fixtureTargets[0].ref)
}

// MARK: - simulator gate

@Test func unleasedSimulatorRefusesEveryNonListAction() {
    let backend = FakeWebInspector()
    let s = server(tempStore(), backend)
    #expect(gatedActions.count == 7)
    for args in gatedActions {
        let r = call(s, with(args, ["device": simUDID, "page": "Home"]))
        #expect(r.isError, "\(args["action"]!) must be refused without a lease")
        #expect(r.text.contains("not leased"), "\(r.text)")
    }
    #expect(backend.gateCalls == gatedActions.count)
    #expect(backend.ran.isEmpty)
}

@Test func ownLeaseAllowsEveryNonListAction() throws {
    let store = tempStore()
    let lease = try store.acquire(.init(udid: simUDID, owner: "wi-test", ttl: 60, pid: getpid()))
    let backend = FakeWebInspector()
    let s = server(store, backend)
    #expect(gatedActions.count == 7)
    for args in gatedActions {
        let r = call(s, with(args, ["device": simUDID, "page": "Home", "token": lease.token]))
        #expect(r.isError == false, "\(args["action"]!): \(r.text)")
    }
    // Without a token, a live lease held by this process also counts.
    #expect(call(s, ["action": "reload", "device": simUDID, "page": "Home"]).isError == false)
    #expect(backend.ran.count == gatedActions.count + 1)
    #expect(backend.ran.allSatisfy { $0.hasSuffix(fixtureTargets[0].ref) })
}

@Test func otherSessionLeaseWrongDeviceAndProtectionAreRefused() throws {
    let store = tempStore()
    // pid 1 (launchd) is always alive and is never this test process.
    let foreign = try store.acquire(.init(udid: simUDID, owner: "someone-else", ttl: 60, pid: 1))
    let backend = FakeWebInspector()
    let s = server(store, backend)
    #expect(call(s, ["action": "eval", "code": "1", "device": simUDID, "page": "Home", "token": foreign.token]).isError)
    #expect(call(s, ["action": "eval", "code": "1", "device": simUDID, "page": "Home"]).isError)
    #expect(backend.ran.isEmpty)

    // Own lease on another simulator does not open this one.
    let mine = try store.acquire(.init(udid: otherSimUDID, owner: "wi-test", ttl: 60, pid: getpid()))
    let wrong = call(s, ["action": "eval", "code": "1", "device": simUDID, "page": "Home", "token": mine.token])
    #expect(wrong.isError)
    #expect(backend.ran.isEmpty)

    // Own lease, then the device becomes protected: refused, even with the right token.
    #expect(call(s, ["action": "eval", "code": "1", "device": otherSimUDID, "token": mine.token]).isError == false)
    #expect(backend.ran.count == 1)
    try store.protect(udid: otherSimUDID.lowercased(), note: "personal")
    let protected = call(s, ["action": "eval", "code": "1", "device": otherSimUDID, "token": mine.token])
    #expect(protected.isError)
    #expect(protected.text.contains("protected"))
    #expect(backend.ran.count == 1)
}

@Test func ambiguousOrMissingPageIsRefusedBeforeTheGate() throws {
    let store = tempStore()
    let lease = try store.acquire(.init(udid: simUDID, owner: "wi-test", ttl: 60, pid: getpid()))
    let backend = FakeWebInspector()
    let s = server(store, backend)
    let twins = call(s, ["action": "eval", "code": "1", "device": simUDID, "page": "Twin", "token": lease.token])
    #expect(twins.isError)
    #expect(twins.text.contains("2 pages match"))
    let none = call(s, ["action": "eval", "code": "1", "page": "no-such-page", "token": lease.token])
    #expect(none.isError)
    #expect(none.text.contains("No page matches"))
    #expect(backend.gateCalls == 0)
    #expect(backend.ran.isEmpty)
}

// MARK: - physical device gate

@Test func usbDevicePageNeedsThePhysicalAllowlist() throws {
    let allowance = PhysicalDeviceAllowanceStore()
    let backend = FakeWebInspector()
    let store = tempStore()
    let s = server(store, backend, allowance: allowance)
    // A simulator lease does not open a USB device page.
    _ = try store.acquire(.init(udid: simUDID, owner: "wi-test", ttl: 60, pid: getpid()))
    let refused = call(s, ["action": "cookies", "device": deviceSerial])
    #expect(refused.isError)
    #expect(refused.text.contains("not allowed"))
    #expect(backend.ran.isEmpty)

    // Allowing a different device does not help.
    let stranger = PhysicalDeviceInfo(identifier: UUID(), name: "Other", platform: .iPhone, connectionState: "connected",
                                      pairingState: "paired", hardwareUDID: "00008110-FFFFFFFFFFFFFFFF")
    try allowance.allow(deviceID: stranger.identifier.uuidString, in: [stranger])
    #expect(call(s, ["action": "cookies", "device": deviceSerial]).isError)
    #expect(backend.ran.isEmpty)

    let phone = PhysicalDeviceInfo(identifier: deviceUUID, name: "Phone", platform: .iPhone, connectionState: "connected",
                                   pairingState: "paired", hardwareUDID: deviceSerial)
    try allowance.allow(deviceID: deviceUUID.uuidString, in: [phone])
    s.makeHelper = { _ in Issue.record("USB page reached a simulator helper"); throw CancellationError() }
    let allowed = call(s, ["action": "cookies", "device": deviceSerial, "token": "unused-on-usb"])
    #expect(allowed.isError == false, "\(allowed.text)")
    #expect(backend.ran == ["readCookies \(fixtureTargets[2].ref)"])

    _ = try allowance.release(deviceID: deviceUUID.uuidString)
    #expect(call(s, ["action": "cookies", "device": deviceSerial]).isError)
    #expect(backend.ran.count == 1)
}

@Test func webInspectorCommandChecksResolvedPage() throws {
    let store = tempStore()
    let foreign = try store.acquire(.init(udid: simUDID, owner: "foreign", pid: 1))
    let before = store.leases()
    let backend = FakeWebInspector()
    let command = InspectorCommand(store: store, token: nil, simulator: nil)
    let eval = WebInspectorAction.evaluateJS(code: "1", awaitPromise: false)
    #expect(throws: (any Error).self) { try command.perform(eval, query: .init(page: "Home"), backend: backend) }
    #expect(throws: (any Error).self) { try command.perform(eval, query: .init(device: "00008110"), backend: backend) }
    #expect(backend.ran.isEmpty)
    #expect(store.leases().map(\.token) == before.map(\.token))
    _ = try command.perform(eval, query: .init(device: deviceSerial), backend: backend)
    _ = try command.perform(eval, query: .init(page: "Other"), backend: backend)
    #expect(store.lease(for: otherSimUDID) == nil)
    #expect(store.lease(for: simUDID)?.token == foreign.token)
    #expect(backend.ran.count == 2)
}

@Test func webInspectorRejectsBeforeDiscovery() throws {
    for list in [ToolList.new, .simulator] {
        let store = tempStore()
        let backend = FakeWebInspector()
        let server = GestureMCPServer(hub: nil, owner: "test", list: list, store: store, webInspector: backend)
        defer { server.closeConnection() }
        #expect(call(server, ["action": "list", "page": "Home"]).isError)
        #expect(call(server, ["action": "network", "seconds": 61]).isError)
        #expect(call(server, ["action": "eval", "code": "1", "page": "Home"]).isError)
        #expect(backend.gateCalls == 1)
        #expect(backend.ran.isEmpty)
    }
}

@Test func webInspectorEnvironmentAndExplicitUSB() throws {
    let store = connectionStore()
    defer { try? FileManager.default.removeItem(at: store.directory) }
    let lease = try store.acquire(.init(udid: simUDID, owner: "qa"))
    let catalog = GestureMCPServer.catalog
    for value in [lease.token, "expired"] {
        let env = ["GESTUREHUB_LEASE": value, "GESTUREHUB_UDID": simUDID]
        for words in [["webinspector"], ["webinspector", "list"]] {
            let cmd = try catalog.command(words)
            let list = try InspectorCommand(cmd, store: store, environment: { _ in Issue.record("list read the environment"); return nil },
                                            resolve: { _, _ in throw CancellationError() })
            #expect(list.token == nil && list.simulator == nil)
        }
        let words = ["webinspector", "eval", "--device", deviceSerial, "1"]
        let cmd = try catalog.command(words)
        let backend = FakeWebInspector()
        let inherited = try InspectorCommand(cmd, store: store, environment: { env[$0] }, resolve: { _, _ in throw CancellationError() })
        _ = try inherited.run(cmd, backend: backend)
        let explicit = try catalog.command(words + ["--lease", value])
        let written = try InspectorCommand(explicit, store: store, environment: { env[$0] }, resolve: { _, _ in throw CancellationError() })
        #expect(throws: GestureHubError.self) { try written.run(explicit, backend: backend) }
        #expect(backend.ran.count == 1)
    }
}

@Test(.watchdog) func webInspectorRunsInTheParentAndSeparatesNotices() throws {
    for list in [ToolList.new, .simulator] {
        let store = connectionStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let server = GestureMCPServer(hub: nil, owner: "qa", list: list, store: store, webInspector: FakeWebInspector(),
                                      heartbeat: false, controllerFactory: connectionController)
        let peer = connectionServer(store)
        defer { server.closeConnection(); peer.closeConnection() }
        let token = try #require(connectionAcquire(server, simUDID))
        server.makeHelper = { _ in Issue.record("inspector reached a device helper"); throw CancellationError() }
        let handoff = connectionCall(peer, ["action": "handoff_request", "udid": simUDID])
        try #require(handoff["isError"] as? Bool == false)
        let done = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            _ = connectionAcquire(peer, simUDID, wait: 15)
            done.signal()
        }
        defer {
            peer.closeConnection()
            #expect(done.wait(timeout: .now() + 10) == .success)
        }
        let end = Date().addingTimeInterval(5)
        while store.waiting(for: simUDID) == 0 && Date() < end { Thread.sleep(forTimeInterval: 0.01) }
        try #require(store.waiting(for: simUDID) == 1)
        let result = connectionCall(server, ["action": "eval", "code": "1", "token": token, "page": "Home"], tool: "webinspector")
        let items = try #require(result["content"] as? [[String: Any]])
        #expect(items.first?["text"] as? String == "ran on \(fixtureTargets[0].ref)")
        if list == .new {
            let status = connectionCall(server, ["action": "lease_status", "udid": simUDID])
            let body = try #require(status["structuredContent"] as? [String: Any])
            let queue = try #require(body["queue"] as? [[String: Any]])
            #expect(queue.count == 1)
            #expect(queue.first?["udid"] as? String == simUDID)
            let content = try #require(status["content"] as? [[String: Any]])
            #expect((content.dropFirst().first?["text"] as? String)?.contains("Queue:") == true)
            let notice = try #require(items.dropFirst().first?["text"] as? String)
            #expect(notice.contains("Handoff:") && notice.contains("Queue:"))
        } else {
            #expect(items.count == 1)
            for (name, args) in [("device", ["action": "lease_status", "udid": simUDID]), ("library", ["action": "catalog"])] {
                let text = GestureMCPServer.compactJSON(connectionCall(server, args, tool: name))
                #expect(!text.contains("Handoff:") && !text.contains("Queue:"))
            }
        }
    }
}

@Test func webInspectorDiscoveryAndPausedAccess() throws {
    let store = connectionStore()
    defer { try? FileManager.default.removeItem(at: store.directory) }
    let client = WebInspectorClient()
    var usb = 0, wakes = 0
    client.usbServices = { usb += 1; return [] }
    client.simulatorServices = { [] }
    client.simulatorInventory = { [simUDID: ("Phone QA", "27")] }
    for filter in [simUDID, "Phone QA"] {
        #expect(client.listTargets(device: filter).devices.first?.error?.contains("off") == true)
    }
    #expect(usb == 0)
    _ = client.listTargets(device: "iPhone")
    #expect(usb == 1)
    let server = GestureMCPServer(hub: nil, owner: "qa", list: .new, store: store, webInspector: client,
                                  heartbeat: false, controllerFactory: connectionController)
    defer { server.closeConnection() }
    let token = try #require(connectionAcquire(server, simUDID))
    client.simulatorInventory = { [:] }
    for words in [["--lease", token], ["--udid", simUDID]] {
        let cmd = try GestureMCPServer.catalog.command(["webinspector", "list"] + words)
        let access = try InspectorCommand(cmd, store: store, environment: { _ in nil }, resolve: { value, _ in value })
        _ = try access.run(cmd, backend: client)
    }
    let usbCall = try GestureMCPServer.catalog.command(["webinspector", "eval", "--device", deviceSerial, "--lease", token, "1"])
    let explicit = try InspectorCommand(usbCall, store: store, environment: { _ in nil }, resolve: { value, _ in value })
    let error = try #require(throws: WebInspectorError.self) { try explicit.run(usbCall, backend: client) }
    #expect(error.message.contains("USB devices were not searched"))
    let reply = call(server, ["action": "reload", "token": token, "device": deviceSerial])
    #expect(reply.isError && reply.text.contains("USB devices were not searched"))
    #expect(usb == 1)
    client.simulatorServices = {
        [.init(id: simUDID, name: "Phone QA", kind: .simulator, version: "27") { throw WebInspectorError("offline fixture") }]
    }
    server.isPaused = { _ in true }
    server.resumeSimulator = { _ in wakes += 1; return true }
    var command = InspectorCommand(store: store, token: token, simulator: nil)
    command.paused = server.isPaused
    command.wake = server.resumeSimulator
    let query = WebInspectorQuery(device: simUDID)
    _ = call(server, ["action": "list", "device": simUDID])
    _ = try command.perform(.listTargets, query: query, backend: client)
    #expect(wakes == 2)
    try store.protect(udid: simUDID, note: "private")
    _ = call(server, ["action": "list", "device": simUDID])
    let commandError = try #require(throws: WebInspectorError.self) { try command.perform(.reload, query: query, backend: client) }
    #expect(commandError.message.contains("is protected"))
    #expect(wakes == 2)
    try store.unprotect(udid: simUDID)
    _ = try store.release(token: token)
    _ = try store.acquire(.init(udid: simUDID, owner: "other", pid: 1))
    _ = call(server, ["action": "list", "device": simUDID])
    var foreign = InspectorCommand(store: store, token: nil, simulator: nil)
    foreign.paused = command.paused
    foreign.wake = command.wake
    let foreignError = try #require(throws: WebInspectorError.self) { try foreign.perform(.reload, query: query, backend: client) }
    #expect(foreignError.message.contains("is in use"))
    #expect(wakes == 2)
}

@Test func usbPageMustStillMatchAfterWaiting() throws {
    let pick = target(deviceSerial, kind: .device)
    var attached = pick
    attached.inspectorAttached = true
    try WebInspectorClient.validateUSBPage(pick, in: [attached])
    let fields: [WritableKeyPath<WebInspectorTarget, String>] = [\.appID, \.title, \.url]
    for key in fields {
        var changed = pick
        changed[keyPath: key] += "-changed"
        #expect(throws: WebInspectorError.self) { try WebInspectorClient.validateUSBPage(pick, in: [changed]) }
    }
    let other = target(deviceSerial, kind: .device, page: 2)
    #expect(throws: WebInspectorError.self) { try WebInspectorClient.validateUSBPage(pick, in: [other]) }
    #expect(throws: WebInspectorError.self) { try WebInspectorClient.validateUSBPage(pick, in: []) }
}
