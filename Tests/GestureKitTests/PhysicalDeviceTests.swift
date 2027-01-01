import CoreGraphics
import CryptoKit
import Foundation
import HubCatalog
import Synchronization
import Testing
import XPC
@testable import GestureCore
@testable import PhysicalDeviceKit
@testable import GestureAutomationServer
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
final class FakeRunnerTransport: PhysicalXCTestTransport {
    let kind = PhysicalXCTestTransportKind.containerFiles
    var codec: EncryptedRunnerFrame
    var replies: [UInt64: Data] = [:]
    var requests: [RunnerRequest] = []
    var elements: [PhysicalXCTestElement]
    var coordinateReply = #"{"frame":{"width":1180,"height":820}}"#
    /// The JPEG or PNG of the app. Without one it answers as a runner of an earlier version.
    var picture: Data?
    var closed = false
    var onClose: (() -> Void)?
    var beforeReply: ((String) throws -> Void)?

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
        case "activate", "retarget": reply = RunnerReply(state: "foreground")
        case "describe": reply = RunnerReply(elements: elements, truncated: false)
        case "wait": reply = RunnerReply(found: request.label == "Done")
        case "picture":
            reply = picture.map { RunnerReply(picture: $0) } ?? RunnerReply(error: "Pass one exact accessibility identifier or label.")
        case "tap" where request.x != nil, "swipe":
            replies[sequence] = try codec.seal(Data(coordinateReply.utf8))
            return
        case "tap": reply = request.target == "missing" ? RunnerReply(error: "Input requires exactly one matching element.") : RunnerReply(state: "tap dispatched")
        default: reply = RunnerReply(state: "ok")
        }
        replies[sequence] = try codec.seal(JSONEncoder().encode(reply))
    }
    func receive(sequence: UInt64, deadline: Double) throws -> Data? {
        if let action = requests.last?.action { try beforeReply?(action) }
        return replies[sequence]
    }
    func close() { closed = true; onClose?() }
}

struct PhysicalKeepAliveTests {
    private let id = UUID()
    private let key = EncryptedRunnerFrame.makeKey()

    private func session(_ runner: FakeRunnerTransport, timer: DispatchSourceTimer, interval: TimeInterval = 0.01,
                         process: Process? = nil, work: URL? = nil) throws -> PhysicalXCTestSession {
        let allowance = PhysicalDeviceAllowanceStore()
        try allowance.allow(deviceID: padID.uuidString, in: [pad])
        return try PhysicalXCTestSession(device: pad, sessionID: id, key: key, target: "org.example", transport: runner,
                                  accessCheck: {}, process: process, work: work,
                                  configuration: work?.appendingPathComponent("private.xctestrun"),
                                  allowance: allowance, keepAliveInterval: interval, keepAlive: timer)
    }

    @Test func pingsOnlyAfterReadyAndStopsCleanly() throws {
        let runner = try FakeRunnerTransport(key: key, session: id, elements: [])
        let ping = DispatchSemaphore(value: 0)
        runner.beforeReply = { if $0 == "ping" { ping.signal() } }
        let timer = DispatchSource.makeTimerSource()
        let session = try session(runner, timer: timer)
        #expect(ping.wait(timeout: .now() + 0.03) == .timedOut)
        #expect(try session.status() == .ready)
        for _ in 0..<2 {
            let deadline = DispatchTime.now() + 0.3
            while ping.wait(timeout: .now() + 0.002) == .timedOut {
                try #require(DispatchTime.now() < deadline)
                #expect(try session.status() == .ready)
            }
        }
        #expect(session.stop())
        #expect(timer.isCancelled)
        #expect(!session.stop())
        #expect(runner.requests.prefix(2).map(\.action) == ["ping", "ping"])
        #expect(runner.requests.last?.action == "stop")
    }

    @Test func idlePingChecksAllowanceWithoutLockStateAndBoundsFileCopies() throws {
        #expect(PhysicalXCTestTransportKind.usbLoopback.keepAliveInterval == 20)
        #expect(PhysicalXCTestTransportKind.containerFiles.keepAliveInterval == 120)
        var probes = 0
        let manager = PhysicalDeviceManager { args, _ in
            #expect(args.prefix(3) == ["device", "info", "lockState"])
            probes += 1
            return ["passcodeRequired": true]
        }
        try manager.allowance.allow(deviceID: padID.uuidString, in: [pad])
        let runner = try FakeRunnerTransport(key: key, session: id, elements: [])
        let ping = DispatchSemaphore(value: 0), cancelled = DispatchSemaphore(value: 0)
        runner.beforeReply = { action in
            guard action == "ping" else { return }
            let command = PhysicalDeviceManager.devicectlCommand(["device", "copy", "from"], json: "out", timeoutSeconds: 45)
            #expect(command.wallClock > 0 && command.wallClock <= 10)
            ping.signal()
        }
        let timer = DispatchSource.makeTimerSource()
        timer.setCancelHandler { cancelled.signal() }
        let session = try PhysicalXCTestSession(device: pad, sessionID: id, key: key, target: "org.example",
            transport: runner, accessCheck: { try PhysicalXCTestSession.checkForegroundAccess(padID, manager: manager) },
            allowance: manager.allowance, keepAliveInterval: 0.02, keepAlive: timer)
        #expect(try session.status() == .ready)
        try #require(ping.wait(timeout: .now() + 0.4) == .success)
        #expect(throws: PhysicalDeviceError.locked) { try session.ping() }
        #expect(throws: PhysicalDeviceError.locked) { try session.describe() }
        manager.allowance.releaseAll()
        try #require(cancelled.wait(timeout: .now() + 0.4) == .success)
        #expect(throws: PhysicalDeviceError.notAllowed(padID)) { try session.ping() }
        #expect(probes == 2)
        #expect(runner.requests.allSatisfy { $0.action == "ping" })
        #expect(PhysicalDeviceManager.devicectlDeadline == nil)
    }

    @Test func foregroundWaitsForPingReply() throws {
        let runner = try FakeRunnerTransport(key: key, session: id, elements: [])
        let ping = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
        let started = DispatchSemaphore(value: 0), done = DispatchSemaphore(value: 0)
        runner.beforeReply = { action in
            if action == "ping" {
                ping.signal()
                try #require(release.wait(timeout: .now() + 20) == .success)
                release.signal()  // A later ping goes through.
            }
        }
        let timer = DispatchSource.makeTimerSource()
        let session = try session(runner, timer: timer, interval: 0.04)
        #expect(try session.status() == .ready)
        try #require(ping.wait(timeout: .now() + 10) == .success)
        DispatchQueue.global().async {
            defer { session.stop(); done.signal() }
            started.signal()
            do {
                _ = try session.describe()
                _ = try session.tap(x: 0.2, y: 0.8)
                _ = try session.swipe(x: 0, y: 1, x2: 0, y2: 0)
            } catch { Issue.record(error) }
        }
        // On a busy Mac a thread can start seconds late. Only the wait that must time out is short.
        #expect(started.wait(timeout: .now() + 10) == .success)
        #expect(done.wait(timeout: .now() + 0.02) == .timedOut)
        #expect(runner.requests.map(\.action) == ["ping"])
        release.signal()
        try #require(done.wait(timeout: .now() + 10) == .success)
        #expect(runner.requests.map(\.action).filter { $0 != "ping" } == ["describe", "tap", "swipe", "stop"])
        #expect(timer.isCancelled)
    }

    @Test func timerDoesNotRetainSession() throws {
        let runner = try FakeRunnerTransport(key: key, session: id, elements: [])
        let timer = DispatchSource.makeTimerSource()
        var owner: PhysicalXCTestSession? = try session(runner, timer: timer, interval: 20)
        let weakSession = { [weak owner] in owner }
        #expect(try owner?.status() == .ready)
        owner = nil
        #expect(weakSession() == nil)
        #expect(timer.isCancelled)
        #expect(runner.requests.map(\.action) == ["stop"])
    }

