import Foundation
import CoreGraphics
import Testing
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
