import ABProtocol
import BrowserKit
import HubCatalog
import HubCLI

/// The mapping is explicit because CLI and wire commands are not one-to-one. In particular wait and
/// events dispatch to different methods depending on the options. No method name is a user-supplied RPC.
struct ChromeCommands: Sendable {
    let spec: CommandSpec
    let guide: Guide

    static let all = leaves(AutomatedChromeCLI.commandSpec).compactMap { spec -> Self? in
        let name = spec.path.dropFirst().joined(separator: " ")
        guard let description = Guide.index[name] else { return nil }
        return Self(spec: spec, guide: description)
    }

    static func leaves(_ spec: CommandSpec) -> [CommandSpec] {
        spec.subcommands.isEmpty ? [spec] : spec.subcommands.flatMap(leaves)
    }

    var entry: Entry {
        let fields = spec.parameters.map { field($0) }
        let shape = Shape(fields, groups: groups)
        return Entry("browserctl", guide.name, guide.purpose, shape, kind: .command).with { entry in
            entry.commands = [CommandUse(guide.name, example: guide.sample, on: .browserCommand)]
            entry.keywords = [guide.name, "chromium"] + guide.keywords
            if !guide.name.hasPrefix("tab ") { entry.keywords.append("browser") }
            entry.needs = guide.requirements
            entry.effect = guide.effect
            entry.notes[.browserCommand] = guide.evidence
            entry.limits = guide.limits
            entry.errors = guide.errors
        }
    }
}

struct Guide: Sendable {
    let name: String
    let methods: [RPCMethod]
    let purpose: String
    let evidence: String
    let access: Access
    let sample: [String]
    let keywords: [String]

    init(_ name: String, _ method: RPCMethod?, _ purpose: String, _ evidence: String, _ example: String = "",
         access: Access = .page, related: [RPCMethod] = [], words: [String] = []) {
        self.name = name
        methods = (method.map { [$0] } ?? []) + related
        self.purpose = purpose
        self.evidence = evidence
        self.access = access
        sample = example.split(separator: " ").map(String.init)
        keywords = words + (BrowserCatalog.phrases[name] ?? [])
            + (name.hasPrefix("storage ") ? ["localStorage", "sessionStorage", "local storage"] : [])
    }

    enum Access: String, Sendable {
        case page = "Available through browser command in a pinned chromium session."
        case admin = "CLI only. Session and daemon administration is outside agent control."
        case human = "CLI only. A person controls input and handoff."
        case value = "CLI only. The value would pass through the tool call."
        case sensitive = "CLI only. This operation can expose secrets or read a local recording."
        case local = "CLI only. Local installation or protocol metadata."
    }

    static let index = Dictionary(uniqueKeysWithValues:
        (actions + navigation + storage + telemetry + sessions + utilities + v4).map { ($0.name, $0) })

    private static let navigation = [
        Self("open", .pageOpen, "Navigate to a URL, opening a missing automation session.",
             "A new session is temporary. To keep sign-ins run session open --profile first. "
                + "Check redirects and dialogs. " + BrowserCatalog.idle, "about:blank"),
        Self("back", .pageBack, "Go back in this tab.", "Check navigated and URL before assuming a history change."),
        Self("forward", .pageForward, "Go forward in history.", "Check navigated and URL for an actual change."),
        Self("reload", .pageReload, "Reload the tab.", "Returns navigation state. Unsent form data may be lost."),
        Self("tab list", .tabList, "List automation tabs.", "Returns tN IDs, URLs, titles and the active selection."),
        Self("tab new", .tabNew, "Create a tab, optionally loading a URL.",
             "The new tab becomes active. Check its URL.", "about:blank"),
        Self("tab switch", .tabSwitch, "Select a tab from tab list.",
             "Switching to a denied tab is refused. Read a new snapshot before using refs.", "t1"),
        Self("tab close", .tabClose, "Close a tab.", "The last tab cannot close. Unsent input can be lost."),
        Self("dialog status", .dialogStatus, "Read a pending alert, confirm, prompt or beforeunload dialog.",
             "Reports kind and message or no pending dialog. Refused on denied pages."),
        Self("dialog accept", .dialogAccept, "Accept a pending dialog, optionally answering a prompt.",
             "Resumes scripts. Accepting beforeunload can lose unsent input. Refused on denied pages."),
        Self("dialog dismiss", .dialogDismiss, "Cancel a pending dialog.",
             "A denied page hides the message and prompt default. Check for subsequent dialogs.")
    ]