    @Test func pingFailureRemainsVisibleToStatus() throws {
        let runner = try FakeRunnerTransport(key: key, session: id, elements: [])
        runner.beforeReply = { _ in throw PhysicalXCTestError.transport("No reply") }
        let cancelled = DispatchSemaphore(value: 0)
        let timer = DispatchSource.makeTimerSource()
        timer.setCancelHandler { cancelled.signal() }
        let session = try session(runner, timer: timer)
        #expect(try session.status() == .ready)
        try #require(cancelled.wait(timeout: .now() + 0.4) == .success)
        #expect(throws: PhysicalXCTestError.self) { try session.status() }
        #expect { try session.status() } throws: { error in
            error.localizedDescription.contains("ping failed") && error.localizedDescription.contains("xctest_start")
        }
        #expect(runner.requests.map(\.action) == ["ping"])
    }

    @Test(arguments: [false, true]) func processExitCancelsTimerAndPreservesDiagnosis(afterEOF: Bool) throws {
        let work = FileManager.default.temporaryDirectory.appendingPathComponent(id.uuidString)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: work) }
        let diagnosis = "CoreDeviceCLISupport.DiagnoseError error 0"
        let log = "error: " + diagnosis + "\nerror: Test failed\n"
        let configuration = work.appendingPathComponent("private.xctestrun")
        try Data().write(to: configuration)
        let process = Process(), input = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "read line; exit 65"]
        process.standardInput = input
        try process.run()
        defer { if process.isRunning { process.terminate() } }
        let cancelled = DispatchSemaphore(value: 0)
        let timer = DispatchSource.makeTimerSource()
        timer.setCancelHandler { cancelled.signal() }
        let runner = try FakeRunnerTransport(key: key, session: id, elements: [])
        if afterEOF { runner.beforeReply = { _ in throw PhysicalXCTestError.transport("EOF") } }
        let interval = afterEOF ? 0.01 : 20.0
        let session = try session(runner, timer: timer, interval: interval, process: process, work: work)
        #expect(try session.status() == .ready)
        if afterEOF {
            try #require(cancelled.wait(timeout: .now() + 0.4) == .success)
            #expect(process.isRunning)
            #expect { try session.status() } throws: { $0.localizedDescription.contains("ping failed") }
        }
        try Data(log.utf8).write(to: work.appendingPathComponent("xcodebuild.log"))
        try input.fileHandleForWriting.close()
        if afterEOF {
            process.waitUntilExit()
        } else {
            try #require(cancelled.wait(timeout: .now() + 0.5) == .success)
        }
        #expect(session.state == .stopped)
        #expect(!FileManager.default.fileExists(atPath: configuration.path))
        for _ in 0..<2 {
            #expect { try session.status() } throws: { error in
                let message = error.localizedDescription
                return message.contains("xcodebuild exit 65") && message.contains("CoreDevice tunnel disconnect")
                    && message.contains(diagnosis) && message.contains("call xctest_start to reconnect; signed runner remains cached")
            }
        }
        #expect(runner.requests.map(\.action) == (afterEOF ? ["ping"] : []))
    }

    @Test func exitLogNeverEchoesKeyLines() throws {
        let log = "error: normal failure\nerror: GESTUREHUB_KEY=secret\nCoreDeviceCLISupport.DiagnoseError GESTUREHUB_KEY=secret"
        let message = PhysicalRunnerExit.description(status: 65, log: log)
        #expect(message.contains("normal failure") && message.contains("CoreDevice tunnel"))
        #expect(!message.contains("GESTUREHUB_KEY") && !message.contains("secret"))
        let work = FileManager.default.temporaryDirectory.appendingPathComponent(id.uuidString)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: work) }
        let long = "GESTUREHUB_KEY=" + String(repeating: "x", count: 65_536) + "secret\nsafe"
        try Data(long.utf8).write(to: work.appendingPathComponent("xcodebuild.log"))
        #expect(PhysicalRunnerExit.tail(in: work) == "\nsafe")
    }

    @Test func distinguishesCleanExitFromOtherTestFailures() {
        let idle = PhysicalRunnerExit.description(status: 0, log: "GestureHub runner idle timeout")
        #expect(idle.contains("xcodebuild exit 0") && idle.contains("idle timeout"))
        #expect(idle.contains("call xctest_start to reconnect; signed runner remains cached"))
        let closed = PhysicalRunnerExit.description(status: 0, log: "GestureHub runner connection closed")
        #expect(closed.contains("connection closed") && !closed.contains("idle"))
        let other = PhysicalRunnerExit.description(status: 65, log: "error: enabling automation mode")
        #expect(other.contains("Enable UI Automation") && !other.contains("tunnel disconnect"))
    }
}

struct PhysicalDeviceTests {
    @Test func staleCoordinateRepliesKeepSessionReady() throws {
        let key = EncryptedRunnerFrame.makeKey(), id = UUID()
        let runner = try FakeRunnerTransport(key: key, session: id, elements: [])
        let session = try PhysicalXCTestSession(device: pad, sessionID: id, key: key, target: "org.example", transport: runner, accessCheck: {})
        defer { session.stop() }
        #expect(try session.status() == .ready)
        let selector = "Pass one exact accessibility identifier or label."
        let hint = "Rebuild the runner with PhysicalRunner/prepare.py."
        for (reply, message) in [
            (#"{"error":"Pass one exact accessibility identifier or label."}"#, "\(selector) \(hint)"),
            ("{}", "Missing app frame. \(hint)"),
            (#"{"frame":{"width":0,"height":820}}"#, "Missing app frame. \(hint)"),
            (#"{"frame":{"width":1180,"height":-1}}"#, "Missing app frame. \(hint)"),
            (#"{"error":"App is not in foreground."}"#, "App is not in foreground.")
        ] {
            runner.coordinateReply = reply
            #expect(throws: PhysicalXCTestError.runner(message)) { try session.tap(x: 0.5, y: 0.5) }
            #expect(throws: PhysicalXCTestError.runner(message)) { try session.swipe(x: 0, y: 1, x2: 0, y2: 0) }
            #expect(try session.ping() == "pong")
        }
        // An earlier runner drags, but does not know `hold`.
        runner.coordinateReply = #"{"frame":{"width":1180,"height":820}}"#
        #expect(throws: PhysicalXCTestError.runner("The swipe went out, but the runner did not confirm hold. Look at the screen before you repeat it. \(hint)")) {
            try session.swipe(x: 0, y: 1, x2: 0, y2: 0, hold: 1)
        }
        #expect(try session.swipe(x: 0, y: 1, x2: 0, y2: 0).width == 1180)
    }
}

@Test func normalizedXCTestValidation() throws {
    let tap: [String: Any] = ["action": "xctest_tap", "x": 0.0, "y": 1.0]
    let swipe: [String: Any] = ["action": "xctest_swipe", "x": 0.0, "y": 1.0, "x2": 0.0, "y2": 0.0]
    for list in [ToolList.new, .simulator] {
        let served = ServedList(GestureMCPServer.catalog, on: list)
        func check(_ input: [String: Any]) throws -> Arguments { try served.check("physical", input).arguments }
        _ = try check(tap)
        #expect(try check(swipe).require("seconds", as: Double.self) == 0.05)
        for selector in ["identifier", "label"] {
            #expect(throws: InputError.self) { try check(tap.merging([selector: "A"]) { $1 }) }
        }
        for input in [tap, swipe] {
            for key in input.keys where key != "action" {
                var bad = input
                bad[key] = nil
                #expect(throws: InputError.self) { try check(bad) }
                for value in [-0.01, 1.01, Double.nan, .infinity] {
                    bad[key] = value
                    #expect(throws: InputError.self) { try check(bad) }
                }
            }
        }
        #expect(throws: InputError.self) { try check(swipe.merging(["y2": 1]) { $1 }) }
        for value in [-0.01, 10.01, Double.nan, .infinity] {
            #expect(throws: InputError.self) { try check(swipe.merging(["seconds": value]) { $1 }) }
        }
        for value in [0.0, 10.0] {
            #expect(try check(swipe.merging(["seconds": value]) { $1 }).require("seconds", as: Double.self) == value)
        }
    }
}

@Test func normalizedXCTestWire() throws {
    let key = EncryptedRunnerFrame.makeKey(), id = UUID()
    let runner = try FakeRunnerTransport(key: key, session: id, elements: [])
    let session = try PhysicalXCTestSession(device: pad, sessionID: id, key: key, target: "org.example", transport: runner, accessCheck: {})
    #expect(try session.status() == .ready)
    for bad in [-0.01, 1.01, Double.nan, .infinity] {
        #expect(throws: PhysicalXCTestError.self) { try session.tap(x: bad, y: 1) }
        #expect(throws: PhysicalXCTestError.self) { try session.swipe(x: 0, y: 0, x2: 0.3, y2: bad) }
    }
    #expect(throws: PhysicalXCTestError.self) { try session.swipe(x: 1, y: 0, x2: 1, y2: 0) }
    #expect(throws: PhysicalXCTestError.self) { try session.swipe(x: 0, y: 0, x2: 1, y2: 0, seconds: .nan) }
    for bad in [-0.1, 10, Double.nan] {
        #expect(throws: PhysicalXCTestError.self) { try session.swipe(x: 0, y: 0, x2: 1, y2: 0, hold: bad) }
    }
    #expect(runner.requests.isEmpty)
    let tap = try session.tap(x: 0.25, y: 1)
    #expect(tap.width == 1180 && tap.height == 820)
    #expect(try session.swipe(x: 0, y: 1, x2: 0.8, y2: 0.2) == tap)
    runner.coordinateReply = #"{"frame":{"width":1180,"height":820},"hold":1.5}"#
    #expect(try session.swipe(x: 0, y: 1, x2: 0.8, y2: 0.2, hold: 1.5) == tap)
    #expect(runner.requests == [RunnerRequest(action: "tap", x: 0.25, y: 1),
                                RunnerRequest(action: "swipe", seconds: 0.05, x: 0, y: 1, x2: 0.8, y2: 0.2),
                                RunnerRequest(action: "swipe", seconds: 0.05, x: 0, y: 1, x2: 0.8, y2: 0.2, hold: 1.5)])
    session.stop()
}

@Test func normalizedXCTestMCP() throws {
    let store = connectionStore(), id = UUID(), key = EncryptedRunnerFrame.makeKey()
    let runner = try FakeRunnerTransport(key: key, session: id, elements: [])
    let server = GestureMCPServer(hub: nil, owner: "test", store: store, physicalDevicectl: { _, _ in throw CancellationError() }, heartbeat: false)
    defer {
        server.closeConnection()
        try? FileManager.default.removeItem(at: store.directory)
    }
    try server.physicalAllowance.allow(deviceID: padID.uuidString, in: [pad])
    server.startXCTest = { device, _, target, _ in
        try PhysicalXCTestSession(device: device, sessionID: id, key: key, target: target, transport: runner, accessCheck: {})
    }
    func call(_ action: String, _ args: [String: Any] = [:]) throws -> String {
        let reply = connectionCall(server, args.merging(["action": action]) { $1 }, tool: "physical")
        #expect(reply["isError"] as? Bool != true, "\(reply)")
        return try #require((reply["content"] as? [[String: Any]])?.first?["text"] as? String)
    }
    _ = try call("xctest_start", ["bundle_id": "org.example"])
    _ = try call("xctest_status")
    #expect(try call("xctest_tap", ["label": "Done"]).hasPrefix("Tapped\n"))
    #expect(try call("xctest_tap", ["x": 0.3, "y": 0.2]).contains("(0.3, 0.2) in app.frame 1180.0 x 820.0"))
    let swipe = try call("xctest_swipe", ["x": 0.5, "y": 0.9, "x2": 0.5, "y2": 0.2, "seconds": 0])
    #expect(swipe.contains("(0.5, 0.9) -> (0.5, 0.2) in app.frame 1180.0 x 820.0"))
    #expect(PhysicalCallGate.inputActions.contains("xctest_swipe"))
    #expect(runner.requests == [RunnerRequest(action: "tap", label: "Done"), RunnerRequest(action: "tap", x: 0.3, y: 0.2),
                                RunnerRequest(action: "swipe", seconds: 0, x: 0.5, y: 0.9, x2: 0.5, y2: 0.2)])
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
    let v1: [String: Any] = ["GestureHubRunner": ["TestTimeoutsEnabled": false,
                                                  "DefaultTestExecutionTimeAllowance": 60,
                                                  "MaximumTestExecutionTimeAllowance": 960,
                                                  "TestHostBundleIdentifier": "com.example.GestureHubRunner.xctrunner",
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
    #expect(targets[0]["TestTimeoutsEnabled"] == nil)
    let allowance = PhysicalRunnerRegistration.executionAllowance
    #expect(allowance == 86_400)
    for target in [t1, targets[1]] {
        #expect(target["TestTimeoutsEnabled"] as? Bool == true)
        #expect(target["DefaultTestExecutionTimeAllowance"] as? Int == allowance)
        #expect(target["MaximumTestExecutionTimeAllowance"] as? Int == allowance)
    }
    #expect(PhysicalRunnerRegistration.timeoutArguments == [
        "-test-timeouts-enabled", "YES", "-default-test-execution-time-allowance", String(allowance),
        "-maximum-test-execution-time-allowance", String(allowance)
    ])
    #expect((targets[1]["TestingEnvironmentVariables"] as! [String: String])["GESTUREHUB_KEY"] == "K")

    #expect(throws: PhysicalXCTestError.self) { try PhysicalRunnerRegistration.inject(environment: env, into: ["Other": [:]]) }
}

