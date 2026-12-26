import ABCore
import Foundation
import HubCatalog

extension BrowserOperation {
    var current: Entry {
        let offered = engines.filter { $0 != "automated_chrome" }
        let groups: [Group] = action == "fill" ? [.one([["text"], ["option"]])] : []
        let shape = Shape(fields(old: false), groups: groups, by: .selector("engine"), offered.map(variant))
        return base("browser", shape).with { value in
            value.examples = offered.map { example($0, old: false) }
            value.keywords = words
            if action == "tabs" {
                value.phrases = ["Chrome profile", "sign in to an account", "log in to a website"]
                value.effect.unproved += " For sign-in, ask the person to use Safari or their connected Chrome "
                    + "profile. Use apple_events for Safari or extension for Chrome, then check tabs and page."
            }
            if navigates {
                value.effect.unproved += " A readiness timeout is no error. Its answer has effect sent. Check tabs, "
                    + "then wait or page before retrying."
            }
            if action == "click" { value.keywords += ["click a link"] }
            if action == "open" { value.keywords += BrowserCatalog.limitWords }
            if action == "fill" {
                value.keywords += ["menu option", "select by element number", "choose dropdown label"]
                value.phrases = ["enter the password", "choose a country from a dropdown", "choose from a select list"]
                value.effect.unproved += " Text is sent as entered. Ask the person to enter a password privately."
                value.examples.insert(BrowserCatalog.json([
                    "action": "fill", "engine": "chromium", "element": 3, "option": "Blue"
                ]), at: 1)
            }
        }
    }

    /// The old wire keys select disjoint sets of engines. The label of a HubCatalog selector is
    /// constant per list, so a single selector would print "engine chromium" on the old list.
    var legacy: Entry {
        let names = action == "select_tab" ? [action, "select"] : [action]
        let oldFields = fields(old: true) + legacySelectors + legacyOptions
        return base("browserhub", Shape(oldFields)).with { entry in
            entry.lists = [.browserHub]
            entry.alwaysRefuses = action == "console"
            entry.ways = entry.alwaysRefuses ? [] : ways
            entry.old = names.map { OldName("browser", $0, on: [.browserHub]) }
            entry.examples = names.flatMap { name in
                engines.map { example($0, old: true, as: name) }
            }
            entry.commands = names.map { name in
                CommandUse("browser " + name, example: terminalExample, on: .browserCommand)
            }
            entry.keywords = words + ["old browserctl browser", "legacy"]
            if action == "open" { entry.keywords.append("open page in a headless browser") }
            if action == "control" {
                entry.commands[0].types["op"] = .choice(["take", "release", "status"])
            }
        }
    }

    private var navigates: Bool { ["open", "navigate", "back", "forward", "reload"].contains(action) }

    private func base(_ tool: String, _ shape: Shape) -> Entry {
        let menu = tool == "browser" && action == "fill"
        let intent = menu ? "Replace text or choose a menu option by element number." : purpose
        let description = tool == "browser" && action == "page"
            ? intent + " For the accessibility tree of a web page use command snapshot of chromium." : intent
        let scope = tool == "browser" ? BrowserCatalog.availability(action, engines: shape.variants.map(\.value)) : ""
        return Entry(tool, action, description + scope, shape).with { entry in
            entry.effect = Effect(changes: writing ? intent : "", destroys: loss,
                                  proves: menu ? "The engine sent the requested input." : proof,
                                  unproved: menu ? "Check the resulting value. A missing number is refused." : caution)
            entry.limits = limits
            let scope = tool == "browser" ? "" : "Only chromium and webkit. "
            entry.errors = element ? [
                Failure("stale_ref", scope + "Document or control changed", cure: "Read page and use its new ref."),
                Failure("refused", "Target hidden, moved or covered", cure: "Show the tab and clear any overlay.")
            ] : []
            // The new list answers a late page with the effect sent.
            if tool != "browser", navigates {
                entry.errors.append(Failure("timeout", "Navigation sent but readiness timed out. The change can stand",
                                            cure: "Check tabs, then wait or page before retrying."))
            }
            // The old names keep it in the text of their engines.
            if tool == "browser", writing || BackendActions.privateReads.contains(action) {
                entry.errors.append(held(in: shape.variants.map(\.value.name)))
            }
        }
    }

    /// A person has the session. What waits for its return depends on the engine.
    private func held(in engines: [String]) -> Failure {
        let webkit = engines.contains("webkit") ? " In webkit no call waits; browser control tells who has it." : ""
        return Failure("human_required", "A person has control, or chromium needs a human check",
                       cure: "Ask them to give the session back, then read page again. "
                           + BrowserCatalog.chromiumHandback + webkit)
    }

    private var loss: String {
        if ["quit", "close_tab", "reload", "navigate", "back", "forward"].contains(action) {
            return "Unsaved form input can be lost."
        }
        return action == "fill" ? "Replaces the previous contents." : ""
    }

