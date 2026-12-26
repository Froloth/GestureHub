import Testing
import Foundation
import Darwin
@testable import GestureCore
@testable import SimulatorCoordination
@testable import GestureAutomationServer
@testable import GestureKit

// `gesturectl budget --would-boot` contract for the host PreToolUse budget hook: exit 0 when allowed, 3 when full,
// and the JSON keys the hook reads (devices[].set/owned/mine/owners, booted.previews, wouldBoot.*).
// Everything uses an injected environment: no real process table, claim folder or simulator is read.

private let gib: UInt64 = 1 << 30

private func tempDirectory() -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gesturehub-wouldboot-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

/// 16 GiB RAM → ceiling 2 (one default slot + one Previews slot).
private func inspector(_ dir: URL, memoryGiB: UInt64 = 16, processes: [SimulatorProcess]? = [], claims: [Data?] = []) -> SimulatorBudgetInspector {
    SimulatorBudgetInspector(directory: dir, environment: SimulatorBudgetEnvironment(
        memoryBytes: { memoryGiB * gib }, freeDiskBytes: { 200 * Int64(gib) }, processes: { processes },
        claimFiles: { claims }, isProcessAlive: { _ in true }, ownPID: 999_999))
}

private let simA = "AAAAAAAA-0000-0000-0000-000000000001"
private let simB = "AAAAAAAA-0000-0000-0000-000000000002"
private let previewUDID = "11111111-2222-3333-4444-555555555555"

private func dev(_ udid: String, booted: Bool) -> SimulatorBudgetDevice {
    SimulatorBudgetDevice(udid: udid, name: "Sim \(udid.suffix(1))", isBooted: booted)
}

private func previewProcess() -> SimulatorProcess {
    SimulatorProcess(pid: 500, parent: 1, command: "launchd_sim /var/example/Library/Developer/Xcode/UserData/Previews/Simulator Devices/\(previewUDID)/data/var/run")
}

/// Round-trips through the same compact encoder the CLI prints with, the way the hook parses it.
private func hookObject(_ object: [String: Any]) throws -> [String: Any] {
    let text = GestureMCPServer.compactJSON(object)
    #expect(!text.contains("\n"))
    return try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
}

@Test func wouldBootAllowsWhenRoomAndExitsZero() throws {
    let dir = tempDirectory()
    let store = LeaseStore(directory: dir)
    let snap = inspector(dir).snapshot(devices: [dev(simA, booted: false), dev(simB, booted: false)], store: store)
    #expect(snap.limits.ceiling == 2 && snap.limits.maxBooted == 1)
    let report = snap.wouldBoot(udid: simA.lowercased(), set: nil)
    #expect(report.allowed)
    #expect(report.exitCode == 0)
    #expect(report.set == .default)
    #expect(report.udid == simA)
    #expect(!report.alreadyBooted)

    let json = try hookObject(snap.hookJSON(mine: [], wouldBoot: report))
    let would = try #require(json["wouldBoot"] as? [String: Any])
    #expect(would["set"] as? String == "default")
    #expect(would["allowed"] as? Bool == true)
    #expect(would["alreadyBooted"] as? Bool == false)
    #expect(would["udid"] as? String == simA)
    #expect((would["reason"] as? String)?.isEmpty == false)
    let booted = try #require(json["booted"] as? [String: Any])
    #expect(booted["total"] as? Int == 0 && booted["default"] as? Int == 0 && booted["previews"] as? Int == 0)
    let limits = try #require(json["limits"] as? [String: Any])
    #expect(limits["ceiling"] as? Int == 2 && limits["maxBooted"] as? Int == 1)
    #expect((json["devices"] as? [Any])?.isEmpty == true)
}

@Test func wouldBootIsFullWithExitThreeAndHookFieldsWhenDefaultSetIsTaken() throws {
    let dir = tempDirectory()
    let store = LeaseStore(directory: dir)
    // Leases tied to a dead PID are pruned, so hold this one with the test process.
    let mine = try store.acquire(.init(udid: simA, owner: "me", ttl: 60, pid: getpid(),
                                       identity: AgentIdentity(agentName: "Agent", provider: "local", sessionID: "sess-1")))
    let snap = inspector(dir).snapshot(devices: [dev(simA, booted: true), dev(simB, booted: false)], store: store)
    let report = snap.wouldBoot(udid: simB, set: nil)
    #expect(!report.allowed)
    #expect(report.exitCode == SimulatorWouldBootReport.exitBudgetFull)
    #expect(report.exitCode == 3)
    #expect(report.reason.contains("limit 2"))

    let mineIDs = SimulatorBudgetSnapshot.mine(leases: store.leases(),
                                               identity: AgentIdentity(agentName: "Agent", provider: "local", sessionID: "sess-1"),
                                               ancestors: [1234])
    #expect(mineIDs == [simA])
    let json = try hookObject(snap.hookJSON(mine: mineIDs, wouldBoot: report))
    let devices = try #require(json["devices"] as? [[String: Any]])
    #expect(devices.count == 1)
    let row = try #require(devices.first)
    #expect(row["udid"] as? String == simA)
    #expect(row["name"] as? String == "Sim 1")
    #expect(row["set"] as? String == "default")
    #expect(row["owned"] as? Bool == true)
    #expect(row["mine"] as? Bool == true)
    let owners = try #require(row["owners"] as? [[String: Any]])
    #expect(owners.count == 1)
    #expect(owners.first?["kind"] as? String == "lease")
    #expect(owners.first?["by"] as? String == "Agent")
    #expect(owners.first?["pid"] as? Int == Int(mine.pid))
    #expect((json["wouldBoot"] as? [String: Any])?["allowed"] as? Bool == false)
    #expect((json["canBoot"] as? [String: Any])?["default"] as? Bool == false)
    #expect((json["canBoot"] as? [String: Any])?["previews"] as? Bool == true)

    // An already booted device is always allowed (exit 0), whatever the budget says.
    let again = snap.wouldBoot(udid: simA, set: nil)
    #expect(again.alreadyBooted && again.allowed && again.exitCode == 0)
    // Previews still has its reserved slot.
    let previews = snap.wouldBoot(udid: nil, set: .previews)
    #expect(previews.set == .previews && previews.allowed && previews.exitCode == 0)
}