/// `gesturectl physical xctest_start` approves a device after this check, so a runner that cannot start must fail here.
@Test func theCheckBeforeAnApprovalNeedsAUsableRunner() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let manager = PhysicalDeviceManager(devicectl: { args, _ in
        #expect(args.prefix(3) == ["device", "info", "lockState"])
        return ["passcodeRequired": false]
    })
    try manager.allowance.allow(deviceID: padID.uuidString, in: [pad])
    let file = folder.appendingPathComponent("runner.xctestrun")
    func check(_ content: [String: Any]) throws -> String {
        try PropertyListSerialization.data(fromPropertyList: content, format: .xml, options: 0).write(to: file)
        return try PhysicalXCTestSession.checkStart(device: pad, manager: manager, target: "org.example",
                                                    registration: .init(configuration: file.path, platform: "iOS")).udid
    }
    let host = ["TestHostBundleIdentifier": "org.example.runner"]
    #expect(try check([PhysicalRunnerRegistration.runnerTarget: host]) == pad.hardwareUDID)
    #expect(throws: PhysicalXCTestError.self) { try check(["Other": host]) }
    #expect(throws: PhysicalXCTestError.self) { try check([PhysicalRunnerRegistration.runnerTarget: ["Other": "x"]]) }
}

// MARK: - Runner wire-format compatibility (host EncryptedRunnerFrame <-> runner RunnerFrame)

/// Byte-level mirror of `RunnerFrame` in PhysicalRunner/Runner/Runner.swift: the runner receives c2s and sends s2c.
/// The pinned vectors below were produced by compiling the real Runner.swift on macOS (see runnerSourceStillMatchesTheMirror).
private struct ReferenceRunnerFrame {
    private let key: SymmetricKey, session: UUID
    private(set) var nextSend: UInt64 = 0, nextReceive: UInt64 = 1
    init(key: SymmetricKey, session: UUID) { (self.key, self.session) = (key, session) }

    static func aad(_ direction: String, _ session: UUID, _ sequence: UInt64) -> Data {
        var data = Data(direction.utf8)
        withUnsafeBytes(of: session.uuid) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: sequence.bigEndian) { data.append(contentsOf: $0) }
        return data
    }

    static func bodyLength(_ header: Data, limit: Int) -> Int? {
        guard header.count >= 4 else { return nil }
        let n = Int(header.prefix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) })
        return (8 + 28...8 + 28 + limit).contains(n) ? n : nil
    }

    mutating func seal(_ plain: Data) throws -> Data {
        guard plain.count <= 1_048_576 else { throw RunnerFrameError.tooLarge }
        let body = try AES.GCM.seal(plain, using: key, authenticating: Self.aad("s2c", session, nextSend)).combined!
        var out = Data()
        withUnsafeBytes(of: UInt32(8 + body.count).bigEndian) { out.append(contentsOf: $0) }
        withUnsafeBytes(of: nextSend.bigEndian) { out.append(contentsOf: $0) }
        out.append(body)
        nextSend += 1
        return out
    }

    mutating func open(_ raw: Data) throws -> Data {
        let frame = Data(raw)
        guard let n = Self.bodyLength(frame, limit: 16_384) else { throw RunnerFrameError.malformed }
        guard frame.count >= 4 + n else { throw RunnerFrameError.truncated }
        guard frame.count == 4 + n else { throw RunnerFrameError.malformed }
        let seq = frame.dropFirst(4).prefix(8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        guard seq == nextReceive else { throw RunnerFrameError.sequenceMismatch(expected: nextReceive, received: seq) }
        let plain = try AES.GCM.open(AES.GCM.SealedBox(combined: frame.dropFirst(12)), using: key,
                                     authenticating: Self.aad("c2s", session, seq))
        nextReceive += 1
        return plain
    }
}

private enum WireVector {
    /// key 00 01 … 1f, session 00112233-4455-6677-8899-AABBCCDDEEFF, nonce a0 a1 … ab.
    static let key = SymmetricKey(data: Data((0..<32).map { UInt8($0) }))
    static let session = UUID(uuidString: "00112233-4455-6677-8899-AABBCCDDEEFF")!
    static let nonce = Data((0..<12).map { UInt8(0xa0 + $0) })
    /// c2s, sequence 1, `{"action":"ping"}`.
    static let c2sHex = "000000350000000000000001a0a1a2a3a4a5a6a7a8a9aaab9d3a1d4e31a26dd1405fa5a36e14a7fc0d889b9e9f22ad188f86ba0a67f48f5c2c"
    /// s2c, sequence 0, `{"state":"ready"}`.
    static let s2cHex = "000000350000000000000000a0a1a2a3a4a5a6a7a8a9aaab9d3a0f5924bf679d5847f5b6661eb9fc0d0e222cdc2294380cdb7efff2e0cac006"

