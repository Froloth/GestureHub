import CoreGraphics
import CryptoKit
import Foundation
import Testing
import XPC
@testable import GestureKit

// MARK: - Fixtures

private let phoneID = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!
private let padID = UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE")!
private let watchID = UUID(uuidString: "99999999-8888-7777-6666-555555555555")!

private func device(_ id: UUID, _ platform: PhysicalDevicePlatform, transport: String = "wired",
                    pairing: String = "paired", state: String = "connected") -> PhysicalDeviceInfo {
    PhysicalDeviceInfo(identifier: id, name: "Test \(platform.rawValue)", platform: platform, transport: transport,
                       connectionState: state, pairingState: pairing, tunnelState: "connected", hardwareUDID: "00000000-TESTUDID")
}

private let phone = device(phoneID, .iPhone)
private let pad = device(padID, .iPad)
private let watch = device(watchID, .appleWatch, transport: "localNetwork")

private func allowed(_ d: PhysicalDeviceInfo) throws -> PhysicalDeviceGuard {
    let store = PhysicalDeviceAllowanceStore()
    try store.allow(deviceID: d.identifier.uuidString, in: [phone, pad, watch])
    return PhysicalDeviceGuard(allowance: store)
}

private let devicectlJSON = """
{
  "info": {"version": "651.31"},
  "result": {"devices": [
    {"identifier": "11111111-2222-3333-4444-555555555555",
     "deviceProperties": {"name": "Test Phone", "osVersionNumber": "27.2"},
     "connectionProperties": {"pairingState": "paired", "transportType": "wired", "tunnelState": "connected"},
     "properties": {
       "connection": {"pairingState": "paired", "state": "connected", "transportType": "wired"},
       "hardware": {"deviceType": "iPhone", "reality": "physical", "marketingName": "iPhone Test", "udid": "00008000-000A"},
       "software": {"osVersionNumber": {"stringValue": "27.2"}}}},
    {"identifier": "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE",
     "deviceProperties": {"name": "Test Pad", "osVersionNumber": "27.1"},
     "connectionProperties": {"pairingState": "paired", "transportType": "localNetwork", "tunnelState": "disconnected"},
     "hardwareProperties": {"deviceType": "iPad", "reality": "physical", "udid": "00008000-000B"}},
    {"identifier": "99999999-8888-7777-6666-555555555555",
     "deviceProperties": {"name": "Test Watch"},
     "connectionProperties": {"pairingState": "unpaired", "tunnelState": "unavailable"},
     "properties": {"hardware": {"deviceType": "appleWatch", "reality": "physical", "udid": "00008000-000C"}}},
    {"identifier": "12121212-3434-5656-7878-909090909090",
     "deviceProperties": {"name": "Simulator"},
     "hardwareProperties": {"deviceType": "iPhone", "reality": "simulated"}},
    {"identifier": "34343434-3434-5656-7878-909090909090",
     "hardwareProperties": {"deviceType": "mac", "reality": "physical"}},
    {"identifier": "not-a-uuid", "hardwareProperties": {"deviceType": "iPhone", "reality": "physical"}}
  ]}
}
"""

// MARK: - EncryptedRunnerFrame

