import Foundation
import GestureCore
import HubCatalog
import SimulatorCoordination
import SimulatorEngine
import SimulatorTurbo

extension AppAction: CatalogAction {
    typealias Output = GestureMCPServer.Output

    func run(_ arguments: Arguments, on call: SimulatorCall) throws -> Output {
        let device = try call.device(arguments)
        switch self {
        case .launch:
            let runner = GestureRunner(controller: device)
            try runner.launchAndWaitUntilReady(bundleID: arguments.require("bundle_id"), cancel: call.cancel)
            return try call.describing(arguments, device, call.done(.sent, "Launched", "실행했습니다", unchecked: "what the app shows"))
        case .openURL:
            try device.openURL(arguments.require("url"))
            return try call.describing(arguments, device, call.done(.sent, "Opened", "열었습니다", unchecked: "which app opened it"))
        case .terminate:
            try device.terminate(bundleID: arguments.require("bundle_id"))
            return call.done(.sent, "Terminated", "종료했습니다", unchecked: "whether the app still runs")
        case .install:
            try device.install(appPath: arguments.require("path"))
            return call.done(.sent, "Installed", "설치했습니다", unchecked: "whether the app starts")
        case .photos:
            return call.done(.sent, "Added", "", ["added": try device.seedPhotos(imagePaths: arguments.require("paths"))],
                             unchecked: "whether the photo library shows them")
        case .location, .push, .privacy, .statusBar: return try system(arguments, call, device)
        case .uiGet, .uiAppearance, .uiContentSize, .uiContrast: return try settings(arguments, call, device)
        case .scenario: return try scenario(arguments, call, device)
        case .sensorReplay: return try sensorReplay(arguments, call, device)
        case .net: return try network(arguments, call, device)
        case .appCache: return try cache(arguments, call, device)
        case .env: return try environment(arguments, call, device)
        case .fidelity: return try fidelity(arguments, call, device)
        }
    }

    // MARK: What the system gives an app

    private func system(_ arguments: Arguments, _ call: SimulatorCall, _ device: DeviceController) throws -> Output {
        switch self {
        case .location:
            try device.setLocation(latitude: arguments.require("latitude"), longitude: arguments.require("longitude"))
            return call.done(.sent, "Location set", "위치를 바꿨습니다", unchecked: "whether an app read it")
        case .push:
            try device.push(bundleID: arguments.require("bundle_id"), payload: Self.text(arguments.require("payload")))
            return call.done(.sent, "Pushed", unchecked: "whether a banner was shown")
        case .privacy:
            let isGiven: Bool = try arguments.require("grant")
            try device.privacy(grant: isGiven, service: arguments.require("service"), bundleID: arguments.require("bundle_id"))
            return call.done(.sent, isGiven ? "Granted" : "Revoked", unchecked: "the permission that the app has now")
        default:
            let isOn: Bool = try arguments.require("enabled")
            try device.overrideStatusBar(isOn)
            return call.done(.sent, isOn ? "Status bar overridden (9:41)" : "Status bar cleared", unchecked: "the picture")
        }
    }

    /// JSON text of an object, or the text itself.
    static func text(_ value: Any) -> String {
        (value as? String) ?? GestureMCPServer.compactJSON(value)
    }

    private func settings(_ arguments: Arguments, _ call: SimulatorCall, _ device: DeviceController) throws -> Output {
        let unchecked = "the setting was not read back; app ui_get reads it"
        switch self {
        case .uiAppearance:
            try device.setAppearance(dark: arguments.require("appearance") == "dark")
            return call.done(.sent, "Appearance changed", "화면 모드를 바꿨습니다", unchecked: unchecked)
        case .uiContentSize:
            let size: ContentSize = try arguments.choice("size")
            try device.setContentSize(size)
            return call.done(.sent, "Content size: \(size.rawValue)", "글자 크기: \(size.label)", unchecked: unchecked)
        case .uiContrast:
            let isOn: Bool = try arguments.require("enabled")
            try device.setIncreaseContrast(isOn)
            return call.done(.sent, "Increase contrast \(isOn ? "on" : "off")", "대비 높이기 \(isOn ? "켬" : "끔")", unchecked: unchecked)
        default:
            let settings = device.uiSettings()
            return call.value([
                "dark": settings.dark.map { $0 as Any } ?? NSNull(), "content_size": settings.contentSize?.rawValue ?? NSNull(),
                "increase_contrast": settings.increaseContrast.map { $0 as Any } ?? NSNull()
            ])
        }
    }

