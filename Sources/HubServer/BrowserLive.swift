import ABCore
import AutomatedChromeCLI
import BrowserKit
import Foundation
import HubCatalog
import HubCore
import HubDaemon
import MacControl

/// The live states of the browser tool for one connection: from the running service, or from its settings while none
/// runs. A look starts nothing, asks nobody, and waits at most 0.3 s for one answer.
struct BrowserLive: Sendable {
    let service: BrowserService
    /// The Chromium that the client chose.
    let pin: String?
    /// The browser home that the client chose, where a call checks it only once it comes.
    var home: String?

    var probe: BrowserProbe {
        let settings: BrowserSettings
        let host = service.current?.host, area = host?.area
        do {
            settings = try host?.settings ?? service.readSettings()
        } catch {
            return Self.refused(error, cure: "The person repairs the browser settings of GestureHub")
        }
        do {
            if let home { try settings.check(home: home) }
        } catch {
            return Self.refused(error, cure: "Start the client with the same BROWSERHUB_HOME, or without it")
        }
        let environment = HostEnvironment.browser.merging(settings.environment) { $1 }
        var seen = BrowserHelp.local(environment: environment, home: settings.home, pin: pin, service.patience)
        seen.sessions = { [patience = service.patience] in
            guard let area else { return [] }
            return patience.ask("sessions") { area.openSessions() }
        }
        seen.automation = { [patience = service.patience] in
            patience.ask("automation") { PermissionGate.shared.automationStatus("com.google.Chrome") }
        }
        seen.hasAccessibility = { PermissionGate.shared.accessibilityGranted }
        seen.hasScreen = { PermissionGate.shared.screenRecordingGranted }
        if settings.isolated {
            seen.input = .init("real input requires production paths",
                               cure: "Quit this GestureHub with its own state folder and open the normal one")
        }
        return seen
    }

    private static func refused(_ error: any Error, cure: String) -> BrowserProbe {
        let reason = (error as? ABError)?.message ?? String(describing: error)
        var closed = BrowserProbe()
        closed.service = { .unavailable(reason: reason, cure: cure) }
        return closed
    }

    /// Only the new list asks the person for a browser, and the Mac area knows the answers.
    func state(approval: @escaping @Sendable (Requirement) -> LiveState) -> BrowserState {
        BrowserState(probe, on: .new) { [patience = service.patience] need in
            patience.ask("approval") { approval(need) }
                ?? .open("only a call shows whether the person allowed the browser")
        }
    }
}