@Test func encryptedFrameRoundTripsBothDirections() throws {
    let key = EncryptedRunnerFrame.makeKey(), session = UUID()
    var client = try EncryptedRunnerFrame(key: key, session: session, sending: .clientToServer)
    var runner = try EncryptedRunnerFrame(key: key, session: session, sending: .serverToClient)
    #expect(key.bitCount == 256)

    let ready = try runner.seal(Data(#"{"state":"ready"}"#.utf8))
    #expect(try EncryptedRunnerFrame.sequence(of: ready) == 0)
    #expect(try client.open(ready) == Data(#"{"state":"ready"}"#.utf8))

    for n in 1...3 {
        let request = try client.seal(Data("request \(n)".utf8))
        #expect(try EncryptedRunnerFrame.sequence(of: request) == UInt64(n))
        #expect(try runner.open(request) == Data("request \(n)".utf8))
        #expect(try client.open(runner.seal(Data("reply \(n)".utf8))) == Data("reply \(n)".utf8))
    }
    #expect(client.nextSendSequence == 4 && client.nextReceiveSequence == 4)
    #expect(runner.nextSendSequence == 4 && runner.nextReceiveSequence == 4)
    // The plaintext never appears on the wire.
    let frame = try EncryptedRunnerFrame.seal(Data("secret-payload".utf8), direction: .clientToServer, sequence: 1, session: session, key: key)
    #expect(frame.range(of: Data("secret-payload".utf8)) == nil)
}

@Test func encryptedFrameRejectsWrongDirectionAAD() throws {
    let key = EncryptedRunnerFrame.makeKey(), session = UUID()
    var client = try EncryptedRunnerFrame(key: key, session: session, sending: .clientToServer)
    let request = try client.seal(Data("tap".utf8))  // c2s, sequence 1
    // Reflected back at the client, which only accepts s2c: authentication fails.
    var reflected = try EncryptedRunnerFrame(key: key, session: session, sending: .clientToServer)
    _ = try reflected.open(EncryptedRunnerFrame.seal(Data("ready".utf8), direction: .serverToClient, sequence: 0, session: session, key: key))
    #expect(throws: RunnerFrameError.authenticationFailed) { try reflected.open(request) }
    #expect(throws: RunnerFrameError.authenticationFailed) {
        try EncryptedRunnerFrame.open(request, direction: .serverToClient, expectedSequence: 1, session: session, key: key)
    }
    // Another session or key also fails.
    #expect(throws: RunnerFrameError.authenticationFailed) {
        try EncryptedRunnerFrame.open(request, direction: .clientToServer, expectedSequence: 1, session: UUID(), key: key)
    }
    #expect(throws: RunnerFrameError.authenticationFailed) {
        try EncryptedRunnerFrame.open(request, direction: .clientToServer, expectedSequence: 1, session: session, key: EncryptedRunnerFrame.makeKey())
    }
    // A flipped ciphertext bit fails.
    var tampered = request
    tampered[tampered.count - 20] ^= 0x01
    #expect(throws: RunnerFrameError.authenticationFailed) {
        try EncryptedRunnerFrame.open(tampered, direction: .clientToServer, expectedSequence: 1, session: session, key: key)
    }
    #expect(throws: RunnerFrameError.invalidKey) {
        try EncryptedRunnerFrame(key: SymmetricKey(size: .bits128), session: session, sending: .clientToServer)
    }
}

@Test func encryptedFrameRejectsReplayAndReordering() throws {
    let key = EncryptedRunnerFrame.makeKey(), session = UUID()
    var client = try EncryptedRunnerFrame(key: key, session: session, sending: .clientToServer)
    var runner = try EncryptedRunnerFrame(key: key, session: session, sending: .serverToClient)
    let first = try client.seal(Data("one".utf8)), second = try client.seal(Data("two".utf8)), third = try client.seal(Data("three".utf8))

    #expect(throws: RunnerFrameError.sequenceMismatch(expected: 1, received: 2)) { try runner.open(second) }
    #expect(try runner.open(first) == Data("one".utf8))
    #expect(throws: RunnerFrameError.sequenceMismatch(expected: 2, received: 1)) { try runner.open(first) }  // replay
    #expect(runner.nextReceiveSequence == 2)  // refused frames do not advance the counter

    // Rewriting the clear sequence to the expected value does not help: the sequence is bound in the AAD.
    var forged = third
    forged.replaceSubrange(4..<12, with: withUnsafeBytes(of: UInt64(2).bigEndian) { Data($0) })
    #expect(throws: RunnerFrameError.authenticationFailed) { try runner.open(forged) }
    #expect(try runner.open(second) == Data("two".utf8))
    #expect(try runner.open(third) == Data("three".utf8))

    // Truncated and oversized frames.
    #expect(throws: RunnerFrameError.truncated) {
        try EncryptedRunnerFrame.open(first.prefix(20), direction: .clientToServer, expectedSequence: 1, session: session, key: key)
    }
    #expect(throws: RunnerFrameError.tooLarge) {
        try EncryptedRunnerFrame.seal(Data(count: 16_385), direction: .clientToServer, sequence: 1, session: session, key: key)
    }
}

// MARK: - Allowance, lock and platform guards

