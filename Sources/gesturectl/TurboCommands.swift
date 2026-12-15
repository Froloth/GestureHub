import Foundation
import Darwin
import GestureKit
import SimBridge

let turboUsage = """
고속 런타임·생체인증·페어링·웹 허브 (터미널·브라우저 공용)
  boot | shutdown | restart                        시뮬레이터 부팅·종료·재시작(--udid 지정)
  freeze | thaw | frozen [--json]                  CPU 0% 일시정지(<10ms 즉시 깨우기) 및 상태 조회
  telemetry [--json]                               실시간 메모리·CPU·가동 시간·프로세스·버퍼 지표
  benchmark [--samples 5] [--freeze-test] [--json] 제로카피 스크린샷·인프로세스 AX·Freeze/Thaw 지연 실측
  biometric <enroll|unenroll|match|nomatch> [--kind face|touch|optic]
                                                   Face ID / Touch ID / Optic ID 생체인증 시뮬레이션
  watch-gesture <doubletap|wristflick>             Apple Watch 더블 탭·손목 플릭 손 제스처
  pair [list | create <WatchUDID> <PhoneUDID> | unpair <PairUDID> | activate <PairUDID>] [--json]
                                                   Apple Watch ↔ iPhone 시뮬레이터 페어링 관리
  ax audit [--json]                                접근성 자동 감사(44pt 터치 영역·라벨 누락·잘림·중복 검사)
  serve [--port 8080] [--lan] [--token T]          내장 라이브 웹 허브 실행(Mac·Linux·Windows 브라우저 원격 조작)
"""

