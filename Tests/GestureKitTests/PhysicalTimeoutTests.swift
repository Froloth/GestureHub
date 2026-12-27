import Testing
import Foundation
@testable import GestureCore
@testable import PhysicalDeviceKit
@testable import GestureAutomationServer
@testable import GestureKit

// 기기에 닿지 못해 응답 없는 하위 프로세스·호출이 physical 도구를 끝없이 붙잡지 않는지 본다.

private func tempFile(_ name: String) -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("gesturehub-timeout-\(UUID().uuidString)-\(name)")
}

/// 스크립트가 적은 PID를 읽는다.
private func pid(from url: URL) throws -> pid_t {
    let deadline = Date().addingTimeInterval(3)
    while Date() < deadline {
        if let text = try? String(contentsOf: url, encoding: .utf8),
           let value = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)) { return value }
        Thread.sleep(forTimeInterval: 0.02)
    }
    throw GestureHubError("no pid file")
}

private func isAlive(_ pid: pid_t) -> Bool { kill(pid, 0) == 0 }

@Test func shellRunDeadlineIncludesExitAfterBothOutputPipesClose() {
    #expect(throws: ShellTimeout.self) {
        try Shell.run("/bin/sh", ["-c", "exec 1>&- 2>&-; exec /bin/sleep 2"], timeout: 0.1)
    }
}

@Test func shellRunStopsAChildThatNeverAnswers() throws {
    let file = tempFile("pid")
    defer { try? FileManager.default.removeItem(at: file) }
    let start = Date()
    #expect(throws: ShellTimeout.self) {
        try Shell.run("/bin/sh", ["-c", "echo $$ > '\(file.path)'; exec /bin/sleep 30"], timeout: 0.5)
    }
    #expect(Date().timeIntervalSince(start) < 5)
    #expect(!isAlive(try pid(from: file)))
}

@Test func shellRunKillsAChildThatIgnoresSIGTERM() throws {
    let file = tempFile("pid")
    defer { try? FileManager.default.removeItem(at: file) }
    let start = Date()
    #expect(throws: ShellTimeout.self) {
        try Shell.run("/bin/sh", ["-c", "trap '' TERM; echo $$ > '\(file.path)'; while :; do /bin/sleep 0.1; done"], timeout: 0.3)
    }
    #expect(Date().timeIntervalSince(start) < 6)
    #expect(!isAlive(try pid(from: file)))
}

@Test func shellRunReturnsOutputAndDoesNotDeadlockOnLargeStderr() throws {
    #expect(try Shell.run("/bin/echo", ["hi"], timeout: 10) == "hi\n")
    // 예전 구현은 stdout을 끝까지 읽은 뒤 stderr를 읽어, stderr가 파이프 버퍼(64KB)를 넘으면 멈췄다.
    #expect(try Shell.run("/bin/sh", ["-c", "head -c 200000 /dev/zero >&2; echo ok"], timeout: 10) == "ok\n")
}

// MARK: - physical tool gate

private final class Gate: @unchecked Sendable {
    let release = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var calls = 0
    /// 첫 호출만 release까지 멈춘다. 응답하지 않는 devicectl을 흉내 낸다.
    func devicectl(_ args: [String], _ timeout: Int) throws -> [String: Any] {
        let first = lock.withLock { calls += 1; return calls == 1 }
        if first { release.wait() }
        return ["devices": []]
    }
}

private func physicalServer(limit: Double, devicectl: @escaping PhysicalDeviceManager.DeviceCtl) -> GestureMCPServer {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gesturehub-timeout-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return GestureMCPServer(hub: nil, owner: "timeout-test", list: .simulator, store: LeaseStore(directory: dir),
                            identity: AgentIdentity(agentName: "test", provider: "local", sessionID: "timeout-test"),
                            physicalDevicectl: devicectl, physicalCallLimit: limit)
}