@Test func allowAcceptsOnlyListedUUIDsNeverNames() throws {
    let store = PhysicalDeviceAllowanceStore()
    var released: [UUID] = []
    store.onRelease = { released.append($0) }
    let list = [phone, pad, watch]

    #expect(throws: PhysicalDeviceError.identifierRequired("Test iPhone")) { try store.allow(deviceID: "Test iPhone", in: list) }
    #expect(throws: PhysicalDeviceError.identifierRequired(phone.name)) { try store.allow(deviceID: phone.name, in: list) }
    #expect(throws: PhysicalDeviceError.noSuchDevice("00000000-0000-0000-0000-000000000001")) {
        try store.allow(deviceID: "00000000-0000-0000-0000-000000000001", in: list)
    }
    #expect(store.allowedDevice == nil)

    try store.allow(deviceID: phoneID.uuidString.lowercased(), in: list)
    #expect(store.isAllowed(phoneID))
    #expect(throws: PhysicalDeviceError.notAllowed(padID)) { try store.requireAllowed(padID) }

    // Allowing a different device ends the previous one.
    try store.allow(deviceID: padID.uuidString, in: list)
    #expect(released == [phoneID])
    #expect(throws: PhysicalDeviceError.notAllowed(phoneID)) { try store.requireAllowed(phoneID) }

    #expect(throws: PhysicalDeviceError.identifierRequired("Test iPad")) { try store.release(deviceID: "Test iPad") }
    #expect(try store.release(deviceID: phoneID.uuidString) == false)
    #expect(try store.release(deviceID: padID.uuidString) == true)
    #expect(released == [phoneID, padID])
    #expect(throws: PhysicalDeviceError.notAllowed(padID)) { try store.requireAllowed(padID) }

    // A device with a connection problem is never allowed.
    let unpaired = device(UUID(), .iPhone, pairing: "unpaired")
    #expect(throws: PhysicalDeviceError.self) { try store.allow(deviceID: unpaired.identifier.uuidString, in: [unpaired]) }
}

@Test func lockedDeviceRefusesInputButAllowsScreenshot() throws {
    let g = try allowed(phone)
    try g.authorize(.screenshot, device: phone, isPasscodeRequired: true, orientation: "landscapeLeft")
    try g.authorize(.screenshot, device: phone, isPasscodeRequired: nil, orientation: nil)
    for action: PhysicalInputAction in [.tap, .swipe, .key, .type, .button(.home), .button(.volumeUp)] {
        #expect(throws: PhysicalDeviceError.locked) { try g.authorize(action, device: phone, isPasscodeRequired: true, orientation: "portrait") }
        #expect(throws: PhysicalDeviceError.lockStateUnknown) { try g.authorize(action, device: phone, isPasscodeRequired: nil, orientation: "portrait") }
        try g.authorize(action, device: phone, isPasscodeRequired: false, orientation: "portrait")
    }
    // Not allowed in this session: even screenshot is refused.
    let other = PhysicalDeviceGuard(allowance: PhysicalDeviceAllowanceStore())
    #expect(throws: PhysicalDeviceError.notAllowed(phoneID)) { try other.authorize(.screenshot, device: phone, isPasscodeRequired: false, orientation: nil) }
}

@Test func flatDeviceUsesLastNonFlatOrientation() throws {
    var t = PhysicalOrientationTracker()
    #expect(t.resolve(current: "portrait", currentNonFlat: nil) == "portrait")
    #expect(t.resolve(current: "faceUp", currentNonFlat: nil) == "portrait")
    #expect(t.resolve(current: "faceDown", currentNonFlat: "unknown") == "portrait")
    #expect(t.resolve(current: "faceUp", currentNonFlat: "landscapeLeft") == "landscapeLeft")
    #expect(t.lastNonFlat == "landscapeLeft")
    #expect(t.resolve(current: "faceDown", currentNonFlat: nil) == "landscapeLeft")
    #expect(t.resolve(current: "portrait", currentNonFlat: "landscapeLeft") == "portrait")
    #expect(t.resolve(current: nil, currentNonFlat: nil) == nil)

    // With no upright history the flat value stays and input is refused.
    var fresh = PhysicalOrientationTracker()
    let flat = fresh.resolve(current: "faceUp", currentNonFlat: nil)
    #expect(flat == "faceUp")
    let g = try allowed(phone)
    #expect(throws: PhysicalDeviceError.self) { try g.authorize(.tap, device: phone, isPasscodeRequired: false, orientation: flat) }

    // devicectl display info: a phone lying flat after portrait keeps its portrait points.
    var tracker = PhysicalOrientationTracker()
    let display: [String: Any] = [
        "displays": [["primary": true, "nativeSize": [1179, 2556], "pointScale": 3, "currentOrientation": "rot0"]],
        "orientation": ["currentDeviceOrientation": "faceUp", "currentDeviceNonFlatOrientation": "portrait"],
    ]
    let state = PhysicalDeviceManager.parseDisplayState(display, tracker: &tracker)
    #expect(state.reportedOrientation == "faceUp")
    #expect(state.orientation == "portrait")
    #expect(state.portraitPoints == CGSize(width: 393, height: 852))
    let rotated = PhysicalDeviceManager.parseDisplayState(
        ["displays": [["primary": true, "nativeSize": ["width": 2556, "height": 1179], "pointScale": 3, "currentOrientation": "rot90"]],
         "orientation": ["currentDeviceOrientation": "landscapeRight"]], tracker: &tracker)
    #expect(rotated.portraitPoints == nil)
    #expect(rotated.orientation == "landscapeRight")
}

