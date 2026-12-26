import Testing
import Foundation
import Darwin
import SimBridge
@testable import GestureCore
@testable import SimulatorEngine
@testable import SimulatorCoordination
@testable import GestureAutomationServer
@testable import GestureKit

// MARK: 도우미

private func tempDirectory(_ tag: String = "budget") -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gesturehub-\(tag)-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

private let gib: UInt64 = 1 << 30

private func testEnvironment(memoryGiB: UInt64 = 24, freeDiskGiB: Int64 = 200,
                             processes: [SimulatorProcess]? = [], claims: [Data?] = [],
                             alive: @escaping @Sendable (Int32) -> Bool = { _ in true }) -> SimulatorBudgetEnvironment {
    SimulatorBudgetEnvironment(memoryBytes: { memoryGiB * gib }, freeDiskBytes: { freeDiskGiB * Int64(gib) },
                               processes: { processes }, claimFiles: { claims }, isProcessAlive: alive, ownPID: 999_999)
}

private func device(_ udid: String, booted: Bool = true) -> SimulatorBudgetDevice {
    SimulatorBudgetDevice(udid: udid, name: "Sim \(udid)", isBooted: booted)
}

private func claim(udid: String, pid: Int = 4242, kind: String? = "simulator") -> Data {
    var dev: [String: Any] = ["id": udid]
    if let kind { dev["kind"] = kind }
    return try! JSONSerialization.data(withJSONObject: ["device": dev, "ownerPid": pid, "session": "s1", "workspace": "/x/proj"])
}

private let previewUDID = "11111111-2222-3333-4444-555555555555"
private func previewProcess(pid: Int32 = 500) -> SimulatorProcess {
    SimulatorProcess(pid: pid, parent: 1, command: "launchd_sim /var/example/Library/Developer/Xcode/UserData/Previews/Simulator Devices/\(previewUDID)/data/var/run")
}

private final class FakeDevice: GHSimDeviceInfo {
    private let fakeUDID: String
    private let fakeBooted: Bool
    init(_ udid: String, booted: Bool) {
        fakeUDID = udid
        fakeBooted = booted
        super.init()
    }
    override var udid: String { fakeUDID }
    override var name: String { "Fake \(fakeUDID)" }
    override var runtimeName: String { "iOS 27.0" }
    override var deviceTypeName: String { "iPhone Fake" }
    override var isBooted: Bool { fakeBooted }
}

private final class BootLog: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String] = []
    func add(_ s: String) { lock.lock(); items.append(s); lock.unlock() }
    var all: [String] { lock.lock(); defer { lock.unlock() }; return items }
}

// MARK: 예산 공식

@Test func ceilingFollowsMemoryAndDisk() {
    typealias P = SimulatorBudgetPolicy
    #expect(P.hardwareCeiling(memoryGiB: 8, freeDiskGiB: 500) == 1)
    #expect(P.hardwareCeiling(memoryGiB: 4, freeDiskGiB: 500) == 1)        // 최소 1
    #expect(P.hardwareCeiling(memoryGiB: 24, freeDiskGiB: 500) == 3)
    #expect(P.hardwareCeiling(memoryGiB: 64, freeDiskGiB: 500) == 8)
    #expect(P.hardwareCeiling(memoryGiB: 512, freeDiskGiB: 500) == 12)      // 최대 12
    #expect(P.hardwareCeiling(memoryGiB: 64, freeDiskGiB: 14) == 1)         // 디스크 < 15
    #expect(P.hardwareCeiling(memoryGiB: 64, freeDiskGiB: 15) == 2)
    #expect(P.hardwareCeiling(memoryGiB: 64, freeDiskGiB: 29) == 2)         // 디스크 < 30
    #expect(P.hardwareCeiling(memoryGiB: 64, freeDiskGiB: 30) == 8)
    #expect(P.hardwareCeiling(memoryGiB: 64, freeDiskGiB: nil) == 8)        // 디스크를 모르면 RAM만
    #expect(P.defaultMaxBooted(hardwareCeiling: 3) == 2)
    #expect(P.defaultMaxBooted(hardwareCeiling: 1) == 1)                    // 최소 1
    #expect(P.defaultMaxBooted(hardwareCeiling: 12) == 11)

    let limits = P().limits(memoryBytes: 24 * gib, freeDiskBytes: 200 * Int64(gib))
    #expect(limits.ceiling == 3 && limits.maxBooted == 2 && limits.memoryGiB == 24 && limits.automatic)
}