    static func data(hex: String) -> Data {
        var out = Data(), index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            out.append(UInt8(hex[index..<next], radix: 16)!)
            index = next
        }
        return out
    }
}

@Test func runnerWireVectorsOpenWithHostCodec() throws {
    let c2s = WireVector.data(hex: WireVector.c2sHex), s2c = WireVector.data(hex: WireVector.s2cHex)
    // Layout: 4-byte BE length (= 8-byte sequence + 12 nonce + ciphertext + 16 tag), 8-byte BE sequence, then the AES-GCM box.
    #expect(c2s.prefix(4) == Data([0, 0, 0, 0x35]) && c2s.count == 4 + 0x35)
    #expect(try EncryptedRunnerFrame.sequence(of: c2s) == 1 && EncryptedRunnerFrame.sequence(of: s2c) == 0)
    #expect(c2s.dropFirst(12).prefix(12) == WireVector.nonce)

    // Host as the client opens what the runner sends, and the runner role opens what the client sends.
    var host = try EncryptedRunnerFrame(key: WireVector.key, session: WireVector.session, sending: .clientToServer)
    #expect(try host.open(s2c) == Data(#"{"state":"ready"}"#.utf8))
    var runnerRole = try EncryptedRunnerFrame(key: WireVector.key, session: WireVector.session, sending: .serverToClient)
    #expect(try runnerRole.open(c2s) == Data(#"{"action":"ping"}"#.utf8))

    // AAD is exactly direction | session UUID (16 bytes) | sequence (8 bytes, BE); opening by hand with it must work.
    let aad = Data("c2s".utf8) + Data([0x00, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, 0x88, 0x99, 0xaa, 0xbb, 0xcc, 0xdd, 0xee, 0xff])
        + Data([0, 0, 0, 0, 0, 0, 0, 1])
    #expect(EncryptedRunnerFrame.additionalData(direction: .clientToServer, session: WireVector.session, sequence: 1) == aad)
    #expect(try AES.GCM.open(AES.GCM.SealedBox(combined: c2s.dropFirst(12)), using: WireVector.key, authenticating: aad)
            == Data(#"{"action":"ping"}"#.utf8))
    // The same ciphertext under another direction or sequence is refused.
    #expect(throws: RunnerFrameError.authenticationFailed) {
        try EncryptedRunnerFrame.open(c2s, direction: .serverToClient, expectedSequence: 1, session: WireVector.session, key: WireVector.key)
    }
}

@Test func runnerAndHostCodecsInteroperateInBothDirections() throws {
    let key = EncryptedRunnerFrame.makeKey(), session = UUID()
    var host = try EncryptedRunnerFrame(key: key, session: session, sending: .clientToServer)
    var runner = ReferenceRunnerFrame(key: key, session: session)

    // s2c starts at 0 ("ready"), c2s at 1; request-N is answered by reply-N.
    #expect(runner.nextSend == 0 && runner.nextReceive == 1)
    #expect(try host.open(runner.seal(Data(#"{"state":"ready"}"#.utf8))) == Data(#"{"state":"ready"}"#.utf8))
    var last = Data()
    for n in 1...4 {
        let request = Data(#"{"action":"describe","n":\#(n)}"#.utf8)
        let wire = try host.seal(request)
        let length = withUnsafeBytes(of: UInt32(wire.count - 4).bigEndian) { Data($0) }
        let sequence = withUnsafeBytes(of: UInt64(n).bigEndian) { Data($0) }
        #expect(wire.prefix(4) == length)
        #expect(wire.dropFirst(4).prefix(8) == sequence)
        #expect(try runner.open(wire) == request)
        let reply = Data("{\"elements\":[],\"truncated\":false,\"n\":\(n)}".utf8)
        #expect(try host.open(runner.seal(reply)) == reply)
        last = wire
    }
    #expect(host.nextSendSequence == 5 && host.nextReceiveSequence == 5)
    #expect(runner.nextSend == 5 && runner.nextReceive == 5)

    // Replay and wrong direction are refused by both implementations; the next in-order request still opens.
    let next = try host.seal(Data("next".utf8))
    #expect(throws: RunnerFrameError.sequenceMismatch(expected: 5, received: 4)) { try runner.open(last) }
    #expect(try runner.open(next) == Data("next".utf8))
    let echo = try runner.seal(Data("echo".utf8))  // s2c sequence 5, never valid as a c2s frame
    #expect(throws: RunnerFrameError.authenticationFailed) {
        try EncryptedRunnerFrame.open(echo, direction: .clientToServer, expectedSequence: 5, session: session, key: key)
    }
    #expect(throws: RunnerFrameError.sequenceMismatch(expected: 6, received: 5)) { try runner.open(echo) }
    #expect(throws: RunnerFrameError.authenticationFailed) { try EncryptedRunnerFrame.open(next, direction: .clientToServer, expectedSequence: 5, session: UUID(), key: key) }
}

@Test func runnerWireFormatRejectsOversizeFramesOnBothSides() throws {
    let key = EncryptedRunnerFrame.makeKey(), session = UUID()
    func header(_ length: Int) -> Data { withUnsafeBytes(of: UInt32(length).bigEndian) { Data($0) } }
    let envelope = 8 + EncryptedRunnerFrame.sealOverhead

    // Host: c2s allows 16 KiB of plaintext, s2c 1 MiB; one byte more, or fewer than the envelope, is malformed.
    #expect(RunnerFrameDirection.clientToServer.plaintextLimit == 16_384 && RunnerFrameDirection.serverToClient.plaintextLimit == 1_048_576)
    for direction in RunnerFrameDirection.allCases {
        let limit = direction.plaintextLimit
        #expect(try EncryptedRunnerFrame.bodyLength(header: header(envelope + limit), direction: direction) == envelope + limit)
        #expect(throws: RunnerFrameError.malformed) { try EncryptedRunnerFrame.bodyLength(header: header(envelope + limit + 1), direction: direction) }
        #expect(throws: RunnerFrameError.malformed) { try EncryptedRunnerFrame.bodyLength(header: header(envelope - 1), direction: direction) }
        #expect(throws: RunnerFrameError.malformed) { try EncryptedRunnerFrame.bodyLength(header: header(Int(UInt32.max)), direction: direction) }
        #expect(throws: RunnerFrameError.tooLarge) {
            try EncryptedRunnerFrame.seal(Data(count: limit + 1), direction: direction, sequence: direction.firstSequence, session: session, key: key)
        }
    }
    #expect(throws: RunnerFrameError.truncated) { try EncryptedRunnerFrame.bodyLength(header: Data([0, 0, 1]), direction: .serverToClient) }

    // Runner mirror: same bounds. A maximal s2c reply seals and opens; a maximal c2s request is 16 KiB.
    var runner = ReferenceRunnerFrame(key: key, session: session)
    var host = try EncryptedRunnerFrame(key: key, session: session, sending: .clientToServer)
    let maximal = Data(repeating: 0x61, count: 1_048_576)
    #expect(try host.open(runner.seal(maximal)) == maximal)
    #expect(throws: RunnerFrameError.tooLarge) { try runner.seal(Data(count: 1_048_577)) }
    #expect(ReferenceRunnerFrame.bodyLength(header(envelope + 16_384), limit: 16_384) != nil)
    #expect(ReferenceRunnerFrame.bodyLength(header(envelope + 16_385), limit: 16_384) == nil)
    let big = try EncryptedRunnerFrame.seal(Data(count: 16_384), direction: .clientToServer, sequence: 1, session: session, key: key)
    #expect(try runner.open(big) == Data(count: 16_384))
    // A frame with a valid header but trailing bytes is malformed, a short one truncated.
    var runner2 = ReferenceRunnerFrame(key: key, session: session)
    let frame = try host.seal(Data("x".utf8))
    #expect(throws: RunnerFrameError.malformed) { try runner2.open(frame + Data([0])) }
    #expect(throws: RunnerFrameError.truncated) { try runner2.open(frame.dropLast()) }
}

