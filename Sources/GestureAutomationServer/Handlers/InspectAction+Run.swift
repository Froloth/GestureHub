import CoreGraphics
import Foundation
import GestureCore
import HubCatalog
import SimulatorEngine
import SimulatorTurbo

extension InspectAction: CatalogAction {
    typealias Output = GestureMCPServer.Output

    func run(_ arguments: Arguments, on call: SimulatorCall) throws -> Output {
        let device = try call.device(arguments)
        switch self {
        case .screenshot:
            return try arguments.require("dual") ? bothScreens(arguments, call, device) : picture(arguments, call, device)
        case .describe: return try elements(arguments, call, device)
        case .wait: return try wait(arguments, call, device)
        case .axAction:
            let action: SimulatorAXAction = try arguments.choice("ax")
            let hit = try device.axPerform(query: Self.target(arguments), action: action, cancel: call.cancel)
            let output = call.done(.sent, "\(action.rawValue) [\(hit.index)] \(hit.summaryLine)", unchecked: "what the app made of it")
            let described = try call.describing(arguments, device, output)
            try call.finishDelivery("AX \(action.rawValue)")
            return described
        case .logs: return try logs(arguments, call, device)
        case .ocr:
            let report = try arguments.languages(for: entry).map { try SimulatorOCR.recognize(controller: device, languages: $0) }
                ?? SimulatorOCR.recognize(controller: device)
            return call.value(["elapsed_ms": report.elapsedMs, "count": report.items.count,
                               "items": report.items.map { Self.textItem($0, call.list) }])
        case .audit:
            let tree = try device.axElements()
            let report = SimulatorAXAuditor.audit(elements: tree.elements, screenSize: tree.screenSize)
            return call.value(["score": report.score, "elements": tree.elements.count,
                               "issues": GestureMCPServer.plain(report.issues)])
        case .ps:
            let list = SimulatorProcessInspector.list(udid: device.udid, filter: try arguments.value("filter"),
                                                      sortBy: try arguments.choice("sort"))
            return call.value(["count": list.count, "processes": GestureMCPServer.plain(list)])
        case .profile: return try profile(arguments, call, device)
        case .benchmark:
            let report = try SimulatorBenchmark.run(controller: device, samples: arguments.require("samples"),
                                                    includeFreezeThaw: arguments.require("freeze_test"))
            guard call.list == .new else { return call.value(report.toJSON()) }
            return call.done(.sent, "Ran benchmark", "", report.toJSON(), unchecked: "the device's final freeze state")
        case .compare: return try compare(arguments, call, device)
        }
    }

    private static func target(_ arguments: Arguments) throws -> SimulatorAXQuery {
        guard let query = try arguments.target() else { throw GestureHubError("target is required") }
        return query
    }

    // MARK: Pictures

    private func bothScreens(_ arguments: Arguments, _ call: SimulatorCall, _ device: DeviceController) throws -> Output {
        let report = try FoldableDualScreenshot.capture(controller: device, baseOutputURL: arguments.file("path"),
                                                        settleSeconds: arguments.require("settle_seconds"), cancel: call.cancel)
        var data: [String: Any] = ["folded": report.foldedPath, "unfolded": report.unfoldedPath, "elapsed_ms": report.elapsedMs]
        if call.list == .new, let angle = device.hingeReading(cancel: call.cancel) {
            data["hinge_degrees"] = (angle.degrees * 10).rounded() / 10
            data["source"] = angle.source.rawValue
        }
        guard call.list == .new else { return call.value(data) }
        return call.done(.sent, "Saved both screens", "", data, unchecked: "whether both pictures show the expected layout")
    }

    private func picture(_ arguments: Arguments, _ call: SimulatorCall, _ device: DeviceController) throws -> Output {
        guard let surface = device.copySurface(), let screen = SurfaceImage.cgImage(from: surface) else {
            throw GestureHubError(call.list == .legacy ? "화면을 읽지 못했습니다" : "Could not read the screen")
        }
        let points = Int(max(device.pointSize.width, device.pointSize.height).rounded())
        var image = SurfaceImage.resized(screen, maxSide: try arguments.value("max_size") ?? points)
        if try arguments.require("guides") {
            let step: Double? = try arguments.value("grid_step")
            let elements = try device.axElements().elements.filter(\.isVisible)
            image = try SimulatorAXGuideRenderer.drawGuides(on: image, elements: elements, gridStep: step.map { CGFloat($0) }, strict: call.list == .new)
        }
        let (width, height) = (Int(device.pixelSize.width), Int(device.pixelSize.height))
        if call.list == .legacy {
            return .image(try SurfaceImage.png(image), mime: "image/png",
                          note: "\(image.width)×\(image.height) (원본 \(width)×\(height))")
        }
        let format: String = try arguments.require("format")
        let data = format == "png" ? try SurfaceImage.png(image)
            : try SurfaceImage.jpeg(image, quality: arguments.require("quality"))
        return .image(data, mime: "image/\(format)",
                      note: "\(image.width)x\(image.height) \(format) \(data.count)B (screen \(width)x\(height)px)")
    }

    private func compare(_ arguments: Arguments, _ call: SimulatorCall, _ device: DeviceController) throws -> Output {
        let baseline = try arguments.file("baseline_path")
        let records: Bool = try arguments.require("record_baseline")
        if call.list == .new, !records, !FileManager.default.fileExists(atPath: baseline.path) {
            throw entry.failure("no_baseline", "there is no file at \(baseline.path)")
        }
        let report = try SimulatorDeterministicTools.compareScreen(
            controller: device, baselineURL: baseline, tolerance: arguments.require("tolerance"),
            channelThreshold: arguments.require("threshold"),
            diffOutURL: arguments.value("diff_path").map { URL(fileURLWithPath: $0) }, recordMissing: records)
        let data = GestureMCPServer.plain(report) as? [String: Any] ?? [:]
        guard call.list == .new, report.recordedMissing || report.diffPath != nil else { return call.value(data) }
        return call.done(.sent, "Saved comparison output", "", data, unchecked: "saved image contents")
    }