@Test func oneSlotStaysReservedForPreviews() {
    let store = LeaseStore(directory: tempDirectory("lease"))
    let inspector = SimulatorBudgetInspector(directory: tempDirectory(), environment: testEnvironment(memoryGiB: 24))  // 천장 3, 일반 2

    // 일반 기기 2대면 Previews가 없어도 더는 못 켠다(한 칸은 Previews 몫).
    var snap = inspector.snapshot(devices: [device("A"), device("B")], store: store)
    #expect(!snap.canBoot)
    #expect(snap.binding.booted == 2 && snap.binding.limit == 2)
    #expect(throws: LeaseError.self) { try inspector.checkCanBoot(devices: [device("A"), device("B")], store: store) }

    // 일반 1대 + Previews 1대는 아직 여유가 있다.
    let withPreview = SimulatorBudgetInspector(directory: tempDirectory(), environment: testEnvironment(memoryGiB: 24, processes: [previewProcess()]))
    snap = withPreview.snapshot(devices: [device("A")], store: store)
    #expect(snap.previews.map(\.udid) == [previewUDID.uppercased()] && snap.canBoot)

    // 일반 1대 + Previews 2대면 전체 천장(3)에 닿는다.
    let two = SimulatorBudgetInspector(directory: tempDirectory(), environment: testEnvironment(
        memoryGiB: 24, processes: [previewProcess(), previewProcess(pid: 501).with(udid: "99999999-2222-3333-4444-555555555555")]))
    snap = two.snapshot(devices: [device("A")], store: store)
    #expect(snap.totalBooted == 3 && !snap.canBoot)
    #expect(snap.binding.booted == 3 && snap.binding.limit == 3)

    // 한 대만 켜져 있으면 켤 수 있다.
    #expect(throws: Never.self) { try inspector.checkCanBoot(devices: [device("A"), device("B", booted: false)], store: store) }
}

private extension SimulatorProcess {
    func with(udid: String) -> SimulatorProcess {
        SimulatorProcess(pid: pid, parent: parent, command: command.replacingOccurrences(of: previewUDID, with: udid))
    }
}

// MARK: budget.json