    // MARK: Files that hold steps

    private func scenario(_ arguments: Arguments, _ call: SimulatorCall, _ device: DeviceController) throws -> Output {
        let file = try arguments.file("path")
        let scenario = try arguments.scenario("path")
        let report = try GestureRunner(controller: device).leasedTest(scenario, context: .beside(scenarioFile: file),
                                                                     store: call.server.store, token: arguments.require("token", as: String.self),
                                                                     cancel: call.cancel)
        if call.list == .legacy {
            let lines = report.results.map { "\($0.status) \($0.index + 1). \($0.summary)\($0.message.map { " - \($0)" } ?? "")" }
            return .text((report.failures == 0 ? "통과" : "실패 \(report.failures)건") + "\n" + lines.joined(separator: "\n"))
        }
        let proof = Self.scenarioProof(scenario, report)
        try call.finishDelivery("scenario (\(report.results.count) steps)")
        let data: [String: Any] = ["failures": report.failures, "steps": report.results.map { result in
            var step: [String: Any] = ["n": result.index + 1, "status": "\(result.status)", "summary": result.summary]
            if let message = result.message { step["message"] = message }
            return step
        }]
        return call.done(proof, "Scenario: \(report.failures) failures", "", data, unchecked: "individual app responses beyond the checks")
    }

    static func scenarioProof(_ scenario: Scenario, _ report: ScenarioReport) -> SimulatorCall.Proof {
        let changed = report.results.contains { result in
            guard result.status != .skipped else { return false }
            switch scenario.steps[result.index].action {
            case .expectScreen: return result.status == .recorded
            case .wait, .captureScreenshot: return false
            default: return true
            }
        }
        return changed ? (report.passed ? .sent : .partial) : .none
    }

    private func sensorReplay(_ arguments: Arguments, _ call: SimulatorCall, _ device: DeviceController) throws -> Output {
        let server = call.server
        let timeline = try arguments.document("timeline").data
        let receipt = try SensorReplayStager(store: server.store).stageSimulator(
            udid: device.udid, bundleID: arguments.require("bundle_id"), timeline: timeline,
            requester: .init(owner: server.owner, pid: server.connection.pid, leaseToken: arguments.require("token")))
        let summary = GestureMCPServer.receiptSummary(receipt)
        let data = ["receipt": GestureMCPServer.plain(receipt)]
        guard call.list == .new else { return .object(data, summary: summary) }
        return call.done(.sent, summary, "", data, unchecked: "whether the app reads the file")
    }

    // MARK: Network

    private func network(_ arguments: Arguments, _ call: SimulatorCall, _ device: DeviceController) throws -> Output {
        let network = SimulatorNetworkManager.shared
        switch try arguments.require("op", as: String.self) {
        case "capture": return try capture(arguments, call, device)
        case "mock_add":
            let rule = try Self.addMock(arguments, udid: device.udid)
            let summary = "mock id=\(rule.id) url=\(rule.url)", data = ["mock": GestureMCPServer.plain(rule)]
            guard call.list == .new else { return .object(data, summary: summary) }
            let isUsed = network.capturedAppRuns(controller: device)
            return call.done(.sent, summary, "", data, unchecked: "whether a request matches",
                             note: isUsed ? nil : "No app that net capture started is running, so this mock has no effect yet.")
        case "mock_list":
            let rules = network.listMocks(udid: device.udid)
            return call.value(["count": rules.count, "mocks": GestureMCPServer.plain(rules)])
        case "mock_clear":
            try network.clearMocks(udid: device.udid)
            return call.done(.sent, "Cleared network mocks", unchecked: "whether the saved mocks are empty")
        default:
            let events = network.logs(udid: device.udid, bundleID: try arguments.value("bundle_id"),
                                      filter: try arguments.value("filter"))
            return call.value(["count": events.count, "events": GestureMCPServer.plain(events)])
        }
    }

