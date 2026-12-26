import Foundation
import CoreGraphics
import IOSurface
import Testing
@testable import GestureCore
@testable import SimulatorEngine
@testable import SimulatorCoordination
@testable import SimulatorTurbo
@testable import GestureKit

@Test func compactEtimeFormatsProcessUptimes() {
    #expect(SimulatorTelemetry.compactEtime("00:48") == "48s")
    #expect(SimulatorTelemetry.compactEtime("21:05") == "21m")
    #expect(SimulatorTelemetry.compactEtime("02:14:09") == "2h 14m")
    #expect(SimulatorTelemetry.compactEtime("1-03:20:00") == "27h 20m")
}

@Test func axAuditorDetectsSmallTargetsMissingLabelsAndDuplicates() {
    let screen = CGSize(width: 393, height: 852)
    let elements: [SimulatorAXElement] = [
        SimulatorAXElement(index: 0, role: "Button", label: "", frame: CGRect(x: 20, y: 100, width: 24, height: 24), screenSize: screen, enabled: true, actions: ["AXPress"]),
        SimulatorAXElement(index: 1, role: "Button", label: "확인", frame: CGRect(x: 20, y: 200, width: 80, height: 48), screenSize: screen, enabled: true, actions: ["AXPress"]),
        SimulatorAXElement(index: 2, role: "Button", label: "확인", frame: CGRect(x: 120, y: 200, width: 80, height: 48), screenSize: screen, enabled: true, actions: ["AXPress"]),
        SimulatorAXElement(index: 3, role: "Button", label: "모서리", frame: CGRect(x: 360, y: 300, width: 60, height: 48), screenSize: screen, enabled: true, actions: ["AXPress"]),
    ]
    let report = SimulatorAXAuditor.audit(elements: elements, screenSize: screen)
    #expect(report.checkedCount == 4)
    #expect(!report.passed)
    #expect(report.score < 100)
    let kinds = Set(report.issues.map(\.kind))
    #expect(kinds.contains("small_tap_target"))
    #expect(kinds.contains("missing_label"))
    #expect(kinds.contains("duplicate_label"))
    #expect(kinds.contains("clipped_bounds"))
}

@Test func freezeManagerReadsCurrentProcessIdentity() {
    let id = SimulatorFreezeManager.processIdentity(pid: getpid())
    #expect(id != nil)
    #expect(id?.uid == getuid())
    #expect((id?.startSec ?? 0) > 0)
}

@Test func webHubStartsAndServesLoopbackConsole() throws {
    let hub = GestureWebHub.shared
    let status = try hub.start(host: "127.0.0.1", port: 0)
    defer { hub.stop() }
    #expect(status.running)
    #expect(status.port > 0)
    #expect(!status.tokenRequired)
    let html = try String(contentsOf: URL(string: status.localURL)!, encoding: .utf8)
    #expect(html.contains("GestureHub Web Hub"))
}

@Test func kernelTelemetryScansInProcessAndQuantizesJitter() {
    let t0 = CFAbsoluteTimeGetCurrent()
    let procs = SimulatorTelemetry.scanUserProcsViaSysctl()
    let elapsedMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0
    #expect(procs != nil)
    #expect((procs?.count ?? 0) > 0)
    #expect(procs?.contains(where: { $0.pid == getpid() }) == true)
    #expect(elapsedMs < 50.0)

    #expect(SimulatorTelemetry.quantizeMemoryMB(512.18) == 512.0)
    #expect(SimulatorTelemetry.quantizeMemoryMB(512.72) == 513.0)
    #expect(SimulatorTelemetry.quantizeCPU(0.18) == 0.0)
    #expect(SimulatorTelemetry.quantizeCPU(3.46) == 3.5)
    #expect(SimulatorTelemetry.compactElapsedSeconds(48) == "48s")
    #expect(SimulatorTelemetry.compactElapsedSeconds(1265) == "21m")
    #expect(SimulatorTelemetry.compactElapsedSeconds(8049) == "2h 14m")
}

@Test func surfaceImageZeroCopyAndSinglePassDownscale() throws {
    let props: [IOSurfacePropertyKey: Any] = [
        .width: 256,
        .height: 512,
        .bytesPerElement: 4,
        .bytesPerRow: 256 * 4,
        .allocSize: 256 * 512 * 4,
        .pixelFormat: 0x42475241
    ]
    let surf = try #require(IOSurfaceCreate(props as CFDictionary))
    let full = try #require(SurfaceImage.cgImage(from: surf))
    #expect(full.width == 256)
    #expect(full.height == 512)

    let scaled = try #require(SurfaceImage.resizedCGImage(from: surf, maxSide: 128))
    #expect(scaled.width == 64)
    #expect(scaled.height == 128)
    let jpeg = try SurfaceImage.jpeg(scaled, quality: 0.72)
    #expect(!jpeg.isEmpty)
}