    private var limits: [Limit] {
        var result: [Limit] = []
        if action == "page" || readsPage { result.append(Limit("elements shown", 500)) }
        if action == "response_body" { result.append(Limit("body", 20_000, "characters")) }
        if ["open", "navigate", "back", "forward", "reload"].contains(action) {
            result.append(Limit("readiness check after navigation", 15, "seconds"))
        }
        return result
    }

    var engines: [String] {
        switch action {
        case "control", "capabilities": BrowserCatalog.routed
        case "response_body": ["chromium", "automated_chrome", "extension", "devtools"]
        case "network": BrowserCatalog.engines.filter { $0 != "webkit" }
        case "quit": BrowserCatalog.routed + ["devtools", "automated_chrome"]
        default: BrowserCatalog.engines
        }
    }

    private func fields(old: Bool) -> [Parameter] {
        var result = actionFields(old: old)
        if writing { result.append(BrowserCatalog.queue) }
        else if old {
            result.append(BrowserCatalog.queue.with { field in
                field.fallback = nil
                field.description = action == "control"
                    ? "Take and release default to 15 seconds. Ignored for status."
                    : "Accepted for compatibility. Reads never queue."
            })
        }
        if readsPage {
            result.append(Parameter("read", .boolean, "Append the page. A failed read can follow successful input.")
                .with { $0.fallback = false; $0.command = [.flag("--read")] })
        }
        if action == "page" || readsPage {
            result += Self.pageFields.map { field in
                field.with { if readsPage { $0.needs = [Rule("read", is: true)] } }
            }
        }
        return result
    }

    private static let pageFields = [
        Parameter("text_limit", .integer(0 ... .infinity), "0 or more. Zero hides text. … marks cuts.").with { value in
            value.unit = "UTF-16 code units"
            value.fallback = 4_000
            value.command = [.option("--text-limit")]
        },
        Parameter(
            "tree", .choice(["delta", "full"]),
            "Delta compares with the last read of this document. Full prints all retained elements.").with { value in
            value.fallback = "delta"
            value.command = [.option("--tree")]
        }
    ]

    private func actionFields(old: Bool) -> [Parameter] {
        if element {
            let number = word("element", .integer(0 ... .infinity), "Number printed by page. Never an @eN ref.")
            guard action == "fill" else { return [number] }
            let text = "Replacement text. Empty string clears."
            if old { return [number, word("text", .text, text)] }
            let option = Parameter("option", .text, "Menu value or label. Sends scripted input and change events. "
                + "An unknown option leaves the selection "
                + "unchanged. The error lists up to 100 enabled options, each value and label cut at 80 characters.")
            return [number, Parameter("text", .text, text), option]
        }
        switch action {
        case "open", "navigate": return [word("url", .string, "Include the scheme, e.g. https://example.org/.")]
        case "select_tab", "close_tab": return [word("tab", .string, "Exact ID from tabs.")]
        case "js": return [word("code", .string, "Expression or script with a JSON-compatible result.")]
        case "key": return [word("key", .string, Self.keys)]
        case "response_body": return [word("request_id", .string, "ID from network on this tab.")]
        case "control": return [Self.control]
        default: return queryFields
        }
    }

    private func word(_ key: String, _ type: ValueType, _ detail: String) -> Parameter {
        Parameter(key, type, detail, required: true).with { $0.command = [.argument(key)] }
    }

    private static let keys = "Join modifiers and one key with +, e.g. shift+Tab. Use cmd/command, ctrl/control, "
        + "alt/option or shift. Enter/Return, Tab, Esc/Escape, Space, Backspace, Delete, arrows, PageUp, PageDown, "
        + "Home, End or one character. Use the focused page."

    private var queryFields: [Parameter] {
        switch action {
        case "wait":
            return [
                Parameter("selector", .string, "CSS in the top document. No visibility or frame traversal.")
                    .with { $0.command = [.option("--selector")] },
                Parameter("seconds", .number(0.5...30), "One script can exceed this budget.").with { value in
                    value.unit = "seconds"
                    value.fallback = 10
                    value.command = [.option("--seconds")]
                }
            ]
        case "console":
            return [Parameter("limit", .integer, "Ignored. This legacy action always refuses.")
                .with { $0.command = [.option("--limit")] }]
        case "network":
            let limit = Parameter("limit", .integer(1...500), "Last matching rows.").with { value in
                value.fallback = 50
                value.unit = "rows"
                value.command = [.option("--limit")]
            }
            let filter = Parameter("filter", .text, "Case-insensitive substring of the request URL.")
                .with { $0.command = [.option("--filter")] }
            return [filter, limit]
        default: return []
        }
    }

    private static let control = Parameter("op", .choice(["status"]), "MCP accepts status only.").with { value in
        value.fallback = "status"
        value.command = [.argument("op")]
    }
}

