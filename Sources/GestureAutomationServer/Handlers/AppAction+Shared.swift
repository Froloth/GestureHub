import Foundation
import GestureCore
import HubCatalog
import SimulatorEngine
import SimulatorTurbo

/// The simulator that a command or a request of the web hub names. Without a controller it is not running.
struct SimulatorTarget {
    let udid: String
    let device: DeviceController?

    init(udid: String, device: DeviceController?) {
        self.udid = udid
        self.device = device
    }

    init(_ device: DeviceController) { self.init(udid: device.udid, device: device) }
}

/// What MCP, the web hub and the commands do in the same way. Only the last two can name a simulator that is off.
extension AppAction {
    // MARK: Settings

    static func apply(_ arguments: Arguments, _ target: SimulatorTarget, _ cancel: CancellationFlag?) throws -> [String] {
        let (appearance, language): (String?, String?) = (try arguments.value("appearance"), try arguments.value("language"))
        let (locale, timezone): (String?, String?) = (try arguments.value("locale"), try arguments.value("timezone"))
        let (resets, restarts): (Bool, Bool) = (try arguments.require("reset_keychain"), try arguments.require("reboot"))
        let place = try place(arguments.value("location") ?? arguments), grants = try grants(arguments)
        guard let device = target.device else {
            return try SimulatorDeterministicTools.applyEnvironment(
                udid: target.udid, appearance: appearance, language: language, locale: locale, timezone: timezone,
                location: place, grants: grants, resetKeychain: resets, restart: restarts, cancel: cancel)
        }
        return try SimulatorDeterministicTools.applyEnvironment(
            controller: device, appearance: appearance, language: language, locale: locale, timezone: timezone,
            location: place, grants: grants, resetKeychain: resets, restart: restarts, cancel: cancel)
    }

    private static func place(_ arguments: Arguments) throws -> (Double, Double)? {
        guard let latitude: Double = try arguments.value("latitude"),
              let longitude: Double = try arguments.value("longitude") else { return nil }
        return (latitude, longitude)
    }

    private static func grants(_ arguments: Arguments) throws -> [(service: String, bundleID: String)] {
        let several: [Arguments] = try arguments.value("grants") ?? []
        // On the old list the call has one permission. It has no way to take one away: the parser refuses grant:false.
        let isOne = try arguments.value("service", as: String.self) != nil && arguments.value("grant", as: Bool.self) != false
        return try (several + (isOne ? [arguments] : [])).map { (try $0.require("service"), try $0.require("bundle_id")) }
    }

    /// The graphics quality, after the change when the arguments have one.
    static func quality(_ arguments: Arguments, _ target: SimulatorTarget) throws -> String {
        let wanted: String? = try arguments.value("graphics")
        guard let device = target.device else { return try SimulatorDeterministicTools.fidelity(udid: target.udid, mode: wanted) }
        return try SimulatorDeterministicTools.fidelity(controller: device, mode: wanted)
    }

    static let qualityScope = "The graphics quality applies to every simulator on this Mac. Only Reduce Motion belongs to this device."

    // MARK: Network

    static func setCapture(_ arguments: Arguments, _ target: SimulatorTarget, _ cancel: CancellationFlag?) throws -> String {
        let bundle: String = try arguments.require("bundle_id")
        let (isOn, restarts): (Bool, Bool) = (try arguments.require("enabled"), try arguments.require("relaunch"))
        let network = SimulatorNetworkManager.shared
        guard let device = target.device else {
            return try network.setCapture(udid: target.udid, bundleID: bundle, enabled: isOn, relaunch: restarts, cancel: cancel)
        }
        return try network.setCapture(controller: device, bundleID: bundle, enabled: isOn, relaunch: restarts, cancel: cancel)
    }

    static func addMock(_ arguments: Arguments, udid: String) throws -> SimulatorNetworkMockRule {
        let body: Any? = try arguments.value("body")
        return try SimulatorNetworkManager.shared.addMock(
            udid: udid, url: arguments.require("url"), status: arguments.require("status"), body: body.map(text),
            latencyMs: arguments.value("latency_ms"), fail: arguments.value("fail"))
    }
}
