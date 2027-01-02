import ABProtocol
public import BrowserKit
public import HubCatalog
import HubCLI

extension BrowserCatalog {
    public static let v4Summary = BrowserV4Catalog.summary

    public static let entries: [Entry] = {
        let commands = ChromeCommands.all
        return legacyActions + BrowserV4Catalog.actions + commands.map(\.entry) + shell + unavailable
            + gaps + personal + otherLimits
    }()

    /// One selector and one checked object per command. Never dispatch arbitrary RPC method names.
    static func command(_ commands: [ChromeCommands]) -> Entry {
        let allowed = commands.filter { $0.guide.access == .page }
        let unavailable = commands.filter { $0.guide.access != .page }
            .map(\.guide.name)
            .sorted()
            .joined(separator: ", ")
        let engines = [chromium]
        let scope = Parameter("engine", .choice(engines), "Only the pinned Chromium backend.", required: true)
        let shape = Shape([scope, session], by: .selector("command"), allowed.map(\.variant))
        let purpose = "Run an automation command under the session's site policy."
            + availability("command", engines: engines)
        return Entry("browser", "command", purpose, shape)
            .with { entry in
                entry.examples = allowed.map(\.example)
                entry.keywords = ["chromium commands", "advanced automation"]
                entry.needs = [.engine(["chromium"]), BrowserNeed.chromium, BrowserNeed.control]
                entry.effect = Effect(
                    changes: "Except for wait for human-done, a missing session opens with its own persistent profile. "
                        + "Use page numbers with "
                        + "browser click and fill, and snapshot refs with command. CLI-only commands: "
                        + unavailable + ".",
                    proves: Self.policy + " " + Self.deniedPage,
                    unproved: "No takeover, human input, daemon or session administration or watch streams. "
                        + "Cookie list hides cookie values. Eval can expose cookies and storage. Treat network "
                        + "results as secret, including response bodies.")
                entry.errors = [
                    Guide.blocked,
                    Failure("human_required", "A person has control or a gate is pending",
                            cure: "Wait for handback, then read again.")
                ]
            }
    }

    // These have no standalone command. They are exchanged by clients during connection or human control.
    static let internalMethods: [RPCMethod] = [.hello, .controlStatus, .controlHumanInput, .pageScreencast]
}

extension ChromeCommands {
    /// Excluding the CLI-only inputs also removes them from the nested schema and the parser.
    static let terminalOnly: Set = [
        "session", "json", "secretEnv", "secretStdin", "showValues", "showSensitive",
        "watch", "maxEvents", "attributeArg"
    ]

    var optionFields: [Parameter] {
        let exposed = spec.parameters.filter { field in
            !Self.terminalOnly.contains(field.propertyName)
                && !(guide.name == "events" && field.propertyName == "timeoutMs")
        }
        var options = exposed.map { declared in
            field(declared, tool: true).with { option in
                option.command = []
                if guide.name == "events" { option.excludes = [] }
                if option.name == "since" { option.description = "Exclusive sequence. Omit for all retained." }
                if option.name == "path", ["record stop", "trace stop"].contains(guide.name) {
                    option.presence = .required
                    option.description = "Absolute output path. Replaces an existing file. No .. component."
                }
                if option.name == "attr" { option.excludes = [] }
                if option.name == "inline" {
                    option.needs = []
                    option.description = "Include base64 in the result."
                }
            }
        }
        if guide.name == "fill" {
            options.append(Parameter("option", .text, "One select value, label or text instead of field contents."))
        }
        return options
    }

    var commandName: String { guide.name == "console list" ? "console" : guide.name }

    var variant: Variant {
        let options = optionFields
        let title = guide.toolText
        let rules: [Group] = guide.name == "fill" ? [.one([["value"], ["option"]])] : groups
        let required = options.contains { $0.presence == .required } || ["wait", "fill"].contains(guide.name)
        let parameter = Parameter("options", .object(Shape(options, groups: rules)),
                                  "Use only the fields of this command.", required: required)
        let fields = options.isEmpty ? [] : [parameter]
        return Variant(Choice(commandName), title, fields).with { item in
            item.keywords = guide.keywords
            if commandName == "snapshot" {
                item.keywords.removeAll { $0 == "accessibility tree" }
                item.keywords.append("web page")
            }
        }
    }

    var example: String {
        var call: [String: Any] = ["action": "command", "engine": "chromium", "command": commandName]
        if let options = Self.examples[guide.name] { call["options"] = options }
        return BrowserCatalog.json(call)
    }

    private static var examples: [String: [String: Any]] {
        [
            "open": ["url": "about:blank"], "click": ["target": "@e1"],
            "fill": ["target": "@e1", "value": "hello"], "type": ["target": "@e2", "text": "hello"],
            "press": ["key": "Enter"], "select": ["target": "css=select", "values": ["blue"]],
            "hover": ["target": "css=button"], "drag": ["source": "@e1", "destination": "@e2"],
            "scroll": ["dy": 200], "wait": ["target": "css=.busy", "state": "hidden"],
            "eval": ["expression": "document.title", "main_world": true], "get": ["property": "title"],
            "tab switch": ["tab": "t1"], "cookie delete": ["name": "lang", "domain": "example.org"],
            "storage delete": ["key": "lang"], "upload": ["target": "css=input", "files": ["/tmp/input.txt"]],
            "trace stop": ["path": "/tmp/trace.json"], "record stop": ["path": "/tmp/actions.json"],
            "console capture": ["state": "on"], "route add": ["pattern": "*api*", "action": "block"],
            "route remove": ["id": "r1"], "emulate viewport": ["width": 390, "height": 844, "mobile": true],
            "emulate ua": ["user_agent": "ExampleAgent"]
        ]
    }
}

extension Guide {
    /// Terminal output and value-source flags have no counterpart in a tool call.
    var toolText: String {
        switch name {
        case "request-human": purpose + " Posts a request and moves no control: a person has to take over. "
            + "Only a detected gate or takeover blocks agent actions. Stop acting and use wait with for human-done."
        case "snapshot": "Read the accessibility tree and @eN element or @fN frame refs. " + evidence
        case "events": "Read retained session events oldest first. Resume with since. URL fields mask token-like "
            + "query values as in network list. Messages can still contain secrets."
        case "wait": purpose + " " + evidence + " Use state hidden to wait for an element to disappear. "
            + "Use only a read-only fn. Commands that use the page queue until a page or download "
            + "wait ends. Reads of events and of the recording do not. Start the action before the wait. "
            + "Waiting for human-done requires an open session."
        case "open": "Navigate to a URL. New sessions get their own persistent profile. " + BrowserCatalog.idle
        case "record start": purpose + " " + Self.recording(tool: true)
        case "screenshot": purpose + " Inline returns base64. Otherwise saves a numbered artifact unless output is set."
        case "eval": purpose + " Scripts can change the page. Page variables need main_world."
        case "download list": purpose + " Use wait with download for completion. Unavailable with connect."
        case "cookie list": purpose + " Domain includes subdomains. Tab does not filter. Values are hidden. "
            + "A shell reads them with browserctl cookie list --show-values."
        case "console list": purpose + " " + Self.capture + " Drops indicate loss."
        case "network list": purpose + " Drops indicate loss. Token-like query values and five sensitive "
            + "headers are masked. Other headers and URLs can expose tokens. " + Self.frameGap
        case "network har": purpose + " Returns path, entry and drop counts. Files may hold secrets. " + Self.frameGap
        default: purpose + " " + evidence
        }
    }
}