@Test func describeFieldsAreBoundedInUTF8BytesOnScalarBoundaries() throws {
    let limit = PhysicalXCTestPolicy.maxFieldBytes
    #expect(limit == 512)
    #expect(PhysicalXCTestPolicy.boundedUTF8("short") == "short")
    #expect(PhysicalXCTestPolicy.boundedUTF8(String(repeating: "a", count: 512)).utf8.count == 512)
    #expect(PhysicalXCTestPolicy.boundedUTF8(String(repeating: "a", count: 513)).utf8.count == 512)
    #expect(PhysicalXCTestPolicy.boundedUTF8("") == "")
    #expect(PhysicalXCTestPolicy.boundedUTF8("abc", maxBytes: 0) == "")

    // 256 Hangul syllables are 768 bytes: the old prefix(256) kept all of them. Now 170 scalars (510 bytes) remain.
    let hangul = String(repeating: "가", count: 256)
    #expect(hangul.utf8.count == 768)
    let h = PhysicalXCTestPolicy.boundedUTF8(hangul)
    #expect(h.utf8.count == 510 && h.unicodeScalars.count == 170 && hangul.hasPrefix(h))

    // 4-byte scalars land exactly on 512; a leading ASCII byte shifts the cut so it stops at 509, never inside a scalar.
    let emoji = String(repeating: "😀", count: 200)
    #expect(PhysicalXCTestPolicy.boundedUTF8(emoji).utf8.count == 512)
    let shifted = PhysicalXCTestPolicy.boundedUTF8("a" + emoji)
    #expect(shifted.utf8.count == 509 && shifted.unicodeScalars.last == "😀")
    let mixed = String(repeating: "é𝄞가a", count: 200)
    for cap in [1, 2, 3, 4, 5, 7, 100, 511, 512, 513] {
        let cut = PhysicalXCTestPolicy.boundedUTF8(mixed, maxBytes: cap)
        #expect(cut.utf8.count <= cap && mixed.hasPrefix(cut))
        #expect(!cut.unicodeScalars.contains("\u{FFFD}") && String(decoding: Array(cut.utf8), as: UTF8.self) == cut)
    }
}

@Test func describeReplyAtTheFieldLimitFitsTheRunnerFrameAndHostRecaps() throws {
    let key = EncryptedRunnerFrame.makeKey(), session = UUID()
    let field = PhysicalXCTestPolicy.boundedUTF8(String(repeating: "가", count: 400))
    let rows = (0..<PhysicalXCTestPolicy.maxDescribeNodes).map {
        PhysicalXCTestElement(depth: $0 % 5, type: 9, identifier: field, label: field, value: field)
    }
    let payload = try JSONEncoder().encode(RunnerReply(elements: rows, truncated: false))
    #expect(payload.count < RunnerFrameDirection.serverToClient.plaintextLimit)
    var runner = ReferenceRunnerFrame(key: key, session: session)
    var host = try EncryptedRunnerFrame(key: key, session: session, sending: .clientToServer)
    let reply = try JSONDecoder().decode(RunnerReply.self, from: host.open(runner.seal(payload)))
    #expect(reply.elements == rows)

    // An older or hostile runner that still sends long fields is re-cut by the host on a scalar boundary.
    let long = String(repeating: "가", count: 1_000)
    let hostile = [PhysicalXCTestElement(depth: 0, type: 9, identifier: long, label: "x" + long, value: long)]
    let capped = PhysicalXCTestPolicy.capped(hostile, truncated: false).elements[0]
    #expect([capped.identifier, capped.label, capped.value ?? ""].allSatisfy { $0.utf8.count <= PhysicalXCTestPolicy.maxFieldBytes })
    #expect(capped.label.hasPrefix("x가") && long.hasPrefix(capped.identifier) && capped.value == capped.identifier)
}

@Test func runnerSourceStillMatchesTheMirror() throws {
    // PhysicalRunner/Runner/Runner.swift cannot be imported into the package (it needs XCTest for a device), so guard the
    // constants this file mirrors against drift by reading the source.
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let source = try String(contentsOf: root.appendingPathComponent("PhysicalRunner/Runner/Runner.swift"), encoding: .utf8)
    for needle in [#"case clientToServer = "c2s", serverToClient = "s2c""#,
                   "firstSequence: UInt64 { self == .clientToServer ? 1 : 0 }",
                   "plaintextLimit: Int { self == .clientToServer ? 16_384 : 1_048_576 }",
                   "static let lengthBytes = 4, sequenceBytes = 8, overhead = 28",
                   "authenticating: aad(.serverToClient, nextSend)", "authenticating: aad(.clientToServer, seq)",
                   "data = Data(d.rawValue.utf8)", "withUnsafeBytes(of: seq.bigEndian)",
                   "static let maxFieldBytes = \(PhysicalXCTestPolicy.maxFieldBytes)",
                   "static let maxNodes = \(PhysicalXCTestPolicy.maxDescribeNodes), maxDepth = \(PhysicalXCTestPolicy.maxDescribeDepth)",
                   "plaintextLimit - 65_536", "UTF8.width(scalar)"] {
        #expect(source.contains(needle), "Runner.swift no longer contains: \(needle)")
    }
    #expect(!source.contains(".prefix(256)"), "describe fields must be bounded in UTF-8 bytes, not characters")
}

/// A file in a folder of its own, removed after `body`.
func withApprovals(_ body: (URL) throws -> Void) throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("approvals-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer {
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        try? FileManager.default.removeItem(at: folder)
    }
    try body(folder.appendingPathComponent("physical-devices.json"))
}

/// Time that passes only when a test says so.
final class ManualClock: Sendable {
    private struct State: Sendable {
        var now = ContinuousClock.now
        var date = Date(timeIntervalSince1970: 1_800_000_000)
        var wakes: [(at: ContinuousClock.Instant, body: @Sendable () -> Void)] = []
        nonisolated(unsafe) var afterRead: (() -> Void)?
    }
    private let state = Mutex(State())
    /// The wall clock.
    var now: Date { state.withLock { $0.date } }
    /// The moments for which somebody waits.
    var wakes: [Date] { state.withLock { $0.wakes.map(\.at) }.map(source.date(of:)) }

    var source: PhysicalClockSource {
        PhysicalClockSource(now: { self.read() }, date: { self.now },
                            wake: { at, body in self.state.withLock { $0.wakes.append((at, body)) } })
    }

    private func read() -> ContinuousClock.Instant {
        let (now, then) = state.withLock { value in
            defer { value.afterRead = nil }
            return (value.now, value.afterRead)
        }
        then?()
        return now
    }

    /// Runs `body` once, directly after somebody has read the time. So it comes between a check and what follows it.
    func afterNextRead(_ body: @escaping () -> Void) {
        nonisolated(unsafe) let body = body
        state.withLock { $0.afterRead = body }
    }

    /// Somebody sets the wall clock.
    func setWall(by seconds: TimeInterval) { state.withLock { $0.date += seconds } }

    func pass(_ seconds: TimeInterval) {
        let due = state.withLock { value in
            value.now += .seconds(seconds)
            value.date += seconds
            let due = value.wakes.filter { $0.at <= value.now }
            value.wakes.removeAll { $0.at <= value.now }
            return due.sorted { $0.at < $1.at }
        }
        for wake in due { wake.body() }
    }
}

/// Connections to one host with a fake iPad runner.
final class PhysicalFixture {
    let device: UUID
    let clock = ManualClock()
    let host: PhysicalDeviceHost
    let store = connectionStore()
    var launches = [FakeRunnerTransport]()
    var locked = false
    /// The hardware that the inventory shows for the UUID of the iPad.
    var hardware: String? = "00008000-000B"
    /// The picture of the whole screen.
    var picture: Data?
    /// The picture that a runner takes of its app.
    var appPicture: Data?
    /// Runs before an answer of devicectl: `devices` for the inventory and `info` for the lock of the device.
    var onDevicectl: ((String) -> Void)?
    var connections = [GestureMCPServer]()
    var interval: TimeInterval = 120

    /// All tests of the process share the turns of a device. A test of the turns needs a device of its own.
    init(approvals: URL? = nil, device: UUID = padID) {
        self.device = device
        host = PhysicalDeviceHost(approvals: approvals, clock: clock.source)
        host.openApprovals()
    }

    deinit {
        connections.forEach { $0.closeConnection() }
        host.shutdown(until: .now() + 2)
        try? FileManager.default.removeItem(at: store.directory)
    }

