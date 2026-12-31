import Foundation
import GestureCore
import HubCatalog
import PhysicalDeviceKit
import SimulatorCoordination
import SimulatorEngine
import SimulatorTurbo

/// The commands of the tool app.
extension SimulatorCommandLine {
    func run(_ action: AppAction, _ target: SimulatorTarget, token: String?) throws -> Int32 {
        switch action {
        case .env:
            let applied = try AppAction.apply(arguments, target, cancel)
            guard cancel.finishDelivery() else { throw GestureHubError("Cancelled after applying \(applied.joined(separator: ", "))") }
            try done(["ok": true, "udid": target.udid, "applied": applied] as [String: Any],
                     "테스트 환경 적용 완료 (\(target.udid)): \(applied.joined(separator: ", "))")
        case .fidelity:
            let quality = try AppAction.quality(arguments, target)
            try done(["ok": true, "udid": target.udid, "mode": quality, "note": AppAction.qualityScope] as [String: Any],
                     "시뮬레이터 그래픽 품질: \(quality). 이 Mac의 모든 시뮬레이터에 적용됩니다. 동작 줄이기만 이 기기의 설정입니다.")
        case .net: try network(target)
        case .appCache: try cache(target)
        case .scenario: return try scenario(device(target), token: token)
        case .install:
            let path: String = try arguments.require("path")
            try device(target).install(appPath: path)
            try done("설치: \(path)")
        case .photos: try done("넣었습니다: \(device(target).seedPhotos(imagePaths: arguments.require("paths")))개")
        case .sensorReplay:
            try staged(SensorReplayStager(store: host.store).stageSimulator(
                udid: device(target).udid, bundleID: arguments.require("bundle_id"), timeline: arguments.document("timeline").data,
                requester: .init(owner: options.owner, leaseToken: token)))
        case .uiGet, .uiAppearance, .uiContentSize, .uiContrast: try settings(action, device(target))
        case .launch, .terminate, .openURL, .location, .push, .privacy, .statusBar:
            throw GestureHubError("\(entry.name) has no command") // The catalog has none, so the parser refuses it.
        }
        return 0
    }

    private func settings(_ action: AppAction, _ device: DeviceController) throws {
        switch action {
        case .uiAppearance:
            let mode: String = try arguments.require("appearance")
            try device.setAppearance(dark: mode == "dark")
            try done("화면 모드: \(mode)")
        case .uiContentSize:
            let size: ContentSize = try arguments.choice("size")
            try device.setContentSize(size)
            try done("글자 크기: \(size.label)")
        case .uiContrast:
            let isOn: Bool = try arguments.require("enabled")
            try device.setIncreaseContrast(isOn)
            try done("대비 높이기: \(isOn ? "켬" : "끔")")
        default:
            let settings = device.uiSettings()
            try done("""
            화면 모드: \(settings.dark.map { $0 ? "다크" : "라이트" } ?? "지원 안 함")
            글자 크기: \(settings.contentSize?.label ?? "지원 안 함")
            대비 높이기: \(settings.increaseContrast.map { $0 ? "켬" : "끔" } ?? "지원 안 함")
            """)
        }
    }

    // MARK: Network

    private func network(_ target: SimulatorTarget) throws {
        let network = SimulatorNetworkManager.shared, udid = target.udid
        switch try arguments.require("op", as: String.self) {
        case "capture":
            let message = try AppAction.setCapture(arguments, target, cancel)
            guard cancel.finishDelivery() else { throw GestureHubError("Cancelled after \(message)") }
            try done(["ok": true, "udid": udid, "bundleID": arguments.require("bundle_id", as: String.self),
                      "enabled": arguments.require("enabled", as: Bool.self), "message": message] as [String: Any], message)
        case "mock_add":
            let rule = try AppAction.addMock(arguments, udid: udid)
            let answer = rule.fail.map { "장애(\($0))" } ?? "HTTP \(rule.status)"
            try done(["ok": true, "udid": udid, "mock": GestureMCPServer.plain(rule)] as [String: Any],
                     "네트워크 Mock 추가 [\(rule.id)]: \(rule.url) → \(answer)")
        case "mock_list":
            let rules = network.listMocks(udid: udid)
            let lines = rules.map { rule in
                let delay = rule.latencyMs.map { " (+\($0)ms)" } ?? ""
                return "[\(rule.id)]  \(rule.url)  →  \(rule.fail.map { "FAIL:\($0)" } ?? "HTTP \(rule.status)")\(delay)"
            }
            try done(["udid": udid, "count": rules.count, "mocks": GestureMCPServer.plain(rules)] as [String: Any],
                     rules.isEmpty ? "활성 네트워크 Mock 규칙이 없습니다" : lines.joined(separator: "\n"))
        case "mock_clear":
            try network.clearMocks(udid: udid)
            try done(["ok": true, "udid": udid, "cleared": true] as [String: Any], "모든 네트워크 Mock 규칙을 비웠습니다: \(udid)")
        default: try requests(network, udid)
        }
    }