private func physical(_ s: GestureMCPServer, _ action: String) -> (isError: Bool, text: String) {
    let reply = s.handleRequest(["jsonrpc": "2.0", "id": 1, "method": "tools/call",
                                 "params": ["name": "physical", "arguments": ["action": action]]])
    let result = reply?["result"] as? [String: Any] ?? [:]
    let text = (result["content"] as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined(separator: "\n") ?? ""
    return (result["isError"] as? Bool ?? false, text)
}

@Test func physicalCallReturnsAReachabilityErrorWhenTheDeviceNeverAnswers() throws {
    let fake = Gate()
    let s = physicalServer(limit: 0.5, devicectl: fake.devicectl)

    var start = Date()
    let first = physical(s, "list")
    #expect(Date().timeIntervalSince(start) < 3)
    #expect(first.isError)
    #expect(first.text.contains("Device not reachable"))
    #expect(first.text.contains("did not finish within"))
    #expect(first.text.contains("xcrun devicectl list devices"))

    // 멈춘 호출이 끝나기 전의 다음 호출은 줄 서지 않고 바로 거절된다.
    start = Date()
    let second = physical(s, "screenshot")
    #expect(Date().timeIntervalSince(start) < 0.5)
    #expect(second.isError)
    #expect(second.text.contains("earlier physical list call"))

    // 멈춘 호출이 돌아오면 다시 쓸 수 있다.
    fake.release.signal()
    var third = physical(s, "list")
    let deadline = Date().addingTimeInterval(3)
    while third.isError && Date() < deadline {
        Thread.sleep(forTimeInterval: 0.05)
        third = physical(s, "list")
    }
    #expect(!third.isError, "\(third.text)")
}

@Test func inputCallThatOverrunsSaysDeliveryIsUnconfirmed() throws {
    let fake = Gate()
    defer { fake.release.signal() }
    let s = physicalServer(limit: 0.3, devicectl: fake.devicectl)
    // 허용된 기기가 없어도 tap은 먼저 목록을 읽지 않으므로, allow로 devicectl을 붙잡는다.
    let reply = s.handleRequest(["jsonrpc": "2.0", "id": 1, "method": "tools/call",
                                 "params": ["name": "physical",
                                            "arguments": ["action": "allow", "device": "11111111-2222-3333-4444-555555555555"]]])
    let text = ((reply?["result"] as? [String: Any])?["content"] as? [[String: Any]])?.first?["text"] as? String ?? ""
    #expect(text.contains("physical allow did not finish within"))
    #expect(!text.contains("unconfirmed"))
    let gate = PhysicalCallGate(queue: DispatchQueue(label: "gate-test"), limit: 0.2)
    let hold = DispatchSemaphore(value: 0)
    defer { hold.signal() }
    #expect {
        try gate.run("tap") { hold.wait() }
    } throws: { ($0 as? PhysicalDeviceError)?.localizedDescription.contains("delivery is unconfirmed") == true }
}

// MARK: - XCTest runner stop

private final class IdleTransport: PhysicalXCTestTransport {
    let kind = PhysicalXCTestTransportKind.usbLoopback
    func connectIfReady() throws -> Bool { false }
    func send(_ frame: Data, sequence: UInt64, deadline: Double) throws {}
    func receive(sequence: UInt64, deadline: Double) throws -> Data? { nil }
    func close() {}
}

@Test func stoppingASessionWhoseRunnerIgnoresSIGTERMIsBounded() throws {
    let file = tempFile("pid")
    defer { try? FileManager.default.removeItem(at: file) }
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    process.arguments = ["-c", "trap '' TERM; echo $$ > '\(file.path)'; while :; do /bin/sleep 0.1; done"]
    try process.run()
    _ = try pid(from: file)  // trap이 걸린 뒤에 멈춘다.
    PhysicalRunnerProcesses.shared.add(process)
    let device = PhysicalDeviceInfo(identifier: UUID(), name: "Test Phone", platform: .iPhone)
    let session = try PhysicalXCTestSession(device: device, sessionID: UUID(), key: EncryptedRunnerFrame.makeKey(), target: nil,
                                            transport: IdleTransport(), accessCheck: {}, process: process)
    let start = Date()
    _ = session.stop()
    let elapsed = Date().timeIntervalSince(start)
    #expect(elapsed > 1.5, "SIGTERM was ignored, so stop must have escalated to SIGKILL")
    #expect(elapsed < 6)
    #expect(!process.isRunning)
    #expect(PhysicalRunnerProcesses.shared.running.allSatisfy { $0 !== process })
}

// MARK: - devicectl minimum timeout and invocation errors

@Test func devicectlNeverGetsATimeoutBelowFiveSeconds() {
    // devicectl은 --timeout 5 미만을 사용법 오류(exit 64)로 거절한다. 러너 준비 확인은 4초를 넘겼다.
    let short = PhysicalDeviceManager.devicectlCommand(["device", "copy", "from"], json: "out.json", timeoutSeconds: 4)
    #expect(Array(short.arguments.suffix(2)) == ["--timeout", "5"])
    #expect(short.wallClock == 15)
    let long = PhysicalDeviceManager.devicectlCommand(["list", "devices"], json: "out.json", timeoutSeconds: 15)
    #expect(Array(long.arguments.suffix(2)) == ["--timeout", "15"])
    #expect(long.wallClock == 25)
}

@Test func devicectlFailureWithoutJSONIsAnInvocationError() {
    let usage = PhysicalDeviceManager.devicectlFailure(["device", "copy", "from"], failure: GestureHubError("exit 64"), output: nil)
    guard case .invocationFailed = usage else { Issue.record("got \(usage)"); return }
    let device = PhysicalDeviceManager.devicectlFailure(["device", "copy", "from"], failure: GestureHubError("exit 1"), output: [
        "error": ["userInfo": ["NSLocalizedDescription": ["string": "The file does not exist."]]],
    ])
    #expect(device == .commandFailed("devicectl device copy from failed: The file does not exist."))
}