    private static let actions = [
        Self("snapshot", .pageSnapshot, "Read an accessibility snapshot and @eN element or @fN frame refs.",
             "Refs belong to the snapshot generation. Check omission hints. Use scope to inspect frames.",
             "--mode interactive", words: ["cross origin iframe", "reference", "diff", "token budget",
                                           "accessibility tree", "inspect shadow DOM", "web component"]),
        Self("click", .pageClick, "Click a target, including right or double click.",
             "Dispatch does not prove form success. A new tab returned as opened tN stays inactive. "
                + "Use tab switch. A policy error can follow sent input. Check before retrying.",
             "@e1",
             words: ["tick a checkbox", "radio", "check", "uncheck", "toggle", "right click on a web page",
                     "double click", "context menu"]),
        Self("fill", .pageFill, "Replace a field or choose an option in a select.",
             "Empty text clears. For dates, datetime-local, time, month, week, color or range use click, "
                + "type and press. For checkbox or radio click then check snapshot.",
             "@e2 hello", words: ["password", "secret"]),
        Self("type", .pageType, "Type into the target without clearing first.",
             "Check the resulting value before retrying, or text can be duplicated.", "@e2 hello"),
        Self("press", .pagePress, "Press a key combination, optionally on a target.",
             "Dispatch does not confirm focus or submission.", "Enter"),
        Self("hover", .pageHover, "Move the mouse over a target without clicking.",
             "Read the page to check for a tooltip or menu.", "css=button", words: ["mouse over", "button", "tooltip"]),
        Self("select", .pageSelect, "Choose one or more HTML select options by value, label or text.",
             "Replaces the selection. Name every option to keep. Multiple values need a multiple select.",
             "css=select blue",
             words: ["dropdown", "pick option", "multi select", "choose from a select list on a web page"]),
        Self("drag", .pageDrag, "Drag from one page target to another.",
             "Pointer dispatch does not confirm the drop was accepted.", "@e1 @e2",
             words: ["drag and drop", "web page"]),
        Self("scroll", .pageScroll, "Turn the wheel at a target, a point or the viewport center.",
             "Check the resulting position. Omit both deltas for 400 CSS pixels down.", "--dy 200",
             words: ["scroll the web page down", "scroll up", "infinite list"]),
        Self("wait", .pageWait, "Wait for page conditions, a completed download or handback.",
             "Page conditions combine. Hidden and detached match missing targets, including stale refs. "
                + "Downloads and human-done are separate modes.",
             "css=input --state hidden", related: [.downloadWait, .controlWaitHumanDone],
             words: ["disappear", "gone", "wait until hidden", "save download", "human done",
                     "loading spinner indicator on a web page", "download a file from a page"]),
        Self("eval", .pageEval, "Evaluate a script in isolation or in the page's main world.",
             "A script can cause side effects. Page variables need --main-world. Subject to eval policy.",
             "document.title", words: ["window.appState", "JavaScript globals", "main world"]),
        Self("get", .pageGet, "Read a page property or target attribute.",
             "URL and title take no target. Other properties require one. Count needs a selector, attr a name.",
             "title"),
        Self("screenshot", .pageScreenshot, "Capture a PNG of the viewport or full page.",
             "Inline needs --json. Without inline, saves a numbered PNG in artifacts "
                + "unless output is given.", "--full", words: ["save full page image", "long page"]),
        Self("pdf", .pagePDF, "Print a page as PDF.", "Always writes a file, numbered in session artifacts by "
            + "default. Inline additionally includes base64 in JSON. Printing uses print styles.",
             words: ["save a web page as pdf", "export"]),
        Self("upload", .pageUpload, "Set files on a file input without the native chooser.",
             "The input receives readable regular files. This does not confirm a server accepted them.",
             "css=input input.txt", words: ["attach files", "choose files", "upload a file to a website"]),
        Self("download list", .downloadList, "List known downloads and their states.",
             "Only completed files are ready. Use wait --download. Sessions made with connect track none.",
             words: ["download a file from a page"])
    ]
}