    private func requests(_ network: SimulatorNetworkManager, _ udid: String) throws {
        let events = network.logs(udid: udid, bundleID: try arguments.value("bundle_id"), filter: try arguments.value("filter"))
        let lines = events.map { event in
            let result = event.fail.map { "FAIL:\($0)" } ?? "\(event.status)"
            return String(format: "%@ %-5@ %-8@ %6.1fms  %@", event.mocked ? "[MOCK]" : "[LIVE]", event.method as NSString,
                          result as NSString, event.durationMs, event.url)
        }
        try done(["udid": udid, "count": events.count, "events": GestureMCPServer.plain(events)] as [String: Any],
                 events.isEmpty ? "캡처된 네트워크 요청이 없습니다 (`gesturectl net capture <번들ID> on --relaunch`로 활성화)"
                     : lines.joined(separator: "\n"))
    }

    // MARK: Install cache

    private static let sameCode = "같은 코드(LC_UUID)입니다. 리소스는 비교하지 않았습니다"

    private func cache(_ target: SimulatorTarget) throws {
        switch try arguments.require("op", as: String.self) {
        case "diff":
            let difference = try MachOAppCache.diff(udid: target.udid, appURL: arguments.file("path"))
            let changed = difference.changedSlices
            try done(noted(GestureMCPServer.plain(difference), difference.identical),
                     difference.identical ? "✓ \(Self.sameCode): \(difference.bundleID)"
                         : "변경된 Mach-O 슬라이스 \(changed.count)개: \(changed.joined(separator: ", "))")
        case "install":
            let result = try MachOAppCache.installSmart(controller: device(target), appURL: arguments.file("path"),
                                                        ifChanged: !arguments.require("force"), cancel: cancel)
            let bundle = result.fingerprint.bundleID
            let data: [String: Any] = ["ok": true, "udid": target.udid, "bundleID": bundle, "skipped": result.skipped,
                                       "elapsedMs": (result.elapsedMs * 10).rounded() / 10]
            try done(noted(data, result.skipped), result.skipped
                ? String(format: "재설치를 생략했습니다(%.1f ms). %@: %@", result.elapsedMs, Self.sameCode, bundle)
                : String(format: "설치 및 Mach-O 지문 캐시 완료 (%.0f ms): %@", result.elapsedMs, bundle))
        default: throw GestureHubError("Expected app-cache install or diff")
        }
    }

    private func noted(_ data: Any, _ isSame: Bool) -> Any {
        guard isSame, var object = data as? [String: Any] else { return data }
        object["note"] = AppAction.sameCode
        return object
    }

    // MARK: Files that hold steps

    func scenarioContext(_ file: URL, folder: String? = nil) throws -> ScenarioRunContext {
        var context = ScenarioRunContext.beside(scenarioFile: file)
        if let artifacts: String = try arguments.value("artifacts") { context.artifactDirectory = URL(fileURLWithPath: artifacts) }
        if let folder {
            context.baselineDirectory = context.baselineDirectory?.appendingPathComponent(folder)
            context.artifactDirectory = context.artifactDirectory?.appendingPathComponent(folder)
        }
        context.updateBaselines = try arguments.require("update_baselines")
        return context
    }

