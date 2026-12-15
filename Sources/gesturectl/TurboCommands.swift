import Foundation
import Darwin
import GestureKit
import SimBridge

let turboUsage = """
고속 런타임·OCR·프로파일러·네트워크 모킹·스냅샷·웹 허브 (터미널·브라우저 공용)
  boot | shutdown | restart                        시뮬레이터 부팅·종료·재시작(--udid 지정)
  freeze | thaw | frozen [--json]                  CPU 0% 일시정지(<10ms 즉시 깨우기) 및 상태 조회
  telemetry [--json]                               실시간 메모리·CPU·가동 시간·프로세스·버퍼 지표
  benchmark [--samples 5] [--freeze-test] [--json] 제로카피 스크린샷·인프로세스 AX·Freeze/Thaw 지연 실측
  ps [--filter 단어] [--sort cpu|rss|pid|name] [--json]
                                                   시뮬레이터 내부 프로세스 트리(PID·CPU·RSS·가동 시간)
  profile <번들ID|PID> [--secs 5] [--format speedscope|text|gecko] [--out profile.json] [--json]
                                                   Instruments급 CPU 샘플링 프로파일러(speedscope.app 호환 JSON)
  ocr [tap <텍스트>] [--exact] [--json]             Apple Silicon Vision Neural Engine 화면 텍스트 추출 및 즉시 탭
  net capture <번들ID> <on|off> [--relaunch]       프록시 없는 인프로세스 URLSession 네트워크 캡처
  net log [--app 번들ID] [--filter 단어] [--json]   캡처된 HTTP/HTTPS 요청·응답 로그 조회
  net mock-add <URL패턴> [--status 503] [--body 문자열] [--latency ms] [--fail timeout|offline|dns|reset|tls|refused]
  net mock-list | net mock-clear [--json]          프록시 없는 HTTP 응답·네트워크 장애 시뮬레이션 모킹
  saved list [--sizes] | save <이름> [--replace] | restore <이름> [새이름|UDID] [--replace] [--boot] | delete <이름>
                                                   APFS Copy-on-Write(cp -cR) 즉시 상태 스냅샷 저장·복원
  app-cache inspect <앱.app> | diff <앱.app> | install <앱.app> [--if-changed] | clear
                                                   Mach-O LC_UUID 슬라이스 지문 검사 및 변경 시에만 초고속 설치
  compare --baseline <기준.png> [--tolerance 0.01] [--threshold 24] [--diff 차이.png] [--record-missing] [--json]
                                                   제로카피 화면 픽셀 비교 및 차이 이미지 생성
  env [--appearance light|dark] [--language ko-KR] [--locale ko_KR] [--timezone Asia/Seoul]
      [--location 위도,경도] [--grant 권한=번들ID] [--keychain-reset] [--restart] [--json]
                                                   결정론적 테스트 환경 일괄 설정
  fidelity [fast|high] [--json]                    시뮬레이터 그래픽 품질/모션 고속(fast)·고화질(high) 전환
  pointer <at|move|click|down|up|scroll|remove> [--nx X] [--ny Y] [--dx X] [--dy Y]
  trackpad <on|off>                                iPadOS / visionOS 포인터·트랙패드 시뮬레이션
  biometric <enroll|unenroll|match|nomatch> [--kind face|touch|optic]
                                                   Face ID / Touch ID / Optic ID 생체인증 시뮬레이션
  watch-gesture <doubletap|wristflick>             Apple Watch 더블 탭·손목 플릭 손 제스처
  pair [list | create <WatchUDID> <PhoneUDID> | unpair <PairUDID> | activate <PairUDID>] [--json]
                                                   Apple Watch ↔ iPhone 시뮬레이터 페어링 관리
  ax audit [--json]                                접근성 자동 감사(44pt 터치 영역·라벨 누락·잘림·중복 검사)
  serve [start | status | link] [--port 8080] [--lan] [--token T] [--ttl 30m] [--control] [--device UDID]
                                                   내장 라이브 웹 허브 + 만료형 공유 링크 + 원격 MCP/CLI 서버
"""