@Test func platformGuardsForIPadWatchAndLandscape() throws {
    // iPad: screenshot only; raw HID input goes through XCTest.
    let padGuard = try allowed(pad)
    try padGuard.authorize(.screenshot, device: pad, isPasscodeRequired: false, orientation: "landscapeLeft")
    for action: PhysicalInputAction in [.tap, .swipe, .type, .key, .button(.home)] {
        #expect(throws: PhysicalDeviceError.self) { try padGuard.authorize(action, device: pad, isPasscodeRequired: false, orientation: "portrait") }
        #expect(throws: PhysicalDeviceError.self) { try padGuard.preflight(action, device: pad) }
    }

    // Apple Watch: screenshot, tap, swipe; no keyboard or iPhone buttons. No reported orientation is fine.
    let watchGuard = try allowed(watch)
    try watchGuard.authorize(.tap, device: watch, isPasscodeRequired: false, orientation: nil)
    try watchGuard.authorize(.swipe, device: watch, isPasscodeRequired: false, orientation: "portrait")
    for action: PhysicalInputAction in [.type, .key, .button(.home), .button(.volumeDown), .button(.side)] {
        #expect(throws: PhysicalDeviceError.self) { try watchGuard.preflight(action, device: watch) }
    }
    #expect(throws: PhysicalDeviceError.self) { try watchGuard.authorize(.tap, device: watch, isPasscodeRequired: false, orientation: "landscapeLeft") }

    // iPhone: landscape and unknown orientation refuse raw HID input.
    let phoneGuard = try allowed(phone)
    for o in ["landscapeLeft", "landscapeRight", "portraitUpsideDown", "unknown"] {
        #expect(throws: PhysicalDeviceError.self) { try phoneGuard.authorize(.tap, device: phone, isPasscodeRequired: false, orientation: o) }
    }
    #expect(throws: PhysicalDeviceError.self) { try phoneGuard.authorize(.tap, device: phone, isPasscodeRequired: false, orientation: nil) }
    try phoneGuard.authorize(.button(.lock), device: phone, isPasscodeRequired: false, orientation: "portrait")
}