extension Guide {
    static let storage = [
        Self("cookie list", .cookieList, "List cookies across all sites and tabs.",
             "Use --domain to include subdomains. --tab does not filter. Only --show-values reveals values.",
             words: ["show the actual value of a cookie", "reveal"]),
        Self("cookie set", .cookieSet, "Write a cookie.",
             "May replace a matching cookie. No expiry. Lost on close even with a named profile.",
             "lang en --domain example.org", access: .value),
        Self("cookie delete", .cookieDelete, "Delete a named cookie.",
             "Check the remaining URL, domain and path variants.", "lang --domain example.org"),
        Self("cookie clear", .cookieClear, "Clear browser cookies.", "Can sign you out across the session."),
        Self("storage list", .storageList, "List Web Storage keys and values for the origin.",
             "Local storage by default. Session storage belongs to the tab.", access: .sensitive),
        Self("storage get", .storageGet, "Read a Web Storage value.",
             "Needs HTTP or HTTPS. Missing key gives target_not_found, exit 4.", "lang",
             access: .sensitive, words: ["read"]),
        Self("storage set", .storageSet, "Set a Web Storage value.", "Replaces any value under the same key.",
             "lang en", access: .value),
        Self("storage delete", .storageDelete, "Remove one Web Storage key.", "Other origins are unaffected.", "lang"),
        Self("storage clear", .storageClear, "Clear this origin's selected Web Storage area.",
             "Deletes all keys in that area. Cookies remain separate.")
    ]

    static let frameGap = BrowserCatalog.frameGap
    static let pageScope = "Domain rules check main pages only. An allowed page can still load frames and send "
        + "requests to denied hosts. Route rules can block frame loads."
    static let capture = "Page messages and exceptions need console capture on per tab, then reload. "
        + "Until then only browser logs such as failed loads are kept. An empty list does not rule out errors."

    static let telemetry = [
        Self("network list", .networkList, "List retained HTTP requests, optionally filtering by status and URL.",
             "Only --json shows drops and headers. Masks authorization, proxy-authorization, cookie, "
                + "set-cookie and x-api-key by default. Full URLs and other headers can expose tokens. "
                + Self.frameGap),
        Self("network clear", .networkClear, "Discard retained network records.", "Returns the count removed."),
        Self("network har", .networkHar, "Export the tab's recorded requests as HAR 1.2.",
             "Prints path and count. Drops need --json. Redacted files may still contain secrets. "
                + Self.frameGap),
        Self("console list", .consoleList, "Read retained Chromium console messages.",
             Self.capture + " Drops need --json.",
             words: ["console logs", "JavaScript errors"]),
        Self("console clear", .consoleClear, "Discard recorded console messages.", "Returns the count removed."),
        Self("console capture", .consoleCapture, "Enable or disable console capture in this tab.",
             "Enabling Runtime can be detected by page scripts. No earlier logs are recovered.", "on"),
        Self("route add", .routeAdd, "Intercept matching requests in this tab. First matching rule wins.",
             "Mock options need mock. Continue passes through. Requests inside cross-site iframes can bypass rules. "
                + "With domain rules, a document from a denied host fails before any route rule is asked.",
             "*api* --action block", words: ["mock response", "block URL", "intercept"]),
        Self("route list", .routeList, "List interception rules in order.", "Returns rule IDs and hits."),
        Self("route remove", .routeRemove, "Remove one interception rule by ID.", "Other rules remain.", "r1"),
        Self("route clear", .routeClear, "Remove all interception rules in this tab.", "Returns the number removed."),
        Self("emulate viewport", .emulateViewport, "Resize the Chromium viewport and optionally emulate mobile.",
             "Updates CSS dimensions and scale. It does not change the physical display.", "390 844 --mobile",
             words: ["mobile screen size", "responsive design", "show page as it looks on a phone", "pixel density",
                     "device pixel ratio", "device scale factor"]),
        Self("emulate ua", .emulateUserAgent, "Override the User-Agent for this tab.",
             "Cross-site iframes can keep the default. Automation can still be detected.", "ExampleAgent"),
        Self("emulate reset", .emulateReset, "Clear viewport and User-Agent overrides.", "Returns the count cleared."),
        Self("events", .eventsList, "Read session events or watch a live stream as NDJSON.",
             "Use since to resume after a sequence. Watch without since starts live. A slow subscriber may drop "
                + "events. sessionClosed leaves the stream open. Use --max-events or --timeout-ms even with --json.",
             related: [.eventsSubscribe])
    ]

