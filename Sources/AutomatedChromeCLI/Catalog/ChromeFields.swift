import ABCore
import ABProtocol
import BrowserKit
import Foundation
import HubCatalog
import HubCLI

extension ChromeCommands {
    /// Keep the parser's actual option names and positional order. The manual supplies the semantics
    /// that the reflection layer cannot see (validation, daemon defaults, and output-only switches).
    func field(_ declared: ParameterSpec, tool: Bool = false) -> Parameter {
        let key = declared.propertyName
        let name = declared.catalogName
        var text = guide.detail(key) ?? Self.meanings[key] ?? ""
        if ["saveAs", "files", "output", "path"].contains(key), !guide.name.hasPrefix("cookie ") {
            text += tool ? " The client supplies absolute paths." : " Relative to the current directory."
            if guide.name != "screenshot" { text += " No .. component." }
        }
        let type = guide.types[key] ?? Self.types[key] ?? declared.catalogType
        return Parameter(name, type, text, required: declared.isRequired).with { field in
            field.command = declared.forms
            // An omitted stdin flag cannot satisfy the required choice of a value source.
            field.fallback = key == "secretStdin" ? nil : guide.defaults[key] ?? declared.constant
            field.unit = Self.units[key] ?? ""
            field.ignoresCase = guide.ignoresCase(key)
            field.needs = guide.needs[key] ?? []
            field.excludes = guide.excludes[key] ?? []
        }
    }

    private static let units = [
        "timeoutMs": "milliseconds", "pointX": "CSS pixels", "pointY": "CSS pixels",
        "deltaX": "CSS pixels", "deltaY": "CSS pixels", "width": "CSS pixels", "height": "CSS pixels",
        "limit": "rows", "maxTokens": "estimated tokens", "depth": "levels", "scale": "device pixels per CSS pixel",
        "latitude": "degrees", "longitude": "degrees", "accuracy": "meters",
        "timeSeconds": "seconds", "intervalSeconds": "seconds"
    ]

    private static let types: [String: ValueType] = [
        "session": .limited(bytes: SessionID.maxLength), "owner": .limited(bytes: ControlOwner.maxLength),
        "gen": .integer(1 ... .infinity), "maxTokens": .integer(1 ... .infinity), "depth": .integer(1 ... .infinity),
        "maxDepth": .integer(1 ... .infinity), "maxItems": .integer(1...100), "maxScrolls": .integer(1...20),
        "count": .integer(1...12), "maxHeight": .integer(144...4_320),
        "maxEvents": .integer(1 ... .infinity), "since": .integer(0 ... .infinity), "limit": .integer(1...500),
        "view": .choice(["reader", "semantic", "both"]),
        "strategy": .choice(["auto", "browser", "stream"]),
        "format": .choice(["best", "video", "audio"]),
        "button": .cases(of: MouseButton.self), "sameSite": .cases(of: SameSitePolicy.self),
        "property": .cases(of: PageProperty.self), "level": .cases(of: ConsoleLevel.self),
        "action": .choice(["block", "mock", "continue"]), "condition": .choice(["human-done"]),
        "width": .integer(1...10_000), "height": .integer(1...10_000), "scale": .number(0...10, not: [0]),
        "userAgent": .limited(bytes: 1_024), "pattern": .limited(bytes: RoutePattern.maxLength),
        "version": .limited(bytes: 32), "sha256": .limited(bytes: 64),
        "channel": .choice(InstallValidation.channels.map { Choice($0) }),
        "graphics": .choice(["auto", "kitty", "half-block", "halfblock"]),
        "files": .list(of: .string, count: 1 ... .infinity), "values": .list(of: .text, count: 1 ... .infinity),
        "value": .text, "valueArgument": .text, "body": .text, "text": .text
    ]

    private static let target = "@eN from a snapshot, css=selector, text=substring or role=button[name=\"Save\"]. "
        + "First match wins in document order. Check with get count. Quoted text is exact and case-sensitive, "
        + "unquoted ignores case. CSS sees only the main document. For frames and shadow roots use @eN, text= "
        + "or role= with name, exact or level. Use @fN for scope only. "
        + "Refs start at 1 with at most nine digits and no leading zero."