@Test func buttonsRouteToTheFieldVerifiedFeatures() {
    #expect(PhysicalButton.home.featureIdentifier == PhysicalHIDFeature.digitizer)
    for b in [PhysicalButton.lock, .side, .volumeUp, .volumeDown] { #expect(b.featureIdentifier == PhysicalHIDFeature.button) }
    #expect(PhysicalButton.home.usage == 0x40 && PhysicalButton.side.usage == 0x30 && PhysicalButton.volumeUp.usage == 0xE9)
    let msg = PhysicalHIDMessage.button(.volumeDown, down: true)
    #expect(PhysicalHIDMessage.feature(of: msg) == PhysicalHIDFeature.button)
    #expect(PhysicalHIDMessage.feature(of: PhysicalHIDMessage.button(.home, down: false)) == PhysicalHIDFeature.digitizer)
    #expect(PhysicalHIDMessage.feature(of: PhysicalHIDMessage.touch(CGPoint(x: 0.5, y: 0.5), phase: 0)) == PhysicalHIDFeature.digitizer)
    #expect(xpc_dictionary_get_bool(PhysicalHIDMessage.barrier(), "isBarrier"))
}

@Test func coreDeviceProbeReportsCleanDiagnostics() {
    let flags = UnsafeMutablePointer<UInt32>.allocate(capacity: 1)
    flags.initialize(to: 0)  // class-bound protocol descriptor
    defer { flags.deallocate() }
    let fakeHandle = UnsafeMutableRawPointer(bitPattern: 0x1000)!
    let present: PhysicalHIDBridge.FindSymbol = { _, _ in UnsafeMutableRawPointer(flags) }

    let noFramework = PhysicalHIDBridge(openFramework: { _ in nil }, findSymbol: present)
    guard case .unavailable(let r1) = noFramework.probe() else { Issue.record("expected unavailable"); return }
    #expect(r1.contains(PhysicalHIDBridge.frameworkPath))

    let missing = PhysicalHIDBridge.requiredSymbols[3]
    let noSymbol = PhysicalHIDBridge(openFramework: { _ in fakeHandle }, findSymbol: { h, name in name == missing ? nil : present(h, name) })
    guard case .unavailable(let r2) = noSymbol.probe() else { Issue.record("expected unavailable"); return }
    #expect(r2.contains(missing))
    #expect(throws: PhysicalDeviceError.self) { try noSymbol.openInput(deviceID: phoneID, features: [PhysicalHIDFeature.digitizer]) }

    let noXPC = PhysicalHIDBridge(openFramework: { _ in fakeHandle },
                                  findSymbol: { h, name in name == "xpc_remote_connection_send_message" ? nil : present(h, name) })
    guard case .unavailable(let r3) = noXPC.probe() else { Issue.record("expected unavailable"); return }
    #expect(r3.contains("xpc_remote_connection_send_message"))

    let ok = PhysicalHIDBridge(openFramework: { _ in fakeHandle }, findSymbol: present)
    #expect(ok.probe() == .available)
}

// MARK: - devicectl parsing

@Test func parsesDevicectlDeviceListJSON() throws {
    let devices = try PhysicalDeviceManager.parseDeviceList(Data(devicectlJSON.utf8))
    #expect(devices.map(\.identifier) == [phoneID, padID, watchID])

    let p = devices[0]
    #expect(p.platform == .iPhone && p.name == "Test Phone" && p.model == "iPhone Test")
    #expect(p.osVersion == "iOS 27.2" && p.transport == "wired" && p.transportName == "USB")
    #expect(p.connectionState == "connected" && p.hardwareUDID == "00008000-000A")
    #expect(p.connectionProblem == nil)

    let i = devices[1]
    #expect(i.platform == .iPad && i.osVersion == "iPadOS 27.1" && i.transport == "localNetwork")
    #expect(i.connectionState == "tunnel disconnected")
    #expect(i.connectionProblem == nil)  // paired on the network: devicectl raises the tunnel

    let w = devices[2]
    #expect(w.isAppleWatch && w.pairingState == "unpaired")
    #expect(w.connectionProblem?.contains("companion iPhone") == true)

    let manager = PhysicalDeviceManager(devicectl: { args, _ in
        #expect(args == ["list", "devices"])
        return (try JSONSerialization.jsonObject(with: Data(devicectlJSON.utf8)) as! [String: Any])["result"] as! [String: Any]
    })
    #expect(throws: PhysicalDeviceError.identifierRequired("Test Phone")) { try manager.allow(deviceID: "Test Phone") }
    #expect(try manager.allow(deviceID: phoneID.uuidString).identifier == phoneID)
    #expect(throws: PhysicalDeviceError.self) { try manager.allow(deviceID: watchID.uuidString) }  // unpaired
    #expect(manager.allowance.isAllowed(phoneID))
}

@Test func lockedPhoneStillTakesScreenshotButRefusesTapBeforeHID() throws {
    var calls: [String] = []
    let probeCalls = PhysicalBox<Int>()
    let manager = PhysicalDeviceManager(
        hid: PhysicalHIDBridge(openFramework: { _ in probeCalls.value = (probeCalls.value ?? 0) + 1; return nil }),
        devicectl: { args, _ in
            calls.append(args.prefix(3).joined(separator: " "))
            if args.starts(with: ["list", "devices"]) {
                return (try JSONSerialization.jsonObject(with: Data(devicectlJSON.utf8)) as! [String: Any])["result"] as! [String: Any]
            }
            if args.starts(with: ["device", "info", "lockState"]) { return ["passcodeRequired": true] }
            if args.starts(with: ["device", "capture", "screenshot"]), let i = args.firstIndex(of: "--destination") {
                try Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A]).write(to: URL(fileURLWithPath: args[i + 1]))
                return [:]
            }
            return [:]
        })
    try manager.allow(deviceID: phoneID.uuidString)
    #expect(try manager.screenshot(deviceID: phoneID).starts(with: [0x89, 0x50, 0x4E, 0x47]))
    #expect(!calls.contains("device info lockState"))
    #expect(throws: PhysicalDeviceError.locked) { try manager.tap(deviceID: phoneID, x: 10, y: 10) }
    #expect(probeCalls.value == nil)  // refused before CoreDevice was touched
    #expect(throws: PhysicalDeviceError.notAllowed(padID)) { try manager.screenshot(deviceID: padID) }
}