@Test func wouldBootCountsPreviewsAndInfersTheirSet() throws {
    let dir = tempDirectory()
    let store = LeaseStore(directory: dir)
    let snap = inspector(dir, processes: [previewProcess()])
        .snapshot(devices: [dev(simA, booted: true), dev(simB, booted: false)], store: store)
    #expect(snap.previews.count == 1 && snap.booted.count == 1)
    // Ceiling 2 is now used by one default device and one Previews device.
    let previews = snap.wouldBoot(udid: nil, set: .previews)
    #expect(!previews.allowed && previews.exitCode == 3)
    let byUDID = snap.wouldBoot(udid: previewUDID.lowercased(), set: nil)
    #expect(byUDID.set == .previews && byUDID.alreadyBooted && byUDID.exitCode == 0)

    let json = try hookObject(snap.hookJSON(mine: [], wouldBoot: previews))
    let booted = try #require(json["booted"] as? [String: Any])
    #expect(booted["previews"] as? Int == 1)
    #expect(booted["total"] as? Int == 2)
    #expect(booted["default"] as? Int == 1)
    let sets = (json["devices"] as? [[String: Any]] ?? []).compactMap { $0["set"] as? String }
    #expect(sets == ["default", "previews"])
    let defaultRow = (json["devices"] as? [[String: Any]])?.first
    // Unowned booted device: the hook may reuse it.
    #expect(defaultRow?["owned"] as? Bool == false)
    #expect(defaultRow?["mine"] as? Bool == false)
    #expect((defaultRow?["owners"] as? [Any])?.isEmpty == true)
}

@Test func unreadableClaimsMarkEveryDeviceOwnedFailSafe() throws {
    let dir = tempDirectory()
    let store = LeaseStore(directory: dir)
    let snap = inspector(dir, memoryGiB: 64, claims: [nil]).snapshot(devices: [dev(simA, booted: true)], store: store)
    let json = try hookObject(snap.hookJSON(mine: [], wouldBoot: snap.wouldBoot(udid: nil, set: nil)))
    let row = try #require((json["devices"] as? [[String: Any]])?.first)
    #expect(row["owned"] as? Bool == true)
    #expect((row["owners"] as? [[String: Any]])?.first?["kind"] as? String == "unreadableClaim")
    #expect(json["unreadableClaims"] as? Int == 1)
    #expect((json["wouldBoot"] as? [String: Any])?["allowed"] as? Bool == true)
}

@Test func mineUsesSessionOrAncestorButNotTemporaryPIDSessions() throws {
    let dir = tempDirectory()
    let store = LeaseStore(directory: dir)
    _ = try store.acquire(.init(udid: simA, owner: "a", ttl: 60, pid: 1,
                                identity: AgentIdentity(agentName: "A", provider: "local", sessionID: "pid-77")))
    _ = try store.acquire(.init(udid: simB, owner: "b", ttl: 60, pid: getpid()))
    let leases = store.leases()
    #expect(leases.count == 2)
    // A "pid-…" session ID is per-process, so it never matches another process's lease.
    #expect(SimulatorBudgetSnapshot.mine(leases: leases, identity: .init(agentName: "A", provider: "local", sessionID: "pid-77"),
                                         ancestors: [99]).isEmpty)
    #expect(SimulatorBudgetSnapshot.mine(leases: leases, identity: .init(agentName: "A", provider: "local", sessionID: "x"),
                                         ancestors: [99, getpid()]) == [simB])
    let processes = [SimulatorProcess(pid: 30, parent: 20, command: "gesturectl"), SimulatorProcess(pid: 20, parent: 10, command: "sh"),
                     SimulatorProcess(pid: 10, parent: 1, command: "agent")]
    #expect(SimulatorBudgetInspector.ancestors(of: 30, in: processes) == [30, 20, 10])
    #expect(SimulatorBudgetInspector.ancestors(of: 30, in: nil) == [30])
}

