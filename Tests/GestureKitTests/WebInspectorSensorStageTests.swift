import Testing
import Foundation
import Darwin
@testable import GestureCore
@testable import SimulatorCoordination
@testable import WebInspectorKit
@testable import GestureKit

// MARK: - WebInspectorRedactor

@Test func sensitiveHeadersAreHidden() {
    typealias R = WebInspectorRedactor
    #expect(R.redactHeader(name: "Authorization", value: "Bearer abc.def") == "<14 characters hidden>")
    #expect(R.redactHeader(name: "proxy-authorization", value: "Basic xyz") == "<9 characters hidden>")
    #expect(R.redactHeader(name: "Set-Cookie", value: "sid=1; HttpOnly") == "<15 characters hidden>")
    #expect(R.redactHeader(name: "X-Custom-Token", value: "t0k3n") == "<5 characters hidden>")
    #expect(R.redactHeader(name: "x-api-secret", value: "s") == "<1 characters hidden>")
    #expect(R.redactHeader(name: "X-Session-Id", value: "abcd") == "<4 characters hidden>")
    #expect(R.redactHeader(name: "x-device-credential", value: "cc") == "<2 characters hidden>")
    #expect(R.redactHeader(name: "X-Login-Ticket", value: "tt") == "<2 characters hidden>")
    #expect(R.redactHeader(name: "Content-Type", value: "application/json") == "application/json")
    #expect(R.redactHeader(name: "Accept", value: "*/*") == "*/*")
    #expect(R.isSensitiveHeader("X-AUTH-USER"))
    #expect(!R.isSensitiveHeader("user-agent"))
}

@Test func cookieHeaderKeepsOnlyNames() {
    let out = WebInspectorRedactor.redactHeader(name: "Cookie", value: "sid=secret-value; theme=dark;  pref=1")
    #expect(out == "<cookies: sid, theme, pref>")
    #expect(!out.contains("secret-value"))
}

