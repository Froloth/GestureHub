import ABCore
import ABProtocol
import ABTUI
import HubCatalog

extension ChromeCommands {
    var groups: [Group] {
        switch guide.name {
        case "fill": [.one([["value"], ["secret_env"], ["secret_stdin"]])]
        case "wait": [.some(["target", "text", "url", "load", "fn", "download", "for"])]
        case "scroll": [.together(["x", "y"])]
        default: []
        }
    }
}

extension ValueType {
    static func whole(in range: ClosedRange<Int>) -> Self {
        .integer(Double(range.lowerBound)...Double(range.upperBound))
    }
}

extension Guide {
    var types: [String: ValueType] {
        var result: [String: ValueType] = [
            "timeoutMs": .whole(in: name == "events" ? CommandWait.watchRange : CommandWait.range),
            "status": name == "install" ? .boolean : .integer(100...599),
            "state": name == "console capture" ? .choice(["on", "off"]) : .cases(of: TargetWaitState.self)
        ]
        switch name {
        case "snapshot": result["mode"] = .cases(of: SnapshotMode.self)
        case "tui": result["mode"] = .cases(of: BrowserTUIMode.self)
        case "session open": result["profile"] = .limited(bytes: SessionID.maxLength)
        case "session resume": result["id"] = .limited(bytes: SessionID.maxLength)
        default: break
        }
        return result
    }

    var defaults: [String: Constant] {
        var values: [String: Constant] = [:]
        if name != "events", name != "wait", let method = methods.first {
            values["timeoutMs"] = .integer(CommandWait.milliseconds(for: method))
        }
        switch name {
        case "snapshot": values["mode"] = .string(SnapshotMode.interactive.rawValue)
        case "click": values["button"] = .string(MouseButton.left.rawValue)
        case "emulate viewport": values["scale"] = 1.0
        case "tui": values["graphics"] = "auto"
        case "takeover", "handback": values["owner"] = "cli"
        default: break
        }
        return values
    }

    func ignoresCase(_ key: String) -> Bool {
        ["level", "channel", "sameSite", "graphics"].contains(key)
            || (key == "state" && name == "console capture") || (key == "mode" && name == "tui")
    }

    var needs: [String: [Rule]] {
        switch name {
        case "wait": ["mainWorld": [Rule("fn", when: true)],
                      "saveAs": [Rule("download", is: true)], "state": ["target"]]
        case "screenshot": ["inline": [Rule("json", is: true, when: true, on: [.browserCommand])]]
        case "events": ["maxEvents": [Rule("watch", is: true)], "timeoutMs": [Rule("watch", is: true)]]
        case "route add":
            Dictionary(uniqueKeysWithValues: ["headers", "body", "contentType", "status"].map { key in
                (key, [Rule("action", is: "mock")])
            })
        case "get": ["attr": [Rule("property", is: "attr")], "attributeArg": [Rule("property", is: "attr")]]
        default: [:]
        }
    }

    var excludes: [String: [Rule]] {
        switch name {
        case "snapshot": ["diff": [Rule("scope", when: true), Rule("mode", is: "text", when: true)]]
        case "get": ["attr": ["attribute_arg"]]
        case "events": ["limit": [Rule("watch", is: true)]]
        case "scroll": ["target": ["x", "y"]]
        case "wait": [
            "download": [Rule("target", when: true), Rule("state", when: true), Rule("text", when: true),
                         Rule("url", when: true), Rule("load", is: true, when: true), Rule("fn", when: true),
                         Rule("main_world", is: true, when: true), Rule("for", when: true)],
            "condition": ["target", "state", "text", "url", Rule("load", is: true), "fn",
                          Rule("main_world", is: true), Rule("download", is: true), "tab", "save_as"]
        ]
        case "install": [
            "status": ["remove", "channel", "version", "manifest_url", "sha256"],
            "remove": ["channel", "version", "manifest_url", "sha256"], "version": ["channel"]
        ]
        default: [:]
        }
    }

    func detail(_ key: String) -> String? {
        switch key {
        case "tab": ["download list": "tN from tab list. Omit for all tabs.",
                     "wait": "tN from tab list. Defaults to active for page, all tabs for download."][name]
        case "session": sessionUse
        case "url": urlUse
        case "path": pathUse
        case "owner": "1–64 ASCII letters, digits, dot, underscore or hyphen. TUI default includes its PID."
        case "headed": headedUse
        case "mode": modeUse
        case "state": name == "console capture" ? "Off by default per tab." : "Target state. Defaults to visible."
        case "limit": name == "events" ? "Oldest matches. Omit for all retained."
            : "Newest matches. Omit for all retained."
        default: extraDetail(key)
        }
    }