    /// - Parameter isShared: `false` gives the connection approvals of its own, as without GestureHub.app.
    func connect(list: ToolList = .new, owner: String = UUID().uuidString, isShared: Bool = true,
                 inspector: WebInspectorBackend? = nil, callLimit: Double = PhysicalCallGate.defaultLimit) -> GestureMCPServer {
        let server = GestureMCPServer(hub: nil, owner: owner, list: list, store: store, webInspector: inspector,
                                      physicalHost: isShared ? host : nil,
                                      physicalDevicectl: { [unowned self] args, _ in
            onDevicectl?(args[1])
            if args == ["list", "devices"] {
                let list = devicectlJSON.replacingOccurrences(of: padID.uuidString, with: device.uuidString)
                    .replacingOccurrences(of: hardware == nil ? #""udid": "00008000-000B""# : "00008000-000B", with: hardware ?? #""none": """#)
                let json = try JSONSerialization.jsonObject(with: Data(list.utf8)) as? [String: Any]
                return try #require(json?["result"] as? [String: Any])
            }
            if args.prefix(3) == ["device", "capture", "screenshot"], let picture {
                try picture.write(to: URL(fileURLWithPath: #require(args.last)))
                return [:]
            }
            #expect(args.prefix(3) == ["device", "info", "lockState"])
            return ["passcodeRequired": self.locked]
        }, physicalCallLimit: callLimit, heartbeat: false)
        server.startXCTest = { [unowned self] device, manager, target, runners in
            let key = EncryptedRunnerFrame.makeKey(), id = UUID()
            let runner = try FakeRunnerTransport(key: key, session: id, elements: [])
            runner.picture = appPicture
            launches.append(runner)
            return try PhysicalXCTestSession(device: device, sessionID: id, key: key, target: target,
                transport: runner, accessCheck: {
                    try PhysicalXCTestSession.checkForegroundAccess(device.identifier, manager: manager)
                }, runners: runners, allowance: manager.allowance, keepAliveInterval: interval)
        }
        connections.append(server)
        return server
    }
}

struct PhysicalApprovalTests {
    private typealias Fixture = PhysicalFixture

    @discardableResult
    private func call(_ server: GestureMCPServer, _ action: String, _ fields: [String: Any] = [:],
                      refused: Bool = false) -> [String: Any] {
        let reply = connectionCall(server, fields.merging(["action": action]) { $1 }, tool: "physical")
        #expect(reply["isError"] as? Bool == refused, "\(action): \(reply)")
        return reply["structuredContent"] as? [String: Any] ?? [:]
    }

    private let select: [String: Any] = ["device": padID.uuidString]
    private let start: [String: Any] = ["bundle_id": "org.example.one"]
    private let other: [String: Any] = ["bundle_id": "org.example.two"]

    @Test func releaseReconnectAndRetargetDoNotLaunchAgain() throws {
        let fixture = Fixture()
        let a = fixture.connect()
        call(a, "allow", select)
        let initial = call(a, "xctest_start", start)
        #expect(initial["reused"] as? Bool == false)
        #expect(call(a, "xctest_start", start)["state"] as? String == "starting")
        call(a, "xctest_start", other, refused: true)
        call(a, "xctest_status")
        call(a, "release")
        call(a, "xctest_status", refused: true)
        let b = fixture.connect()
        let rows = try #require(call(b, "list")["devices"] as? [[String: Any]])
        #expect(rows.filter { $0["approved"] as? Bool == true }.map { $0["identifier"] as? String } == [padID.uuidString])
        call(b, "xctest_start", start, refused: true)
        call(b, "allow", select)
        call(b, "xctest_status", refused: true)
        let reused = call(b, "xctest_start", start)
        #expect(reused["session"] as? String == initial["session"] as? String)
        #expect(reused["reused"] as? Bool == true)
        b.finishForExit()
        call(a, "allow", select)
        call(a, "xctest_start", start)
        let c = fixture.connect(list: .simulator)
        let legacyRows = try #require(call(c, "list")["devices"] as? [[String: Any]])
        #expect(legacyRows.filter { $0["approved"] as? Bool == true }.count == 1)
        call(c, "allow", select)
        fixture.locked = true
        call(c, "xctest_start", other, refused: true)
        fixture.locked = false
        call(c, "xctest_start", ["bundle_id": "com.apple.Preferences"], refused: true)
        call(a, "xctest_ping")
        #expect(call(c, "xctest_start", other)["state"] as? String == "ready")
        call(a, "xctest_tap", ["label": "Next"], refused: true)
        call(a, "xctest_describe", refused: true)
        call(c, "xctest_tap", ["label": "Next"])
        try #require(fixture.launches.count == 1)
        let runner = fixture.launches[0]
        #expect(runner.requests.map(\.action) == ["activate", "activate", "ping", "retarget", "tap"])
        #expect(runner.requests[3].target == "org.example.two")
        call(c, "allow", ["device": phoneID.uuidString])
        #expect(!runner.closed)
        call(c, "allow", select)
        #expect(call(c, "xctest_stop")["stopped"] as? Bool == true)
        #expect(runner.closed && runner.requests.last?.action == "stop")
        #expect(c.physicalAllowance.isAllowed(padID))
        #expect(call(c, "xctest_stop")["stopped"] as? Bool == false)
    }

    @Test func revokeAfterReleaseInvalidatesOtherConnectionsAndOldGrants() throws {
        let fixture = Fixture()
        let a = fixture.connect(), b = fixture.connect()
        call(a, "allow", select)
        call(b, "allow", select)
        call(b, "xctest_start", start)
        call(b, "xctest_status")
        call(a, "release")
        let revoked = call(a, "release", ["device": padID.uuidString, "revoke": true])
        #expect(revoked["revoked"] as? Bool == true)
        #expect(fixture.launches.first?.closed == true)
        #expect(!b.physicalAllowance.isAllowed(padID))
        call(a, "allow", select, refused: true)
        call(a, "allow", select.merging(["undo_revoke": true]) { $1 })
        call(b, "xctest_ping", refused: true)
        #expect(b.physicalAllowance.allowedDevice == nil)
        #expect(call(a, "xctest_start", start)["reused"] as? Bool == false)
        fixture.host.shutdown(until: .now() + 2)
        #expect(fixture.launches.last?.closed == true)
        #expect(!fixture.host.needsDrain)
        call(a, "allow", select, refused: true)
    }

    private func approved(_ server: GestureMCPServer) throws -> [String] {
        let rows = try #require(call(server, "list")["devices"] as? [[String: Any]])
        #expect(rows.allSatisfy { $0["approved"] is Bool && $0["daily_allowed"] == nil })
        return rows.filter { $0["approved"] as? Bool == true }.compactMap { $0["identifier"] as? String }
    }

    @Test func restartKeepsTheApprovalButNoSelectionOrRunner() throws {
        try withApprovals { (file: URL) throws in
            do {
                let first = Fixture(approvals: file)
                let a = first.connect()
                #expect(try approved(a) == [])
                call(a, "allow", select)
                call(a, "xctest_start", start)
                a.finishForExit()
                #expect(first.host.needsDrain)
                first.host.shutdown(until: .now() + 2)
                #expect(!first.host.needsDrain)
                #expect(first.launches.first?.closed == true)
            }
            let second = Fixture(approvals: file)
            let b = second.connect()
            #expect(try approved(b) == [padID.uuidString])
            #expect(!second.host.needsDrain)
            // The approval alone selects nothing.
            call(b, "screenshot", refused: true)
            call(b, "xctest_start", start, refused: true)
            call(b, "allow", select)
            #expect(call(b, "xctest_start", start)["reused"] as? Bool == false)
            #expect(second.launches.count == 1)
        }
    }

    @Test func revokeAlsoForgetsAnApprovalOfAnEarlierRun() throws {
        try withApprovals { (file: URL) throws in
            let first = Fixture(approvals: file)
            call(first.connect(), "allow", select)
            let second = Fixture(approvals: file)
            let b = second.connect()
            #expect(call(b, "release", revoke)["revoked"] as? Bool == true)
            #expect(call(b, "release", revoke)["revoked"] as? Bool == false)
            #expect(try approved(b) == [])
            let third = Fixture(approvals: file)
            #expect(try approved(third.connect()) == [])
        }
    }

    @Test func revokeReportsAnApprovalThatWouldReturn() throws {
        try withApprovals { (file: URL) throws in
            let fixture = Fixture(approvals: file)
            let a = fixture.connect()
            call(a, "allow", select)
            call(a, "xctest_start", start)
            let folder = file.deletingLastPathComponent().path
            try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder)
            call(a, "release", revoke, refused: true)
            // The access of this run ends all the same.
            #expect(fixture.launches.first?.closed == true)
            #expect(!a.physicalAllowance.isAllowed(padID))
            #expect(try approved(a) == [])
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder)
            call(a, "release", revoke)
            let later = Fixture(approvals: file)
            #expect(try approved(later.connect()) == [])
        }
    }

    @Test func approvalDoesNotPassToOtherHardwareOrSurviveADamagedFile() throws {
        try withApprovals { (file: URL) throws in
            func write(_ udid: String?) throws {
                let row = ["identifier": padID.uuidString, "hardwareUDID": udid].compactMapValues { $0 }
                try JSONSerialization.data(withJSONObject: [row]).write(to: file)
            }
            func isApproved() -> Bool { Fixture(approvals: file).host.decided()(pad).isApproved }
            try write(pad.hardwareUDID)
            #expect(isApproved())
            try write("00000000-OTHER")
            #expect(!isApproved())
            try Data("[{".utf8).write(to: file)
            #expect(!isApproved())
        }
    }

    private func code(_ server: GestureMCPServer, _ action: String, _ fields: [String: Any]) -> String? {
        (call(server, action, fields, refused: true)["error"] as? [String: Any])?["code"] as? String
    }

    private func row(_ server: GestureMCPServer) throws -> [String: Any] {
        let rows = try #require(call(server, "list")["devices"] as? [[String: Any]])
        return try #require(rows.first { $0["identifier"] as? String == padID.uuidString })
    }

    private let undo: [String: Any] = ["device": padID.uuidString, "undo_revoke": true]
    private let revoke: [String: Any] = ["device": padID.uuidString, "revoke": true]

    /// An agent that comes back calls `allow` again. That must not bring back what the person took away.
    @Test func onlyUndoRevokeBringsARevokedDeviceBack() throws {
        try withApprovals { (file: URL) throws in
            let first = Fixture(approvals: file)
            let agent = first.connect(), returning = first.connect()
            // Nobody approved it, so there is nothing to remember.
            #expect(call(agent, "release", revoke)["revoked"] as? Bool == false)
            call(returning, "allow", select)
            call(returning, "xctest_start", start)
            #expect(call(agent, "release", revoke)["revoked"] as? Bool == true)

            func everyoneIsRefused(_ host: Fixture, _ line: Comment) throws {
                let agent = host.connect(), old = host.connect(list: .simulator)
                #expect(code(agent, "allow", select) == "approval_revoked", line)
                #expect(code(agent, "allow", ["device": padID.uuidString, "approved_only": true]) == "approval_revoked", line)
                // The list of `--areas simulator` has no code. It says the same in its text. The one of `--legacy-tools` has no `physical`.
                let reply = connectionCall(old, ["action": "allow", "device": padID.uuidString], tool: "physical")
                let text = (reply["content"] as? [[String: Any]])?.first?["text"] as? String
                #expect(reply["isError"] as? Bool == true && reply["structuredContent"] == nil, line)
                #expect(text?.contains("was revoked") == true, line)
                #expect(host.host.decided()(padDevice(hardware: host.hardware)).isRevoked && host.launches.count <= 1, line)
                for server in [agent, old] {
                    let row = try row(server)
                    #expect(row["revoked"] as? Bool == true && row["approved"] as? Bool != true, line)
                }
            }
            // The connection that had the device says why it lost it, and cannot start again.
            #expect(code(returning, "xctest_start", start) == "approval_revoked")
            #expect(code(returning, "screenshot", [:]) == "approval_revoked")
            try everyoneIsRefused(first, "same run")
            let second = Fixture(approvals: file)
            try everyoneIsRefused(second, "after a restart")

            let person = second.connect()
            #expect(code(person, "allow", undo.merging(["approved_only": true]) { $1 }) == "invalid_arguments")
            #expect(call(person, "allow", undo)["approval_saved"] as? Bool == true)
            for host in [second, Fixture(approvals: file)] {
                let server = host.connect()
                let row = try row(server)
                #expect(row["approved"] as? Bool == true && row["revoked"] == nil)
                call(server, "allow", ["device": padID.uuidString, "approved_only": true])
                #expect(call(server, "xctest_start", start)["reused"] as? Bool == false)
            }
        }
    }

    private func padDevice(hardware: String?) -> PhysicalDeviceInfo {
        PhysicalDeviceInfo(identifier: padID, name: "", platform: .iPad, hardwareUDID: hardware)
    }

    @Test func aRevokeIsForTheHardwareThatTheUserSaw() throws {
        try withApprovals { (file: URL) throws in
            let fixture = Fixture(approvals: file)
            let agent = fixture.connect(), real = fixture.hardware
            call(agent, "allow", select)
            call(agent, "release", revoke)
            // Another device under the same UUID was never approved, so it behaves like any new one.
            fixture.hardware = "00008000-OTHER"
            #expect(try row(agent)["revoked"] == nil)
            call(agent, "allow", select)
            fixture.hardware = real
            #expect(code(fixture.connect(), "allow", select) == "approval_revoked")
        }
    }

    /// The person revoked one device and chose another one that has the same UUID. The first one comes back while a connection
    /// has the second one.
    @Test func anOpenSelectionDoesNotPassToOtherHardware() throws {
        let fixture = Fixture(), agent = fixture.connect(), revoked = fixture.hardware
        fixture.picture = Data([0x89, 0x50, 0x4E, 0x47])
        call(agent, "allow", select)
        call(agent, "release", revoke)
        fixture.hardware = "00008000-OTHER"
        call(agent, "allow", select)
        #expect(call(agent, "list")["allowed"] as? String == padID.uuidString)
        call(agent, "screenshot")

        fixture.hardware = revoked
        let listing = call(agent, "list")
        #expect(listing["allowed"] is NSNull, "\(listing)")
        #expect(try row(agent)["revoked"] as? Bool == true)
        #expect(code(agent, "screenshot", [:]) == "not_allowed")
        // An iPad takes no raw input. The refusal must come before that rule, because it is the same check for every device.
        #expect(code(agent, "tap", ["x": 1, "y": 1]) == "not_allowed")
        let timeline: [String: Any] = ["version": 1, "events": [["offsetMs": 0, "location": ["latitude": 37.5, "longitude": 127]]]]
        #expect(code(agent, "sensor_replay", ["bundle_id": "org.example", "timeline": timeline]) == "not_allowed")
        let selection = agent.physicalAllowance
        #expect(throws: PhysicalDeviceError.notAllowed(padID)) { try selection.requireAllowed(padDevice(hardware: revoked)) }
        #expect(throws: PhysicalDeviceError.notAllowed(padID)) { try selection.requireAllowed(padDevice(hardware: nil)) }

        // The selection is still the one of the second device.
        fixture.hardware = "00008000-OTHER"
        #expect(call(agent, "list")["allowed"] as? String == padID.uuidString)
        call(agent, "screenshot")
    }

    /// `devicectl` can leave the hardware out. Then nobody knows which of two revoked devices the person means.
    @Test func undoNeedsTheHardwareToChooseBetweenTwoRevokes() throws {
        let fixture = Fixture(), agent = fixture.connect(), both = ["00008000-000B", "00008000-OTHER"]
        func revokeEach(_ hardware: [String]) {
            for name in hardware {
                fixture.hardware = name
                call(agent, "allow", undo)
                call(agent, "release", revoke)
            }
        }
        revokeEach(both)
        fixture.hardware = nil
        let error = try #require(call(agent, "allow", undo, refused: true)["error"] as? [String: Any])
        #expect(error["code"] as? String == "unavailable")
        #expect((error["message"] as? String)?.contains("two devices with this UUID were revoked") == true, "\(error)")
        for name in both { #expect(fixture.host.decided()(padDevice(hardware: name)) == (false, true)) }

        // With the hardware the undo is for that one only.
        fixture.hardware = both[1]
        call(agent, "allow", undo)
        #expect(fixture.host.decided()(padDevice(hardware: both[1])) == (true, false))
        #expect(fixture.host.decided()(padDevice(hardware: both[0])) == (false, true))
    }

    /// The states that answer before or instead of `approval_revoked`, as docs/INTEGRATION.md lists them.
    @Test func otherErrorsComeBeforeTheRevoke() throws {
        let fixture = Fixture(), agent = fixture.connect(), first = fixture.connect()
        call(first, "allow", select)
        call(agent, "release", revoke)
        #expect(code(first, "screenshot", [:]) == "approval_revoked")
        // Somebody approved another device with the same UUID.
        fixture.hardware = "00008000-OTHER"
        call(agent, "allow", select)
        #expect(code(first, "screenshot", [:]) == "not_allowed")

        let away = UUID(), unpaired: [String: Any] = ["device": watchID.uuidString]
        for (id, answer) in [(away, "no_such_device"), (watchID, "unavailable")] {
            let row = ["identifier": id.uuidString, "hardwareUDID": "00008000-000C"]
            try withApprovals { (file: URL) throws in
                try JSONSerialization.data(withJSONObject: ["approved": [], "revoked": [row]]).write(to: file)
                let fixture = Fixture(approvals: file)
                #expect(code(fixture.connect(), "allow", id == away ? ["device": id.uuidString] : unpaired) == answer)
            }
        }
    }

    /// `list` gives both flags from one moment, so a revoke between them cannot make a device neither or both.
    @Test func bothAnswersAreFromOneMoment() throws {
        let fixture = Fixture(), agent = fixture.connect(), device = padDevice(hardware: fixture.hardware)
        call(agent, "allow", select)
        let before = fixture.host.decided()
        call(agent, "release", revoke)
        #expect(before(device) == (true, false))
        #expect(fixture.host.decided()(device) == (false, true))
    }

    /// The forms of the file: the list of the first builds and the present one.
    @Test func olderFilesHaveNoRevokedDevices() throws {
        try withApprovals { (file: URL) throws in
            let row = ["identifier": padID.uuidString, "hardwareUDID": "00008000-000B"]
            for (content, isApproved, isRevoked) in [([row], true, false), (["approved": [row], "revoked": []], true, false),
                                                     (["approved": [], "revoked": [row]], false, true), ([Any](), false, false)] as [(Any, Bool, Bool)] {
                try JSONSerialization.data(withJSONObject: content).write(to: file)
                let fixture = Fixture(approvals: file), server = fixture.connect()
                let listed = try self.row(server)
                #expect(listed["approved"] as? Bool == isApproved && (listed["revoked"] as? Bool == true) == isRevoked, "\(content)")
                if isRevoked { #expect(code(server, "allow", select) == "approval_revoked") } else { call(server, "allow", select) }
            }
            // What is written has both lists.
            try JSONSerialization.data(withJSONObject: [row]).write(to: file)
            let fixture = Fixture(approvals: file)
            call(fixture.connect(), "release", revoke)
            let saved = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: [[String: String]]])
            #expect(saved == ["approved": [], "revoked": [row]])
        }
    }

    /// JSON that is not what the app writes. Reading it as "nothing was revoked" would lose a revoke.
    private static let padRow = #"{"identifier":"\#(padID.uuidString)","hardwareUDID":"00008000-000B"}"#
    private static let damaged = [
        #"{"approved":[{"#, "null", "{}", #"{"aproved":[],"revokd":[\#(padRow)]}"#, #"{"approved":[\#(padRow)],"revokd":[]}"#,
        #"{"approved":[],"revoked":null}"#, #"{"approved":null,"revoked":[]}"#, #"{"approved":[\#(padRow)],"revoked":[\#(padRow)]}"#,
        // Without the hardware it can be the same device.
        #"{"approved":[{"identifier":"\#(padID.uuidString)"}],"revoked":[\#(padRow)]}"#
    ]

    /// Nobody knows what an unreadable file says. An empty answer or a new file would lose every revoke.
    @Test(arguments: ["no permission"] + damaged) func anUnreadableFileIsNotAnEmptyOne(_ reason: String) throws {
        try withApprovals { (file: URL) throws in
            let earlier = Fixture(approvals: file)
            call(earlier.connect(), "allow", select)
            let good = try Data(contentsOf: file), bad = reason == "no permission" ? good : Data(reason.utf8)
            try bad.write(to: file)
            if reason == "no permission" { try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path) }
            let fixture = Fixture(approvals: file)
            let agent = fixture.connect()
            for (action, fields) in [("allow", select), ("allow", undo), ("release", revoke)] as [(String, [String: Any])] {
                let error = try #require(call(agent, action, fields, refused: true)["error"] as? [String: Any])
                #expect(error["code"] as? String == "unavailable", "\(error)")
                #expect((error["message"] as? String)?.contains(file.lastPathComponent) == true)
            }
            let listing = call(agent, "list")
            #expect((listing["approvals_problem"] as? String)?.contains("cannot read") == true)
            #expect(try row(agent)["approved"] == nil && row(agent)["revoked"] == nil)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            #expect(try Data(contentsOf: file) == bad, "The file was replaced")

            // The same run goes on as soon as the file is readable.
            try good.write(to: file)
            #expect(try row(agent)["approved"] as? Bool == true)
            #expect(call(agent, "list")["approvals_problem"] == nil)
            #expect(call(agent, "release", revoke)["revoked"] as? Bool == true)
        }
    }