@Test func urlQueryAndFragmentSecretsAreHidden() {
    typealias R = WebInspectorRedactor
    let url = "https://example.com/cb?access_token=AAA&state=ok&refresh_token=BBB&id_token=CCC&code=DDD&api_key=EEE&key=FFF&page=2"
    let out = R.redactURL(url)
    for secret in ["AAA", "BBB", "CCC", "DDD", "EEE", "FFF"] { #expect(!out.contains(secret)) }
    #expect(out.contains("state=ok"))
    #expect(out.contains("page=2"))
    #expect(out.contains("access_token=<hidden>"))
    #expect(R.redactURL("https://example.com/#access_token=ZZZ&token_type=bearer") == "https://example.com/#access_token=<hidden>&token_type=bearer")
    #expect(R.redactURL("https://example.com/?TOKEN=x1&ticket=x2&secret=x3") == "https://example.com/?TOKEN=<hidden>&ticket=<hidden>&secret=<hidden>")
    // Parameter names that only contain a sensitive word are kept.
    #expect(R.redactURL("https://example.com/?monkey=1&keyboard=2") == "https://example.com/?monkey=1&keyboard=2")
    #expect(R.redactURL("https://user:pa55@example.com/x") == "https://user:<hidden>@example.com/x")
}

@Test func locationAndRefererHeadersAreRedactedAsURLs() {
    typealias R = WebInspectorRedactor
    #expect(R.redactHeader(name: "Location", value: "https://example.com/next?code=abc&state=s1") == "https://example.com/next?code=<hidden>&state=s1")
    #expect(R.redactHeader(name: "Referer", value: "https://example.com/login?token=t&lang=ko") == "https://example.com/login?token=<hidden>&lang=ko")
    let headers = R.redactHeaders(["location": "/a?access_token=q", "Authorization": "x", "Accept": "*/*"])
    #expect(headers["location"] == "/a?access_token=<hidden>")
    #expect(headers["Authorization"] == "<1 characters hidden>")
    #expect(headers["Accept"] == "*/*")
}

@Test func bodiesHideSecretJSONValues() {
    let body = #"{"access_token":"abc","nested":{"clientSecret":"s\"q"},"name":"kim","redirect":"/x?code=123"}"#
    let out = WebInspectorRedactor.redactBody(body)
    #expect(!out.contains("abc"))
    #expect(!out.contains(#"s\"q"#))
    #expect(!out.contains("123"))
    #expect(out.contains(#""name":"kim""#))
    #expect(WebInspectorRedactor.redactBody("token=abc&user=me") == "token=<hidden>&user=me")
}

// MARK: - WIR framing

@Test func wirFrameRoundTrips() throws {
    let arg: [String: Any] = ["WIRConnectionIdentifierKey": "c1", "WIRPageIdentifierKey": 7, "WIRSocketDataKey": Data([1, 2, 3])]
    let frame = try WebInspectorRedactor.encodeWIRMessage(selector: "_rpc_forwardSocketData:", argument: arg)
    let length = frame.prefix(4).reduce(0) { $0 << 8 | Int($1) }
    #expect(length == frame.count - 4)
    // Binary plist magic.
    #expect(frame.dropFirst(4).prefix(6) == Data("bplist".utf8))

    let decoded = try #require(try WebInspectorRedactor.decodeWIRFrame(frame))
    #expect(decoded.selector == "_rpc_forwardSocketData:")
    #expect(decoded.consumed == frame.count)
    #expect(decoded.argument["WIRConnectionIdentifierKey"] as? String == "c1")
    #expect(decoded.argument["WIRPageIdentifierKey"] as? Int == 7)
    #expect(decoded.argument["WIRSocketDataKey"] as? Data == Data([1, 2, 3]))
}

@Test func wirFrameDecodesStreamsAndRejectsBadInput() throws {
    let a = try WebInspectorRedactor.encodeWIRMessage(selector: "_rpc_reportIdentifier:", argument: ["WIRConnectionIdentifierKey": "x"])
    let b = try WebInspectorRedactor.encodeWIRMessage(selector: "_rpc_getConnectedApplications:", argument: [:])
    let stream = a + b
    let first = try #require(try WebInspectorRedactor.decodeWIRFrame(stream))
    #expect(first.selector == "_rpc_reportIdentifier:")
    let second = try #require(try WebInspectorRedactor.decodeWIRFrame(stream.dropFirst(first.consumed)))
    #expect(second.selector == "_rpc_getConnectedApplications:")
    // Partial frames wait for more bytes.
    #expect(try WebInspectorRedactor.decodeWIRFrame(a.prefix(3)) == nil)
    #expect(try WebInspectorRedactor.decodeWIRFrame(a.dropLast()) == nil)
    // Oversized length and payloads without a selector are errors.
    #expect(throws: WebInspectorError.self) { try WebInspectorRedactor.decodeWIRFrame(Data([0x7F, 0xFF, 0xFF, 0xFF])) }
    let noSelector = WebInspectorRedactor.frame(try PropertyListSerialization.data(fromPropertyList: ["x": 1], format: .binary, options: 0))
    #expect(throws: WebInspectorError.self) { try WebInspectorRedactor.decodeWIRFrame(noSelector) }
}

@Test func webInspectorActionNames() {
    let actions: [WebInspectorAction] = [.listTargets, .evaluateJS(code: "1", awaitPromise: false), .navigate(url: "about:blank"), .reload,
                                         .captureScreenshot, .readConsole(.init()), .readNetwork(.init(), headers: true, bodies: false),
                                         .readCookies(name: nil, includeValues: false)]
    #expect(actions.map(\.name) == ["listTargets", "evaluateJS", "navigate", "reload", "captureScreenshot",
                                    "readConsole", "readNetwork", "readCookies"])
}

// MARK: - Timeline validation

private func timeline(_ events: String, version: Int = 1) -> Data {
    Data("{\"version\":\(version),\"events\":[\(events)]}".utf8)
}

private let pngPixel = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC"