    private func scenario(_ device: DeviceController, token: String?) throws -> Int32 {
        let file = try arguments.file("path")
        let scenario = try arguments.scenario("path")
        host.write("▸ \(scenario.name) · \(device.name)")
        return try reporting { reports in
            _ = try GestureRunner(controller: device).leasedTest(scenario, context: scenarioContext(file),
                                                                store: host.store, token: token, cancel: cancel, onResult: show,
                                                                onReport: { reports.append($0) })
        }
    }

    func show(_ result: StepResult) {
        let mark = switch result.status {
        case .passed: "✓"
        case .failed: "✗"
        case .skipped: "–"
        case .recorded: "●"
        }
        host.write(String(format: "  %@ %2d. %@%@", mark, result.index + 1, result.summary, result.message.map { "  - \($0)" } ?? ""))
        guard result.status == .failed else { return }
        for artifact in result.artifacts { host.write("       \(artifact.path)") }
    }

    func reporting(_ run: (inout [ScenarioReport]) throws -> Void) throws -> Int32 {
        var reports: [ScenarioReport] = []
        let outcome = Result { try run(&reports) }
        if let file: String = try arguments.value("junit") {
            try JUnitReport.xml(reports).write(toFile: file, atomically: true, encoding: .utf8)
            host.write("JUnit 리포트: \(file)")
        }
        try outcome.get()
        let (failures, steps) = (reports.reduce(0) { $0 + $1.failures }, reports.reduce(0) { $0 + $1.results.count })
        try done(failures == 0 ? "결과: 통과 (\(steps)단계)" : "결과: 실패 \(failures)/\(steps)단계")
        return failures == 0 ? 0 : 1
    }

    // MARK: Sensors

    private func staged(_ receipt: SensorReplayStagingReceipt) throws {
        let summary = receipt.summary
        try done(GestureMCPServer.plain(receipt), "올렸습니다: \(receipt.path) (\(receipt.bytes)바이트, "
            + "이벤트 \(summary.eventCount)개, \(summary.durationMs)ms) · 준비 표시 \(receipt.readyMarker)")
    }

    // MARK: Without a simulator

    func runOnFiles() throws -> Int32 {
        if let command = SimulatorCommand.allCases.first(where: { $0.entry.name == entry.name }) { return try runOnFiles(command) }
        if entry.name == AppAction.appCache.entry.name {
            if try arguments.require("op", as: String.self) == "clear" {
                var selected: String? = try common.value("udid")
                if let name = selected, UUID(uuidString: name) == nil {
                    let matches = try host.devices().filter { $0.name.caseInsensitiveCompare(name) == .orderedSame }
                    guard let device = matches.first(where: \.isBooted) ?? matches.first else {
                        throw GestureHubError("Unknown simulator: \(name)")
                    }
                    selected = device.udid
                }
                if let token: String = try common.value("lease") {
                    guard let lease = host.store.lease(token: token) else { throw LeaseError.unknownToken(token) }
                    if let selected { try host.store.validate(token: token, udid: selected) }
                    selected = lease.udid
                }
                let removed = host.clearCache(selected)
                try done(["ok": true, "removed": removed] as [String: Any], "Mach-O 앱 설치 캐시 \(removed)건 초기화 완료")
                return 0
            }
            let print = try MachOAppCache.inspect(appURL: arguments.file("path"))
            let title = "▸ \(print.bundleName) (\(print.bundleID)) · digest \(print.combinedDigest) · Mach-O 슬라이스 \(print.slices.count)개"
            try done(GestureMCPServer.plain(print), ([title] + print.slices.map { "  \($0.uuid)  \($0.relativePath)" }).joined(separator: "\n"))
            return 0
        }
        // sensor-replay with a physical device.
        let (name, bundle): (String, String) = (try arguments.require("device"), try arguments.require("bundle_id"))
        let data = try arguments.document("timeline").data, owner = options.owner
        let cancel = self.cancel
        try staged(GestureMCPServer.offMain {
            let device = try PhysicalDeviceManager().allow(deviceID: name)
            return try SensorReplayStager().stageDevice(identifier: device.identifier.uuidString, bundleID: bundle, timeline: data,
                                                        requester: .init(owner: owner)) { _ in try cancel.check() }
        })
        return 0
    }
}