    static let sessions = [
        Self("session open", .sessionOpen, "Start or reuse an automation session.",
             "Without a named profile, closing a new session deletes its temporary storage. Existing settings "
                + "must match. Events do not reset idle time. " + Self.pageScope + " " + BrowserCatalog.idle,
             access: .admin, words: ["private window", "incognito", "temporary profile", "persistent profile",
                                     "keep sign-in", "limits", "domain rules", "eval permission"]),
        Self("session list", .sessionList, "List running or crashed Chromium sessions.",
             "Excludes WebKit. No daemon gives an empty list.",
             access: .admin),
        Self("session close", .sessionClose, "Close a session.", "Temporary storage and unsaved edits are lost. "
            + "Also closes under human control. Detaches external browsers.", access: .admin),
        Self("session resume", .sessionResume, "Restore a journaled session with a named profile.",
             "Reuses an open session. Mode changes relaunch and lose edits. Check skipped URLs.", access: .admin),
        Self("session relaunch", .sessionRelaunch, "Restart an owned browser with optional mode change.",
             "Reloads tabs. Check skipped URLs and save drafts first.", "--headless", access: .admin),
        Self("connect", .sessionConnect, "Attach a session to an existing loopback DevTools endpoint.",
             "Closing detaches. No downloads are tracked for list or wait. " + Self.pageScope, "http://127.0.0.1:9222", access: .admin),
        Self("daemon status", .daemonStatus, "Inspect daemon PID, build and sessions.",
             "Lists Chromium sessions only, excluding WebKit. Does not start the service.", access: .admin),
        Self("daemon stop", .daemonStop, "Close all browser sessions.",
             "Closes Chromium and WebKit for every client, even under human control. The app keeps running.",
             access: .admin),
        Self("takeover", .controlTakeover, "Take control as a person.", "Blocks agent writes until handback. "
            + "A headed relaunch loses edits. Human control pauses idle time.", access: .human),
        Self("handback", .controlHandback, "Return control to the agent.",
             "Re-read the page. Earlier refs may be stale.", access: .human),
        Self("request-human", .controlRequestHuman, "Ask a person to handle a gate.",
             "Posts a request and moves no control: a person has to take over. Only a detected gate or takeover "
                + "blocks agent actions. Stop acting and use wait --for human-done.",
             words: ["captcha", "human check", "login", "human help"])
    ]

    static func recording(tool: Bool) -> String {
        let source = tool ? "command" : "browserctl"
        let secrets = tool ? "password fields" : "password fields and secret sources"
        return "Records navigation, tabs and element actions sent with " + source + ". Also records numbered open, "
            + "navigate, back, forward, reload, select_tab and close_tab. Numbered browser click, "
            + "fill and key are skipped. Use " + source + " click, fill and press. Typed text is clear except in "
            + secrets + ". Keys sent with press are always clear. Uploads, eval, waits, dialogs, cookies, storage, "
            + "routes and emulation are silently skipped."
    }

    static let utilities = [
        Self("tui", nil, "Open the interactive terminal browser for a person.",
             "Requires terminal input and output. An existing session is only watched until t, or with --takeover, "
                + "--headed or a URL. Use ? for keys, h to hand back and q to quit. "
                + "New sessions are temporary unless BROWSERHUB_DEFAULT_BACKEND is chromium. "
                + "Use session open --profile first to keep logins. Pixel mode sends human input. " + Self.terminal,
             access: .human, words: ["terminal", "reader", "pixel view"]),
        Self("install", nil, "Install or inspect the managed Chrome for Testing build.",
             "The managed build supplies pinned Chromium unless overridden. Without --sha256 or a manifest "
                + "digest the archive is unverified. Google's manifest lacks one. Removal deletes all managed "
                + "versions. Close sessions first.",
             "--status", access: .local, words: ["pinned Chromium", "browser_not_found", "install Chromium"]),
        Self("schema", nil, "Print the command and JSON-RPC schema.",
             "Includes exit and error codes and internal methods.",
             access: .local),
        Self("trace start", .traceStart, "Start a Chromium performance trace.",
             "Trace data can contain page content. Domain rules forbid traces with pictures, including "
                + "patterns matching disabled-by-default-devtools.screenshot. Use the default categories."),
        Self("trace stop", .traceStop, "Stop tracing and write a JSON artifact.",
             "Returns a path, event count and bytes."),
        Self("record start", .recordStart, "Start recording replayable automation actions.",
             Self.recording(tool: false)),
        Self("record stop", .recordStop, "Finish recording to a JSON file.",
             "Returns the path and step and redaction counts."),
        Self("record status", .recordStatus, "Inspect the current recording.",
             "Reports whether recording and the number of steps."),
        Self("replay", nil, "Run the actions in a recording against this session.",
             "A password recorded without fill --secret-env, a missing secret variable or a human step prevents "
                + "replay from starting. A failed step stops replay. Earlier writes stand. Ref fallback may "
                + "choose a different match.",
             "record.json", access: .sensitive,
             related: [.pageGet, .pageClick, .pageOpen, .pageType, .pageFill, .pagePress, .pageHover, .pageSelect,
                       .pageDrag, .pageScroll, .pageBack, .pageForward, .pageReload, .tabNew, .tabSwitch, .tabClose])
    ]
}