// MARK: - XCTest session

/// In-memory runner that speaks the same frames as PhysicalRunner/Runner/Runner.swift.
private final class FakeRunnerTransport: PhysicalXCTestTransport {
    let kind = PhysicalXCTestTransportKind.containerFiles
    var codec: EncryptedRunnerFrame
    var replies: [UInt64: Data] = [:]
    var requests: [RunnerRequest] = []
    var elements: [PhysicalXCTestElement]
    var closed = false

    init(key: SymmetricKey, session: UUID, elements: [PhysicalXCTestElement]) throws {
        codec = try EncryptedRunnerFrame(key: key, session: session, sending: .serverToClient)
        self.elements = elements
        replies[0] = try codec.seal(JSONEncoder().encode(RunnerReply(state: "ready")))
    }
    func connectIfReady() throws -> Bool { true }
    func send(_ frame: Data, sequence: UInt64, deadline: Double) throws {
        let request = try JSONDecoder().decode(RunnerRequest.self, from: codec.open(frame))
        requests.append(request)
        let reply: RunnerReply
        switch request.action {
        case "ping": reply = RunnerReply(state: "pong")
        case "describe": reply = RunnerReply(elements: elements, truncated: false)
        case "wait": reply = RunnerReply(found: request.label == "Done")
        case "tap": reply = request.target == "missing" ? RunnerReply(error: "Input requires exactly one matching element.") : RunnerReply(state: "tap dispatched")
        default: reply = RunnerReply(state: "ok")
        }
        replies[sequence] = try codec.seal(JSONEncoder().encode(reply))
    }
    func receive(sequence: UInt64, deadline: Double) throws -> Data? { replies[sequence] }
    func close() { closed = true }
}

@Test func xctestSessionSpeaksEncryptedFramesAndCapsDescribe() throws {
    let key = EncryptedRunnerFrame.makeKey(), session = UUID()
    let rows = (0..<260).map { PhysicalXCTestElement(depth: $0 % 40, type: 9, identifier: "id\($0)", label: "row \($0)") }
    let transport = try FakeRunnerTransport(key: key, session: session, elements: rows)
    var accessChecks = 0
    let s = try PhysicalXCTestSession(device: phone, sessionID: session, key: key, target: "com.example.app", transport: transport,
                                      accessCheck: { accessChecks += 1 })
    #expect(throws: PhysicalXCTestError.self) { try s.ping() }  // not ready yet
    #expect(try s.status() == .ready)
    #expect(try s.ping() == "pong")
    let snapshot = try s.describe()
    #expect(snapshot.elements.count == PhysicalXCTestPolicy.maxDescribeNodes)
    #expect(snapshot.elements.allSatisfy { $0.depth <= PhysicalXCTestPolicy.maxDescribeDepth })
    #expect(snapshot.truncated)
    #expect(try s.wait(for: .label("Done"), seconds: 1))
    #expect(try !s.wait(for: .identifier("nope"), seconds: 0))
    try s.type("hello", into: .identifier("field"))
    #expect(throws: PhysicalXCTestError.runner("Input requires exactly one matching element.")) { try s.tap(.identifier("missing")) }
    #expect(throws: PhysicalXCTestError.self) { try s.tap(.label("")) }
    #expect(throws: PhysicalXCTestError.self) { try s.type(String(repeating: "a", count: 201), into: .label("x")) }
    #expect(throws: PhysicalXCTestError.self) { try s.wait(for: .label("x"), seconds: 11) }
    #expect(transport.requests.map(\.action) == ["ping", "describe", "wait", "wait", "type", "tap"])
    #expect(transport.requests[4].text == "hello" && transport.requests[4].target == "field")
    #expect(accessChecks == 6)

    s.stop()
    #expect(transport.requests.last?.action == "stop")
    #expect(transport.closed && s.state == .stopped)
    #expect(throws: PhysicalXCTestError.self) { try s.ping() }
}