    /// One file has all devices. A write that failed for one is not a problem of the others.
    @Test func aFailedWriteIsReportedForItsDeviceOnly() throws {
        try withApprovals { (file: URL) throws in
            let fixture = Fixture(approvals: file)
            let agent = fixture.connect(), other = fixture.connect()
            call(agent, "allow", select)
            let folder = file.deletingLastPathComponent().path
            try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder)
            let phone: [String: Any] = ["device": phoneID.uuidString]
            #expect(call(other, "allow", phone)["warning"] != nil)
            for fields in [select, ["device": padID.uuidString, "approved_only": true]] as [[String: Any]] {
                let saved = call(agent, "allow", fields)
                #expect(saved["approval_saved"] as? Bool == true && saved["warning"] == nil, "\(saved)")
            }
            // The one that is not saved says so every time, with the reason.
            let reused = call(agent, "allow", phone.merging(["approved_only": true]) { $1 })
            #expect(reused["approval_saved"] as? Bool == false, "\(reused)")
            #expect((reused["warning"] as? String)?.contains("could not be saved") == true, "\(reused)")

            // It is still in memory, so the next write of any device saves it too, as the warning says.
            #expect((reused["warning"] as? String)?.contains("The next allow or revoke that can write the file saves it too") == true)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder)
            call(agent, "allow", select)
            let next = Fixture(approvals: file)
            #expect(try approved(next.connect()).sorted() == [phoneID.uuidString, padID.uuidString].sorted())
        }
    }

    /// Without GestureHub.app there is no file, so there is nothing to warn about.
    @Test func aPrivateApprovalIsNotSavedAndHasNoWarning() {
        let fixture = Fixture()
        let answer = call(fixture.connect(isShared: false), "allow", select)
        #expect(answer["approval_saved"] as? Bool == false && answer["warning"] == nil, "\(answer)")
    }

    /// Somebody restores or edits the file while the app runs. The app does not know what is in it, so it leaves it alone.
    @Test(arguments: ["replaced", "removed"]) func aFileOfSomebodyElseIsNotReplaced(_ change: String) throws {
        try withApprovals { (file: URL) throws in
            let fixture = Fixture(approvals: file), agent = fixture.connect()
            call(agent, "allow", select)
            let foreign = Data(#"{"approved":[],"revoked":[\#(Self.padRow)]}"#.utf8)
            if change == "removed" { try FileManager.default.removeItem(at: file) } else { try foreign.write(to: file) }
            let answer = call(agent, "allow", ["device": phoneID.uuidString])
            #expect(answer["approval_saved"] as? Bool == false, "\(answer)")
            #expect((answer["warning"] as? String)?.contains("Another program changed the file") == true, "\(answer)")
            call(agent, "release", revoke, refused: true)
            #expect((try? Data(contentsOf: file)) == (change == "removed" ? nil : foreign))
            // The next run reads it.
            let next = Fixture(approvals: file)
            #expect(next.host.decided()(padDevice(hardware: "00008000-000B")) == (false, change != "removed"))
        }
    }

    @Test func detachedRunnerDetectsTransportLoss() throws {
        let fixture = Fixture()
        fixture.interval = 0.1
        let a = fixture.connect()
        call(a, "allow", select)
        call(a, "xctest_start", start)
        let runner = try #require(fixture.launches.first)
        let closed = DispatchSemaphore(value: 0)
        runner.onClose = { closed.signal() }
        runner.beforeReply = { _ in throw PhysicalXCTestError.transport("unplugged") }
        call(a, "xctest_status")
        a.finishForExit()
        try #require(closed.wait(timeout: .now() + 30) == .success)
        #expect(runner.requests.map(\.action) == ["ping"])
        let b = fixture.connect()
        call(b, "allow", select)
        #expect(call(b, "xctest_start", start)["reused"] as? Bool == false)
        #expect(fixture.launches.count == 2)
    }
}