    private static let meanings = [
        "tab": "tN from tab list, N from 1 to 999999999. Defaults to the active tab unless required.",
        "target": target, "source": "Drag start. " + target, "destination": "Drop target. " + target,
        "gen": "Snapshot generation for @eN only. Changes on main document load. Mismatch refuses input "
            + "with stale_ref. Ignored for selectors or without a target.",
        "snapshot": "Include the updated snapshot in the response.",
        "json": "Print the versioned result or error envelope. A watch stream emits event lines instead.",
        "timeoutMs": "Time budget for this operation. A timeout after input can leave partial effects.",
        "scope": "Only a subtree from an @eN or @fN ref. Cannot be combined with diff.",
        "depth": "Keep levels starting at 1. Omit for all levels.",
        "maxTokens": "Approximate budget at four UTF-8 bytes per token. Check the omissions.",
        "viewport": "Keep visible nodes and their ancestors.",
        "diff": "Compare with the previous compatible snapshot. Unavailable in text mode or with scope.",
        "button": "Which mouse button to dispatch.", "double": "Send a double click.",
        "value": "Replacement text. Empty clears. On select, one value, label or option text.",
        "secretEnv": "CLI only. Read a secret from this environment variable and redact it from recording.",
        "secretStdin": "CLI only. Read a secret from standard input instead of an argument.",
        "key": KeyPress.names.joined(separator: " ")
            + " or one printable character. Join Ctrl, Alt, Shift or Meta with + as in Shift+Tab.",
        "values": "One or more option values, labels or texts. Supply multiple words for a multiple select.",
        "deltaX": "Horizontal wheel amount. Defaults to zero.",
        "deltaY": "Positive is down. Defaults to zero if dx is given, otherwise 400.",
        "pointX": "Viewport x from the left. Supply x and y together, without a target.",
        "pointY": "Viewport y from the top. Supply x and y together, without a target.",
        "load": "Wait for document load.", "fn": "JavaScript predicate. Blocked by no-eval.",
        "mainWorld": "Run in the page's own world. The page can observe changes. With wait this needs fn.",
        "expression": "JavaScript expression. The default isolated world cannot see page globals.",
        "download": "Oldest pending delivery across tabs unless filtered. An older download in progress "
            + "holds back newer files. Cancellation gives an error and advances the queue. Check the name. "
            + "Unavailable with connect.",
        "saveAs": "File to replace, never a folder. Give it with download in the same wait. A failed move "
            + "can be retried. If the source is missing, the move fails and the next wait advances.",
        "condition": "Wait for human handback instead of page conditions.",
        "output": "File path. Replaces an existing file.", "full": "Capture beyond the viewport.",
        "inline": "Include base64 in JSON. Use --json to receive it in the terminal.",
        "property": "text includes hidden content. For checkbox or radio, value gives the attribute. Read state "
            + "with snapshot. attr needs a name and count a selector.",
        "attributeArg": "Attribute name for attr, alternatively use --attr.", "attr": "Attribute name for attr.",
        "name": "Cookie name without separators or control characters.", "domain": "Cookie domain.",
        "showValues": "CLI only. Include sensitive cookie values.", "secure": "Require a secure transport.",
        "httpOnly": "Hide this cookie from page JavaScript.", "sameSite": "Cross-site delivery policy.",
        "keyArgument": "Web Storage key.", "valueArgument": "New value, replacing any existing value.",
        "sessionStorage": "Use sessionStorage for this tab instead of localStorage for this origin.",
        "files": "One or more readable regular files. The site can read their contents.",
        "landscape": "Use landscape orientation.", "background": "Print background graphics.",
        "level": "Keep only this console severity.", "showSensitive": "CLI only. Include sensitive headers.",
        "pattern": "Match the entire request URL. * matches any substring. No newlines.",
        "action": "Block, mock a response or continue the request.",
        "body": "Mock response body. Defaults to empty.",
        "contentType": "One-line mock MIME type. Default text/plain; charset=utf-8. Use application/json for JSON.",
        "headers": "Extra mock response header, Name:Value. Repeat to add more.",
        "width": "Viewport width.", "height": "Viewport height.", "scale": "Device scale factor, above zero.",
        "mobile": "Enable mobile viewport emulation.", "userAgent": "Replacement User-Agent without newlines.",
        "watch": "Stream until the service stops or a requested bound is reached.",
        "since": "Exclusive sequence number. Omit to list retained events or watch only new ones.",
        "kinds": "Comma-separated event kinds: " + SessionEventKind.allCases.map(\.rawValue).joined(separator: ", "),
        "maxEvents": "Stop watching after this many matches. Otherwise no count bound.",
        "reason": "Explain why a person is needed.", "force": "Release another owner's control.",
        "takeover": "Take control now. A URL, --headed or a new session also does this.",
        "hideLogs": "Start with the side log hidden.",
        "graphics": "Terminal pixel protocol.", "profile": "Persistent profile. Same alphabet as session.",
        "allowDomains": BrowserCatalog.domainPattern + " Repeatable. Adds to the hosts in BROWSERHUB_ALLOW_DOMAINS. "
            + "Environment deny rules still apply.",
        "denyDomains": BrowserCatalog.domainPattern + " Repeatable. Deny wins.",
        "noEval": "Disable js, eval and wait --fn throughout the session.",
        "endpoint": "Loopback browser DevTools HTTP discovery or browser WebSocket URL.",
        "categories": "Trace category. Repeatable. Defaults to timeline categories.",
        "channel": "Chrome for Testing channel. Default Stable without version.",
        "version": "Two to four dot-separated decimal components. Excludes channel.",
        "manifestURL": "Manifest URL. HTTPS or HTTP loopback. Overrides the environment.",
        "sha256": "Exactly 64 hex digits of the expected archive digest.",
        "remove": "Delete the managed installation. Cannot be combined with installation options.",
        "view": "Structured output view: reader, semantic, or both.",
        "noFocus": "Keep header and nav chrome unfolded instead of focusing main content.",
        "delta": "Return only blocks and rows changed since the last read in this generation.",
        "maxDepth": "Maximum semantic tree depth.",
        "op": "Operation name for this command.",
        "timeSeconds": "Target playback time in seconds for seek.",
        "rate": "Playback rate between 0.25 and 4.0.",
        "volume": "Audio volume between 0.0 and 1.0.",
        "muted": "Mute the media element.",
        "unmuted": "Unmute the media element.",
        "lang": "Preferred caption language code.",
        "timestamps": "Comma-separated timestamps in seconds.",
        "intervalSeconds": "Sampling interval between captured frames in seconds.",
        "count": "Number of frames to capture (1 to 12, default 4).",
        "outputDir": "Destination directory path.",
        "expand": "Click safe Show more or Read more controls.",
        "sortBy": "Sort option label for op=sort.",
        "maxItems": "Maximum items to collect (1 to 100, default 20).",
        "maxScrolls": "Maximum scroll steps (1 to 20, default 5).",
        "strategy": "Download strategy: auto, browser, or stream.",
        "format": "Stream download format: best, video, or audio.",
        "maxHeight": "Maximum video height in pixels for stream downloads.",
        "subtitles": "Also download subtitles for stream downloads.",
        "permissions": "One or more CDP permission names.",
        "origin": "HTTP or HTTPS origin URL (defaults to active tab).",
        "latitude": "Latitude in degrees (-90 to 90).",
        "longitude": "Longitude in degrees (-180 to 180).",
        "accuracy": "Geolocation accuracy in meters.",
        "clear": "Clear the geolocation override.",
        "query": "Case-insensitive URL or title filter.",
        "folder": "Bookmark folder filter or destination folder.",
        "title": "Bookmark title.",
        "id": "Bookmark ID to remove."
    ]
}

extension ParameterSpec {
    var catalogName: String {
        let word: String = switch kind {
        case .option(let option): option.longName
        case .flag(let flag): flag
        case .argument(let name, _): name
        case .enumerableFlag: propertyName
        }
        return word.replacingOccurrences(of: "-", with: "_")
    }

    var forms: [CommandForm] {
        switch kind {
        case let .argument(word, many): many ? [.rest(word)] : [.argument(word)]
        case .option(let option): [.option("--" + option.longName)]
        case .flag(let flag): [.flag("--" + flag)]
        case .enumerableFlag(let choices):
            choices.map { .flag("--" + $0.flagName, is: .string($0.rawValue), saying: $0.help) }
        }
    }

    var catalogType: ValueType {
        switch valueType {
        case .integer: .integer
        case .boolean: .boolean
        case .number: .number
        case .stringList: .list(of: .string)
        case .string: .string
        case .choice:
            if case .enumerableFlag(let choices) = kind {
                .choice(choices.map { Choice($0.rawValue) })
            } else { .string }
        }
    }

    var constant: Constant? {
        if defaultValue == "false" { return false }
        if defaultValue == "true" { return true }
        return nil
    }
}
