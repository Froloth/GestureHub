import Foundation

extension BrowserTool {
    func navigate(_ engine: BrowserEngine, _ action: String, _ url: String,
                  readiness: (BrowserEngine) throws -> String = { try waitForPage($0, selector: nil, seconds: 15) }) throws -> BrowserResult {
        // Apple Events has no history index. A sole entry proves there is no destination in either direction.
        // JavaScript can be disabled even though Chrome accepts its native history commands.
        if !list.isOld, engine is AppleEventsEngine, action == "back" || action == "forward",
           (try? engine.evaluate("history.length")) as? Int == 1 {
            return BrowserResult(text: BrowserError.noHistory(action).message, effect: "none")
        }
        do { try engine.nav(action, url) }
        catch let error as BrowserError where error.code == "no_history" {
            return BrowserResult(text: error.message, effect: "none")
        }
        catch let error as BrowserError where !error.sent.isEmpty || error.commandDispatched {
            return try interruptedNavigation(action, error, waiting: false)
        }
        let label = ["open": "Opened a new tab", "navigate": "Navigated"][action] ?? action
        do {
            let ready = try readiness(engine)
            if !list.isOld && ready != "ready" {
                return BrowserResult(text: "Navigation sent. Readiness was not checked. " + ready, effect: "sent")
            }
            return BrowserResult(text: label + ": " + ready, effect: "sent")
        } catch let error as BrowserError {
            return try interruptedNavigation(action, error, waiting: true)
        }
    }

    /// These go out as one command each, so the engine has no step to name when the answer is lost.
    func named(_ error: BrowserError, _ action: String) -> BrowserError {
        guard !list.isOld, error.sent.isEmpty || error.sent == [action],
              ["select_tab", "close_tab", "quit"].contains(action) else { return error }
        // An error that names the step and has no lost answer is a refusal after it, such as a denied address.
        let lost = (error.commandDispatched && error.sent.isEmpty) || error.kind == .timeout || error.code == "browser_crashed"
        return lost ? error.withoutAnswer(action) : error
    }

    private func interruptedNavigation(_ action: String, _ error: BrowserError, waiting: Bool) throws -> BrowserResult {
        let reason = waiting && error.kind == .timeout ? "The readiness wait timed out. " : ""
        let text = "Navigation sent. " + reason + error.message
        if !list.isOld, error.kind == .timeout || error.code == "action_failed" || error.code == "effect_unknown" {
            return BrowserResult(text: text, effect: "sent")
        }
        let failure = BrowserError(error.kind, text, sent: [action], code: error.code)
        throw !list.isOld && !waiting && error.sent.isEmpty ? failure.withoutAnswer(action) : failure
    }

    func press(_ key: String, on engine: BrowserEngine) throws -> String {
        let hidden: String?
        if let cdp = engine as? CDPEngine, cdp.transport is BrowserWindowFeedback {
            hidden = try cdp.unseen()
        } else if engine is CDPEngine {
            hidden = try engine.evaluate("document.visibilityState === 'hidden'") as? Bool == true ? "Show the tab before sending a key." : nil
        } else {
            // Apple Events checks the front window itself.
            hidden = nil
        }
        if let hidden, !list.isOld { throw BrowserError(.refused, hidden) }
        let result = try engine.press(key)
        return hidden != nil ? result + "\nSent to a page that is not shown; not checked." : result
    }
}
