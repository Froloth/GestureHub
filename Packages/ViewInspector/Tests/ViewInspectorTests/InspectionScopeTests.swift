import XCTest
import Darwin
@testable import ViewInspector

/// Boot identity, runtime identity and the host-side scope ledger.
final class InspectionScopeTests: XCTestCase {
    private let id = "00000000-0000-4000-8000-000000000001"
    private func arguments(_ argv: [String], environment: [String]) -> [UInt8] {
        Fixture.arguments(argv, environment, executable: "/fixture/launchd_sim")
    }
    private func boot(_ device: String = "00000000-0000-4000-8000-000000000001", pid: Int32 = 77, seconds: UInt64 = 10) -> ViewInspectorBootIdentity {
        ViewInspectorBootIdentity(deviceID: device, pid: pid, seconds: seconds, microseconds: 5, executable: "/fixture/launchd_sim")
    }

    func testBootDeviceIDIsReadFromTheEnvironmentOnly() {
        XCTAssertEqual(ViewInspectorBootIdentity.deviceID(in: arguments(["launchd_sim"], environment: ["SIMULATOR_UDID=\(id)"])), id)
        XCTAssertNil(ViewInspectorBootIdentity.deviceID(in: arguments(["launchd_sim", "SIMULATOR_UDID=\(id)"], environment: [])))
        XCTAssertNil(ViewInspectorBootIdentity.deviceID(in: arguments(["launchd_sim"], environment: ["OTHER_SIMULATOR_UDID=\(id)"])))
        XCTAssertNil(ViewInspectorBootIdentity.deviceID(in: arguments(["launchd_sim"], environment: ["SIMULATOR_UDID=\(id)", "SIMULATOR_UDID=\(id)"])))
        XCTAssertNil(ViewInspectorBootIdentity.deviceID(in: arguments(["launchd_sim"], environment: ["SIMULATOR_UDID=invalid"])))
        XCTAssertNil(ViewInspectorBootIdentity.deviceID(in: [0, 0, 0, 0, 0]))
        XCTAssertNil(ViewInspectorBootIdentity.deviceID(in: Array(arguments(["launchd_sim"], environment: ["SIMULATOR_UDID=\(id)"]).dropLast())))
    }

    func testOrdinaryProcessesAreNotSimulatorBoots() {
        XCTAssertNil(ViewInspectorBootIdentity.read(pid: getpid()), "the test runner is not launchd_sim")
        XCTAssertNil(ViewInspectorBootIdentity.read(pid: 0))
        XCTAssertNil(ViewInspectorBootIdentity.current(deviceID: "invalid"), "an invalid device never falls back to discovery")
        XCTAssertEqual(boot().key, "\(id):77:10:5:/fixture/launchd_sim", "the helper parses this exact form")
    }

    func testRuntimeFingerprintUsesIdentifierAndBuild() {
        XCTAssertEqual(ViewInspectorRuntime.fingerprint(identifier: "com.apple.CoreSimulator.SimRuntime.iOS-27-2", build: "24B114"),
                       "com.apple.CoreSimulator.SimRuntime.iOS-27-2|24B114")
        XCTAssertNotEqual(ViewInspectorRuntime.fingerprint(identifier: "com.apple.CoreSimulator.SimRuntime.iOS-27-2-iPhone19-4", build: "24B91016s"),
                          ViewInspectorRuntime.fingerprint(identifier: "com.apple.CoreSimulator.SimRuntime.iOS-27-2", build: "24B114"))
        let malformed: [(Any?, Any?)] = [(nil, "24B114"), ("id", nil), (1, "build"), ("id|other", "build"), ("id", "build\n"), ("", "build")]
        for (identifier, build) in malformed {
            XCTAssertNil(ViewInspectorRuntime.fingerprint(identifier: identifier, build: build))
        }
    }

    func testRuntimeBuildFailsClosed() throws {
        let root = try Fixture.scratch("runtime"); defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertNil(ViewInspectorRuntime.build(root: root), "a missing plist is not a build")
        let folder = root.appendingPathComponent("System/Library/CoreServices")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("SystemVersion.plist")
        let builds: [Any] = ["24B114", "24B91016s", "", "24B114\n", "24 B114", "24B114|other", 24, String(repeating: "1", count: 80)]
        for build in builds {
            try PropertyListSerialization.data(fromPropertyList: ["ProductBuildVersion": build], format: .binary, options: 0).write(to: file)
            let valid = build as? String == "24B114" || build as? String == "24B91016s"
            XCTAssertEqual(ViewInspectorRuntime.build(root: root)?.build, valid ? build as? String : nil, "build \(build)")
        }
        try Data(repeating: 65, count: 65537).write(to: file)
        XCTAssertNil(ViewInspectorRuntime.build(root: root), "an oversized plist fails closed")
        try Data("not a plist".utf8).write(to: file)
        XCTAssertNil(ViewInspectorRuntime.build(root: root), "a malformed plist fails closed")
    }