extension BrowserOperation {
    private var legacySelectors: [Parameter] {
        let old = engines.filter { !BrowserCatalog.routed.contains($0) }
        let backends = engines.filter(BrowserCatalog.routed.contains)
        var selectors: [Parameter] = []
        // A choice has one shared line of help. Include the engine details even on the flat old list.
        func notes(_ engines: [String]) -> String {
            engines.map { " " + $0 + ". " + detail($0, old: true) }.joined()
        }
        if !old.isEmpty {
            selectors.append(Parameter(
                "engine", .choice(old.map { Choice($0) }),
                "Defaults to the launcher selection or apple_events." + notes(old)).with { value in
                    value.command = [.option("--engine")]
            })
        }
        if !backends.isEmpty {
            let choice = old.isEmpty
                ? "Required unless BROWSERHUB_DEFAULT_BACKEND is chromium or webkit. Otherwise unknown action."
                : "Use instead of engine."
            selectors.append(Parameter(
                "backend", .choice(backends.map { Choice($0) }), choice + notes(backends)).with { value in
                    if !old.isEmpty { value.excludes = ["engine"] }
                    value.command = [.option("--backend")]
            })
        }
        return selectors
    }

    private var legacyOptions: [Parameter] {
        var result = backendFields
        if engines.contains("apple_events") { result.append(Self.browser) }
        if engines.contains("extension") {
            result.removeAll { $0.name == "profile" }
            result.append(Self.oldExtensionProfile.with { value in
                value.description += " On a backend: " + BrowserCatalog.profile.description
            })
        }
        if action == "screenshot" {
            result.append(Parameter("out", .string, "JPEG. Replaces an existing file.", required: true).with { value in
                value.lists = [.browserCommand]
                value.command = [.option("--out")]
            })
        }
        if action == "control" { result += terminalControl }
        return result.map { field in
            field.with { item in
                if field.name == "ref" { item.description += " A shell call to a backend always needs it." }
                item.excludes += excludedSelectors(field.name)
            }
        }
    }

    /// A legacy client can also omit both keys. The launcher then supplies its default before dispatch.
    private func excludedSelectors(_ key: String) -> [Rule] {
        let allowed: [String]
        switch key {
        case "browser": allowed = ["apple_events"]
        case "profile": allowed = BrowserCatalog.routed + ["extension"]
        case "session": allowed = BrowserCatalog.routed + ["automated_chrome"]
        case "ref", "presentation": allowed = BrowserCatalog.routed
        case "headed": allowed = ["chromium"]
        default: return []
        }
        return engines.filter { !allowed.contains($0) }.map { engine in
            Rule(BrowserCatalog.routed.contains(engine) ? "backend" : "engine", is: .string(engine))
        }
    }

    private var terminalControl: [Parameter] {
        let owner = Parameter(
            "owner", .limited(bytes: ControlOwner.maxLength),
            "ASCII letters, digits, . - _. Default cli on chromium, terminal on webkit.").with { value in
                value.command = [.option("--owner")]
        }
        let force = Parameter("force", .boolean, "Recover control held by another owner on release.")
            .with { value in
                value.command = [.flag("--force")]
                value.needs = [Rule("op", is: "release")]
            }
        let headed = Parameter(
            "headed", .boolean,
            "Chromium take only. Relaunch with a window. Unsent text is lost.").with { value in
                value.command = [.flag("--headed")]
                value.needs = [Rule("op", is: "take")]
        }
        return [owner, force, headed].map { $0.with { $0.lists = [.browserCommand] } }
    }

    private var exampleFields: [String: String] {
        switch action {
        case "open", "navigate": ["url": "https://example.org/"]
        case "select_tab", "close_tab": ["tab": "t1"]
        case "fill": ["element": "2", "text": "Hello"]
        case "click": ["element": "1"]
        case "key": ["key": "Enter"]
        case "js": ["code": "document.title"]
        case "response_body": ["request_id": "15.1"]
        case "wait": ["selector": "body"]
        default: [:]
        }
    }

    private func example(_ engine: String, old: Bool, as name: String? = nil) -> String {
        var sample: [String: Any] = exampleFields
        if element { sample["element"] = action == "fill" ? 2 : 1 }
        if sample["tab"] != nil { sample["tab"] = Self.tabExample(engine) }
        if engine == "webkit", element || action == "key" { sample["presentation"] = "visible" }
        sample[old && BrowserCatalog.routed.contains(engine) ? "backend" : "engine"] = engine
        sample["action"] = name ?? action
        return BrowserCatalog.json(sample)
    }

    private static func tabExample(_ engine: String) -> String {
        ["apple_events": "1.1", "extension": "17", "devtools": "A12F", "webkit": "w1"][engine] ?? "t1"
    }

    private var terminalExample: [String] {
        var words = ["--backend", "chromium"]
        for field in fields(old: true) where field.command.contains(.argument(field.name)) {
            if let value = exampleFields[field.name] { words.append(value) }
        }
        if action == "screenshot" { words += ["--out", "page.jpg"] }
        // Each shell call is a connection of its own, which has read no page.
        if element { words += ["--ref", "REF_FROM_BROWSER_PAGE"] }
        return words
    }
}

extension BrowserCatalog {
    package static func json(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object,
                                                     options: [.sortedKeys, .withoutEscapingSlashes]),
              let text = String(data: data, encoding: .utf8) else { return "" }
        return text
    }
}
