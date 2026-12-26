import Foundation
import Darwin
import GestureKit
import HubCatalog
import SimBridge

func runTurboServiceCommand(_ call: CommandCall,
                            hub: () throws -> SimulatorHub,
                            udidOption: String?,
                            leaseToken: String?, owner: String,
                            json: Bool, force: Bool, wait: Double) throws -> Bool {
    let command = call.words[0], fields = call.arguments
    let cancel = Interrupt.cancel
    func targetUDID(requireBooted: Bool = true) throws -> String {
        if let udidOption { return udidOption }
        let store = LeaseStore.shared
        if let leaseToken {
            guard let lease = try store.checkedLease(token: leaseToken) else { throw LeaseError.unknownToken(leaseToken) }
            return lease.udid
        }
        if let env = environment("GESTUREHUB_UDID") { return try commandUDID(env, changing: true, hub: hub) }
        if requireBooted, let first = try hub().bootedDevices().first(where: { !store.isProtected($0.udid) && store.lease(for: $0.udid) == nil }) {
            return first.udid
        }
        throw CLIError(description: "대상 시뮬레이터를 --udid <UDID>로 지정하세요")
    }

    var grantedToken: String?
    func operate<T>(_ id: String, _ work: () throws -> T) throws -> T {
        try LeaseStore.shared.withAccess(.command, devices: [id], intent: .operate, token: leaseToken, force: force,
                                         wait: wait, owner: owner, purpose: call.words.joined(separator: " "),
                                         identity: CommandIdentity.agent(owner: owner), cancel: cancel,
                                         granted: { grantedToken = $0.first?.token }) { _ in try work() }
    }

    func bootedController(_ udid: String) throws -> DeviceController? {
        let simulator = try hub()
        let booted = simulator.bootedDevices().contains { $0.udid.caseInsensitiveCompare(udid) == .orderedSame }
        return try OneShotInput.controller(booted: booted) { try simulator.controller(udid: udid) }
    }

    switch command {
    case "boot":
        let udid = try targetUDID(requireBooted: false)
        try operate(udid) { try SimulatorLifecycle.boot(udid: udid, cancel: cancel) }
        if json { printJSON(["udid": udid, "state": "booted"]) }
        else { print("부팅 완료: \(udid)") }
        return true

    case "shutdown":
        let udid = try targetUDID(requireBooted: false)
        try operate(udid) { try SimulatorLifecycle.shutdown(udid: udid) }
        if json { printJSON(["udid": udid, "state": "shutdown"]) }
        else { print("종료 완료: \(udid)") }
        return true

    case "restart":
        let udid = try targetUDID(requireBooted: false)
        try operate(udid) {
            if let controller = try bootedController(udid) {
                defer { controller.closeInput() }
                try SimulatorLifecycle.restart(controller: controller, cancel: cancel)
            } else {
                try SimulatorLifecycle.restart(udid: udid, cancel: cancel)
            }
        }
        if json { printJSON(["udid": udid, "state": "restarted"]) }
        else { print("재시작 완료: \(udid)") }
        return true

    case "freeze":
        let udid = try targetUDID()
        let report = try operate(udid) { try SimulatorFreezeManager.shared.freeze(udid: udid) }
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
        let report = try operate(udid) { try SimulatorFreezeManager.shared.thaw(udid: udid) }
        if json {
            printJSON(["udid": report.udid, "frozen": report.frozen, "processes": report.affectedProcesses,
                       "elapsedMs": (report.elapsedMs * 100).rounded() / 100])
        }
        if report.frozen { throw GestureHubError("Some simulator processes are still paused.") }
        if !json {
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
        let booted = try hub().bootedDevices()
        if !booted.isEmpty {
            _ = SimulatorTelemetry.shared.summary(bootedUDIDs: booted.map(\.udid), maxAge: 0)
            Thread.sleep(forTimeInterval: 0.15)
        }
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

    case "saved":
        let sub = call.words.dropFirst().first ?? "list"
        switch sub {
        case "list":
            let sizes = try call.words.count > 1 && fields.require("sizes", as: Bool.self)
            let (list, incomplete) = SimulatorSavedStates.listing(includeSizes: sizes)
            if !json { for name in incomplete { print("Unfinished snapshot operation: \(name)") } }
            if json {
                var result: [String: Any] = ["count": list.count, "states": GestureMCPServer.jsonObject(list)]
                if !incomplete.isEmpty { result["incomplete"] = incomplete }
                printJSON(result)
            } else if list.isEmpty {
                print("저장된 상태 스냅샷이 없습니다")
            } else {
                for s in list {
                    let sz = s.sizeMB.map { String(format: "  (논리 %.1f MB)", $0) } ?? ""
                    print("● \(s.name)  ←  \(s.sourceDeviceName) (\(s.sourceUDID))\(sz)")
                }
            }
        case "save":
            let replace: Bool = try fields.require("overwrite")
            let stateName: String = try fields.require("snapshot")
            let udid = try targetUDID(requireBooted: false)
            let rec = try operate(udid) { try SimulatorSavedStates.save(udid: udid, name: stateName, replace: replace, hub: try hub(), token: grantedToken, cancel: cancel) }
            if json { printJSON(["ok": true, "saved": GestureMCPServer.jsonObject(rec)]) }
            else { print("APFS CoW 상태 스냅샷 저장 완료: \(rec.name) (원본 \(rec.sourceDeviceName))") }
        case "restore":
            let replace: Bool = try fields.require("overwrite")
            let stateName: String = try fields.require("snapshot")
            let target = udidOption
            let bootFlag: Bool = try fields.require("boot")
            let actual = try SimulatorSavedStates.checkedName(stateName)
            let restoredUDID = try SimulatorSavedStates.restoreChecked(
                name: actual, destination: target, replace: replace, bootAfter: bootFlag, hub: try hub(),
                caller: .command, force: force, token: leaseToken, wait: wait, owner: owner, cancel: cancel
            )
            if json { printJSON(["ok": true, "state": actual, "udid": restoredUDID, "booted": bootFlag]) }
            else { print("상태 스냅샷 즉시 복원 완료: \(actual) → \(restoredUDID)\(bootFlag ? " (부팅됨)" : "")") }
        case "delete":
            let stateName: String = try fields.require("snapshot")
            let actual = try SimulatorSavedStates.checkedName(stateName)
            try SimulatorSavedStates.delete(name: actual)
            if json { printJSON(["ok": true, "deleted": actual]) }
            else { print("상태 스냅샷 삭제 완료: \(actual)") }
        default:
            throw CLIError(description: "saved 하위 명령: list | save | restore | delete")
        }
        return true

    case "serve":
        let sub = call.words.dropFirst().first ?? "start"
        let port = UInt16(try fields.require("port", as: Int.self))
        let token: String? = try fields.value("token")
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
            let lifetime: String = try fields.require("ttl")
            let seconds = try fields.isSent("ttl") ? GestureWebHub.linkSeconds(lifetime) : nil
            let controlLink: Bool = try fields.require("control")
            let scopedDevice = udidOption
            let bodyObj: [String: Any] = [
                "udid": scopedDevice as Any? ?? "",
                "control": controlLink,
                "ttl": seconds.map { "\($0)s" } ?? lifetime
            ]
            req.httpBody = try JSONSerialization.data(withJSONObject: bodyObj)
            let sem = DispatchSemaphore(value: 0)
            var respData: Data?
            URLSession.shared.dataTask(with: req) { d, _, _ in respData = d; sem.signal() }.resume()
            _ = sem.wait(timeout: .now() + 5)
            guard let data = respData else {
                throw CLIError(description: "실행 중인 웹 허브(포트 \(port))에 연결하지 못했습니다. 먼저 `gesturectl serve`를 실행하세요.")
            }
            guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], obj["ok"] is Bool else {
                throw CLIError(description: "포트 \(port)의 응답을 읽지 못했습니다. GestureHub 웹 허브가 맞는지 확인하세요.")
            }
            guard (obj["ok"] as? Bool) == true else {
                throw CLIError(description: obj["error"] as? String ?? "The hub refused the link request.")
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

        let lan: Bool = try fields.require("lan")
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
        Interrupt.install {
            GestureWebHub.shared.stopAndWait(exiting: true)
            exit(0)
        }
        dispatchMain()

    default:
        return false
    }
}