    // MARK: Text on the screen

    private func elements(_ arguments: Arguments, _ call: SimulatorCall, _ device: DeviceController) throws -> Output {
        var text = try call.server.describe(device, full: arguments.require("full"))
        if try arguments.require("ocr") {
            let found = try SimulatorOCR.recognize(controller: device)
            let lines = found.items.map { String(format: "[OCR %.2f,%.2f] %@", $0.centerX, $0.centerY, $0.text) }
            let time = String(format: "%.1f", found.elapsedMs)
            text += "\n--- Vision OCR (\(found.items.count) items, \(time)ms) ---\n" + lines.joined(separator: "\n")
        }
        return .text(text)
    }

    static func textItem(_ item: SimulatorOCRItem, _ list: ToolList) -> Any {
        guard list == .new, var data = GestureMCPServer.plain(item) as? [String: Any] else { return GestureMCPServer.plain(item) }
        data["center_x"] = item.centerX
        data["center_y"] = item.centerY
        return data
    }

    private func wait(_ arguments: Arguments, _ call: SimulatorCall, _ device: DeviceController) throws -> Output {
        let query = try Self.target(arguments), seconds: Double = try arguments.require("seconds")
        return try waited(call) { try device.axWait(query: query, timeout: seconds, cancel: call.cancel) }
    }

    /// The new list names a wait that ran out of time `timeout`. A screen that no look could read keeps its own reason.
    func waited(_ call: SimulatorCall, _ wait: () throws -> SimulatorAXElement) throws -> Output {
        do {
            let hit = try wait()
            return .text("Found [\(hit.index)] \(hit.summaryLine)")
        } catch let error as SimulatorAXWaitFailure where call.list == .new {
            throw error.unread ?? entry.failure("timeout", error.message)
        }
    }

    // MARK: Logs and processes

    private func logs(_ arguments: Arguments, _ call: SimulatorCall, _ device: DeviceController) throws -> Output {
        let seconds: Double = try arguments.require("seconds")
        let (bundle, filter): (String, String?) = (try arguments.require("bundle_id"), try arguments.value("filter"))
        let lines = LogLines(limit: SimulatorLimits.logLines)
        let console: Bool = try arguments.require("console")
        if console {
            if call.list == .new {
                do {
                    try device.command(["simctl", "get_app_container", device.udid, bundle, "app"])
                } catch {
                    try device.requireOpenInput()
                    throw GestureHubError("\(bundle) is not installed on \(device.udid)")
                }
            }
            try device.launchWithConsolePTY(bundleID: bundle, seconds: seconds, filter: filter, cancel: call.cancel, onLine: lines.add)
        } else {
            try device.streamAppLogs(bundleID: bundle, filter: filter, seconds: seconds, includeDebug: arguments.require("debug"),
                                     cancel: call.cancel, onLine: lines.add)
        }
        let text = lines.text ?? "No log lines in \(seconds)s"
        if console && call.list == .new {
            return call.done(.sent, text, unchecked: "whether the app started or why it exited")
        }
        return .text(text)
    }

    private func profile(_ arguments: Arguments, _ call: SimulatorCall, _ device: DeviceController) throws -> Output {
        let format: SimulatorProfileFormat = try arguments.choice("format")
        let path: String? = try arguments.value("path")
        let report = try SimulatorProfiler.sample(udid: device.udid, target: arguments.require("process"),
                                                  seconds: arguments.require("seconds"), format: format,
                                                  outputURL: path.map { URL(fileURLWithPath: $0) })
        if format == .text, path == nil { return .text(report.renderedOutput) }
        return Self.result(report, call)
    }

    static func result(_ report: SimulatorProfileReport, _ call: SimulatorCall) -> Output {
        let data: [String: Any] = [
            "pid": report.pid, "process": report.processName, "samples": report.totalSamples,
            "format": report.format.rawValue, "path": report.outputPath ?? NSNull(),
            "hot_symbols": GestureMCPServer.plain(report.hotSymbols)
        ]
        if call.list == .new, report.outputPath != nil {
            return call.done(.sent, "Saved profile", "", data, unchecked: "saved file contents")
        }
        var output = call.value(data)
        if call.list == .new, report.outputPath == nil {
            call.add("No trace was kept. Give path to write one.", as: "note", to: &output)
        }
        return output
    }
}

/// The first lines of a log, and the number of those that came after them.
private final class LogLines: @unchecked Sendable {
    private let limit: Int
    private let lock = NSLock()
    private var lines: [String] = []
    private var dropped = 0

    init(limit: Int) { self.limit = limit }

    func add(_ line: String) {
        lock.withLock { if lines.count < limit { lines.append(line) } else { dropped += 1 } }
    }

    var text: String? {
        lock.withLock {
            guard !lines.isEmpty else { return nil }
            return lines.joined(separator: "\n") + (dropped > 0 ? "\n… \(dropped) more line(s) dropped" : "")
        }
    }
}

extension Entry {
    /// An error that the entry declares, with the way out that it names.
    func failure(_ code: String, _ detail: String) -> GestureHubError {
        let cure = errors.first { $0.code == code }?.cure ?? ""
        return GestureHubError("\(code): \(detail). \(cure)", code: code)
    }
}