    private func extraDetail(_ key: String) -> String? {
        switch key {
        case "id": name == "session resume" ? "Session name. Overrides --session." : "ID from route list."
        case "value" where name == "cookie set": "Cookie value. No semicolons or control characters."
        case "status" where name == "install": "Inspect the managed build without downloading."
        case "status": name == "route add" ? "Mock HTTP status. Default 200." : "Exact HTTP status to keep."
        case "text" where name == "dialog accept": "Prompt only. Omit for the prefilled answer. Empty submits blank."
        case "text" where name == "wait": "Case-sensitive substring of visible main document text, excluding frames."
        case "text": "Typed key by key. Newline presses Enter and can submit. Use fill for multiline text."
        case "timeoutMs" where name == "events": "Watch duration. Omit for no time limit."
        case "timeoutMs" where name == "wait":
            "Omit for \(CommandWait.milliseconds(for: .pageWait)) on page conditions, "
                + "\(CommandWait.milliseconds(for: .downloadWait)) with download, "
                + "\(CommandWait.milliseconds(for: .controlWaitHumanDone)) with for human-done."
        default: nil
        }
    }

    private var headedUse: String {
        switch name {
        case "session open": "Show a window. The default is headless."
        case "tui": "Take control with a window. A relaunch reloads pages and loses unsent edits."
        default: "Relaunch a headless session visibly. Unsent edits can be lost."
        }
    }

    private var modeUse: String {
        switch name {
        case "snapshot": "Interactive elements, full tree or text only."
        case "tui": "Semantic for observing an existing session. Reader for a URL, takeover, headed or new session."
        default: "Choose headed or headless. Without a flag, reuse the current or recorded mode."
        }
    }

    private var pathUse: String {
        if name.hasPrefix("cookie ") { return "Cookie path in the site." }
        if name == "replay" { return "Readable recording JSON from record stop." }
        return "Output file. Replaces an existing file. Defaults to a session artifact."
    }

    private var urlUse: String {
        switch name {
        case "network list", "wait": "Substring of the URL."
        case "cookie set", "cookie delete": "Cookie URL, otherwise the selected page supplies context."
        case "tui": "Opens in the active tab and takes control even on reuse. Bare hosts use HTTPS."
        default: "HTTP, HTTPS or about:blank. Subject to the session's site policy."
        }
    }

    private var sessionUse: String {
        if ["daemon status", "daemon stop", "install", "session list", "schema"].contains(name) {
            return "Accepted global option. This command does not select a session."
        }
        return "1–64 ASCII letters, digits, dot, underscore or hyphen. No leading dot. "
            + "Defaults to BROWSERHUB_SESSION then default."
    }
}

extension Guide {
    var requirements: [Requirement] {
        if access == .local || name.hasPrefix("daemon ") { return [.state(access.rawValue)] }
        if name.hasPrefix("session ") || ["connect", "open", "tui"].contains(name) {
            return [.state(access.rawValue)]
        }
        return [.state("open automation session"), .state(access.rawValue)]
    }

    static let blocked = Failure("policy_blocked", "Site or script limits, .. in a path or password value or HTML",
                                 cure: "Choose an allowed site or read, or omit parent path components.")

    var errors: [Failure] {
        guard access == .page else { return [] }
        return [Self.blocked] + handoff
    }

    /// Router+Control.swift: a person in control holds back only what changes something, and the page is checked for
    /// a gate after snapshot too.
    private var handoff: [Failure] {
        if name == "snapshot" {
            return [Failure("human_required", "A gate needs a person",
                            cure: "The person acts, for example with browserctl portal. Then read again.")]
        }
        guard methods.contains(where: { CommandCatalog.descriptor(for: $0).isMutating }) else { return [] }
        return [Failure("human_required", "A gate needs a person, or another owner controls the session",
                        cure: "At a gate the person acts, for example with browserctl portal. "
                            + "Another owner must hand control back first. Until then portal works only with the "
                            + "--owner that has the control. Then read again.")]
    }

    var effect: Effect {
        let changes = methods.contains { CommandCatalog.descriptor(for: $0).isMutating }
        let risk = Self.losses[name] ?? ""
        return Effect(changes: changes ? purpose : "", destroys: risk, proves: evidence,
                      unproved: changes ? "Check application state before repeating a write." : "")
    }

    private static let losses = [
        "wait": "Existing file at save_as.",
        "cookie clear": "Every cookie across sites and tabs, including persistent ones.",
        "storage clear": "All entries in the selected area.",
        "storage set": "Previous value under the same key.", "network clear": "All retained network records.",
        "console clear": "All retained console messages.", "route clear": "Every rule in the tab.",
        "fill": "Previous field contents.", "session close": "Temporary profile and live tabs.",
        "tab close": "Live tab state.", "daemon stop": "All browser sessions across clients.",
        "screenshot": "A matching path is replaced, including a reused default screenshot-tN-index.png.",
        "pdf": "A matching path is replaced, including a reused default page-tN-index.pdf."
    ]

    var limits: [Limit] {
        switch name {
        case "events":
            [Limit("retained", SessionEventLimits.retained), Limit("buffer", SessionEventLimits.subscriberBuffer)]
        case "network list", "network har": [Limit("retained", TelemetryLimits.networkRecords)]
        case "console list": [Limit("retained", TelemetryLimits.consoleEntries)]
        case "route add": [Limit("rules per tab", RouteTable.maxRules)]
        case "dialog status", "dialog accept", "dialog dismiss": [Limit("message", PendingDialog.maxMessageLength)]
        case "session open", "open": [Limit("default idle close", 1_800, "seconds")]
        default: []
        }
    }
}