@Test func xctestSessionAbortsOnUnconfirmedDelivery() throws {
    let key = EncryptedRunnerFrame.makeKey(), session = UUID()
    let transport = try FakeRunnerTransport(key: key, session: session, elements: [])
    let s = try PhysicalXCTestSession(device: phone, sessionID: session, key: key, target: "com.example.app", transport: transport, accessCheck: {})
    _ = try s.status()
    transport.codec = try EncryptedRunnerFrame(key: EncryptedRunnerFrame.makeKey(), session: session, sending: .serverToClient)
    #expect(throws: PhysicalXCTestError.self) { try s.tap(.identifier("ok")) }
    #expect(s.state == .stopped && transport.closed)
}

@Test func xctestRefusesProtectedApprovalApps() throws {
    for id in ["com.apple.Preferences", "com.apple.AppStore", "com.apple.CoreAuthUI", "com.apple.NanoSettings", "COM.APPLE.TESTFLIGHT"] {
        #expect(throws: PhysicalXCTestError.self) { try PhysicalXCTestPolicy.checkTarget(id) }
    }
    #expect(throws: PhysicalXCTestError.self) { try PhysicalXCTestPolicy.checkTarget("com.example.approver", additionalProtected: ["com.example.Approver"]) }
    #expect(throws: PhysicalXCTestError.self) { try PhysicalXCTestPolicy.checkTarget("not a bundle id") }
    try PhysicalXCTestPolicy.checkTarget("com.example.app")
    try PhysicalXCTestPolicy.checkTarget(nil)

    let store = PhysicalDeviceAllowanceStore()
    let manager = PhysicalDeviceManager(allowance: store, devicectl: { _, _ in [:] })
    #expect(throws: PhysicalXCTestError.self) { try PhysicalXCTestSession.start(device: phone, manager: manager, target: "com.apple.Preferences") }
    #expect(throws: PhysicalDeviceError.notAllowed(phoneID)) { try PhysicalXCTestSession.start(device: phone, manager: manager, target: "com.example.app") }
}

@Test func xctestTransportSelectionAndRunConfiguration() throws {
    #expect(PhysicalXCTestTransportKind.select(for: phone) == .usbLoopback)
    #expect(PhysicalXCTestTransportKind.select(for: device(phoneID, .iPhone, transport: "localNetwork")) == .containerFiles)
    #expect(PhysicalXCTestTransportKind.select(for: watch) == .containerFiles)
    #expect(ContainerFileTransport.remoteDirectory(session: phoneID) == "Library/Caches/gesturehub-\(phoneID.uuidString)")

    let env = ["GESTUREHUB_SESSION": "S", "GESTUREHUB_KEY": "K"]
    let v1: [String: Any] = ["GestureHubRunner": ["TestHostBundleIdentifier": "com.example.GestureHubRunner.xctrunner",
                                                  "EnvironmentVariables": ["KEEP": "1"]],
                             "__xctestrun_metadata__": ["FormatVersion": 1]]
    let (p1, host1) = try PhysicalRunnerRegistration.inject(environment: env, into: v1)
    let t1 = p1["GestureHubRunner"] as! [String: Any]
    #expect(host1 == "com.example.GestureHubRunner.xctrunner")
    #expect((t1["EnvironmentVariables"] as! [String: String]) == ["KEEP": "1", "GESTUREHUB_SESSION": "S", "GESTUREHUB_KEY": "K"])
    #expect(t1["SystemAttachmentLifetime"] as? String == "keepNever")

    let v2: [String: Any] = ["TestConfigurations": [["TestTargets": [["BlueprintName": "Other"],
                                                                      ["BlueprintName": "GestureHubRunner", "TestHostBundleIdentifier": "com.example.host"]]]],
                             "__xctestrun_metadata__": ["FormatVersion": 2]]
    let (p2, host2) = try PhysicalRunnerRegistration.inject(environment: env, into: v2)
    #expect(host2 == "com.example.host")
    let targets = ((p2["TestConfigurations"] as! [[String: Any]])[0]["TestTargets"] as! [[String: Any]])
    #expect(targets[0]["EnvironmentVariables"] == nil)
    #expect((targets[1]["TestingEnvironmentVariables"] as! [String: String])["GESTUREHUB_KEY"] == "K")

    #expect(throws: PhysicalXCTestError.self) { try PhysicalRunnerRegistration.inject(environment: env, into: ["Other": [:]]) }
}
