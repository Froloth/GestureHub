import Foundation
import HubCatalog

/// What `browser` on the new list refuses for the arguments alone. The checks are those of the engines, which make them
/// after the approval of the person and after the start of a browser.
package enum BrowserRefusals {
    /// `approve` gets the browser that Apple Events would ask for. `backend` gets the arguments of chromium and webkit.
    package static func check(_ input: [String: Any], approve: (AppleBrowser) throws -> Void,
                              backend: ([String: Any]) throws -> Void) throws {
        // The hints of the engines name another command for a caller of the old list.
        let old = BrowserContext.standalone
        let context = BrowserContext(owner: nil, list: .new, policy: old.policy, enter: old.enter, cancelled: old.cancelled)
        try BrowserContext.$current.withValue(context) { try checkEngine(input, approve: approve, backend: backend) }
    }

    private static func checkEngine(_ input: [String: Any], approve: (AppleBrowser) throws -> Void,
                                    backend: ([String: Any]) throws -> Void) throws {
        let args = try BrowserCatalog.checked(input, on: .new)
        let action = args.str("action") ?? "", engine = try resolvedEngineName(args)
        let isInput = action == "click" || action == "fill"
        if args["backend"] != nil {
            try backend(args)
        } else if isInput, let ref = args.str("ref") {
            try BrowserTool.checkRef(ref, of: engine)
        }
        if engine == "apple_events", let browser = AppleBrowser.named(args.str("browser")) {
            try browser.checkFamily()
            try approve(browser)
            if action == "js" { try browser.checkScripts() }
        }
        switch (engine, action) {
        case ("apple_events", "js"): _ = try jsCodeIsExpression(args.str("code") ?? "")
        case ("apple_events", "key"): _ = try KeyStroke(args.str("key") ?? "")
        case (_, "key"): _ = try CDPEngine.keyDown(args.str("key") ?? "")
        case ("apple_events", "select_tab"), ("apple_events", "close_tab"):
            _ = try AppleEventsEngine.windowTab(args.str("tab") ?? "")
        case ("extension", "select_tab"), ("extension", "close_tab"): try ExtensionTab.checkTab(args.str("tab") ?? "")
        default: break
        }
    }
}