// MARK: - simulator-pilot CLI migration: built app discovery and recording helpers

private func makeApp(_ root: URL, _ relative: String, bundleID: String, modified: Date) throws {
    let app = root.appendingPathComponent(relative, isDirectory: true)
    try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
    let plist = try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": bundleID, "CFBundleName": app.deletingPathExtension().lastPathComponent,
                                                                      "CFBundleExecutable": app.deletingPathExtension().lastPathComponent],
                                                   format: .xml, options: 0)
    try plist.write(to: app.appendingPathComponent("Info.plist"))
    try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: app.path)
}

@Test func findBuiltAppsPicksNewestSimulatorBuildByBundleAndScheme() throws {
    let derived = tempDirectory(), custom = tempDirectory()
    let old = Date(timeIntervalSince1970: 1_700_000_000), new = Date(timeIntervalSince1970: 1_800_000_000)
    try makeApp(derived, "Sample-abcdef/Build/Products/Debug-iphonesimulator/Sample.app", bundleID: "com.example.sample", modified: old)
    try makeApp(custom, "sample/ui-tests/Build/Products/Release-iphonesimulator/Sample.app", bundleID: "com.example.sample", modified: new)
    // Device builds and other bundles are never picked; neither is anything below Intermediates.
    try makeApp(derived, "Sample-abcdef/Build/Products/Debug-iphoneos/Sample.app", bundleID: "com.example.sample", modified: new)
    try makeApp(derived, "Sample-abcdef/Build/Products/Debug-iphonesimulator/Other.app", bundleID: "com.example.other", modified: new)
    try makeApp(derived, "Sample-abcdef/Build/Intermediates.noindex/Products/Debug-iphonesimulator/Sample.app", bundleID: "com.example.sample", modified: new)

    let all = SimulatorDiagnostics.findBuiltApps(roots: [derived, custom], bundleID: "com.example.sample")
    #expect(all.count == 2)
    #expect(all.map(\.configuration) == ["Release", "Debug"])
    #expect(all.allSatisfy { $0.bundleID == "com.example.sample" && $0.path.path.contains("iphonesimulator") })
    // Scheme by DerivedData project folder (<Project>-<hash>) or by configuration.
    #expect(SimulatorDiagnostics.findBuiltApps(roots: [derived, custom], bundleID: "com.example.sample", scheme: "Sample").count == 2)
    #expect(SimulatorDiagnostics.findBuiltApps(roots: [derived, custom], scheme: "Release").map(\.configuration) == ["Release"])
    #expect(SimulatorDiagnostics.findBuiltApps(roots: [derived, custom], bundleID: "com.example.sample", scheme: "Nope").isEmpty)
    // Depth is bounded.
    #expect(SimulatorDiagnostics.findBuiltApps(roots: [custom], bundleID: "com.example.sample", maxDepth: 2).isEmpty)
    #expect(SimulatorDiagnostics.defaultBuildRoots(environment: ["GESTUREHUB_BUILD_ROOTS": "\(custom.path):\(derived.path)"]).prefix(2).map(\.path)
            == [custom.path, derived.path])
}

@Test func recordingHelpersRefuseUnbootedDevicesAndUseTheLitDisplay() {
    #expect(SimulatorDiagnostics.recordVideoArguments(udid: "U1", path: "/out/a.mov", codec: "h264", display: "2")
            == ["io", "U1", "recordVideo", "--codec=h264", "--display=2", "--force", "/out/a.mov"])
    #expect(SimulatorDiagnostics.recordVideoArguments(udid: "U1", path: "/out/a.mov")
            == ["io", "U1", "recordVideo", "--codec=hevc", "--force", "/out/a.mov"])
    #expect(throws: GestureHubError.self) { try SimulatorDiagnostics.requireBootedForRecording(udid: "U1", isBooted: false) }
    #expect(throws: GestureHubError.self) { try SimulatorDiagnostics.requireBootedForRecording(udid: "U1", isBooted: nil) }
    #expect(throws: Never.self) { try SimulatorDiagnostics.requireBootedForRecording(udid: "U1", isBooted: true) }
    #expect(throws: GestureHubError.self) {
        try SimulatorDiagnostics.recordVideo(udid: "U1", path: "/out/a.mov", seconds: 1, codec: "prores")
    }
}

@Test func restartRetainsItsBudgetSlot() throws {
    let dir = tempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let budget = inspector(dir), store = LeaseStore(directory: dir)
    let devices = [dev(simA, booted: true), dev(simB, booted: false)]
    try budget.checkCanBoot(devices: devices, store: store, excludingUDID: simA)
    #expect(throws: LeaseError.self) { try budget.checkCanBoot(devices: devices, store: store, excludingUDID: simB) }
    _ = try store.acquire(.init(udid: simA, owner: "test"))
    let failure = try #require(throws: LeaseError.self) {
        try budget.checkCanBoot(devices: [dev(simA, booted: false), dev(simB, booted: false)], store: store, excludingUDID: simB)
    }
    #expect(failure.localizedDescription.contains(simA))
}
