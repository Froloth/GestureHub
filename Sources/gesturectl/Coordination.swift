import Foundation
import Darwin
import GestureKit
import HubCatalog
import SimBridge

// 에이전트 여럿이 같은 기기를 함께 쓰지 않게 하는 명령(lease, protect, pool)과 공용 도우미.

func agentName(_ option: String?) -> String {
    let pid = getppid()
    return CommandIdentity.owner(option, environment: environment("GESTUREHUB_AGENT"), parent: processName(pid) ?? "?", pid: pid)
}

/// The recorder supplies only the synthetic SIM-A in its isolated directory. Never open the Mac's inventory there.
var recordingInventory: Bool {
    #if DEBUG
    if environment("GESTUREHUB_TEST_INVENTORY") == "SIM-A", let dir = environment("GESTUREHUB_STATE_DIR") {
        return URL(fileURLWithPath: dir).lastPathComponent.hasPrefix("device-cli-")
    }
    #endif
    return false
}

func commandUDID(_ value: String, changing: Bool, hub: () throws -> SimulatorHub) throws -> String {
    if recordingInventory {
        let device = SimulatorCommandLine.Device(udid: "SIM-A", name: "Fixture", isBooted: false, runtimeName: "iOS")
        return try resolveSimulator(value, in: [device], changing: changing).udid
    }
    return try resolveSimulator(value, in: hub().devices(), changing: changing).udid
}

func processName(_ pid: Int32) -> String? {
    var info = kinfo_proc()
    var size = MemoryLayout<kinfo_proc>.stride
    var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
    guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
    return withUnsafePointer(to: &info.kp_proc.p_comm) {
        $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXCOMLEN) + 1) { String(cString: $0) }
    }
}

func leaseJSON(_ lease: DeviceLease, device: GHSimDeviceInfo? = nil) -> [String: Any] {
    GestureMCPServer.leaseJSON(lease, device: device)
}

func printJSON(_ object: Any) {
    print(GestureMCPServer.compactJSON(object))
}

func describe(_ lease: DeviceLease, token: String? = nil) -> String {
    let kind: String
    switch lease.kind {
    case .agent: kind = "에이전트"
    case .command: kind = "명령"
    case .human: kind = "사람"
    }
    return "\(lease.owner) [\(kind)] \(lease.purpose ?? "")  남은 \(Int(max(0, lease.remaining)))초" + (lease.token == token ? "  token=\(lease.token)" : "")
}

