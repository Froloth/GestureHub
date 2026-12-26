import CryptoKit
import Foundation
@testable import GestureAutomationServer
import GestureCore
import HubCatalog
@testable import PhysicalDeviceKit
import SimBridge
@testable import SimulatorCoordination
@testable import SimulatorTurbo
import Testing

/// The old dispatcher constructs the live service itself here. Compare the effects at the engine boundary separately.
@Suite(.watchdog) struct DeviceOldEngineTests {
    private final class Model: GHSimDeviceInfo {
        override var udid: String { "SIM-A" }
        override var name: String { "Sample" }
        override var deviceTypeName: String { "iPhone Sample" }
        override var productFamily: String { "iPhone" }
        override var runtimeName: String { "iOS 27.0" }
        override var modelIdentifier: String { "Sample" }
        override var deviceTypeIdentifier: String { "phone" }
        override var runtimeIdentifier: String { "sample" }
        override var isBooted: Bool { false }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["GESTUREHUB_3C_FIXTURE"] != nil, "Run scripts/checks/3c-calls.sh with disposable state"))
    func filteredLeaseAndRestart() throws {
        try #require(DeviceFixture.ready)
        let store = connectionStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        try #require(ProcessInfo.processInfo.environment["GESTUREHUB_3C_FIXTURE"] == EngineEnvironment.shared.stateDirectory.path)
        let query = DeviceQuery(name: "sample", runtime: "27", family: "iPhone")
        let effects = OldCallSession(udid: "SIM-A", family: "iPhone", screens: 1, folder: store.directory)
        let lease = try DevicePool.acquire(listDevices: { [Model()] }, bootDevice: { id in
            try DevicePool.boot(udid: id, cancel: nil) { effects.record($0.joined(separator: " ")) }
        }, store: store, query: query, template: .init(udid: "", owner: "record"),
           options: .init(boot: true, create: false, budgetCheck: { _, _ in effects.record("budget") }))
        #expect(lease.udid == "SIM-A")
        #expect(store.lease(for: "SIM-A")?.token == lease.token)
        var tools = DeviceTools()
        tools.wake = { effects.record("wake " + $0) }
        tools.run = { _, words in effects.record(words.joined(separator: " ")); return "" }
        try SimulatorLifecycle.restart(udid: lease.udid, tools: tools)
        #expect(effects.effects == ["budget", "simctl boot SIM-A", "simctl bootstatus SIM-A",
                                   "wake SIM-A", "simctl shutdown SIM-A", "simctl boot SIM-A", "simctl bootstatus SIM-A"])
    }

    @Test func stageTimeline() throws {
        let store = connectionStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
        let path = store.directory.appendingPathComponent("sample.json")
        let json = #"{"version":1,"events":[{"offsetMs":0,"motion":{"steps":3}}]}"#
        let object = try JSONSerialization.jsonObject(with: Data(json.utf8))
        try Data(json.utf8).write(to: path)
        let forms: [[String: Any]] = [["path": path.path], ["timeline": path.path], ["timeline": object], ["timeline": json]]
        for form in forms {
            let input = form.merging(["action": "sensor_replay", "bundle_id": "org.example"]) { $1 }
            let checked = try ServedList(GestureMCPServer.catalog, on: .simulator).check("physical", input)
            let bytes = try checked.arguments.document("timeline").data
            let old = try GestureMCPServer.timeline(form)
            #expect(try OldCallRun.json(JSONSerialization.jsonObject(with: bytes)) == OldCallRun.json(JSONSerialization.jsonObject(with: old)))
            let log = OldCallSession(udid: "phone", family: "iPhone", screens: 1, folder: store.directory)
            let stager = try SensorReplayStager(store: store, backend: .init(appDataContainer: { _, _ in throw CancellationError() },
                devicectl: { args in
                    let fromDevice = args[2] == "from"
                    let file = URL(fileURLWithPath: args[fromDevice ? 14 : 12])
                    let remote = args[fromDevice ? 12 : 14]
                    log.record((Array(args.prefix(11)) + [remote]).joined(separator: " "))
                    if fromDevice { try bytes.write(to: file) }
                    else {
                        let sent = try Data(contentsOf: file)
                        #expect(sent == (remote.hasSuffix(".ready") ? Data() : bytes))
                    }
                }))
            let id = UUID()
            let receipt = try stager.stageDevice(identifier: "phone", bundleID: "org.example", timeline: bytes,
                                                 requester: .init(owner: "test", pid: getpid()), id: id)
            let name = "Documents/GestureHubReplay-\(id.uuidString).json"
            #expect(receipt.path == name && receipt.bytes == bytes.count)
            let target = " --timeout 30 --device phone --domain-type appDataContainer --domain-identifier org.example"
            #expect(log.effects == ["device copy to" + target + " " + name, "device copy from" + target + " " + name,
                                    "device copy to" + target + " " + name + ".ready"])
        }
    }

    private final class Runner: PhysicalXCTestTransport {
        let kind = PhysicalXCTestTransportKind.containerFiles
        var codec: EncryptedRunnerFrame
        var answer: Data
        var requests = [RunnerRequest]()
        init(key: SymmetricKey, session: UUID) throws {
            codec = try EncryptedRunnerFrame(key: key, session: session, sending: .serverToClient)
            answer = try codec.seal(JSONEncoder().encode(RunnerReply(state: "ready")))
        }
        func connectIfReady() throws -> Bool { true }
        func send(_ frame: Data, sequence: UInt64, deadline: Double) throws {
            requests.append(try JSONDecoder().decode(RunnerRequest.self, from: codec.open(frame)))
            answer = try codec.seal(JSONEncoder().encode(RunnerReply(state: "pong", found: true, elements: [], truncated: false)))
        }
        func receive(sequence: UInt64, deadline: Double) throws -> Data? { answer }
        func close() {}
    }

    @Test("device-F04 error") func runnerCommands() throws {
        let key = EncryptedRunnerFrame.makeKey(), id = UUID()
        let runner = try Runner(key: key, session: id)
        let phone = PhysicalDeviceInfo(identifier: UUID(), name: "Phone", platform: .iPhone)
        let session = try PhysicalXCTestSession(device: phone, sessionID: id, key: key, target: "org.example",
                                                transport: runner, accessCheck: {})
        #expect(throws: PhysicalXCTestError.self) { try session.ping() }
        #expect(runner.requests.isEmpty)
        #expect(try session.status() == .ready)
        #expect(try session.ping() == "pong")
        try session.activate()
        #expect(try session.describe().elements.isEmpty)
        var expected = ["ping", "activate", "describe"].map { RunnerRequest(action: $0) }
        for selector in [PhysicalXCTestSelector.identifier("field"), .label("Name")] {
            let target = selector == .identifier("field") ? "field" : nil
            let label = target == nil ? "Name" : nil
            #expect(try session.wait(for: selector, seconds: 2))
            try session.tap(selector)
            try session.type("sample", into: selector)
            expected += [RunnerRequest(action: "wait", target: target, label: label, seconds: 2),
                         RunnerRequest(action: "tap", target: target, label: label),
                         RunnerRequest(action: "type", target: target, label: label, text: "sample")]
        }
        #expect(session.stop())
        #expect(runner.requests == expected + [RunnerRequest(action: "stop")])
    }
}

// Reference reader for the old timeline recordings.
extension GestureMCPServer {
    /// Timeline bytes from `timeline` (inline JSON string or object) or `path`.
    static func timeline(_ args: [String: Any]) throws -> Data {
        if let object = args["timeline"] as? [String: Any] { return encode(object) }
        if let text = optionalString(args, "timeline") {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("{") || trimmed.hasPrefix("[") { return Data(trimmed.utf8) }
            return try readBoundedTimelineFile(at: text)
        }
        return try readBoundedTimelineFile(at: try string(args, "path"))
    }

    private static func readBoundedTimelineFile(at path: String) throws -> Data {
        var st = stat()
        guard stat(path, &st) == 0 else {
            throw GestureHubError("Cannot read timeline file at \(path): \(String(cString: strerror(errno)))")
        }
        guard (st.st_mode & S_IFMT) == S_IFREG else {
            throw GestureHubError("Timeline path is not a regular file: \(path)")
        }
        guard st.st_size >= 0 && st.st_size <= Int64(SensorReplayTimeline.byteLimit) else {
            throw SensorReplayStagingError.tooLarge(bytes: Int(min(st.st_size, Int64(Int.max))))
        }
        return try Data(contentsOf: URL(fileURLWithPath: path))
    }

}