    private func capture(_ arguments: Arguments, _ call: SimulatorCall, _ device: DeviceController) throws -> Output {
        let bundle: String = try arguments.require("bundle_id")
        let (isOn, restarts): (Bool, Bool) = (try arguments.require("enabled"), try arguments.require("relaunch"))
        let message = try Self.setCapture(arguments, SimulatorTarget(device), call.cancel)
        try call.finishDelivery(message)
        guard call.list == .new else {
            if restarts { return .text(message) }
            return .text(isOn ? "Nothing is captured yet: \(bundle) must start again. Call net capture with grant:true."
                : "Capture of \(bundle) is off from its next start. If it runs under capture, it goes on recording until it ends. "
                    + "Call net capture with enabled:false and grant:true to end it now.")
        }
        if isOn { return call.done(.sent, "Started \(bundle) with capture", unchecked: "whether the app sends requests") }
        if restarts {
            return call.done(.sent, "Started \(bundle) again without capture", unchecked: "whether the app that was captured has ended")
        }
        return call.done(.sent, "Capture of \(bundle) is off from its next start", unchecked: "whether the app still runs with capture",
                         note: "An app under capture goes on recording until it ends. relaunch true ends it now.")
    }

    // MARK: Install cache

    /// What an equal fingerprint does not say.
    static let sameCode = "Same code (LC_UUID). Resources were not compared."

    private func cache(_ arguments: Arguments, _ call: SimulatorCall, _ device: DeviceController) throws -> Output {
        let operation: String = try arguments.require("op")
        if operation == "clear" {
            let count = MachOAppCache.clear(udid: device.udid)
            return call.done(count == 0 ? .none : .sent, "Removed \(count) entries", "", ["removed": count], unchecked: "remaining cache entries")
        }
        let app = try arguments.file("path")
        let isSame: Bool
        var output: Output
        switch operation {
        case "install":
            let result = try MachOAppCache.installSmart(controller: device, appURL: app, ifChanged: !arguments.require("force"),
                                                        cancel: call.cancel)
            isSame = result.skipped
            let data: [String: Any] = ["skipped": result.skipped, "bundle_id": result.fingerprint.bundleID, "elapsed_ms": result.elapsedMs]
            output = call.done(isSame ? .none : .sent, isSame ? "Skipped" : "Installed", "", data, unchecked: "whether the app starts")
        case "diff":
            let difference = try MachOAppCache.diff(udid: device.udid, appURL: app)
            isSame = difference.identical
            output = call.value(GestureMCPServer.plain(difference) as? [String: Any] ?? [:])
        default:
            isSame = false
            output = call.value(GestureMCPServer.plain(try MachOAppCache.inspect(appURL: app)) as? [String: Any] ?? [:])
        }
        if isSame { call.add(Self.sameCode, as: "note", to: &output) }
        return output
    }

    // MARK: Several settings

    private func environment(_ arguments: Arguments, _ call: SimulatorCall, _ device: DeviceController) throws -> Output {
        let reboot: Bool = try arguments.require("reboot")
        let token: String = try arguments.require("token")
        defer { if reboot { call.server.closeController(token) } }
        let applied = try Self.apply(arguments, SimulatorTarget(device), call.cancel)
        try call.finishDelivery("settings: \(applied.joined(separator: ", "))")
        guard call.list == .new else { return .object(["applied": applied]) }
        let zone: String? = try arguments.value("timezone")
        let isRefused = zone != nil && !applied.contains { $0.hasPrefix("timezone=") }
        return call.done(isRefused ? .partial : .sent, "Applied \(applied.joined(separator: ", "))", "", ["applied": applied],
                         unchecked: "whether running apps use the new values",
                         note: isRefused ? "The device did not keep the time zone."
                            : zone != nil ? "Apps do not read the time zone from this setting." : nil)
    }

    private func fidelity(_ arguments: Arguments, _ call: SimulatorCall, _ device: DeviceController) throws -> Output {
        let wanted: String? = try arguments.value("graphics")
        let quality = try Self.quality(arguments, SimulatorTarget(device))
        let data = [call.list == .new ? "graphics" : "fidelity": quality]
        guard wanted != nil else {
            var output = call.value(data)
            call.add(Self.qualityScope, as: "note", to: &output)
            return output
        }
        return call.done(.verified, "Graphics \(quality)", "", data, note: Self.qualityScope)
    }
}