/// lease / protect / unprotect / pool 명령. 처리했으면 true.
func runCoordinationCommand(_ call: CommandCall, hub: () throws -> SimulatorHub, udidOption: String?, owner: String,
                            json: Bool, wait: Double?, token: String?, force: Bool) throws -> Bool {
    let command = call.words[0], fields = call.arguments
    func filters() throws -> DeviceQuery {
        try DeviceQuery(name: fields.value("name"), runtime: fields.value("runtime"), family: fields.value("family"))
    }
    let store = LeaseStore.shared
    if command != "budget" { try store.checkReadable() }
    func device(_ udid: String) -> GHSimDeviceInfo? {
        recordingInventory ? nil : (try? hub())?.devices().first { $0.udid == udid }
    }
    func listed(_ lease: DeviceLease) -> [String: Any] {
        GestureMCPServer.leaseJSON(lease, device: device(lease.udid), includeToken: lease.token == token)
    }

    switch command {
    case "lease":
        let sub = call.words.dropFirst().first ?? "list"
        switch sub {
        case "acquire":
            let purpose: String? = try fields.value("purpose")
            let pidOption = try fields.require("pid", as: Int.self)
            let boot: Bool = try fields.require("boot"), create: Bool = try fields.require("create")
            let ttl: Double = try fields.require("ttl_seconds")
            var request = LeaseStore.Request(udid: udidOption ?? "", owner: owner, purpose: purpose, kind: .agent,
                                             ttl: ttl, pid: Int32(pidOption), wait: wait ?? 0,
                                             identity: CommandIdentity.agent(owner: owner))
            let lease: DeviceLease
            if let udidOption {
                request.udid = udidOption
                lease = try DevicePool.acquireDirect(request, store: store, cancel: Interrupt.cancel) { id in
                    if boot, device(id)?.isBooted == false { try DevicePool.boot(udid: id, cancel: Interrupt.cancel) }
                }
            } else {
                let query = try filters()
                lease = try DevicePool.acquire(hub: try hub(), store: store, query: query, template: request,
                                               options: .init(boot: boot, create: create), cancel: Interrupt.cancel,
                                               log: { if !json { print("▸ \($0)") } })
            }
            if !recordingInventory { SimulatorFreezeManager.shared.thawIfNeeded(udid: lease.udid) }
            if json {
                printJSON(leaseJSON(lease, device: device(lease.udid)))
            } else {
                let d = device(lease.udid)
                print("빌림: \(d?.name ?? lease.udid) (\(d?.runtimeName ?? "")) \(lease.udid)")
                print("token: \(lease.token)")
                print("이후 명령에 --lease \(lease.token) 또는 GESTUREHUB_LEASE=\(lease.token)를 주세요. 다 쓰면 gesturectl lease release --lease \(lease.token)")
            }
        case "release":
            if let token {
                let lease = try store.release(token: token)
                if json { printJSON(["released": lease != nil, "token": token]) }
                else { print(lease == nil ? "이미 풀린 임대입니다" : "풀었습니다: \(lease!.udid)") }
            } else if let udidOption, force {
                let lease = try store.forceRelease(udid: udidOption)
                if json { printJSON(["released": lease != nil, "udid": udidOption]) }
                else { print(lease == nil ? "임대가 없었습니다" : "강제로 풀었습니다: \(describe(lease!))") }
            } else {
                throw CLIError(description: "lease release에는 --lease <token>, 또는 --udid <UDID> --force가 필요합니다")
            }
        case "renew":
            guard let token else { throw CLIError(description: "lease renew에는 --lease <token>이 필요합니다") }
            let lease = try store.renew(token: token, ttl: fields.require("ttl_seconds"))
            if json { printJSON(leaseJSON(lease)) } else { print("늘렸습니다: 남은 \(Int(lease.remaining))초") }
        case "status":
            guard let udid = udidOption ?? token.flatMap({ store.lease(token: $0)?.udid }) else {
                throw CLIError(description: "lease status에는 --udid 또는 --lease가 필요합니다")
            }
            let lease = store.lease(for: udid)
            let q = store.queue(for: udid)
            if json {
                printJSON(["udid": udid, "leased": lease != nil, "protected": store.isProtected(udid),
                           "waiting": q.count, "queue": q.map(GestureMCPServer.queueEntryJSON),
                           "lease": lease.map { GestureMCPServer.leaseJSON($0, includeToken: $0.token == token) } ?? NSNull()])
            } else {
                var summary = lease.map { describe($0, token: token) } ?? (store.isProtected(udid) ? "보호 기기" : "비어 있음")
                if !q.isEmpty { summary += "  (대기 \(q.count)개)" }
                print(summary)
            }
        case "list":
            let leases = store.leases()
            if json {
                printJSON(leases.map(listed))
            } else if leases.isEmpty {
                print("빌린 기기가 없습니다")
            } else {
                for lease in leases { print("\(device(lease.udid)?.name ?? lease.udid)\t\(describe(lease, token: token))") }
            }
        default:
            throw CLIError(description: "lease 하위 명령: acquire | release | renew | status | list")
        }
        return true

    case "sessions":
        let active = SessionPresenceStore.shared.activeSessions()
        let leases = store.leases()
        let queues = store.allQueues()
        let queueEntries = queues.values.flatMap { $0 }.sorted { ($0.udid, $0.position) < ($1.udid, $1.position) }
        if json {
            printJSON([
                "sessions": active.map(GestureMCPServer.sessionRecordJSON),
                "leases": leases.map(listed),
                "queues": queueEntries.map(GestureMCPServer.queueEntryJSON),
            ])
        } else if active.isEmpty && leases.isEmpty {
            print("활성 에이전트 세션과 기기 임대가 없습니다")
        } else {
            if !active.isEmpty {
                print("활성 에이전트 세션 (\(active.count)개):")
                for s in active {
                    print("  - \(s.identity.label) (PID \(s.pid)) [\(s.state.summary)]")
                }
            }
            if !leases.isEmpty {
                print("기기 임대 (\(leases.count)개):")
                for lease in leases {
                    print("  - \(device(lease.udid)?.name ?? lease.udid): \(describe(lease, token: token))")
                }
            }
            if !queueEntries.isEmpty {
                print("사용 대기열 (\(queueEntries.count)개):")
                for entry in queueEntries {
                    print("  - #\(entry.position) \(device(entry.udid)?.name ?? entry.udid): \(entry.label) (PID \(entry.pid))")
                }
            }
        }
        return true

    case "queue":
        let queues = store.allQueues()
        let filtered: [String: [LeaseQueueEntry]]
        if let udidOption {
            filtered = queues[udidOption.uppercased()].map { [udidOption: $0] } ?? [:]
        } else {
            filtered = queues
        }
        let entries = filtered.values.flatMap { $0 }.sorted { ($0.udid, $0.position) < ($1.udid, $1.position) }
        if json {
            printJSON(["queues": entries.map(GestureMCPServer.queueEntryJSON)])
        } else if entries.isEmpty {
            print("대기 중인 에이전트가 없습니다")
        } else {
            for entry in entries {
                let name = device(entry.udid)?.name ?? entry.udid
                let purposeText = entry.purpose.map { " (\($0))" } ?? ""
                print("#\(entry.position)\t\(name)\t\(entry.label)\tPID \(entry.pid)\(purposeText)")
            }
        }
        return true

    case "protect", "unprotect":
        guard let udid = udidOption else { throw CLIError(description: "\(command)에는 --udid <UDID>가 필요합니다") }
        if command == "protect" { try store.protect(udid: udid, note: fields.value("note")) } else { try store.unprotect(udid: udid) }
        if json { printJSON(["udid": udid, "protected": command == "protect"]) }
        else { print(command == "protect" ? "보호 기기로 지정했습니다. 에이전트는 이 기기를 빌릴 수 없습니다: \(udid)" : "보호를 풀었습니다: \(udid)") }
        return true

    case "budget":
        let wouldBoot: Bool = try fields.require("would_boot")
        let setRaw: String? = try fields.value("set")
        if wouldBoot {
            try runWouldBoot(hub: hub, udid: udidOption, setRaw: setRaw)
            return true
        }
        let snapshot = SimulatorBudgetInspector.shared.snapshot(hub: try hub(), store: .shared)
        if json {
            let l = snapshot.limits
            var out: [String: Any] = ["limits": ["ceiling": l.ceiling, "maxBooted": l.maxBooted, "memoryGiB": l.memoryGiB,
                                  "freeDiskGiB": l.freeDiskGiB.map { $0 as Any } ?? NSNull(), "automatic": l.automatic],
                       "booted": snapshot.booted.map { ["udid": $0.udid, "name": $0.name,
                                                        "owners": snapshot.signals(for: $0.udid).map { "\($0.kind.rawValue):\($0.by)" }] },
                       "previews": snapshot.previews.map { ["udid": $0.udid, "name": $0.name] },
                       "totalBooted": snapshot.totalBooted, "canBoot": snapshot.canBoot,
                       "unreadableClaims": snapshot.unreadableClaims, "processScanFailed": snapshot.processScanFailed]
            if !snapshot.leasedOff.isEmpty { out["leasedOff"] = snapshot.leasedOff }
            printJSON(out)
        } else {
            let l = snapshot.limits
            print("켜진 시뮬레이터 \(snapshot.totalBooted)대 · 한도 \(l.ceiling)대(일반 \(l.maxBooted)대) · \(snapshot.canBoot ? "더 켤 수 있음" : "꽉 참")")
            print(snapshot.detail)
            if !snapshot.leasedOff.isEmpty { print("꺼져 있는 임대 기기: " + snapshot.leasedOff.joined(separator: ", ")) }
        }
        return true

    case "handoff":
        let store = HandoffStore.shared
        let me = CommandIdentity.agent(owner: owner)
        let sub = call.words.dropFirst().first ?? "list"
        func show(_ r: HandoffRequest) {
            if json { printJSON(GestureMCPServer.jsonObject(r)) }
            else { print("\(r.id)  \(r.status.rawValue)  \(r.udid)  \(r.from.label)\(r.reason.map { " - \($0)" } ?? "")") }
        }
        switch sub {
        case "list":
            let requests = store.requests()
            if json { printJSON(requests.map(GestureMCPServer.jsonObject)) }
            else if requests.isEmpty { print("넘김 요청이 없습니다") }
            else { requests.forEach(show) }
        case "notices":
            var seen = Set<String>()
            let notices = (store.pendingNotices(forOwner: owner) + store.pendingNotices(forOwner: me.sessionID)).filter { seen.insert($0.id).inserted }
            if json { printJSON(notices.map(GestureMCPServer.jsonObject)) }
            else if notices.isEmpty { print("알림이 없습니다") }
            else { notices.forEach { print("[\($0.kind.rawValue)] \($0.message)  (\($0.requestID))") } }
        case "request":
            guard let udid = udidOption else { throw CLIError(description: "handoff request --udid <UDID> [--note 이유]") }
            show(try store.requestHandoff(udid: udid, from: me, reason: fields.value("note")))
        case "decline":
            let id: String = try fields.require("request_id")
            show(try store.declineHandoff(requestID: id, by: me, note: fields.value("note")))
        case "release":
            let recipient: String = try fields.require("to")
            guard let leaseToken = token else {
                throw CLIError(description: "handoff release --lease <token> --recipient <받는 에이전트>")
            }
            let lease = try store.releaseTo(token: leaseToken, recipientOwner: recipient)
            if json { printJSON(["released": lease.udid, "to": recipient]) } else { print("풀고 \(recipient)에게 알렸습니다: \(lease.udid)") }
        default:
            throw CLIError(description: "handoff 하위 명령: list | notices | request | decline | release")
        }
        return true

    case "pool":
        let sub = call.words.dropFirst().first ?? "status"
        switch sub {
        case "list":
            let pool = store.poolDevices()
            if json { printJSON(pool.map { ["udid": $0.udid, "name": $0.name, "createdBy": $0.createdBy] }) }
            else if pool.isEmpty { print("GestureHub가 만든 풀 기기가 없습니다") }
            else { for p in pool { print("\(p.name)\t\(p.udid)\t만든 이: \(p.createdBy)") } }
        case "status":
            let st = WarmPoolManager.status(hub: try hub(), store: store)
            if json { printJSON(GestureMCPServer.jsonObject(st)) }
            else if st.devices.isEmpty { print("웜 풀 기기가 없습니다 (`gesturectl pool up 2`로 생성 가능)") }
            else {
                print("웜 풀 총 \(st.totalCount)대 · 부팅된 미임대 \(st.idleWarmCount)대 · 임대 중 \(st.leasedCount)대")
                for d in st.devices {
                    let badge = d.leasedBy.map { "사용 중(\($0))" } ?? (d.frozen ? "일시정지" : (d.booted ? "실행 중" : "종료됨"))
                    print("  \(d.name)\t\(d.runtime)\t\(d.udid)\t[\(badge)]")
                }
            }
        case "up":
            let n: Int = try fields.require("pool_size")
            let q = try filters()
            let st = try WarmPoolManager.up(count: n, query: q, owner: owner, hub: try hub(), store: store, cancel: Interrupt.cancel)
            if json { printJSON(GestureMCPServer.jsonObject(st)) }
            else { print("웜 풀 준비 완료: 총 \(st.totalCount)대 (부팅된 미임대 \(st.idleWarmCount)대)") }
        case "take":
            let q = try filters()
            let lease = try WarmPoolManager.take(query: q, owner: owner, identity: CommandIdentity.agent(owner: owner), ttl: fields.require("ttl_seconds"), wait: wait ?? 30, hub: try hub(), store: store, cancel: Interrupt.cancel)
            if json { printJSON(leaseJSON(lease, device: device(lease.udid))) }
            else {
                print("웜 풀 즉시 할당: \(device(lease.udid)?.name ?? lease.udid) (\(lease.udid))")
                print("token: \(lease.token)")
            }
        case "release":
            if udidOption != nil && token == nil && !force { throw CLIError(description: "pool release by UDID requires --force") }
            let rel = try WarmPoolManager.release(token: token, udid: udidOption, force: force, store: store)
            if json { printJSON(["released": rel as Any? ?? NSNull()]) }
            else { print(rel.map { "임대 반환 완료: \($0)" } ?? "반환할 임대가 없습니다") }
        case "down":
            let del: Bool = try fields.require("delete")
            var released: [String] = []
            let n = try WarmPoolManager.down(deleteDevices: del, hub: try hub(), store: store, token: token,
                                            inherited: call.common.value("lease", as: String.self) == nil, force: force, owner: owner, cancel: Interrupt.cancel) {
                released.append($0.udid)
            }
            if json { printJSON(["stopped": n, "deleted": del, "released": released]) }
            else { print("웜 풀 \(n)대 \(del ? "삭제" : "종료") 완료") }
        case "prune":
            let removed = try DevicePool.prune(hub: try hub(), store: store, cancel: Interrupt.cancel, owner: owner) { id in
                if SimulatorFreezeManager.shared.isFrozen(udid: id), try SimulatorFreezeManager.shared.thaw(udid: id).frozen {
                    throw GestureHubError("Simulator \(id) is still paused.")
                }
            }
            if json { printJSON(removed.map { $0.udid }) } else { print("지운 풀 기기 \(removed.count)대") }
        default:
            throw CLIError(description: "pool 하위 명령: status | list | up | take | release | down | prune")
        }
        return true

    default:
        return false
    }
}

