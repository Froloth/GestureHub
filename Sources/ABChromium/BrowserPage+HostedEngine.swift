public import ABCore

/// CDP commands for the `browser` tool's `automated_chrome` engine, which runs BrowserKit's `CDPEngine` on this tab.
extension BrowserPage {
    /// The commands `CDPEngine` sends: reads in its isolated world, trusted input, screenshots, cookies and response
    /// bodies. Anything else is refused, so the tool can neither enable a domain the page can detect nor run script
    /// in the page's own world.
    public static let hostedEngineMethods: Set<String> = [
        "Page.getFrameTree", "Page.createIsolatedWorld", "Page.captureScreenshot", "Runtime.evaluate",
        "Input.dispatchMouseEvent", "Input.dispatchKeyEvent", "Input.insertText", "Network.getCookies",
        "Network.getResponseBody"
    ]

    /// Checks one command of the `automated_chrome` engine before it is sent.
    public static func validateHostedEngineCommand(_ method: String, params: JSONValue) throws(ABError) {
        guard hostedEngineMethods.contains(method) else {
            throw ABError(.invalidArguments, "\(method) is not a command of the automated_chrome engine")
        }
        // Without a context, Runtime.evaluate runs in the page's main world, where the page can see it.
        if method == "Runtime.evaluate", params["contextId"]?.intValue == nil {
            throw ABError(.invalidArguments, "Runtime.evaluate of the automated_chrome engine needs an isolated world")
        }
    }

    /// Sends one command of the `automated_chrome` engine to the tab's main session. An error has `sent` only when the
    /// command went out. The release of a button or a key also goes out while a dialog is open.
    public func hostedEngineCommand(_ method: String, params: JSONValue) async throws(ABError) -> JSONValue {
        try Self.validateHostedEngineCommand(method, params: params)
        try await ensureAttached()
        if Self.releases(method, params), var blocked = dialogInterruption() {
            await settle(method, params, sessionID: mainSessionID)
            blocked.details = (blocked.details ?? [:]).merging(
                ["sent": .string(Self.effect(of: method, params))]) { _, new in new }
            throw blocked
        }
        let dispatch = ActionDispatch()
        do {
            return try await send(method, params: params, sessionID: mainSessionID, dispatch: dispatch)
        } catch {
            let effect = Self.effect(of: method, params)
            guard dispatch.expire(), !effect.isEmpty, !error.contextMissing else {
                throw error
            }
            var failure = dialogInterruption() ?? error
            failure.details = (failure.details ?? [:]).merging(["sent": .string(effect)]) { _, new in new }
            throw failure
        }
    }

    /// Whether a command is the end of a press, and whether it is its begin.
    package static func releases(_ method: String, _ params: JSONValue) -> Bool {
        method.hasPrefix("Input.") && ["mouseReleased", "keyUp"].contains(params["type"]?.stringValue)
    }

    package static func presses(_ method: String, _ params: JSONValue) -> Bool {
        method.hasPrefix("Input.") && ["mousePressed", "keyDown", "rawKeyDown"].contains(params["type"]?.stringValue)
    }

    /// What a command can change, or an empty text for a read.
    package static func effect(of method: String, _ params: JSONValue) -> String {
        switch method {
        case "Input.dispatchMouseEvent" where params["type"] == "mouseMoved": "move"
        case "Input.dispatchMouseEvent": "click"
        case "Input.dispatchKeyEvent": "key"
        case "Input.insertText": "fill"
        case "Runtime.evaluate": "script"
        default: ""
        }
    }
}
