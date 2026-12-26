import AutomatedChromeCLI
import BrowserKit
import Foundation
import GestureAutomationServer
import HubCatalog
import HubDaemon
import MacControl

/// The refusals that the app gives after its parser, as far as the arguments alone decide them. Each check is the code
/// of the app. A refusal that depends on a device, an app, a page, a permission or a person stays invisible here.
enum StaticRefusals {
    static func check(_ call: CheckedCall, _ tool: String, _ arguments: [String: Any]) throws {
        switch call.entry.tool {
        case "get_app_state", "act", "tutor":
            if let text = MacRefusals.text(tool, arguments) { throw Failed(text) }
        case "browser" where call.entry.action == "command":
            _ = try BrowserCommand(arguments, served: JoinedCatalog.served)
        case "browser":
            do {
                try BrowserRefusals.check(arguments, approve: { browser in
                    try MacRefusals.checkBrowser(browser.name, bundleID: browser.bundleID)
                }, backend: BackendRefusals.check)
            } catch let error as BrowserError {
                throw Failed(error.message)
            }
        case "library" where call.entry.action == "pair":
            if try call.arguments.require("op", as: String.self) == "create" {
                _ = try Pairing.members(call.arguments.require("watch_udid"), call.arguments.require("phone_udid"))
            }
        default: break
        }
    }
}