@Test func validTimelineCoversFiveChannels() throws {
    let summary = try SensorReplayTimeline.validate(timeline("""
      {"offsetMs":0,"motion":{"steps":5,"accelerationG":{"x":1,"y":0,"z":0}}},
      {"offsetMs":10,"workout":{"heartRateBPM":120,"phase":"running"}},
      {"offsetMs":10,"location":{"latitude":37.5,"longitude":127,"courseDegrees":359.5}},
      {"offsetMs":20,"microphone":{"sampleRate":16000,"pcmS16LE":"AQD//w=="}},
      {"offsetMs":30,"camera":{"imageData":"\(pngPixel)"}}
    """))
    #expect(summary.eventCount == 5)
    #expect(summary.durationMs == 30)
    #expect(Set(summary.channels.keys) == Set(SensorReplayChannel.allCases))
}

@Test func timelineValidationErrors() {
    func error(_ data: Data) -> SensorReplayStagingError? {
        do { _ = try SensorReplayTimeline.validate(data); return nil } catch { return error as? SensorReplayStagingError }
    }
    #expect(error(Data(count: SensorReplayTimeline.byteLimit + 1)) == .tooLarge(bytes: SensorReplayTimeline.byteLimit + 1))
    #expect(error(timeline(#"{"offsetMs":0,"motion":{"steps":1}}"#, version: 2)) == .unsupportedVersion(2))
    #expect(error(timeline("")) == .eventCount(0))
    #expect(error(timeline(#"{"offsetMs":5,"motion":{"steps":1}},{"offsetMs":4,"motion":{"steps":1}}"#)) == .invalidOffset(index: 1, offsetMs: 4))
    #expect(error(timeline(#"{"offsetMs":-1,"motion":{"steps":1}}"#)) == .invalidOffset(index: 0, offsetMs: -1))
    #expect(error(timeline(#"{"offsetMs":86400001,"motion":{"steps":1}}"#)) == .invalidOffset(index: 0, offsetMs: 86_400_001))
    #expect(error(timeline(#"{"offsetMs":1.5,"motion":{"steps":1}}"#)) == .invalidOffset(index: 0, offsetMs: nil))
    #expect(error(Data("nope".utf8)).map { if case .invalidJSON = $0 { return true } else { return false } } == true)
    for bad in [
        #"{"offsetMs":0}"#,
        #"{"offsetMs":0,"motion":{"steps":1},"workout":{"phase":"ended"}}"#,
        #"{"offsetMs":0,"gyro":{"x":1}}"#,
        #"{"offsetMs":0,"motion":{"steps":-1}}"#,
        #"{"offsetMs":0,"workout":{"phase":"sprinting"}}"#,
        #"{"offsetMs":0,"location":{"latitude":91,"longitude":0}}"#,
        #"{"offsetMs":0,"location":{"latitude":1,"longitude":0,"courseDegrees":360}}"#,
        #"{"offsetMs":0,"microphone":{"sampleRate":16000,"pcmS16LE":"AQ=="}}"#,
        #"{"offsetMs":0,"camera":{"imageData":"AAAA"}}"#,
    ] {
        let e = error(timeline(bad))
        #expect(e.map { if case .invalidEvent(index: 0, _) = $0 { return true } else { return false } } == true, "\(bad)")
    }
    // The upper bound itself is accepted.
    #expect(error(timeline(#"{"offsetMs":0,"motion":{"steps":1}},{"offsetMs":86400000,"motion":{"steps":2}}"#)) == nil)
}

// MARK: - SensorReplayStager

