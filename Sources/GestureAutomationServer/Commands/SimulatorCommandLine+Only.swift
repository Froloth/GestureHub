import Foundation
import GestureCore
import HubCatalog
import SimulatorEngine
import SimulatorTurbo

/// The commands that no tool has.
extension SimulatorCommandLine {
    func run(_ command: SimulatorCommand, _ target: SimulatorTarget, token: String?) throws -> Int32 {
        let device = try device(target)
        switch command {
        case .tapText:
            let (hit, time) = try GestureWebHub.tapText(arguments, device, cancel)
            try done(["udid": device.udid, "tapped": hit.text, "x": hit.centerX, "y": hit.centerY, "elapsedMs": time] as [String: Any],
                     String(format: "OCR 탭 완료 (%.1fms): \"%@\" @ (%.3f, %.3f)", time, hit.text, hit.centerX, hit.centerY))
        case .hid:
            let (page, usage): (Int, Int) = (try arguments.require("page"), try arguments.require("usage"))
            try device.preparedDown(keyboard: false, cancel: cancel) {
                try device.hidUsage(page: UInt32(page), usage: UInt32(usage), down: true)
            }
            GestureRunner.sleep(for: try arguments.require("hold"), cancel: cancel)
            try device.hidUsage(page: UInt32(page), usage: UInt32(usage), down: false)
            try done("HID \(page)/\(usage) 눌렀습니다")
        case .nextLanguage: try done("입력 언어: \(device.nextInputLanguage(cancel: cancel).label)")
        case .capsLock:
            try device.preparedDown(keyboard: true, cancel: cancel) {
                try device.key(Keyboard.capsLock, down: true)
            }
            GestureRunner.sleep(for: 0.05, cancel: cancel)
            try device.key(Keyboard.capsLock, down: false)
            try done("Caps Lock을 눌렀습니다(입력창에 포커스가 있으면 영문↔비영문이 바뀝니다)")
        case .removeKeyboard:
            let name: String = try arguments.require("keyboard")
            guard let keyboard = device.keyboards().first(where: { $0.identifier == name || $0.mode == name }) else {
                throw GestureHubError("기기에 없는 키보드: \(name)")
            }
            try device.removeKeyboard(keyboard.identifier)
            try done("지웠습니다: \(keyboard.label)")
        case .launchBuilt: try launch(device)
        case .record: try record(device)
        case .monkey: return try monkey(device, token: token)
        case .selftest: return try selftest(device, token: token)
        case .keyboardCatalog, .example, .exportTest: return try runOnFiles(command)
        }
        return 0
    }

    private func launch(_ device: DeviceController) throws {
        let folders: [String] = try arguments.value("build_roots") ?? []
        let roots = folders.map { URL(fileURLWithPath: $0, isDirectory: true) }
        let bundle: String = try arguments.require("bundle_id")
        let result = try SimulatorDiagnostics.installIfNeededAndLaunch(
            udid: device.udid, bundleID: bundle, scheme: arguments.value("scheme"),
            roots: roots.isEmpty ? nil : roots + SimulatorDiagnostics.defaultBuildRoots(), reinstall: arguments.require("reinstall"))
        let installed = result.installed?.path.path
        try done(["udid": device.udid, "bundleID": bundle, "installed": installed ?? NSNull(), "launch": result.launch] as [String: Any],
                 (installed.map { "설치: \($0)\n" } ?? "") + "실행: \(result.launch)")
    }

    /// Ctrl-C ends the recording early. The file is complete then too.
    private func record(_ device: DeviceController) throws {
        let codec: String = try arguments.require("codec")
        var display: String? = try arguments.value("display")
        if display == nil, device.isFoldable, let lit = device.followLitDisplay() { display = String(lit) }
        let file = try SimulatorDiagnostics.recordVideo(
            udid: device.udid, path: arguments.require("file"), seconds: arguments.require("seconds"), codec: codec, display: display,
            cancel: cancel, onStarted: { [host, options] in
                if !options.json { host.write("녹화 중… (Ctrl-C로 멈춤)") }
                fflush(stdout)
            })
        host.write(options.json ? GestureMCPServer.compactJSON(["udid": device.udid, "path": file.path, "codec": codec,
                                                                "display": display ?? NSNull()] as [String: Any])
            : "저장: \(file.path)")
    }

    // MARK: Tests

    /// 1 when the app ended.
    func gestureCheck(_ device: DeviceController, token: String?) -> (Int) throws -> Void {
        { [host] index in
            do {
                guard let token else { throw GestureHubError("Missing lease") }
                try host.store.authorize(.command, udid: device.udid, intent: .operate, token: token)
                try host.store.validate(token: token, udid: device.udid, extend: SimulatorLimits.leaseDuration(0))
            } catch {
                throw GestureHubError("Stopped before gesture \(index + 1): \(error.localizedDescription)")
            }
        }
    }