func runTurboServiceCommand(_ command: String,
                            hub: SimulatorHub,
                            udidOption: String?,
                            leaseToken: String?,
                            outPath: String? = nil,
                            bundleOption: String? = nil,
                            ttlOption: Double? = nil,
                            bootFlag: Bool = false,
                            json: Bool) throws -> Bool {
    func targetUDID(requireBooted: Bool = true) throws -> String {
        if let udidOption, !udidOption.isEmpty {
            if let hit = hub.devices().first(where: { $0.udid.caseInsensitiveCompare(udidOption) == .orderedSame || $0.name.caseInsensitiveCompare(udidOption) == .orderedSame }) {
                return hit.udid
            }
            return udidOption
        }
        if let leaseToken, let lease = LeaseStore.shared.lease(token: leaseToken) { return lease.udid }
        if let env = ProcessInfo.processInfo.environment["GESTUREHUB_UDID"], !env.isEmpty { return env }
        if requireBooted, let first = hub.bootedDevices().first(where: { !LeaseStore.shared.isProtected($0.udid) }) ?? hub.bootedDevices().first {
            return first.udid
        }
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

    case "ps":
        let filter = takeOption("--filter")
        let sort = takeOption("--sort").flatMap(SimulatorProcessSort.init(rawValue:)) ?? .cpu
        let udid = try targetUDID()
        let procs = SimulatorProcessInspector.list(udid: udid, filter: filter, sortBy: sort)
        if json {
            printJSON(["udid": udid, "count": procs.count, "processes": GestureMCPServer.jsonObject(procs)])
        } else {
            print(String(format: "%-7@ %-6@ %6@ %8@ %-7@ %@",
                         "PID" as NSString, "STATE" as NSString, "CPU%" as NSString,
                         "RSS(MB)" as NSString, "UPTIME" as NSString, "NAME" as NSString))
            for p in procs {
                print(String(format: "%-7d %-6@ %6.1f %8.1f %-7@ %@",
                             p.pid, p.state as NSString, p.cpuPercent, p.rssMB, p.uptime as NSString, p.name as NSString))
            }
        }
        return true

    case "profile":
        let secs = Int(takeOption("--secs") ?? takeOption("--seconds") ?? "") ?? 5
        let fmtRaw = (takeOption("--format") ?? "speedscope").lowercased()
        guard let fmt = SimulatorProfileFormat(rawValue: fmtRaw) else {
            throw CLIError(description: "--format 은 text | speedscope | gecko 중 하나여야 합니다")
        }
        let target = args.isEmpty ? (bundleOption ?? "SpringBoard") : args.removeFirst()
        let udid = try targetUDID()
        let outURL = outPath.map { URL(fileURLWithPath: $0) }
        let rep = try SimulatorProfiler.sample(udid: udid, target: target, seconds: secs, format: fmt, outputURL: outURL)
        if json {
            printJSON([
                "udid": rep.udid, "pid": rep.pid, "processName": rep.processName,
                "seconds": rep.seconds, "totalSamples": rep.totalSamples,
                "format": rep.format.rawValue, "outputPath": rep.outputPath as Any? ?? NSNull(),
                "hotSymbols": GestureMCPServer.jsonObject(rep.hotSymbols)
            ])
        } else {
            if let saved = rep.outputPath {
                print("프로파일 저장 완료 (\(rep.format.rawValue)): \(saved)")
            }
            print(rep.renderedOutput)
        }
        return true

    case "ocr":
        let exact = takeFlag("--exact")
        let udid = try targetUDID()
        let controller = try hub.controller(udid: udid)
        if controller.isFoldable { _ = controller.followLitDisplay() }
        if args.first == "tap" {
            _ = args.removeFirst()
            let needle = args.joined(separator: " ")
            guard !needle.isEmpty else { throw CLIError(description: "ocr tap <찾을 텍스트>") }
            if LeaseStore.shared.isProtected(udid) {
                throw CLIError(description: "보호 기기는 조작할 수 없습니다: \(udid)")
            }
            SimulatorFreezeManager.shared.thawIfNeeded(udid: udid)
            let rep = try SimulatorOCR.recognize(controller: controller)
            guard let hit = SimulatorOCR.findMatch(query: needle, exact: exact, in: rep) else {
                throw CLIError(description: "화면 OCR에서 텍스트를 찾지 못했습니다: \(needle)")
            }
            var spec = GestureSpec(kind: .tap)
            spec.center = NPoint(hit.centerX, hit.centerY)
            try GestureRunner(controller: controller).run(.gesture(spec))
            if json {
                printJSON(["udid": udid, "tapped": hit.text, "x": hit.centerX, "y": hit.centerY, "elapsedMs": rep.elapsedMs])
            } else {
                print(String(format: "OCR 탭 완료 (%.1fms): \"%@\" @ (%.3f, %.3f)", rep.elapsedMs, hit.text, hit.centerX, hit.centerY))
            }
            return true
        }
        let rep = try SimulatorOCR.recognize(controller: controller)
        if json {
            printJSON([
                "udid": rep.udid, "elapsedMs": (rep.elapsedMs * 10).rounded() / 10,
                "width": rep.imageWidth, "height": rep.imageHeight,
                "count": rep.items.count, "items": GestureMCPServer.jsonObject(rep.items)
            ])
        } else if rep.items.isEmpty {
            print(String(format: "인식된 화면 텍스트 없음 (%.1f ms)", rep.elapsedMs))
        } else {
            print(String(format: "▸ Vision OCR (%d개 항목 · %.1f ms)", rep.items.count, rep.elapsedMs))
            for item in rep.items {
                print(String(format: "  [%.3f, %.3f]  %@  (신뢰도 %.0f%%)", item.centerX, item.centerY, item.text, item.confidence * 100))
            }
        }
        return true

    case "net":
        let sub = args.isEmpty ? "log" : args.removeFirst()
        switch sub {
        case "capture":
            let relaunch = takeFlag("--relaunch")
            guard args.count >= 2 else { throw CLIError(description: "net capture <번들ID> <on|off> [--relaunch]") }
            let bid = args[0]
            let enabled = args[1].lowercased() == "on"
            let udid = try targetUDID(requireBooted: relaunch)
            let msg = try SimulatorNetworkManager.shared.setCapture(udid: udid, bundleID: bid, enabled: enabled, relaunch: relaunch)
            if json { printJSON(["ok": true, "udid": udid, "bundleID": bid, "enabled": enabled, "message": msg]) }
            else { print(msg) }
        case "log":
            let filter = takeOption("--filter")
            let udid = try targetUDID(requireBooted: false)
            let events = SimulatorNetworkManager.shared.logs(udid: udid, bundleID: bundleOption, filter: filter)
            if json {
                printJSON(["udid": udid, "count": events.count, "events": GestureMCPServer.jsonObject(events)])
            } else if events.isEmpty {
                print("캡처된 네트워크 요청이 없습니다 (`gesturectl net capture <번들ID> on --relaunch`로 활성화)")
            } else {
                for ev in events {
                    let tag = ev.mocked ? "[MOCK]" : "[LIVE]"
                    let st = ev.fail.map { "FAIL:\($0)" } ?? "\(ev.status)"
                    print(String(format: "%@ %-5@ %-8@ %6.1fms  %@", tag, ev.method as NSString, st as NSString, ev.durationMs, ev.url))
                }
            }
        case "mock-add":
            let status = takeOption("--status").flatMap(Int.init)
            let body = takeOption("--body")
            let latency = takeOption("--latency").flatMap(Int.init)
            let fail = takeOption("--fail")
            guard let url = args.first else {
                throw CLIError(description: "net mock-add <URL패턴> [--status 503] [--body ...] [--latency ms] [--fail timeout|offline|dns|reset|tls|refused]")
            }
            let udid = try targetUDID(requireBooted: false)
            let rule = try SimulatorNetworkManager.shared.addMock(udid: udid, url: url, status: status, body: body, latencyMs: latency, fail: fail)
            if json { printJSON(["ok": true, "udid": udid, "mock": GestureMCPServer.jsonObject(rule)]) }
            else {
                let targetDesc = rule.fail.map { "장애(\($0))" } ?? "HTTP \(rule.status)"
                print("네트워크 Mock 추가 [\(rule.id)]: \(rule.url) → \(targetDesc)")
            }
        case "mock-list":
            let udid = try targetUDID(requireBooted: false)
            let rules = SimulatorNetworkManager.shared.listMocks(udid: udid)
            if json { printJSON(["udid": udid, "count": rules.count, "mocks": GestureMCPServer.jsonObject(rules)]) }
            else if rules.isEmpty { print("활성 네트워크 Mock 규칙이 없습니다") }
            else {
                for r in rules {
                    let desc = r.fail.map { "FAIL:\($0)" } ?? "HTTP \(r.status)"
                    let lat = r.latencyMs.map { " (+\($0)ms)" } ?? ""
                    print("[\(r.id)]  \(r.url)  →  \(desc)\(lat)")
                }
            }
        case "mock-clear":
            let udid = try targetUDID(requireBooted: false)
            try SimulatorNetworkManager.shared.clearMocks(udid: udid)
            if json { printJSON(["ok": true, "udid": udid, "cleared": true]) }
            else { print("모든 네트워크 Mock 규칙을 비웠습니다: \(udid)") }
        default:
            throw CLIError(description: "net 하위 명령: capture | log | mock-add | mock-list | mock-clear")
        }
        return true

    case "saved":
        let sub = args.isEmpty ? "list" : args.removeFirst()
        switch sub {
        case "list":
            let sizes = takeFlag("--sizes")
            let list = SimulatorSavedStates.list(includeSizes: sizes)
            if json {
                printJSON(["count": list.count, "states": GestureMCPServer.jsonObject(list)])
            } else if list.isEmpty {
                print("저장된 상태 스냅샷이 없습니다")
            } else {
                for s in list {
                    let sz = s.sizeMB.map { String(format: "  (논리 %.1f MB)", $0) } ?? ""
                    print("● \(s.name)  ←  \(s.sourceDeviceName) (\(s.sourceUDID))\(sz)")
                }
            }
        case "save":
            let replace = takeFlag("--replace")
            guard let stateName = args.first else { throw CLIError(description: "saved save <스냅샷이름> [--replace]") }
            let udid = try targetUDID(requireBooted: false)
            let rec = try SimulatorSavedStates.save(udid: udid, name: stateName, replace: replace, hub: hub)
            if json { printJSON(["ok": true, "saved": GestureMCPServer.jsonObject(rec)]) }
            else { print("APFS CoW 상태 스냅샷 저장 완료: \(rec.name) (원본 \(rec.sourceDeviceName))") }
        case "restore":
            let replace = takeFlag("--replace")
            guard let stateName = args.first else { throw CLIError(description: "saved restore <스냅샷이름> [새기기이름|UDID] [--replace] [--boot]") }
            let target = args.count >= 2 ? args[1] : (udidOption ?? "\(stateName)-restored")
            let restoredUDID = try SimulatorSavedStates.restore(
                name: stateName, targetDeviceNameOrUDID: target,
                replace: replace || args.count < 2, bootAfter: bootFlag, hub: hub
            )
            if json { printJSON(["ok": true, "state": stateName, "udid": restoredUDID, "booted": bootFlag]) }
            else { print("상태 스냅샷 즉시 복원 완료: \(stateName) → \(restoredUDID)\(bootFlag ? " (부팅됨)" : "")") }
        case "delete":
            guard let stateName = args.first else { throw CLIError(description: "saved delete <스냅샷이름>") }
            try SimulatorSavedStates.delete(name: stateName)
            if json { printJSON(["ok": true, "deleted": stateName]) }
            else { print("상태 스냅샷 삭제 완료: \(stateName)") }
        default:
            throw CLIError(description: "saved 하위 명령: list | save | restore | delete")
        }
        return true

    case "app-cache":
        let sub = args.isEmpty ? "inspect" : args.removeFirst()
        switch sub {
        case "inspect":
            guard let path = args.first else { throw CLIError(description: "app-cache inspect <앱.app>") }
            let fp = try MachOAppCache.inspect(appURL: URL(fileURLWithPath: path))
            if json { printJSON(GestureMCPServer.jsonObject(fp)) }
            else {
                print("▸ \(fp.bundleName) (\(fp.bundleID)) · digest \(fp.combinedDigest) · Mach-O 슬라이스 \(fp.slices.count)개")
                for s in fp.slices { print("  \(s.uuid)  \(s.relativePath)") }
            }
        case "diff":
            guard let path = args.first else { throw CLIError(description: "app-cache diff <앱.app>") }
            let udid = try targetUDID(requireBooted: false)
            let d = try MachOAppCache.diff(udid: udid, appURL: URL(fileURLWithPath: path))
            if json { printJSON(GestureMCPServer.jsonObject(d)) }
            else if d.identical { print("✓ 캐시된 설치본과 100% 동일합니다 (\(d.bundleID))") }
            else { print("변경된 Mach-O 슬라이스 \(d.changedSlices.count)개: \(d.changedSlices.joined(separator: ", "))") }
        case "install":
            let ifChanged = takeFlag("--if-changed")
            guard let path = args.first else { throw CLIError(description: "app-cache install <앱.app> [--if-changed]") }
            let udid = try targetUDID()
            let res = try MachOAppCache.installSmart(udid: udid, appURL: URL(fileURLWithPath: path), ifChanged: ifChanged)
            if json {
                printJSON(["ok": true, "udid": udid, "bundleID": res.fingerprint.bundleID,
                           "skipped": res.skipped, "elapsedMs": (res.elapsedMs * 10).rounded() / 10])
            } else if res.skipped {
                print(String(format: "⚡ 재설치 생략 (모든 Mach-O LC_UUID 동일 · %.1f ms): %@", res.elapsedMs, res.fingerprint.bundleID))
            } else {
                print(String(format: "설치 및 Mach-O 지문 캐시 완료 (%.0f ms): %@", res.elapsedMs, res.fingerprint.bundleID))
            }
        case "clear":
            let removed = MachOAppCache.clear(udid: udidOption)
            if json { printJSON(["ok": true, "removed": removed]) }
            else { print("Mach-O 앱 설치 캐시 \(removed)건 초기화 완료") }
        default:
            throw CLIError(description: "app-cache 하위 명령: inspect | diff | install | clear")
        }
        return true

    case "compare":
        guard let baseline = takeOption("--baseline") ?? args.first else {
            throw CLIError(description: "compare --baseline <기준.png> [--tolerance 0.01] [--threshold 24] [--diff 차이.png] [--record-missing]")
        }
        let tolerance = Double(takeOption("--tolerance") ?? "") ?? 0.01
        let threshold = Int(takeOption("--threshold") ?? "") ?? 24
        let diffOut = (takeOption("--diff") ?? outPath).map { URL(fileURLWithPath: $0) }
        let recordMissing = takeFlag("--record-missing")
        let udid = try targetUDID()
        let controller = try hub.controller(udid: udid)
        let rep = try SimulatorDeterministicTools.compareScreen(
            controller: controller, baselineURL: URL(fileURLWithPath: baseline),
            tolerance: tolerance, channelThreshold: threshold, diffOutURL: diffOut, recordMissing: recordMissing
        )
        if json {
            printJSON(GestureMCPServer.jsonObject(rep))
        } else {
            print("\(rep.passed ? "✓ PASS" : "✗ FAIL") · 차이 비율 \(String(format: "%.2f%%", rep.differenceRatio * 100)) (허용 \(String(format: "%.2f%%", rep.tolerance * 100)))")
            if let d = rep.diffPath { print("  차이 이미지: \(d)") }
        }
        if !rep.passed { exit(1) }
        return true

    case "env":
        let appearance = takeOption("--appearance")
        let language = takeOption("--language")
        let locale = takeOption("--locale")
        let timezone = takeOption("--timezone")
        let locRaw = takeOption("--location")
        let resetKC = takeFlag("--keychain-reset")
        let restartAfter = takeFlag("--restart")
        var grants: [(String, String)] = []
        while let g = takeOption("--grant") {
            let parts = g.split(separator: "=", maxSplits: 1)
            if parts.count == 2 { grants.append((String(parts[0]), String(parts[1]))) }
        }
        var locPair: (Double, Double)?
        if let locRaw {
            let p = locRaw.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            if p.count == 2 { locPair = (p[0], p[1]) }
        }
        let udid = try targetUDID(requireBooted: !restartAfter)
        let applied = try SimulatorDeterministicTools.applyEnvironment(
            udid: udid, appearance: appearance, language: language, locale: locale,
            timezone: timezone, location: locPair, grants: grants,
            resetKeychain: resetKC, restart: restartAfter
        )
        if json { printJSON(["ok": true, "udid": udid, "applied": applied]) }
        else { print("테스트 환경 적용 완료 (\(udid)): \(applied.isEmpty ? "변경 없음" : applied.joined(separator: ", "))") }
        return true

    case "fidelity":
        let mode = args.first
        let udid = try targetUDID(requireBooted: false)
        let res = try SimulatorDeterministicTools.fidelity(udid: udid, mode: mode)
        if json { printJSON(["ok": true, "udid": udid, "mode": res]) }
        else { print("시뮬레이터 그래픽 Fidelity: \(res)") }
        return true

    case "pointer":
        let nx = takeOption("--nx").flatMap(Double.init)
        let ny = takeOption("--ny").flatMap(Double.init)
        let dx = takeOption("--dx").flatMap(Double.init)
        let dy = takeOption("--dy").flatMap(Double.init)
        guard let act = args.first else {
            throw CLIError(description: "pointer <at|move|click|down|up|scroll|remove> [--nx X] [--ny Y] [--dx X] [--dy Y]")
        }
        let udid = try targetUDID()
        if LeaseStore.shared.isProtected(udid) { throw CLIError(description: "보호 기기는 조작할 수 없습니다: \(udid)") }
        SimulatorFreezeManager.shared.thawIfNeeded(udid: udid)
        let controller = try hub.controller(udid: udid)
        let pt = try SimulatorDeterministicTools.pointer(controller: controller, action: act, dx: dx, dy: dy, nx: nx, ny: ny)
        if json { printJSON(["ok": true, "udid": udid, "action": act, "x": pt.x, "y": pt.y]) }
        else { print(String(format: "포인터 %@ → (%.3f, %.3f)", act, pt.x, pt.y)) }
        return true

    case "trackpad":
        guard let raw = args.first, ["on", "off"].contains(raw.lowercased()) else {
            throw CLIError(description: "trackpad <on|off>")
        }
        let udid = try targetUDID(requireBooted: false)
        let on = raw.lowercased() == "on"
        SimulatorDeterministicTools.setTrackpad(udid: udid, enabled: on)
        if json { printJSON(["ok": true, "udid": udid, "trackpad": on]) }
        else { print("iPadOS 트랙패드 시뮬레이션: \(on ? "켬" : "끔")") }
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
        let controlLink = takeFlag("--control")
        let scopedDevice = takeOption("--device") ?? udidOption
        let rawTTL = takeOption("--ttl")
        let sub = (args.first.map { !$0.hasPrefix("-") } == true) ? args.removeFirst() : "start"

        if sub == "status" {
            let url = URL(string: "http://127.0.0.1:\(port)/api/status" + (token.map { "?token=\($0)" } ?? ""))!
            if let data = try? Data(contentsOf: url),
               let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                if json { printJSON(obj) }
                else { print("실행 중: \(obj["localURL"] ?? "http://127.0.0.1:\(port)/")") }
            } else {
                if json { printJSON(["running": false, "port": Int(port)]) }
                else { print("포트 \(port)에서 실행 중인 웹 허브가 없습니다") }
            }
            return true
        }

        if sub == "link" {
            var req = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/api/link")!)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            if let token { req.setValue(token, forHTTPHeaderField: "X-GestureHub-Token") }
            let ttlStr = rawTTL ?? (ttlOption.map { "\(Int($0))s" } ?? "30m")
            let bodyObj: [String: Any] = [
                "udid": scopedDevice as Any? ?? "",
                "control": controlLink,
                "ttl": ttlStr
            ]
            req.httpBody = try JSONSerialization.data(withJSONObject: bodyObj)
            let sem = DispatchSemaphore(value: 0)
            var respData: Data?
            URLSession.shared.dataTask(with: req) { d, _, _ in respData = d; sem.signal() }.resume()
            _ = sem.wait(timeout: .now() + 5)
            guard let data = respData,
                  let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  (obj["ok"] as? Bool) == true else {
                throw CLIError(description: "실행 중인 웹 허브(포트 \(port))에 연결하지 못했습니다. 먼저 `gesturectl serve`를 실행하세요.")
            }
            if json {
                printJSON(obj)
            } else {
                print("▸ 만료형 공유 링크 발급 (\(controlLink ? "조작 허용" : "읽기 전용"), 만료 \(obj["expiresAt"] ?? ""))")
                print("  로컬: \(obj["localURL"] ?? "")")
                if let lanU = obj["lanURL"] as? String { print("  LAN:  \(lanU)") }
            }
            return true
        }

        let host = lan ? "0.0.0.0" : "127.0.0.1"
        let st = try GestureWebHub.shared.start(host: host, port: port, token: token)
        if json {
            printJSON(["running": st.running, "host": st.host, "port": Int(st.port),
                       "localURL": st.localURL, "lanURL": st.lanURL as Any? ?? NSNull(),
                       "token": st.token as Any? ?? NSNull(),
                       "mcpEndpoint": "http://127.0.0.1:\(st.port)/api/mcp"])
        } else {
            print("▸ GestureHub 라이브 웹 허브 + 원격 MCP/CLI 서버 실행 중 (Ctrl-C로 종료)")
            print("  로컬 브라우저:            \(st.localURL)")
            print("  원격 MCP 엔드포인트:      http://\(lan ? (st.lanURL.flatMap { URL(string: $0)?.host } ?? "127.0.0.1") : "127.0.0.1"):\(st.port)/api/mcp")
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