private final class TempRoot {
    let url: URL
    init() throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("gesturehub-stage-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: url) }
    func dir(_ name: String) throws -> URL {
        let d = url.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
}

private func stager(_ root: TempRoot, container: URL, prefix: String = SensorReplayStager.defaultPrefix,
                    devicectl: @escaping @Sendable ([String]) throws -> Void = { _ in }) throws -> SensorReplayStager {
    let store = LeaseStore(directory: root.url.appendingPathComponent("leases"))
    return try SensorReplayStager(store: store, filePrefix: prefix,
                                  backend: .init(appDataContainer: { _, _ in container }, devicectl: devicectl))
}

private let me = SensorReplayStager.Requester(owner: "agent-me", pid: 0)
private let sample = Data(#"{"version":1,"events":[{"offsetMs":0,"motion":{"steps":9}},{"offsetMs":5,"workout":{"phase":"ended"}}]}"#.utf8)

@Test func stagingWritesBytesThenReadyMarker() throws {
    let root = try TempRoot()
    let container = try root.dir("container")
    try FileManager.default.createDirectory(at: container.appendingPathComponent("Documents"), withIntermediateDirectories: false)
    let s = try stager(root, container: container)
    let receipt = try s.stageSimulator(udid: "SIM-1", bundleID: "com.example.app", timeline: sample, requester: me)

    #expect(receipt.fileName.hasPrefix("GestureHubReplay-"))
    #expect(receipt.fileName == "GestureHubReplay-\(receipt.id.uuidString).json")
    #expect(receipt.bytes == sample.count)
    #expect(receipt.summary.eventCount == 2)
    let staged = try Data(contentsOf: URL(fileURLWithPath: receipt.path))
    #expect(staged == sample)
    #expect(receipt.readyMarker == receipt.path + ".ready")
    #expect(FileManager.default.fileExists(atPath: receipt.readyMarker))
    #expect(URL(fileURLWithPath: receipt.path).deletingLastPathComponent().lastPathComponent == "Documents")
}

@Test func stagingSupportsMacPilotPrefixAndRefusesOverwrite() throws {
    let root = try TempRoot()
    let container = try root.dir("container")
    let s = try stager(root, container: container, prefix: SensorReplayStager.macPilotPrefix)
    let id = UUID()
    // Documents is created when the container has none.
    let receipt = try s.stageSimulator(udid: "SIM-1", bundleID: "com.example.app", timeline: sample, requester: me, id: id)
    #expect(receipt.fileName == "MacPilotReplay-\(id.uuidString).json")
    #expect(throws: (any Error).self) {
        try s.stageSimulator(udid: "SIM-1", bundleID: "com.example.app", timeline: sample, requester: me, id: id)
    }
    #expect(throws: SensorReplayStagingError.self) { try stager(root, container: container, prefix: "../evil-") }
    #expect(throws: SensorReplayStagingError.self) { try stager(root, container: container, prefix: "NoDash") }
}

@Test func stagingRejectsSymlinkedDocuments() throws {
    let root = try TempRoot()
    let container = try root.dir("container")
    let outside = try root.dir("outside")
    try FileManager.default.createSymbolicLink(at: container.appendingPathComponent("Documents"), withDestinationURL: outside)
    let s = try stager(root, container: container)
    #expect(throws: SensorReplayStagingError.self) {
        try s.stageSimulator(udid: "SIM-1", bundleID: "com.example.app", timeline: sample, requester: me)
    }
    #expect(try FileManager.default.contentsOfDirectory(atPath: outside.path).isEmpty)
}

@Test func stagingRejectsDocumentsThatIsAFile() throws {
    let root = try TempRoot()
    let container = try root.dir("container")
    try Data("x".utf8).write(to: container.appendingPathComponent("Documents"))
    let s = try stager(root, container: container)
    #expect(throws: SensorReplayStagingError.self) {
        try s.stageSimulator(udid: "SIM-1", bundleID: "com.example.app", timeline: sample, requester: me)
    }
}

@Test func stagingRejectsInvalidTimelineBeforeWriting() throws {
    let root = try TempRoot()
    let container = try root.dir("container")
    let s = try stager(root, container: container)
    #expect(throws: SensorReplayStagingError.self) {
        try s.stageSimulator(udid: "SIM-1", bundleID: "com.example.app", timeline: Data(#"{"version":1,"events":[]}"#.utf8), requester: me)
    }
    #expect(!FileManager.default.fileExists(atPath: container.appendingPathComponent("Documents").path))
    #expect(throws: SensorReplayStagingError.self) {
        try s.stageSimulator(udid: "--set", bundleID: "com.example.app", timeline: sample, requester: me)
    }
}

