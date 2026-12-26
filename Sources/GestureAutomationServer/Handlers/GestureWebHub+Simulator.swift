import Foundation
import GestureCore
import HubCatalog
import SimulatorCoordination
import SimulatorEngine
import SimulatorTurbo

/// The requests of the web hub that the tools gesture, input, inspect and app also have. Their arguments are checked.
extension GestureWebHub {
    /// One action of the page.
    func play(_ action: String, _ arguments: Arguments, on device: DeviceController, cancel: CancellationFlag) throws {
        let runner = GestureRunner(controller: device)
        switch action {
        case "tap", "drag":
            guard let spec = try GestureAction(rawValue: action)?.spec(arguments) else { return }
            try runner.run(.gesture(spec), cancel: cancel)
        case "pinch":
            var spec = GestureSpec(kind: .pinch)
            let isLarger = try arguments.require("scale") >= 1.0
            spec.center = try arguments.point()
            (spec.startRadius, spec.endRadius) = isLarger ? (0.10, 0.26) : (0.26, 0.10)
            spec.fingers = try arguments.require("fingers")
            try runner.run(.gesture(spec), cancel: cancel)
        case "button": try device.press(arguments.choice("button"), hold: arguments.require("hold"), cancel: cancel)
        case "rotate":
            let steps = try arguments.require("direction") == "left" ? 3 : 1
            let current = SimulatorRotationState.current(udid: device.udid).reference ?? .portrait
            let order = DeviceOrientation.clockwiseOrder
            try device.sendOrientation(order[(current.clockwiseIndex + steps) % order.count], cancel: cancel)
        case "hinge": try device.apply(InputAction.deviceControl(arguments), cancel: cancel)
        case "type": try device.type(arguments.require("text"), mode: arguments.choice("method"), cancel: cancel)
        case "biometric":
            try SimulatorBiometrics.perform(controller: device, action: arguments.choice("event"), kind: arguments.choice("sensor"))
        default: throw GestureHubError("Unknown op: \(action)")
        }
    }

    /// One command of the remote client. The answer has the keys that its version knows.
    func run(_ command: String, _ arguments: Arguments, udid: String, isBooted: Bool,
             cancel: CancellationFlag) throws -> [String: Any] {
        switch command {
        case "ocr", "ocr_tap", "ax", "ax_audit", "benchmark":
            return try read(command, arguments, udid: udid, cancel: cancel)
        case "ps":
            let list = SimulatorProcessInspector.list(udid: udid, filter: try arguments.value("filter"),
                                                      sortBy: try arguments.choice("sort"))
            return ["count": list.count, "processes": GestureMCPServer.plain(list)]
        case "profile":
            let report = try SimulatorProfiler.sample(udid: udid, target: arguments.require("process"),
                                                      seconds: arguments.require("seconds"), format: arguments.choice("format"),
                                                      outputURL: nil)
            return ["pid": report.pid, "processName": report.processName, "totalSamples": report.totalSamples,
                    "format": report.format.rawValue, "hotSymbols": GestureMCPServer.plain(report.hotSymbols),
                    "output": report.renderedOutput]
        case "env":
            let restarts: Bool = try arguments.require("reboot")
            defer { if restarts { discardController(for: udid, generation: cancel) } }
            return ["applied": try AppAction.apply(arguments, target(udid, isBooted), cancel)]
        case "fidelity":
            return ["mode": try AppAction.quality(arguments, target(udid, isBooted)), "note": AppAction.qualityScope]
        default: return try network(command, arguments, udid: udid, isBooted: isBooted, cancel: cancel)
        }
    }

    private func target(_ udid: String, _ isBooted: Bool) throws -> SimulatorTarget {
        SimulatorTarget(udid: udid, device: isBooted ? try controller(for: udid) : nil)
    }

    private func network(_ command: String, _ arguments: Arguments, udid: String, isBooted: Bool,
                         cancel: CancellationFlag) throws -> [String: Any] {
        let network = SimulatorNetworkManager.shared
        switch command {
        case "net_capture": return ["message": try AppAction.setCapture(arguments, target(udid, isBooted), cancel)]
        case "net_log":
            let events = network.logs(udid: udid, bundleID: try arguments.value("bundle_id"), filter: try arguments.value("filter"))
            return ["count": events.count, "events": GestureMCPServer.plain(events)]
        case "net_mock_add": return ["mock": GestureMCPServer.plain(try AppAction.addMock(arguments, udid: udid))]
        case "net_mock_list":
            let rules = network.listMocks(udid: udid)
            return ["count": rules.count, "mocks": GestureMCPServer.plain(rules)]
        case "net_mock_clear":
            try network.clearMocks(udid: udid)
            return [:]
        default: throw GestureHubError("Unknown remote cmd: \(command)")
        }
    }

    /// What needs a running simulator.
    private func read(_ command: String, _ arguments: Arguments, udid: String, cancel: CancellationFlag) throws -> [String: Any] {
        let device = try controller(for: udid)
        switch command {
        case "ocr_tap":
            let hit = try Self.tapText(arguments, device, cancel).item
            return ["tapped": hit.text, "x": hit.centerX, "y": hit.centerY]
        case "ocr":
            let report = try SimulatorOCR.recognize(controller: device)
            return ["elapsedMs": report.elapsedMs, "items": GestureMCPServer.plain(report.items)]
        case "ax":
            var text = try device.axDescribe(client: "webhub", full: arguments.require("full"))
            if try arguments.require("ocr") {
                let lines = try SimulatorOCR.recognize(controller: device).items
                    .map { String(format: "[%.2f,%.2f] %@", $0.centerX, $0.centerY, $0.text) }
                text += "\n--- Vision OCR ---\n" + lines.joined(separator: "\n")
            }
            return ["text": text]
        case "ax_audit":
            let tree = try device.axElements()
            let report = SimulatorAXAuditor.audit(elements: tree.elements, screenSize: tree.screenSize)
            return ["score": report.score, "elements": tree.elements.count, "issues": GestureMCPServer.plain(report.issues)]
        default:
            let report = try SimulatorBenchmark.run(controller: device, samples: arguments.require("samples"),
                                                    includeFreezeThaw: arguments.require("freeze_test"))
            return ["benchmark": report.toJSON()]
        }
    }

    /// Finds text in the picture and taps its middle. Shared with the command.
    static func tapText(_ arguments: Arguments, _ device: DeviceController,
                        _ cancel: CancellationFlag?) throws -> (item: SimulatorOCRItem, elapsedMs: Double) {
        let wanted: String = try arguments.require("text")
        let report = try SimulatorOCR.recognize(controller: device)
        guard let hit = SimulatorOCR.findMatch(query: wanted, exact: try arguments.require("exact"), in: report) else {
            throw GestureHubError("OCR found no such text on the screen: \(wanted)")
        }
        try cancel?.check()
        var tap = GestureSpec(kind: .tap)
        tap.center = NPoint(hit.centerX, hit.centerY)
        try GestureRunner(controller: device).run(.gesture(tap), cancel: cancel)
        return (hit, report.elapsedMs)
    }
}