    private func monkey(_ device: DeviceController, token: String?) throws -> Int32 {
        var plan = MonkeyConfig(bundleID: try arguments.require("bundle_id"))
        plan.count = try arguments.require("count")
        if let seed = try SimulatorLimits.seed(arguments) { plan.seed = seed }
        host.write("▸ 몽키 테스트: \(plan.bundleID) · \(plan.count)번 · 시드 \(plan.seed)")
        let report = try Monkey.run(runner: GestureRunner(controller: device), config: plan, cancel: cancel,
                                    beforeGesture: gestureCheck(device, token: token)) { [host] index, spec in
            host.write(String(format: "  %3d  %@", index + 1, spec.summary))
        }
        let file = URL(fileURLWithPath: try arguments.value("file") ?? "monkey-\(report.seed).json")
        try report.reproduction.save(to: file)
        guard report.crashed else {
            try done("✓ \(report.executed)번 제스처 동안 앱이 살아 있었습니다. 시나리오: \(file.path)")
            return 0
        }
        host.write("✗ \(report.executed)번째 제스처 뒤 앱이 종료됐습니다. 재현 시나리오: \(file.path)")
        if let log = report.crashLog { host.write("  크래시 로그: \(log.path)") }
        return 1
    }

    static func labCases(_ arguments: Arguments) throws -> [LabTestCase] {
        let only: String? = try arguments.value("only")
        let cases = LabSuite.standard().filter { item in only.map { item.name.contains($0) } ?? true }
        guard !cases.isEmpty else { throw GestureHubError("--only: no GestureLab case matches \(only ?? "")") }
        return cases
    }

    private func selftest(_ device: DeviceController, token: String?) throws -> Int32 {
        let cases = try Self.labCases(arguments)
        let log = try host.lab(device.udid, cancel)
        try log.launchForTest(udid: device.udid)
        let results = try GestureRunner(controller: device).runLabSuite(cases, log: log, cancel: cancel,
                                                                      beforeGesture: gestureCheck(device, token: token)) { [host] _, result in
            host.write("\(result.passed ? "PASS" : "FAIL")  \(result.name)")
            guard !result.passed else { return }
            host.write("      없음: \(result.missing.joined(separator: " | "))")
            host.write("      관찰: \(result.observed.joined(separator: " | "))")
        }
        guard !results.isEmpty else { throw GestureHubError("No GestureLab case ran") }
        let passed = results.filter(\.passed).count
        try done("\n결과: \(passed)/\(results.count) 통과")
        return passed == results.count ? 0 : 1
    }

    // MARK: Files

    func runOnFiles(_ command: SimulatorCommand) throws -> Int32 {
        switch command {
        case .keyboardCatalog:
            for keyboard in KeyboardCatalog.all { host.write("\(keyboard.label)\t\(keyboard.identifier)") }
        case .example:
            let file: String = try arguments.require("file")
            try Self.example.save(to: URL(fileURLWithPath: file))
            try done("예제 시나리오 저장: \(file)")
        default:
            let scenario = try arguments.scenario("scenario")
            let code = XCUITestExporter.swift(scenario, bundleID: try arguments.value("bundle_id"))
            guard let file: String = try arguments.value("file") else {
                host.write(code)
                return 0
            }
            try code.write(toFile: file, atomically: true, encoding: .utf8)
            try done("XCUITest 저장: \(file)")
        }
        return 0
    }

    private static var example: Scenario {
        var drag = GestureSpec(kind: .drag)
        drag.fingers = 3
        drag.center = NPoint(0.5, 0.7)
        drag.end = NPoint(0.5, 0.4)
        var pinch = GestureSpec(kind: .pinch)
        pinch.center = NPoint(0.5, 0.55)
        return Scenario(name: "GestureLab 예제 테스트", steps: [
            ScenarioStep(.statusBarOverride(true), pauseAfter: 0.3),
            ScenarioStep(.terminateApp(LabSuite.bundleID), pauseAfter: 0.5),
            ScenarioStep(.launchApp(LabSuite.bundleID), pauseAfter: 1.5),
            ScenarioStep(.gesture(drag)),
            ScenarioStep(.gesture(pinch)),
            // The log at the bottom changes with the order of the recognizers, so only the area of the paths is compared.
            ScenarioStep(.expectScreen(name: "3손가락-드래그-후-핀치", tolerance: 0.01,
                                       region: ScreenRegion(x: 0, y: 0.12, width: 1, height: 0.6)), pauseAfter: 0),
            ScenarioStep(.captureScreenshot(name: "끝"), pauseAfter: 0),
            ScenarioStep(.statusBarOverride(false), pauseAfter: 0)
        ])
    }
}