@Test func stagingRefusesDeviceLeasedByAnotherOwner() throws {
    let root = try TempRoot()
    let container = try root.dir("container")
    let s = try stager(root, container: container)
    let other = try s.store.acquire(.init(udid: "SIM-1", owner: "agent-other", ttl: 60))
    #expect(throws: LeaseError.self) {
        try s.stageSimulator(udid: "SIM-1", bundleID: "com.example.app", timeline: sample, requester: me)
    }
    #expect(!FileManager.default.fileExists(atPath: container.appendingPathComponent("Documents").path))
    // A wrong lease token is refused too; the holder's own token works.
    let mine = try s.store.acquire(.init(udid: "SIM-2", owner: "agent-me", ttl: 60))
    #expect(throws: LeaseError.self) {
        try s.stageSimulator(udid: "SIM-1", bundleID: "com.example.app", timeline: sample,
                             requester: .init(owner: "agent-me", pid: 0, leaseToken: mine.token))
    }
    try s.stageSimulator(udid: "SIM-2", bundleID: "com.example.app", timeline: sample,
                         requester: .init(owner: "agent-me", pid: 0, leaseToken: mine.token))
    // Once released, the device is free again.
    try s.store.release(token: other.token)
    try s.stageSimulator(udid: "SIM-1", bundleID: "com.example.app", timeline: sample, requester: me)
}

@Test func stagingAllowsOwnLeaseAndBlocksProtectedForAgents() throws {
    let root = try TempRoot()
    let container = try root.dir("container")
    let s = try stager(root, container: container)
    _ = try s.store.acquire(.init(udid: "SIM-1", owner: "agent-me", ttl: 60))
    try s.stageSimulator(udid: "SIM-1", bundleID: "com.example.app", timeline: sample, requester: me)

    try s.store.protect(udid: "SIM-P", note: "personal")
    #expect(throws: LeaseError.self) {
        try s.stageSimulator(udid: "SIM-P", bundleID: "com.example.app", timeline: sample, requester: me)
    }
    try s.stageSimulator(udid: "SIM-P", bundleID: "com.example.app", timeline: sample,
                         requester: .init(owner: "human", pid: 0, agentScoped: false))
}

@Test func deviceStagingVerifiesReadbackBeforeReady() throws {
    let root = try TempRoot()
    let remote = try root.dir("remote")
    let calls = CallLog()
    let devicectl: @Sendable ([String]) throws -> Void = { args in
        calls.append(args)
        let value = { (flag: String) in args[args.firstIndex(of: flag)! + 1] }
        let (src, dst) = (value("--source"), value("--destination"))
        if args[2] == "to" {
            try FileManager.default.copyItem(at: URL(fileURLWithPath: src), to: remote.appendingPathComponent(dst))
        } else {
            try FileManager.default.copyItem(at: remote.appendingPathComponent(src), to: URL(fileURLWithPath: dst))
        }
    }
    try FileManager.default.createDirectory(at: remote.appendingPathComponent("Documents"), withIntermediateDirectories: false)
    let s = try stager(root, container: root.url, devicectl: devicectl)
    let receipt = try s.stageDevice(identifier: "00008110-000A", bundleID: "com.example.app", timeline: sample, requester: me)
    #expect(receipt.path == "Documents/\(receipt.fileName)")
    #expect(try Data(contentsOf: remote.appendingPathComponent(receipt.path)) == sample)
    #expect(FileManager.default.fileExists(atPath: remote.appendingPathComponent(receipt.readyMarker).path))
    #expect(calls.all.map { $0[2] } == ["to", "from", "to"])
    #expect(calls.all.allSatisfy { $0.contains("appDataContainer") && $0.contains("com.example.app") })

    // A corrupted read-back never publishes .ready.
    let corrupting: @Sendable ([String]) throws -> Void = { args in
        let dst = args[args.firstIndex(of: "--destination")! + 1]
        if args[2] == "from" { try Data("tampered".utf8).write(to: URL(fileURLWithPath: dst)) }
        else if dst.hasSuffix(".ready") { Issue.record("ready marker uploaded after mismatch") }
    }
    let bad = try stager(root, container: root.url, devicectl: corrupting)
    #expect(throws: SensorReplayStagingError.self) {
        try bad.stageDevice(identifier: "00008110-000A", bundleID: "com.example.app", timeline: sample, requester: me)
    }
}

private final class CallLog: @unchecked Sendable {
    private let lock = NSLock()
    private var calls: [[String]] = []
    func append(_ c: [String]) { lock.withLock { calls.append(c) } }
    var all: [[String]] { lock.withLock { calls } }
}
