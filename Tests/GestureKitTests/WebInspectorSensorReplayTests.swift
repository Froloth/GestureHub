import Testing
import Foundation
import Darwin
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
private final class FakeWebInspector: WebInspectorBackend, @unchecked Sendable {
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
    GestureMCPServer(hub: nil, owner: "wi-test", store: store,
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
    let allowed = call(s, ["action": "cookies", "device": deviceSerial])
    #expect(allowed.isError == false, "\(allowed.text)")
    #expect(backend.ran == ["readCookies \(fixtureTargets[2].ref)"])

    _ = try allowance.release(deviceID: deviceUUID.uuidString)
    #expect(call(s, ["action": "cookies", "device": deviceSerial]).isError)
    #expect(backend.ran.count == 1)
}