@Test func overrideIsClampedAndPersisted() throws {
    let dir = tempDirectory()
    let url = SimulatorBudgetPolicy.fileURL(in: dir)
    #expect(url.lastPathComponent == "budget.json")
    #expect(SimulatorBudgetPolicy.load(from: url) == SimulatorBudgetPolicy())     // 없으면 자동

    try SimulatorBudgetPolicy(ceilingOverride: 4, idleShutdownSeconds: 900).save(to: url)
    let loaded = SimulatorBudgetPolicy.load(from: url)
    #expect(loaded.ceilingOverride == 4 && loaded.idleShutdownSeconds == 900)

    #expect(SimulatorBudgetPolicy(ceilingOverride: 99).ceilingOverride == 12)
    #expect(SimulatorBudgetPolicy(ceilingOverride: 0).ceilingOverride == 1)
    #expect(SimulatorBudgetPolicy(ceilingOverride: -5).ceilingOverride == 1)
    #expect(SimulatorBudgetPolicy(idleShutdownSeconds: 5).idleShutdownSeconds == 60)
    var mutated = SimulatorBudgetPolicy()
    mutated.ceilingOverride = 50
    #expect(mutated.ceilingOverride == 12)

    // 손으로 고친 범위 밖 값도 읽을 때 맞춘다. 틀린 형식은 그 값만 버린다.
    try Data(#"{"ceilingOverride": 100, "idleShutdownSeconds": "soon"}"#.utf8).write(to: url)
    let raw = SimulatorBudgetPolicy.load(from: url)
    #expect(raw.ceilingOverride == 12 && raw.idleShutdownSeconds == nil)
    try Data("not json".utf8).write(to: url)
    #expect(SimulatorBudgetPolicy.load(from: url) == SimulatorBudgetPolicy())

    // 덮어쓴 천장이 자원으로 정한 값 대신 쓰인다.
    let limits = SimulatorBudgetPolicy(ceilingOverride: 6).limits(memoryBytes: 8 * gib, freeDiskBytes: 5 * Int64(gib))
    #expect(limits.ceiling == 6 && limits.maxBooted == 5 && !limits.automatic)
}

// MARK: 다른 도구의 claim

@Test func unreadableClaimFilesCountAsOccupied() {
    let parsed = SimulatorBudgetInspector.agentDeviceOwners(
        files: [nil,                                                              // 읽지 못함
                Data("{ broken".utf8),                                            // 깨진 JSON
                Data(),                                                           // 빈 파일
                Data(#"{"device":{"id":"X"}}"#.utf8),                             // ownerPid 없음
                Data(#"{"device":{"id":"X"},"ownerPid":"12"}"#.utf8),             // 형식이 틀린 ownerPid
                Data(#"{"device":{"id":"X"},"ownerPid":true}"#.utf8),             // 불리언
                claim(udid: "good-udid", pid: 4242),                              // 정상, 살아 있음
                claim(udid: "dead-udid", pid: 31337),                             // 주인이 끝남 → 낡은 claim
                claim(udid: "watch", kind: "device")],                            // 시뮬레이터가 아님
        isAlive: { $0 == 4242 })
    #expect(parsed.unreadable == 6)
    #expect(parsed.owners.keys.sorted() == ["GOOD-UDID"])
    #expect(parsed.owners["GOOD-UDID"]?.first?.kind == .agentDevice)
    #expect(parsed.owners["GOOD-UDID"]?.first?.by == "s1 · proj")

    // 읽지 못한 claim이 하나라도 있으면 모든 기기가 점유다.
    let store = LeaseStore(directory: tempDirectory("lease"))
    let inspector = SimulatorBudgetInspector(directory: tempDirectory(), environment: testEnvironment(claims: [Data("oops".utf8)]))
    let snap = inspector.snapshot(devices: [device("A")], store: store)
    #expect(snap.unreadableClaims == 1 && snap.isOccupied("A") && snap.isOccupied("anything"))
    #expect(snap.signals(for: "A").contains { $0.kind == .unreadableClaim })
}

@Test func claimDirectoryReadingIsFailSafe() throws {
    let dir = tempDirectory("claims")
    #expect(SimulatorBudgetInspector.readClaimFiles(in: dir.appendingPathComponent("missing")).isEmpty)   // 폴더가 없으면 claim도 없다
    try Data("not json".utf8).write(to: dir.appendingPathComponent("corrupt.json"))
    try claim(udid: "AAA").write(to: dir.appendingPathComponent("ok.json"))
    try Data("ignored".utf8).write(to: dir.appendingPathComponent("notes.txt"))
    let locked = dir.appendingPathComponent("locked.json")
    try claim(udid: "BBB").write(to: locked)
    chmod(locked.path, 0o000)
    defer { chmod(locked.path, 0o644) }

    let files = SimulatorBudgetInspector.readClaimFiles(in: dir)
    #expect(files.count == 3)                                                   // json 셋(txt 제외)
    let parsed = SimulatorBudgetInspector.agentDeviceOwners(files: files, isAlive: { _ in true })
    let expectedUnreadable = geteuid() == 0 ? 1 : 2                            // root는 권한이 없어도 읽는다
    #expect(parsed.unreadable == expectedUnreadable)
    #expect(parsed.owners["AAA"] != nil)
}

@Test func processTableCluesAreFoundAndOwnTreeIsIgnored() {
    let udid = "AAAAAAAA-0000-0000-0000-000000000001"
    let processes = [
        SimulatorProcess(pid: 100, parent: 1, command: "/usr/bin/launchd_sim /x/Devices/\(udid)/data/var/run"),
        SimulatorProcess(pid: 101, parent: 100, command: "/x/data/Containers/Bundle/Application/ABC/MyAppUITests-Runner.app/MyAppUITests-Runner"),
        SimulatorProcess(pid: 102, parent: 100, command: "/x/data/Containers/Bundle/Application/ABC/Other.app/Other"),
        SimulatorProcess(pid: 200, parent: 1, command: "/usr/bin/xcodebuild test -destination id=\(udid.lowercased())"),
        SimulatorProcess(pid: 201, parent: 1, command: "xcrun simctl spawn \(udid) log stream"),
        SimulatorProcess(pid: 300, parent: 1, command: "zsh -c gesturectl tap --udid \(udid)"),   // 내 조상
        SimulatorProcess(pid: 301, parent: 300, command: "gesturectl tap --udid \(udid)"),       // 나
        SimulatorProcess(pid: 302, parent: 301, command: "xcrun simctl boot \(udid)"),           // 내 자손
        SimulatorProcess(pid: 400, parent: 1, command: "xcrun devicectl device info details \(udid)"),
    ]
    let signals = SimulatorBudgetInspector.processSignals(udids: [udid], processes: processes, ownPID: 301)[udid] ?? []
    #expect(signals.contains { $0.kind == .testRunner && $0.pid == 101 })
    #expect(signals.contains { $0.kind == .process && $0.by == "xcodebuild" && $0.pid == 200 })
    #expect(signals.contains { $0.kind == .process && $0.by == "xcrun" && $0.pid == 201 })
    #expect(!signals.contains { [102, 300, 301, 302, 400, 100].contains($0.pid ?? 0) })
    #expect(signals.count == 3)

    // ps를 읽지 못하면 모든 기기를 점유로 본다.
    let store = LeaseStore(directory: tempDirectory("lease"))
    let snap = SimulatorBudgetInspector(directory: tempDirectory(), environment: testEnvironment(processes: nil))
        .snapshot(devices: [device("A")], store: store)
    #expect(snap.processScanFailed && snap.isOccupied("A"))
}

// MARK: 유휴 종료

@Test func idleShutdownSparesPreviewsProtectedLeasedAndExternal() throws {
    let dir = tempDirectory()
    let store = LeaseStore(directory: tempDirectory("lease"))
    try SimulatorBudgetPolicy(idleShutdownSeconds: 120).save(to: SimulatorBudgetPolicy.fileURL(in: dir))
    _ = try store.acquire(.init(udid: "LEASED", owner: "agent-a", ttl: 3600))
    try store.protect(udid: "PROTECTED", note: "mine")

    let processes = [previewProcess(), SimulatorProcess(pid: 200, parent: 1, command: "xcodebuild test -destination id=XBUILD")]
    let inspector = SimulatorBudgetInspector(
        directory: dir, environment: testEnvironment(processes: processes, claims: [claim(udid: "AGENT")]))
    let devices = [device("IDLE"), device("LEASED"), device("PROTECTED"), device("XBUILD"), device("AGENT"),
                   SimulatorBudgetDevice(udid: previewUDID, name: "Xcode Previews", isBooted: true), device("OFF", booted: false)]
    let log = BootLog()
    let start = Date()

    // 처음 본 순간에는 시계만 시작한다.
    #expect(inspector.shutdownIdleDevices(devices: devices, store: store, now: start, shutdown: { log.add($0) }).isEmpty)
    #expect(inspector.shutdownIdleDevices(devices: devices, store: store, now: start.addingTimeInterval(119), shutdown: { log.add($0) }).isEmpty)
    let stopped = inspector.shutdownIdleDevices(devices: devices, store: store, now: start.addingTimeInterval(121), shutdown: { log.add($0) })
    #expect(stopped.map(\.udid) == ["IDLE"])
    #expect(log.all == ["IDLE"])

    // 읽지 못한 claim이 생기면 놀고 있어도 끄지 않는다.
    let unsure = SimulatorBudgetInspector(directory: dir, environment: testEnvironment(claims: [Data("??".utf8)]))
    #expect(unsure.shutdownIdleDevices(devices: [device("IDLE")], store: store, now: start.addingTimeInterval(9999), shutdown: { log.add($0) }).isEmpty)
    #expect(log.all == ["IDLE"])
}

@Test func idleShutdownIsOffWithoutPolicyAndClockResetsWhenBusy() throws {
    let store = LeaseStore(directory: tempDirectory("lease"))
    let log = BootLog()
    let off = SimulatorBudgetInspector(directory: tempDirectory(), environment: testEnvironment())
    #expect(off.shutdownIdleDevices(devices: [device("A")], store: store, now: Date().addingTimeInterval(99999), shutdown: { log.add($0) }).isEmpty)

    let dir = tempDirectory()
    try SimulatorBudgetPolicy(idleShutdownSeconds: 100).save(to: SimulatorBudgetPolicy.fileURL(in: dir))
    let inspector = SimulatorBudgetInspector(directory: dir, environment: testEnvironment())
    let t0 = Date()
    _ = inspector.shutdownIdleDevices(devices: [device("A")], store: store, now: t0, shutdown: { log.add($0) })
    let lease = try store.acquire(.init(udid: "A", owner: "busy", ttl: 3600))          // 중간에 쓰이면 시계가 멈춘다
    _ = inspector.shutdownIdleDevices(devices: [device("A")], store: store, now: t0.addingTimeInterval(90), shutdown: { log.add($0) })
    try store.release(token: lease.token)
    #expect(inspector.shutdownIdleDevices(devices: [device("A")], store: store, now: t0.addingTimeInterval(150), shutdown: { log.add($0) }).isEmpty)
    #expect(log.all.isEmpty)
}

// MARK: DevicePool 예산

@Test func poolBlocksBootWhenBudgetIsFull() throws {
    let store = LeaseStore(directory: tempDirectory("lease"))
    _ = try store.acquire(.init(udid: "BUSY", owner: "someone", ttl: 3600))              // 켜진 기기는 다른 사람이 빌림
    let devices: [GHSimDeviceInfo] = [FakeDevice("BUSY", booted: true), FakeDevice("OFF", booted: false)]
    let inspector = SimulatorBudgetInspector(directory: tempDirectory(), environment: testEnvironment(memoryGiB: 8))   // 천장 1
    let log = BootLog()
    let options = DevicePool.Options(budgetCheck: { devs, store in
        try inspector.checkCanBoot(devices: devs.map(SimulatorBudgetDevice.init), store: store)
    })

    do {
        _ = try DevicePool.acquire(listDevices: { devices }, bootDevice: { log.add($0) }, store: store,
                                   query: DeviceQuery(name: "Fake"), template: .init(udid: "", owner: "me", ttl: 60), options: options)
        Issue.record("예산이 찼는데 기기를 켰다")
    } catch LeaseError.budgetExceeded(let booted, let limit, _) {
        #expect(booted == 1 && limit == 1)
    }
    #expect(log.all.isEmpty)
    #expect(store.lease(for: "OFF") == nil)                                               // 임시 임대는 풀렸다

    // 예산 확인을 끄면 켠다.
    var unlimited = options
    unlimited.enforceBudget = false
    let lease = try DevicePool.acquire(listDevices: { devices }, bootDevice: { log.add($0) }, store: store,
                                       query: DeviceQuery(name: "Fake"), template: .init(udid: "", owner: "me", ttl: 60), options: unlimited)
    #expect(lease.udid == "OFF" && log.all == ["OFF"])
}

@Test func poolStillHandsOutBootedIdleDeviceWhenBudgetIsFull() throws {
    let store = LeaseStore(directory: tempDirectory("lease"))
    let devices: [GHSimDeviceInfo] = [FakeDevice("IDLE", booted: true), FakeDevice("OFF", booted: false)]
    let log = BootLog()
    // 기본 점검기(천장 1짜리 예산 파일)로도 이미 켜진 기기는 막지 않는다.
    let dir = store.directory
    try SimulatorBudgetPolicy(ceilingOverride: 1).save(to: SimulatorBudgetPolicy.fileURL(in: dir))
    let alwaysFull = DevicePool.Options(budgetCheck: { _, _ in throw LeaseError.budgetExceeded(booted: 1, limit: 1, detail: "full") })
    let lease = try DevicePool.acquire(listDevices: { devices }, bootDevice: { log.add($0) }, store: store,
                                       query: DeviceQuery(name: "Fake"), template: .init(udid: "", owner: "me", ttl: 60), options: alwaysFull)
    #expect(lease.udid == "IDLE")
    #expect(log.all.isEmpty)
}

@Test func poolBootsWhenBudgetHasRoom() throws {
    let store = LeaseStore(directory: tempDirectory("lease"))
    let devices: [GHSimDeviceInfo] = [FakeDevice("OFF", booted: false)]
    let log = BootLog()
    let inspector = SimulatorBudgetInspector(directory: tempDirectory(), environment: testEnvironment(memoryGiB: 64))
    let options = DevicePool.Options(budgetCheck: { devs, store in
        try inspector.checkCanBoot(devices: devs.map(SimulatorBudgetDevice.init), store: store)
    })
    let lease = try DevicePool.acquire(listDevices: { devices }, bootDevice: { log.add($0) }, store: store,
                                       query: DeviceQuery(name: "Fake"), template: .init(udid: "", owner: "me", ttl: 60), options: options)
    #expect(lease.udid == "OFF" && log.all == ["OFF"])
}

// MARK: 신원

@Test func identityIsDetectedFromEnvironment() throws {
    let repo = tempDirectory("repo")
    try FileManager.default.createDirectory(at: repo.appendingPathComponent(".git"), withIntermediateDirectories: true)
    let nested = repo.appendingPathComponent("Sources/Deep")
    try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)

    let claude = AgentIdentity.detectedFromEnvironment(env: ["CLAUDECODE": "1", "CLAUDE_CODE_SESSION_ID": "sess-1"], cwd: nested.path)
    #expect(claude.agentName == "Claude Code" && claude.provider == "Anthropic" && claude.sessionID == "sess-1")
    #expect(claude.project == repo.lastPathComponent)                                      // git 저장소 뿌리 이름

    let host = AgentIdentity.detectedFromEnvironment(
        env: ["CLAUDE_CODE_HOST_SESSION_ID": "host-9", "CLAUDE_CODE_SESSION_ID": "sess-1"], cwd: repo.path)
    #expect(host.sessionID == "host-9")

    let codex = AgentIdentity.detectedFromEnvironment(env: ["CODEX_THREAD_ID": "thr-7"], cwd: repo.path)
    #expect(codex.agentName == "Codex" && codex.provider == "OpenAI" && codex.sessionID == "thr-7")

    let paseo = AgentIdentity.detectedFromEnvironment(
        env: ["CLAUDECODE": "1", "CLAUDE_CODE_SESSION_ID": "sess-1", "PASEO_AGENT_ID": "agent-42"], cwd: repo.path)
    #expect(paseo.agentName == "Claude Code via Paseo" && paseo.sessionID == "agent-42" && paseo.provider == "Anthropic")
    #expect(AgentIdentity.detectedFromEnvironment(env: ["PASEO_AGENT_ID": "a1"], cwd: repo.path).agentName == "Paseo")

    let agy = AgentIdentity.detectedFromEnvironment(env: ["ANTIGRAVITY_SESSION_ID": "ag-3"], cwd: repo.path)
    #expect(agy.agentName == "Antigravity" && agy.provider == "Google" && agy.sessionID == "ag-3")

    // CLAUDE_PROJECT_DIR이 작업 폴더보다 앞선다.
    let override = AgentIdentity.detectedFromEnvironment(env: ["CLAUDECODE": "1", "CLAUDE_PROJECT_DIR": repo.path], cwd: "/")
    #expect(override.project == repo.lastPathComponent)

    let plain = AgentIdentity.detectedFromEnvironment(env: [:], cwd: "/")
    #expect(plain.agentName == "terminal" && plain.provider == "local" && plain.project.isEmpty && plain.sessionID.hasPrefix("pid-"))
    #expect(claude.matches(owner: "sess-1") && claude.matches(owner: "Claude Code") && !claude.matches(owner: "") && !claude.matches(owner: "other"))
}

@Test func leaseKeepsIdentityAndOldRecordsStillDecode() throws {
    let store = LeaseStore(directory: tempDirectory("lease"))
    let me = AgentIdentity(agentName: "Codex", provider: "OpenAI", project: "proj", sessionID: "s-1")
    let created = try store.acquire(.init(udid: "D1", owner: "codex", ttl: 10, identity: me))
    #expect(created.identity == me)
    let renewed = try store.acquire(.init(udid: "D1", owner: "codex", ttl: 100))           // 신원 없이 늘려도 남는다
    #expect(renewed.identity == me && renewed.token == created.token)
    #expect(store.lease(for: "D1")?.identity == me)
    let noIdentity = try store.acquire(.init(udid: "D2", owner: "x", ttl: 10))
    #expect(noIdentity.identity == nil)

    // identity 키가 없는 예전 기록.
    let json = #"{"udid":"D","token":"t","owner":"o","kind":"agent","pid":0,"acquiredAt":"2026-01-01T00:00:00Z","expiresAt":"2026-01-01T00:10:00Z","renewedAt":"2026-01-01T00:00:00Z"}"#
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let old = try decoder.decode(DeviceLease.self, from: Data(json.utf8))
    #expect(old.identity == nil && old.owner == "o")
}

// MARK: 넘김

@Test func handoffRequestDeclineAndReleaseRoundTrip() throws {
    let dir = tempDirectory("handoff")
    let store = HandoffStore(directory: dir)
    let holder = AgentIdentity(agentName: "Claude Code", provider: "Anthropic", project: "app", sessionID: "holder-1")
    let asker = AgentIdentity(agentName: "Codex", provider: "OpenAI", project: "tests", sessionID: "asker-1")

    #expect(throws: HandoffError.self) { try store.requestHandoff(udid: "D1", from: asker, reason: "x") }   // 빌린 사람이 없다
    let lease = try store.leases.acquire(.init(udid: "D1", owner: "holder-1", ttl: 600, identity: holder))
    #expect(throws: HandoffError.self) { try store.requestHandoff(udid: "D1", from: holder) }              // 자기 기기

    let request = try store.requestHandoff(udid: "D1", from: asker, reason: "UI 테스트 필요")
    #expect(request.status == .pending && request.holderOwner == "holder-1")
    #expect(try store.requestHandoff(udid: "D1", from: asker, reason: "다시").id == request.id)             // 같은 요청자는 갱신
    #expect(store.requests().count == 1)

    // 주인은 요청을 알림으로 받는다. 요청자는 아직 받을 것이 없다.
    let forHolder = store.pendingNotices(forOwner: "holder-1")
    #expect(forHolder.count == 1 && forHolder[0].kind == .requested && forHolder[0].counterpart == asker)
    #expect(forHolder[0].message.contains("다시"))
    #expect(store.pendingNotices(forOwner: "asker-1").isEmpty)

    // 다른 프로세스가 같은 파일을 읽어도 같은 상태다.
    #expect(HandoffStore(directory: dir).requests().first?.id == request.id)

    // 거절.
    let declined = try store.declineHandoff(requestID: request.id, by: holder, note: "10분 뒤")
    #expect(declined.status == .declined && declined.note == "10분 뒤" && declined.resolvedBy == holder)
    #expect(store.pendingNotices(forOwner: "holder-1").isEmpty)
    let refused = store.pendingNotices(forOwner: "asker-1")
    #expect(refused.count == 1 && refused[0].kind == .declined && refused[0].message.contains("10분 뒤"))
    #expect(throws: HandoffError.self) { try store.declineHandoff(requestID: request.id, by: holder) }       // 이미 처리됨
    #expect(throws: HandoffError.self) { try store.declineHandoff(requestID: "nope", by: holder) }

    // 새 요청을 풀어 준다.
    let second = try store.requestHandoff(udid: "D1", from: asker, reason: "급함")
    #expect(second.id != request.id)
    let released = try store.releaseTo(token: lease.token, recipientOwner: "asker-1")
    #expect(released.udid == "D1" && store.leases.lease(for: "D1") == nil)
    let granted = store.pendingNotices(forOwner: "asker-1").filter { $0.kind == .released }
    #expect(granted.count == 1 && granted[0].requestID == second.id && granted[0].counterpart == holder)
    #expect(store.requests().first { $0.id == second.id }?.status == .released)
    let taken = try store.leases.acquire(.init(udid: "D1", owner: "asker-1", ttl: 60, identity: asker))
    #expect(taken.identity == asker)

    #expect(throws: LeaseError.self) { try store.releaseTo(token: lease.token, recipientOwner: "asker-1") }  // 이미 풀린 토큰
}

@Test("device-S14 keeps the lease without a matching handoff request and sends no notice")
func releaseWithoutPriorRequestStillNotifiesRecipient() throws {
    let store = HandoffStore(directory: tempDirectory("handoff"))
    let lease = try store.leases.acquire(.init(udid: "D9", owner: "giver", ttl: 600))
    #expect(throws: GestureHubError.self) { try store.releaseTo(token: lease.token, recipientOwner: "friend") }
    #expect(store.leases.lease(for: "D9")?.token == lease.token)
    let notices = store.pendingNotices(forOwner: "friend")
    #expect(notices.isEmpty)
}