/// `budget --would-boot`: the host PreToolUse budget hook reads the JSON and the exit code (0 allowed, 3 full).
/// The output is always one line of JSON (with or without `--json`) so a text reply never reads as "allowed".
private func runWouldBoot(hub: () throws -> SimulatorHub, udid: String?, setRaw: String?) throws {
    var set: SimulatorBootSet?
    if let setRaw {
        guard let parsed = SimulatorBootSet(rawValue: setRaw) else {
            throw CLIError(description: "--set은 default 또는 previews입니다")
        }
        set = parsed
    }
    let store = LeaseStore.shared
    let snapshot: SimulatorBudgetSnapshot
    if recordingInventory {
        let full = environment("GESTUREHUB_TEST_BUDGET") == "full"
        let devices: [SimulatorBudgetDevice] = full ? [
            .init(udid: "SIM-A", name: "Fixture", isBooted: true),
            .init(udid: "SIM-B", name: "Already running", isBooted: true, isPreviews: true)
        ] : []
        let environment = SimulatorBudgetEnvironment(memoryBytes: { 16 << 30 }, freeDiskBytes: { 200 << 30 },
            processes: { [] }, claimFiles: { [] }, isProcessAlive: { _ in false }, ownPID: 999_999)
        snapshot = SimulatorBudgetInspector(directory: store.directory, environment: environment).snapshot(devices: devices, store: store)
    } else {
        snapshot = try SimulatorBudgetInspector.shared.snapshot(hub: hub(), store: store)
    }
    let report = snapshot.wouldBoot(udid: udid, set: set)
    let ancestors: Set<Int32> = recordingInventory ? [] : SimulatorBudgetInspector.ancestors(of: getpid(), in: SimulatorBudgetInspector.readProcesses())
    let mine = SimulatorBudgetSnapshot.mine(leases: store.leases(), identity: .detectedFromEnvironment(), ancestors: ancestors)
    printJSON(snapshot.hookJSON(mine: mine, wouldBoot: report))
    fflush(stdout)
    if report.exitCode != SimulatorWouldBootReport.exitAllowed { exit(report.exitCode) }
}
