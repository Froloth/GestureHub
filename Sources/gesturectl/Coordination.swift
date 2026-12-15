import Foundation
import Darwin
import GestureKit
import SimBridge

// 에이전트 여럿이 같은 기기를 함께 쓰지 않게 하는 명령(lease, protect, pool)과 공용 도우미.

/// 이 명령을 부른 에이전트 이름. GESTUREHUB_AGENT > --owner > 부모 프로세스 이름.
func agentName(_ option: String?) -> String {
    if let option, !option.isEmpty { return option }
    if let env = ProcessInfo.processInfo.environment["GESTUREHUB_AGENT"], !env.isEmpty { return env }
    let parent = processName(getppid()) ?? "?"
    return "gesturectl(\(parent))"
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

func describe(_ lease: DeviceLease) -> String {
    let kind: String
    switch lease.kind {
    case .agent: kind = "에이전트"
    case .command: kind = "명령"
    case .human: kind = "사람"
    }
    return "\(lease.owner) [\(kind)] \(lease.purpose ?? "")  남은 \(Int(max(0, lease.remaining)))초  token=\(lease.token)"
}

/// lease / protect / unprotect / pool 명령. 처리했으면 true.
func runCoordinationCommand(_ command: String, hub: SimulatorHub, udidOption: String?, owner: String,
                            json: Bool, ttl: Double?, wait: Double?, purpose: String?, token: String?,
                            boot: Bool, create: Bool, force: Bool, pidOption: Int32?,
                            name: String?, runtime: String?, family: String?, note: String?) throws -> Bool {
    let store = LeaseStore.shared
    func device(_ udid: String) -> GHSimDeviceInfo? { hub.devices().first { $0.udid == udid } }

    switch command {
    case "lease":
        let sub = args.isEmpty ? "list" : args.removeFirst()
        switch sub {
        case "acquire":
            var request = LeaseStore.Request(udid: udidOption ?? "", owner: owner, purpose: purpose, kind: .agent,
                                             ttl: ttl ?? 900, pid: pidOption ?? 0, wait: wait ?? 0,
                                             identity: AgentIdentity.detectedFromEnvironment())
            let lease: DeviceLease
            if let udidOption {
                request.udid = udidOption
                if boot, device(udidOption)?.isBooted == false {
                    lease = try store.acquire(request)
                    try DevicePool.boot(udid: udidOption)
                } else {
                    lease = try store.acquire(request)
                }
            } else {
                let query = DeviceQuery(name: name, runtime: runtime, family: family)
                lease = try DevicePool.acquire(hub: hub, store: store, query: query, template: request,
                                               options: .init(boot: boot, create: create),
                                               log: { if !json { print("▸ \($0)") } })
            }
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
                else { print(lease == nil ? "이미 풀린 임대입니다: \(token)" : "풀었습니다: \(lease!.udid)") }
            } else if let udidOption, force {
                let lease = try store.forceRelease(udid: udidOption)
                if json { printJSON(["released": lease != nil, "udid": udidOption]) }
                else { print(lease == nil ? "임대가 없었습니다" : "강제로 풀었습니다: \(describe(lease!))") }
            } else {
                throw CLIError(description: "lease release에는 --lease <token>, 또는 --udid <UDID> --force가 필요합니다")
            }
        case "renew":
            guard let token else { throw CLIError(description: "lease renew에는 --lease <token>이 필요합니다") }
            let lease = try store.renew(token: token, ttl: ttl ?? 900)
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
                           "lease": lease.map { leaseJSON($0) } ?? NSNull()])
            } else {
                var summary = lease.map(describe) ?? (store.isProtected(udid) ? "보호 기기" : "비어 있음")
                if !q.isEmpty { summary += "  (대기 \(q.count)개)" }
                print(summary)
            }
        case "list":
            let leases = store.leases()
            if json {
                printJSON(leases.map { leaseJSON($0, device: device($0.udid)) })
            } else if leases.isEmpty {
                print("빌린 기기가 없습니다")
            } else {
                for lease in leases { print("\(device(lease.udid)?.name ?? lease.udid)\t\(describe(lease))") }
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
                "leases": leases.map { leaseJSON($0, device: device($0.udid)) },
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
                    print("  - \(device(lease.udid)?.name ?? lease.udid): \(describe(lease))")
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
            filtered = queues[udidOption].map { [udidOption: $0] } ?? [:]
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
        guard let udid = udidOption ?? args.first else { throw CLIError(description: "\(command)에는 --udid <UDID>가 필요합니다") }
        if command == "protect" { try store.protect(udid: udid, note: note) } else { try store.unprotect(udid: udid) }
        if json { printJSON(["udid": udid, "protected": command == "protect"]) }
        else { print(command == "protect" ? "보호 기기로 지정했습니다. 에이전트는 이 기기를 빌릴 수 없습니다: \(udid)" : "보호를 풀었습니다: \(udid)") }
        return true

    case "pool":
        let sub = args.isEmpty ? "status" : args.removeFirst()
        switch sub {
        case "list":
            let pool = store.poolDevices()
            if json { printJSON(pool.map { ["udid": $0.udid, "name": $0.name, "createdBy": $0.createdBy] }) }
            else if pool.isEmpty { print("GestureHub가 만든 풀 기기가 없습니다") }
            else { for p in pool { print("\(p.name)\t\(p.udid)\t만든 이: \(p.createdBy)") } }
        case "status":
            let st = WarmPoolManager.status(hub: hub, store: store)
            if json { printJSON(GestureMCPServer.jsonObject(st)) }
            else if st.devices.isEmpty { print("웜 풀 기기가 없습니다 (`gesturectl pool up 2`로 생성 가능)") }
            else {
                print("웜 풀 총 \(st.totalCount)대 · 대기(0% CPU) \(st.idleWarmCount)대 · 임대 중 \(st.leasedCount)대")
                for d in st.devices {
                    let badge = d.leasedBy.map { "사용 중(\($0))" } ?? (d.frozen ? "❄️ 0% CPU 대기" : (d.booted ? "실행 중" : "종료됨"))
                    print("  \(d.name)\t\(d.runtime)\t\(d.udid)\t[\(badge)]")
                }
            }
        case "up":
            let n = args.first.flatMap(Int.init) ?? 1
            let q = DeviceQuery(name: name, runtime: runtime, family: family ?? "iPhone")
            let st = try WarmPoolManager.up(count: n, query: q, owner: owner, hub: hub, store: store)
            if json { printJSON(GestureMCPServer.jsonObject(st)) }
            else { print("웜 풀 준비 완료: 총 \(st.totalCount)대 (유휴 \(st.idleWarmCount)대 0% CPU 일시정지)") }
        case "take":
            let q = DeviceQuery(name: name, runtime: runtime, family: family)
            let lease = try WarmPoolManager.take(query: q, owner: owner, ttl: ttl ?? 900, wait: wait ?? 30, hub: hub, store: store)
            if json { printJSON(leaseJSON(lease, device: device(lease.udid))) }
            else {
                print("웜 풀 즉시 할당: \(device(lease.udid)?.name ?? lease.udid) (\(lease.udid))")
                print("token: \(lease.token)")
            }
        case "release":
            let rel = try WarmPoolManager.release(token: token, udid: udidOption ?? args.first, store: store)
            if json { printJSON(["released": rel as Any? ?? NSNull()]) }
            else { print(rel.map { "웜 풀 반환 및 0% CPU 재동결 완료: \($0)" } ?? "반환할 임대가 없습니다") }
        case "down":
            let del = takeFlag("--delete") || force
            let n = try WarmPoolManager.down(deleteDevices: del, hub: hub, store: store)
            if json { printJSON(["stopped": n, "deleted": del]) }
            else { print("웜 풀 \(n)대 \(del ? "삭제" : "종료") 완료") }
        case "prune":
            let removed = try DevicePool.prune(hub: hub, store: store)
            if json { printJSON(removed.map { $0.udid }) } else { print("지운 풀 기기 \(removed.count)대") }
        default:
            throw CLIError(description: "pool 하위 명령: status | list | up | take | release | down | prune")
        }
        return true

    default:
        return false
    }
}

/// 이 명령이 기기를 조작하는지(임대가 필요한지). sub는 명령 다음 인자(ax의 하위 명령 판단용).
/// 읽기만 하는 명령(화면·AX 읽기, 로그, 능력, 화면 녹화)과 시뮬레이터 입력이 아닌 명령(budget, handoff, webinspector, physical)은
/// 임대를 잡지 않는다. ax tap·action, console(앱을 다시 띄움), photos, 시뮬레이터 sensor-replay는 잡는다.
func commandNeedsLease(_ command: String, sub: String? = nil) -> Bool {
    switch command {
    case "screenshot", "displays", "list", "devices", "logs", "caps", "budget", "handoff", "webinspector", "physical", "record",
         "telemetry", "frozen", "pair", "serve", "benchmark", "ps", "profile", "saved", "app-cache", "compare", "fidelity":
        return false
    case "ocr":
        return sub == "tap"
    case "ax":
        return !(sub == nil || sub == "describe" || sub == "wait" || sub == "audit" || sub?.hasPrefix("-") == true)
    default:
        return true
    }
}