    func testLedgerAdvancesGenerationOnlyWhenTheObservationChanges() throws {
        let ledger = ViewInspectionHostLedger()
        XCTAssertNil(ledger.current(deviceID: id))
        let first = try ledger.observe(boot: boot(), displayID: "main", presentation: "portrait", runtime: "runtime|1")
        XCTAssertEqual(try ledger.observe(boot: boot(), displayID: "main", presentation: "portrait", runtime: "runtime|1"), first, "an unchanged observation keeps its scope")
        XCTAssertEqual(ledger.current(deviceID: id), first)

        let rotated = try ledger.observe(boot: boot(), displayID: "main", presentation: "landscape", runtime: "runtime|1")
        XCTAssertGreaterThan(rotated.generation, first.generation)
        let rebooted = try ledger.observe(boot: boot(pid: 78, seconds: 20), displayID: "main", presentation: "landscape", runtime: "runtime|1")
        XCTAssertGreaterThan(rebooted.generation, rotated.generation)
        XCTAssertNotEqual(rebooted.bootIdentity, rotated.bootIdentity)
        let external = try ledger.observe(boot: boot(pid: 78, seconds: 20), displayID: "external", presentation: "landscape", runtime: "runtime|1")
        XCTAssertGreaterThan(external.generation, rebooted.generation)

        // Another device has its own record; generations are never reused.
        let other = try ledger.observe(boot: boot("00000000-0000-4000-8000-000000000002"), displayID: "main", presentation: "portrait", runtime: "runtime|1")
        XCTAssertGreaterThan(other.generation, external.generation)
        XCTAssertEqual(ledger.current(deviceID: id), external)

        ledger.invalidate(deviceID: id)
        XCTAssertNil(ledger.current(deviceID: id))
        let again = try ledger.observe(boot: boot(pid: 78, seconds: 20), displayID: "external", presentation: "landscape", runtime: "runtime|1")
        XCTAssertGreaterThan(again.generation, other.generation, "the same observation after an invalidation is a new scope")

        XCTAssertThrowsError(try ledger.observe(boot: boot(), displayID: "", presentation: "portrait", runtime: "runtime|1"))
        XCTAssertNil(ledger.current(deviceID: id), "an incomplete observation removes the previous scope")
    }

    func testLedgerObservationOfAnUnknownDeviceFailsClosed() throws {
        let ledger = ViewInspectionHostLedger()
        let root = try Fixture.scratch("no-runtime"); defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertThrowsError(try offMain {
            try ledger.observe(deviceID: self.id, displayID: "main", presentation: "portrait", runtimeIdentifier: "runtime", runtimeRoot: root)
        })
        XCTAssertThrowsError(try ledger.observe(deviceID: id, displayID: "main", presentation: "portrait", runtimeIdentifier: "runtime", runtimeRoot: root),
                             "the main thread is refused")
        XCTAssertNil(ledger.current(deviceID: id))
    }

    func testScopeWireRoundTripAndStrictDecoding() throws {
        let scope = ViewInspectionScope(deviceID: id, bootIdentity: boot().key, displayID: "main", presentation: "portrait", runtime: "runtime|1", generation: 7)
        let data = try JSONSerialization.data(withJSONObject: scope.wire)
        let decoded = try ViewInspectionScope(wire: try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any]))
        XCTAssertEqual(decoded, scope)
        XCTAssertNil(scope.recordingWire["displayID"])
        XCTAssertEqual(scope.recordingWire["generation"] as? UInt64, 7)

        func altered(_ change: (inout [String: Any]) -> Void) -> [String: Any] { var wire = scope.wire; change(&wire); return wire }
        assertRejects("extra field") { _ = try ViewInspectionScope(wire: altered { $0["extra"] = 1 }) }
        assertRejects("missing field") { _ = try ViewInspectionScope(wire: altered { $0["runtime"] = nil }) }
        assertRejects("Boolean generation") { _ = try ViewInspectionScope(wire: altered { $0["generation"] = true }) }
        assertRejects("fractional generation") { _ = try ViewInspectionScope(wire: altered { $0["generation"] = 1.5 }) }
        assertRejects("negative generation") { _ = try ViewInspectionScope(wire: altered { $0["generation"] = -1 }) }
        assertRejects("empty identity") { _ = try ViewInspectionScope(wire: altered { $0["bootIdentity"] = "" }) }
        assertRejects("oversized identity") { _ = try ViewInspectionScope(wire: altered { $0["presentation"] = String(repeating: "p", count: 1025) }) }
    }
}