func runTurboServiceCommand(_ command: String, hub: SimulatorHub, udidOption: String?, leaseToken: String?, json: Bool) throws -> Bool {
    func targetUDID(requireBooted: Bool = true) throws -> String {
        if let udidOption, !udidOption.isEmpty { return udidOption }
        if let leaseToken, let lease = LeaseStore.shared.lease(token: leaseToken) { return lease.udid }
        if let env = ProcessInfo.processInfo.environment["GESTUREHUB_UDID"], !env.isEmpty { return env }
        if requireBooted, let first = hub.bootedDevices().first { return first.udid }
        throw CLIError(description: "대상 시뮬레이터를 --udid <UDID>로 지정하세요")
    }

    switch command {
    case "boot":
        let udid = try targetUDID(requireBooted: false)
        try SimulatorLifecycle.boot(udid: udid)
        if json { printJSON(["udid": udid, "state": "booted"]) }
        else { print("부팅 완료: \(udid)") }
        return true

    case "shutdown":
        let udid = try targetUDID(requireBooted: false)
        try SimulatorLifecycle.shutdown(udid: udid)
        if json { printJSON(["udid": udid, "state": "shutdown"]) }
        else { print("종료 완료: \(udid)") }
        return true

    case "restart":
        let udid = try targetUDID(requireBooted: false)
        try SimulatorLifecycle.restart(udid: udid)
        if json { printJSON(["udid": udid, "state": "restarted"]) }
        else { print("재시작 완료: \(udid)") }
        return true

    case "freeze":
        let udid = try targetUDID()
        let report = try SimulatorFreezeManager.shared.freeze(udid: udid)
        if json {
            printJSON(["udid": report.udid, "frozen": true, "processes": report.affectedProcesses,
                       "elapsedMs": (report.elapsedMs * 100).rounded() / 100])
        } else {
            print(String(format: "일시정지 완료 (0.0%% CPU): %@ · 프로세스 %d개 · %.2f ms",
                         report.udid, report.affectedProcesses, report.elapsedMs))
        }
        return true

    case "thaw":
        let udid = try targetUDID(requireBooted: false)
        let report = try SimulatorFreezeManager.shared.thaw(udid: udid)
        if json {
            printJSON(["udid": report.udid, "frozen": false, "processes": report.affectedProcesses,
                       "elapsedMs": (report.elapsedMs * 100).rounded() / 100])
        } else {
            print(String(format: "즉시 깨우기 완료: %@ · 프로세스 %d개 · %.2f ms",
                         report.udid, report.affectedProcesses, report.elapsedMs))
        }
        return true

    case "frozen":
        let set = Array(SimulatorFreezeManager.shared.frozenUDIDs()).sorted()
        if json { printJSON(["frozen": set]) }
        else if set.isEmpty { print("일시정지된 시뮬레이터가 없습니다") }
        else { set.forEach { print($0) } }
        return true

    case "telemetry":
        let booted = hub.bootedDevices()
        let fleet = SimulatorTelemetry.shared.summary(bootedUDIDs: booted.map(\.udid), maxAge: 0)
        if json {
            let items: [[String: Any]] = booted.map { d in
                let m = fleet.byUDID[d.udid] ?? SimulatorDeviceMetrics(udid: d.udid)
                return [
                    "udid": d.udid, "name": d.name, "runtime": d.runtimeName,
                    "memoryMB": (m.memoryMB * 10).rounded() / 10,
                    "cpuPercent": (m.cpuPercent * 10).rounded() / 10,
                    "processes": m.processCount, "uptime": m.uptime,
                    "frozen": m.isFrozen, "buffers": m.bufferMode
                ]
            }
            printJSON(["running": fleet.runningCount, "frozen": fleet.frozenCount,
                       "totalMemoryMB": (fleet.totalMemoryMB * 10).rounded() / 10, "devices": items])
        } else if booted.isEmpty {
            print("실행 중인 시뮬레이터가 없습니다")
        } else {
            print("실행 중 \(fleet.runningCount)대 (일시정지 \(fleet.frozenCount)대) · 총 메모리 \(fleet.totalMemoryLabel)")
            for d in booted {
                let m = fleet.byUDID[d.udid] ?? SimulatorDeviceMetrics(udid: d.udid)
                print("  \(m.isFrozen ? "❄️" : "●") \(d.name) (\(d.runtimeName))  RAM \(m.memoryLabel)  CPU \(m.cpuLabel)  가동 \(m.uptime)  프로세스 \(m.processCount)개  \(m.bufferMode)")
            }
        }
        return true

    case "benchmark":
        let samples = Int(takeOption("--samples") ?? "") ?? 5
        let freezeTest = takeFlag("--freeze-test")
        let udid = try targetUDID()
        let controller = try hub.controller(udid: udid)
        let report = try SimulatorBenchmark.run(controller: controller, samples: samples, includeFreezeThaw: freezeTest)
        if json {
            printJSON(report.toJSON())
        } else {
            print("▸ \(report.deviceName) (\(report.resolution)) 벤치마크 (\(report.samples)회)")
            print(String(format: "  PNG 스크린샷(중앙값/최소): %.2f ms / %.2f ms", report.screenshotMedianMs, report.screenshotMinMs))
            print(String(format: "  JPEG 라이브 스트림(중앙값): %.2f ms", report.jpegStreamMedianMs))
            print(String(format: "  인프로세스 AX 스냅샷:      %.2f ms (요소 %d개)", report.axSnapshotMs, report.axElementCount))
            if let f = report.freezeMs, let t = report.thawMs {
                print(String(format: "  Freeze / Thaw 즉시 전환:   %.2f ms / %.2f ms", f, t))
            }
            print("  메모리 \(report.metrics.memoryLabel) · CPU \(report.metrics.cpuLabel) · 프로세스 \(report.metrics.processCount)개 · \(report.metrics.bufferMode)")
        }
        return true

    case "pair":
        let sub = args.isEmpty ? "list" : args.removeFirst()
        switch sub {
        case "list":
            let pairs = try SimulatorPairing.listPairs()
            if json {
                printJSON(pairs.map { [
                    "pairUDID": $0.pairUDID, "watchUDID": $0.watchUDID, "watchName": $0.watchName,
                    "phoneUDID": $0.phoneUDID, "phoneName": $0.phoneName, "active": $0.isActive
                ] })
            } else if pairs.isEmpty {
                print("구성된 Watch-iPhone 페어링이 없습니다")
            } else {
                for p in pairs {
                    print("\(p.isActive ? "●" : "○") \(p.pairUDID)  \(p.watchName) ↔ \(p.phoneName)")
                }
            }
        case "create":
            guard args.count >= 2 else { throw CLIError(description: "pair create <WatchUDID> <PhoneUDID>") }
            let id = try SimulatorPairing.pair(watchUDID: args[0], phoneUDID: args[1])
            if json { printJSON(["pairUDID": id, "watchUDID": args[0], "phoneUDID": args[1]]) }
            else { print("페어링 생성: \(id)") }
        case "unpair":
            guard let id = args.first else { throw CLIError(description: "pair unpair <PairUDID>") }
            try SimulatorPairing.unpair(pairUDID: id)
            if json { printJSON(["pairUDID": id, "unpaired": true]) }
            else { print("페어링 해제: \(id)") }
        case "activate":
            guard let id = args.first else { throw CLIError(description: "pair activate <PairUDID>") }
            try SimulatorPairing.activate(pairUDID: id)
            if json { printJSON(["pairUDID": id, "active": true]) }
            else { print("페어링 활성화: \(id)") }
        default:
            throw CLIError(description: "pair 하위 명령: list | create | unpair | activate")
        }
        return true

    case "serve":
        let port = UInt16(takeOption("--port") ?? "") ?? 8080
        let lan = takeFlag("--lan")
        let token = takeOption("--token")
        let host = lan ? "0.0.0.0" : "127.0.0.1"
        let st = try GestureWebHub.shared.start(host: host, port: port, token: token)
        if json {
            printJSON(["running": st.running, "host": st.host, "port": Int(st.port),
                       "localURL": st.localURL, "lanURL": st.lanURL ?? NSNull(), "token": st.token ?? NSNull()])
        } else {
            print("▸ GestureHub 라이브 웹 허브 실행 중 (Ctrl-C로 종료)")
            print("  로컬 브라우저:            \(st.localURL)")
            if let lanURL = st.lanURL {
                print("  Linux / Windows / LAN:   \(lanURL)")
            }
        }
        fflush(stdout)
        signal(SIGINT, SIG_IGN)
        let sig = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
        sig.setEventHandler {
            GestureWebHub.shared.stop()
            exit(0)
        }
        sig.resume()
        dispatchMain()

    default:
        return false
    }
}