private func fileTransport(_ devicectl: @escaping PhysicalDeviceManager.DeviceCtl) throws -> ContainerFileTransport {
    let work = FileManager.default.temporaryDirectory.appendingPathComponent("gesturehub-timeout-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
    return ContainerFileTransport(deviceID: UUID(), bundleID: "com.example.runner", session: UUID(), workDirectory: work,
                                  devicectl: devicectl, pollInterval: 0.05)
}

@Test func fileTransportSurfacesDevicectlInvocationErrorsAtOnce() throws {
    let transport = try fileTransport { _, _ in throw PhysicalDeviceError.invocationFailed("usage error") }
    let start = Date()
    #expect(throws: PhysicalDeviceError.invocationFailed("usage error")) {
        _ = try transport.receive(sequence: 0, deadline: PhysicalClock.now + 5)
    }
    #expect(Date().timeIntervalSince(start) < 1)
}

@Test func fileTransportKeepsPollingWhileTheReplyIsMissing() throws {
    let transport = try fileTransport { _, _ in throw PhysicalDeviceError.commandFailed("The file does not exist.") }
    let start = Date()
    #expect(try transport.receive(sequence: 0, deadline: PhysicalClock.now + 0.3) == nil)
    #expect(Date().timeIntervalSince(start) >= 0.3)
}

// MARK: - devicectl connection errors read as "Device not reachable"

private func devicectlError(_ domain: String?, _ code: Int?, _ text: String, underlying: [String: Any]? = nil) -> [String: Any] {
    var info: [String: Any] = ["NSLocalizedDescription": ["string": text]]
    if let underlying { info["NSUnderlyingError"] = ["error": underlying] }
    var e: [String: Any] = ["userInfo": info]
    if let domain { e["domain"] = domain }
    if let code { e["code"] = code }
    return e
}

@Test func devicectlConnectionErrorsBecomeUnreachableWithTheOriginalText() {
    let args = ["device", "capture", "screenshot"]
    // 도메인·코드로 분류한다(연결이 끊긴 기기에서 devicectl이 낸 실제 값).
    let byCode = PhysicalDeviceManager.devicectlFailure(args, failure: GestureHubError("exit 1"), output: [
        "error": devicectlError("com.apple.dt.CoreDeviceError", 1011, "This device is not currently reachable."),
    ])
    #expect(byCode == .unreachable("devicectl device capture screenshot failed: This device is not currently reachable. (com.apple.dt.CoreDeviceError 1011)"))
    #expect(byCode.localizedDescription.hasPrefix("Device not reachable: "))
    #expect(byCode.localizedDescription.contains("xcrun devicectl list devices"))

    // 바깥 오류는 모르는 코드여도 안쪽 오류(시한)로 분류한다.
    let nested = PhysicalDeviceManager.devicectlFailure(args, failure: GestureHubError("exit 1"), output: [
        "error": devicectlError("com.apple.dt.CoreDeviceError", 4, "The operation couldn't be completed.",
                                underlying: devicectlError("NSPOSIXErrorDomain", Int(ETIMEDOUT), "Operation timed out")),
    ])
    guard case .unreachable(let nestedText) = nested else { Issue.record("got \(nested)"); return }
    #expect(nestedText.contains("com.apple.dt.CoreDeviceError 4 → NSPOSIXErrorDomain 60"))

    // 코드가 없으면 문구로 분류한다(Wi-Fi가 끊긴 iPhone에서 본 문구).
    for text in ["A connection to a remote process could not be established.", "A connection to this device could not be established."] {
        let byText = PhysicalDeviceManager.devicectlFailure(args, failure: GestureHubError("exit 1"), output: ["error": devicectlError(nil, nil, text)])
        #expect(byText == .unreachable("devicectl device capture screenshot failed: \(text)"))
    }

    // 분류하지 못한 오류는 원문과 코드를 그대로 보인다.
    let other = PhysicalDeviceManager.devicectlFailure(args, failure: GestureHubError("exit 1"), output: [
        "error": devicectlError("com.apple.dt.CoreDeviceError", 1000, "The specified device was not found."),
    ])
    #expect(other == .commandFailed("devicectl device capture screenshot failed: The specified device was not found. (com.apple.dt.CoreDeviceError 1000)"))
}

@Test func fileTransportRetriesUnreachableUntilTheDeadlineThenReportsIt() throws {
    let transport = try fileTransport { _, _ in throw PhysicalDeviceError.unreachable("copy failed") }
    let start = Date()
    #expect(throws: PhysicalDeviceError.unreachable("copy failed")) {
        _ = try transport.receive(sequence: 0, deadline: PhysicalClock.now + 0.3)
    }
    #expect(Date().timeIntervalSince(start) >= 0.3)
}
