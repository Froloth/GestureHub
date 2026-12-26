import Foundation
import GestureCore
import HubCatalog
import SimulatorCoordination
import SimulatorEngine
import SimulatorTurbo

/// The commands of the tool inspect.
extension SimulatorCommandLine {
    func run(_ action: InspectAction, _ target: SimulatorTarget) throws -> Int32 {
        switch action {
        case .ps: try processes(target.udid)
        case .profile: try profile(target.udid)
        case .compare: return try compare(device(target))
        case .screenshot: try picture(device(target))
        case .describe: try elements(device(target))
        case .wait, .axAction: try element(action, device(target))
        case .logs: try logs(device(target))
        case .ocr: try text(device(target))
        case .audit: try audit(device(target))
        case .benchmark: try benchmark(device(target))
        }
        return 0
    }

    // MARK: Pictures

    private func picture(_ device: DeviceController) throws {
        let file = try arguments.file("file")
        if try arguments.require("dual") {
            let report = try FoldableDualScreenshot.capture(controller: device, baseOutputURL: file,
                                                            settleSeconds: arguments.require("settle_seconds"), cancel: cancel)
            return try done(GestureMCPServer.plain(report), """
            듀얼 스크린샷 저장 완료 (\(String(format: "%.0f", report.elapsedMs)) ms):
              커버(닫힘): \(report.foldedPath)
              메인(펼침): \(report.unfoldedPath)
            """)
        }
        if ["jpg", "jpeg"].contains(file.pathExtension.lowercased()) {
            let picture = try device.screenshotJPEG()
            try picture.data.write(to: file)
            return try done("저장: \(file.path) (\(picture.width)×\(picture.height), JPEG \(picture.data.count)바이트)")
        }
        try device.screenshotPNG().write(to: file)
        try done("저장: \(file.path) (\(Int(device.pixelSize.width))×\(Int(device.pixelSize.height)))")
    }

    /// 1 when the screen differs too much.
    private func compare(_ device: DeviceController) throws -> Int32 {
        let report = try SimulatorDeterministicTools.compareScreen(
            controller: device, baselineURL: arguments.file("baseline_path"), tolerance: arguments.require("tolerance"),
            channelThreshold: arguments.require("threshold"),
            diffOutURL: arguments.value("diff_path").map { URL(fileURLWithPath: $0) },
            recordMissing: arguments.require("record_baseline"))
        let (ratio, limit) = (String(format: "%.2f%%", report.differenceRatio * 100), String(format: "%.2f%%", report.tolerance * 100))
        let picture = report.diffPath.map { "\n  차이 이미지: \($0)" } ?? ""
        try done(GestureMCPServer.plain(report),
                 "\(report.passed ? "✓ PASS" : "✗ FAIL") · 차이 비율 \(ratio) (허용 \(limit))" + picture)
        return report.passed ? 0 : 1
    }

    // MARK: The accessibility tree

    private func elements(_ device: DeviceController) throws {
        let found = try arguments.require("ocr") ? SimulatorOCR.recognize(controller: device) : nil
        if options.json {
            let tree = GestureMCPServer.plain(try device.axElements())
            return try done(found.map { ["ax": tree, "ocr": GestureMCPServer.plain($0)] as Any } ?? tree, "")
        }
        var text = try device.axDescribe(client: options.owner, full: arguments.require("full"))
        if let found {
            text += String(format: "\n--- Vision OCR (%d개 · %.1fms) ---\n", found.items.count, found.elapsedMs)
            text += found.items.map { String(format: "  [%.3f, %.3f] %@", $0.centerX, $0.centerY, $0.text) }.joined(separator: "\n")
        }
        try done(text)
    }

    private func element(_ action: InspectAction, _ device: DeviceController) throws {
        guard let query = try arguments.target() else { throw GestureHubError("찾을 요소의 조건이 필요합니다") }
        let hit = action == .wait ? try device.axWait(query: query, timeout: arguments.require("seconds"), cancel: cancel)
            : try device.axPerform(query: query, action: arguments.choice("ax"), cancel: cancel)
        if action == .axAction, !cancel.finishDelivery() { throw GestureHubError("Cancelled after sending the AX action") }
        try done("[\(hit.index)] \(hit.summaryLine)")
    }

    private func audit(_ device: DeviceController) throws {
        let tree = try device.axElements()
        let report = SimulatorAXAuditor.audit(elements: tree.elements, screenSize: tree.screenSize)
        let issues = report.issues.map { issue -> [String: Any] in
            ["index": issue.elementIndex, "severity": issue.severity.rawValue, "kind": issue.kind, "role": issue.role,
             "title": issue.title, "detail": issue.detail]
        }
        let title = "접근성 감사 점수: \(report.score)/100 (검사 요소 \(report.checkedCount)개, 문제 \(report.issues.count)건)"
        let lines = report.issues.map { issue in
            "  [\(issue.severity == .error ? "오류" : "주의")] @\(issue.elementIndex) \(issue.role) - \(issue.title): \(issue.detail)"
        }
        try done(["score": report.score, "checked": report.checkedCount, "passed": report.passed, "issues": issues] as [String: Any],
                 ([title] + lines).joined(separator: "\n"))
    }

