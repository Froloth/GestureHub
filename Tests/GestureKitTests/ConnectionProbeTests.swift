import Foundation
import Testing

private final class ProbeBundleToken {}

@Test(.watchdog) func connectionProbe() throws {
    let products = Bundle(for: ProbeBundleToken.self).bundleURL.deletingLastPathComponent()
    let probe = Process(), ended = DispatchSemaphore(value: 0)
    let log = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try Data().write(to: log)
    defer { try? FileManager.default.removeItem(at: log) }
    let stream = try FileHandle(forWritingTo: log)
    defer { try? stream.close() }
    probe.executableURL = products.appendingPathComponent("lease-probe")
    probe.standardOutput = stream
    probe.terminationHandler = { _ in ended.signal() }
    try probe.run()
    guard ended.wait(timeout: .now() + 210) == .success else {
        if probe.isRunning { probe.terminate() }
        Issue.record("Lease probe exceeded its alarm")
        return
    }
    let output = String(decoding: try Data(contentsOf: log), as: UTF8.self)
    print(output)
    #expect(probe.terminationStatus == 0, "\(output)")
    #expect(output.split(separator: "\n").filter { $0.hasPrefix("PASS ") }.count == 11, "\(output)")
}