@Test func usbEOFStopsAnIdleRunnerBeforeTheNextPing() throws {
    var pair = [Int32](repeating: -1, count: 2)
    try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0)
    let transport = USBMuxLoopbackTransport(connected: PhysicalSocket(fd: pair[0]))
    let peer = PhysicalSocket(fd: pair[1])
    let id = UUID(), key = EncryptedRunnerFrame.makeKey()
    var codec = try EncryptedRunnerFrame(key: key, session: id, sending: .serverToClient)
    let timer = DispatchSource.makeTimerSource()
    let ended = DispatchSemaphore(value: 0)
    timer.setCancelHandler { ended.signal() }
    let session = try PhysicalXCTestSession(device: phone, sessionID: id, key: key, target: "org.example",
                                             transport: transport, accessCheck: {}, keepAlive: timer)
    try peer.write(codec.seal(JSONEncoder().encode(RunnerReply(state: "ready"))), deadline: PhysicalClock.now + 2)
    #expect(try session.status() == .ready)
    peer.close()
    try #require(ended.wait(timeout: .now() + 3) == .success)
    #expect(session.state == .stopped)
    #expect { try session.status() } throws: { $0.localizedDescription.contains("USB runner disconnected") }
}

@Test func unreachableForegroundProbeEndsRunnerWithoutSendingInput() throws {
    let id = UUID(), key = EncryptedRunnerFrame.makeKey()
    let runner = try FakeRunnerTransport(key: key, session: id, elements: [])
    let session = try PhysicalXCTestSession(device: pad, sessionID: id, key: key, target: "org.example",
                                             transport: runner, accessCheck: { throw PhysicalDeviceError.unreachable("offline") })
    #expect(try session.status() == .ready)
    #expect(throws: PhysicalDeviceError.unreachable("offline")) { try session.tap(.label("Next")) }
    #expect(session.state == .stopped && runner.closed && runner.requests.isEmpty)
}