    // MARK: Text

    private func text(_ device: DeviceController) throws {
        let report = try SimulatorOCR.recognize(controller: device)
        let title = report.items.isEmpty ? String(format: "인식된 화면 텍스트 없음 (%.1f ms)", report.elapsedMs)
            : String(format: "▸ Vision OCR (%d개 항목 · %.1f ms)", report.items.count, report.elapsedMs)
        let lines = report.items.map { item in
            String(format: "  [%.3f, %.3f]  %@  (신뢰도 %.0f%%)", item.centerX, item.centerY, item.text, item.confidence * 100)
        }
        try done(["udid": report.udid, "elapsedMs": (report.elapsedMs * 10).rounded() / 10, "width": report.imageWidth,
                  "height": report.imageHeight, "count": report.items.count,
                  "items": GestureMCPServer.plain(report.items)] as [String: Any], ([title] + lines).joined(separator: "\n"))
    }

    private func logs(_ device: DeviceController) throws {
        let (bundle, seconds): (String, Double) = (try arguments.require("bundle_id"), try arguments.require("seconds"))
        let filter: String? = try arguments.value("filter")
        let show: (String) -> Void = { [host] line in
            host.write(line)
            fflush(stdout)
        }
        if try arguments.require("console") {
            try device.launchWithConsolePTY(bundleID: bundle, seconds: seconds, filter: filter, cancel: cancel, onLine: show)
        } else {
            try device.streamAppLogs(bundleID: bundle, filter: filter, seconds: seconds, includeDebug: arguments.require("debug"),
                                     cancel: cancel, onLine: show)
        }
    }

    // MARK: Processes and measurements

    private func processes(_ udid: String) throws {
        let list = SimulatorProcessInspector.list(udid: udid, filter: try arguments.value("filter"), sortBy: try arguments.choice("sort"))
        let title = String(format: "%-7@ %-6@ %6@ %8@ %-7@ %@", "PID" as NSString, "STATE" as NSString, "CPU%" as NSString,
                           "RSS(MB)" as NSString, "UPTIME" as NSString, "NAME" as NSString)
        let lines = list.map { process in
            String(format: "%-7d %-6@ %6.1f %8.1f %-7@ %@", process.pid, process.state as NSString, process.cpuPercent,
                   process.rssMB, process.uptime as NSString, process.name as NSString)
        }
        try done(["udid": udid, "count": list.count, "processes": GestureMCPServer.plain(list)] as [String: Any],
                 ([title] + lines).joined(separator: "\n"))
    }

    private func profile(_ udid: String) throws {
        let report = try SimulatorProfiler.sample(udid: udid, target: arguments.require("process"),
                                                  seconds: arguments.require("seconds"), format: arguments.choice("format"),
                                                  outputURL: arguments.value("path").map { URL(fileURLWithPath: $0) })
        let saved = report.outputPath.map { "프로파일 저장 완료 (\(report.format.rawValue)): \($0)\n" } ?? ""
        try done(["udid": report.udid, "pid": report.pid, "processName": report.processName, "seconds": report.seconds,
                  "totalSamples": report.totalSamples, "format": report.format.rawValue,
                  "outputPath": report.outputPath ?? NSNull(),
                  "hotSymbols": GestureMCPServer.plain(report.hotSymbols)] as [String: Any], saved + report.renderedOutput)
    }

    private func benchmark(_ device: DeviceController) throws {
        let report = try SimulatorBenchmark.run(controller: device, samples: arguments.require("samples"),
                                                includeFreezeThaw: arguments.require("freeze_test"))
        var lines = [
            "▸ \(report.deviceName) (\(report.resolution)) 벤치마크 (\(report.samples)회)",
            String(format: "  PNG 스크린샷(중앙값/최소): %.2f ms / %.2f ms", report.screenshotMedianMs, report.screenshotMinMs),
            String(format: "  JPEG 라이브 스트림(중앙값): %.2f ms", report.jpegStreamMedianMs),
            String(format: "  인프로세스 AX 스냅샷:      %.2f ms (요소 %d개)", report.axSnapshotMs, report.axElementCount)
        ]
        if let freeze = report.freezeMs, let thaw = report.thawMs {
            lines.append(String(format: "  Freeze / Thaw 전환:        %.2f ms / %.2f ms", freeze, thaw))
        }
        let metrics = report.metrics
        lines.append("  메모리 \(metrics.memoryLabel) · CPU \(metrics.cpuLabel) · 프로세스 \(metrics.processCount)개 · \(metrics.bufferMode)")
        try done(report.toJSON(), lines.joined(separator: "\n"))
    }
}
