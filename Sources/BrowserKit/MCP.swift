// The `browser` MCP tool. Schema of mac-pilot main (mac-cu 3.0.0) main.swift, which is mac-cu 2.3.0 without `verify`
// (migration plan Q1); see THIRD_PARTY_NOTICES.md.
import Foundation
import HubCatalog
import HubCore

private func p(_ t: String, _ d: String? = nil, e: [String]? = nil) -> [String: Any] {
    var o: [String: Any] = ["type": t]; if let d { o["description"] = d }; if let e { o["enum"] = e }; return o
}
private func s(_ d: String? = nil, e: [String]? = nil) -> [String: Any] { p("string", d, e: e) }

public let browserActions = ["tabs", "open", "navigate", "select_tab", "close_tab", "back", "forward", "reload", "page", "click", "fill",
                             "key", "wait", "js", "screenshot", "network", "response_body", "console", "cookies", "quit"]
public let browserEngines = ["apple_events", "extension", "devtools", "automated_chrome"]

/// The `browser` tool definition for tools/list.
public let browserToolDefinition: [String: Any] = [
    "name": "browser",
    "description": "Browser DOM/JS: tabs → page → click/fill by number. apple_events: user's Chrome/Safari (browser), real macOS input only in the window page read. extension: signed-in Chrome. devtools: own Chrome; pages see navigator.webdriver. automated_chrome: headless per session, host UA, screen at least 1440x900.",
    "inputSchema": [
        "type": "object",
        "properties": [
            // `console` still answers a call: no engine of this tool has it.
            "action": s(e: browserActions.filter { $0 != "console" }),
            "engine": s(e: browserEngines), "url": s(), "text": s(), "browser": s(),
            "tab": s(), "element": p("integer"), "key": s(), "code": s(), "selector": s(),
            "seconds": p("number", "wait: 10s, max 30."), "text_limit": p("integer", "page: 4000 chars default"),
            "filter": s("network URL substring"), "limit": p("integer"),
            "request_id": s("network ID"),
            "read": p("boolean", "click/fill/key/navigate/select_tab: include page delta."),
            "tree": ["type": "string", "enum": ["delta", "full"], "default": "delta", "description": "full forces complete tree/page."],
            "wait": p("number", "Seconds to wait if another session holds this browser engine, default 15."),
            "session": s("automated_chrome session, default \"default\"; opened on first use."),
            "backend": s("Instead of engine, with session: chromium (pinned Chromium, the automated_chrome sessions) or webkit (WKWebView). No extension.", e: ["chromium", "webkit"]),
            "ref": s("backend click/fill: the ref line of the page read; a stale ref is refused."),
        ] as [String: Any],
        "required": ["action"],
    ] as [String: Any],
]

private let helpFirst = "Call help for any action, parameter or limit. "

/// The initialize instructions when the launcher sets no default backend.
public let serverInstructions = helpFirst + "browser: tabs → page → click/fill by element number. Engines: apple_events (user's Chrome/Safari; default), extension (user's Chrome via its extension), devtools (own Chrome), automated_chrome (headless per session). Writes wait while another session uses it; if coordination.waiting names a session behind you, finish promptly. Hand CAPTCHAs and human checks to the user."

/// One agent session's use of the `browser` tool: coordination around write actions, and the MCP result.
public final class BrowserSession {
    public let identity: SessionIdentity
    private let tool: BrowserTool
    private let coordination: BrowserCoordination
    let context: BrowserContext
    var ended: (() -> Void)?
    var generation: () -> Int = { 0 }
    private var observed = 0

    deinit { ended?() }
    public init(identity: SessionIdentity, tool: BrowserTool, coordination: BrowserCoordination, context: BrowserContext = .standalone) {
        self.context = context
        (self.identity, self.tool, self.coordination) = (identity, tool, coordination)
    }

    package func temporaryCommandNote(session: String) -> String? {
        BrowserContext.$current.withValue(context) {
            tool.temporaryNote(backendEngineName("chromium"), ["session": session])
        }
    }

    /// Runs one tools/call of `browser` and returns its MCP result.
    @available(*, noasync)
    public func call(_ arguments: [String: Any]) -> [String: Any] {
        BrowserContext.$current.withValue(context) { answer(arguments) }
    }

    /// A host can refuse a call while resolving its settings, before it has a BrowserSession.
    package static func failure(_ error: BrowserError, before arguments: [String: Any]) -> [String: Any] {
        let action = arguments.str("action") ?? ""
        let writes = action == "control" ? (arguments.str("op") ?? "status") != "status"
            : !browserReadActions.contains(action) && browserActions.contains(action)
        let info = errorInfo(error, action: action, writes: writes)
        return ["content": [["type": "text", "text": error.message]], "isError": true, "structuredContent": info]
    }

    private func answer(_ arguments: [String: Any]) -> [String: Any] {
        let current = generation()
        if observed != current {
            tool.resetPages()
            observed = current
        }
        var args = arguments
        let action: String
        let engineName: String
        let requested: String
        let approved: AppleBrowser?
        do {
            args = try BrowserCatalog.checked(arguments, on: tool.list)
            action = args.str("action") ?? ""
            requested = try resolvedEngineName(args)
            engineName = requested.lowercased()
            approved = try tool.authorize(requested, args: args)
        } catch let error as BrowserError {
            if !tool.list.isOld { return Self.failure(error, before: arguments) }
            return ["content": [["type": "text", "text": error.message]], "isError": true, "structuredContent": errorInfo(error)]
        } catch { return ["content": [["type": "text", "text": "\(error)"]], "isError": true] }
        // A hosted engine names its own resource (one per automated Chrome session) and serializes its own calls.
        let hosted = tool.hostedEngine(engineName)
        let caller = BrowserCaller(identity, owner: context.owner, cancelled: context.cancelled)
        let named = hosted?.resource(args) ?? "browser:" + engineName + (approved.map { "/" + $0.bundleID.lowercased() } ?? "")
        let resource = coordination.turn(for: named)
        // Taken before the call waits for its turn: a write refuses when control changed hands while it waited.
        args["_arrival"] = nil
        if let arrival = hosted?.arrival(args) { args["_arrival"] = arrival }
        let writes = args["backend"] != nil ? (action == "control" && (args.str("op") ?? "status") != "status") || BackendWrites.contains(action)
            : !browserReadActions.contains(action) && browserActions.contains(action)
        // The person's control calls never wait behind an agent: the lease and its generation keep the order.
        let takesTurn = writes && action != "control"
        var held = false, started = false, waited = 0.0
        var desktop: [BrowserGrant] = [], checkInput: @Sendable () throws -> Void = {
            // Only the foreground turn lets a real event out, and it replaces this check.
            throw BrowserError(.refused, "This call has no turn for real input. Nothing was sent.")
        }
        defer { for grant in desktop.reversed() { grant.release() } }
        var result: [String: Any]
        do {
            try context.checkConnected()
            if takesTurn {
                let seconds = args.dbl("wait") ?? 15, clock = ContinuousClock()
                for turn in desktopTurns(action, args, browser: approved) {
                    let began = clock.now
                    let grant = try context.take(turn, seconds: max(0, seconds - waited))
                    desktop.append(grant)
                    if case .foreground = turn { checkInput = grant.check }
                    // A turn that was free costs nothing, so the queue still gets the whole `wait` of the caller.
                    let took = (clock.now - began) / .seconds(1)
                    if took >= 0.05 { waited += took }
                    try context.checkConnected()
                }
                waited += try coordination.acquire(resource, by: caller, purpose: action, seconds: max(0, seconds - waited))
                held = true
                try context.checkConnected()
            }
            started = true
            let r = try DesktopInput.$check.withValue(checkInput) {
                try tool.callApproved(args, name: requested, browser: approved)
            }
            var content: [[String: Any]] = [["type": "text", "text": r.text]]
            if let jpeg = r.jpeg { content.append(["type": "image", "data": jpeg, "mimeType": "image/jpeg"]) }
            result = ["content": content]
            if !tool.list.isOld {
                var info = hosted?.structured(args) ?? [:]
                info["effect"] = r.effect ?? (writes ? "sent" : nil)
                if info["effect"] as? String == "sent" { info["sent"] = [action] }
                result["structuredContent"] = info
            } else if args["backend"] != nil, let hosted {
                result["structuredContent"] = hosted.structured(args).merging(["effect": "confirmed"]) { $1 }
            }
        } catch let error as BrowserError {
            var info = tool.list.isOld ? errorInfo(error) : errorInfo(error, action: action, writes: writes)
            if args["backend"] != nil, let hosted { info.merge(hosted.structured(args)) { old, _ in old } }
            result = ["content": [["type": "text", "text": error.message]], "isError": true, "structuredContent": info]
        } catch where tool.list.isOld {
            result = ["content": [["type": "text", "text": "\(error)"]], "isError": true, "structuredContent": ["effect": "refused"]]
        } catch {
            // Nobody named this error, so nobody knows how far a write that had started came.
            let unnamed = BrowserError(.browser, "\(error)")
            let failure = started && writes ? unnamed.withoutAnswer(action) : unnamed
            var info = errorInfo(failure, action: action, writes: writes)
            if args["backend"] != nil, let hosted { info.merge(hosted.structured(args)) { old, _ in old } }
            result = ["content": [["type": "text", "text": failure.message]], "isError": true, "structuredContent": info]
        }
        // `browserctl` and `browserhub` never watched for a click of a person, so they do not say that it is missing.
        var notes = tool.list == .browserHub ? [] : desktop.compactMap(\.notice)
        var info = result["structuredContent"] as? [String: Any] ?? [:]
        let waiting = coordination.waiting(behind: caller.key)
        if held { coordination.release(resource, by: caller.key) }
        var coord: [String: Any] = [:]
        if !waiting.isEmpty {
            coord["waiting"] = waiting.map { ["resource": $0.resource, "position": $0.position, "session": $0.waiter.session,
                                              "label": $0.waiter.label, "agent": $0.waiter.agent, "project": $0.waiter.project, "pid": Int($0.waiter.pid)] }
            for r in Set(waiting.map(\.resource)).sorted() {
                notes.append("Coordination: \(waiting.filter { $0.resource == r }.map(\.waiter.label).joined(separator: ", ")) waiting for \(resourceLabel(r)).")
            }
        }
        if !context.policy.isPermissive, hosted?.enforcesLimits != true, browserActions.contains(action) {
            info["limits"] = "not_enforced"
            notes.append("The domain and script limits of this client do not apply here: \(engineName.replacingOccurrences(of: "backend:", with: "")) "
                + "cannot enforce them. Only chromium can.")
        }
        if waited >= 0.05 { coord["waited_seconds"] = (waited * 100).rounded() / 100 }
        guard !coord.isEmpty || !notes.isEmpty else { return result }
        if !coord.isEmpty { info["coordination"] = coord }
        result["structuredContent"] = info
        if !notes.isEmpty, var content = result["content"] as? [[String: Any]], let text = content.first?["text"] as? String {
            content[0]["text"] = text + "\n\n" + notes.joined(separator: " ")
            result["content"] = content
        }
        return result
    }
}

/// The initialize instructions for the launcher's `BROWSERHUB_DEFAULT_BACKEND`. Unset or unknown keeps the legacy
/// text, so an agent learns the default its calls without `backend` or `engine` really get.
public func mcpInstructions(environment: [String: String]) -> String {
    let head = helpFirst + "browser: tabs → page → click/fill by element number and page ref. "
    let tail = " Writes wait while another session uses it; if coordination.waiting names a session behind you, "
        + "finish promptly. Hand CAPTCHAs and human checks to the user."
    switch environment["BROWSERHUB_DEFAULT_BACKEND"] {
    case "chromium":
        return head + "Default backend chromium: pinned headless Chromium, own profile per session. "
            + "Use backend webkit or a legacy engine only when asked." + tail
    case "webkit":
        return head + "Default backend webkit: offscreen WKWebView, own profile per session, no agent click/fill. "
            + "backend chromium or a legacy engine only when asked." + tail
    case "required":
        return head + "Name backend chromium or webkit, or a legacy engine (apple_events, extension, devtools, "
            + "automated_chrome); calls without one are refused." + tail
    default:
        return serverInstructions
    }
}

/// Whether a request is a call of this tool. Each tool of a client has its own turn.
public func mcpCalls(_ tool: String, _ request: [String: Any]) -> Bool {
    request.str("method") == "tools/call" && request.dict("params")?.str("name") == tool
}

/// The reply to one MCP JSON-RPC request, or nil for a notification.
public func mcpReply(
    _ req: [String: Any], version: String, environment: [String: String] = [:],
    help: ([String: Any]) -> [String: Any], call: ([String: Any]) -> [String: Any]
) -> [String: Any]? {
    guard let method = req.str("method"), let id = req["id"] else { return nil }
    let params = req.dict("params") ?? [:]
    var out: [String: Any] = ["jsonrpc": "2.0", "id": id]
    switch method {
    case "initialize":
        out["result"] = ["protocolVersion": params.str("protocolVersion") ?? "2025-06-18", "capabilities": ["tools": [String: Any]()],
                         "serverInfo": ["name": "browserhub", "version": version], "instructions": mcpInstructions(environment: environment)]
    case "tools/list": out["result"] = ["tools": [browserToolDefinition, Catalog.helpTool]]
    case "tools/call":
        let arguments = params.dict("arguments") ?? [:]
        switch params.str("name") {
        case "browser": out["result"] = mcpBrowserCall(arguments, environment: environment) { call($0) }
        case "help": out["result"] = help(arguments)
        default: out["result"] = ["content": [["type": "text", "text": "Unknown tool \(params.str("name") ?? "")."]], "isError": true]
        }
    case "ping": out["result"] = [String: Any]()
    default: out["error"] = ["code": -32601, "message": "Method not found: \(method)"]
    }
    return out
}

/// Writes on a backend route. `control` also takes the turn, so a takeover waits for the write in flight.
let BackendWrites: Set = ["open", "navigate", "select_tab", "close_tab", "back", "forward", "reload", "click", "fill", "key", "js", "quit"]

/// A `browser` call from an MCP client. Internal arguments (`_…`) are dropped, and an agent cannot take or release a
/// person's control: only `control status` passes.
func mcpBrowserCall(_ arguments: [String: Any], environment: [String: String] = [:],
                    _ call: ([String: Any]) -> [String: Any]) -> [String: Any] {
    let args: [String: Any]
    do { args = try applyingDefaultBackend(arguments.filter { !$0.key.hasPrefix("_") }, environment: environment) }
    catch let error as BrowserError {
        return ["content": [["type": "text", "text": error.message]], "isError": true, "structuredContent": errorInfo(error)]
    } catch { return ["content": [["type": "text", "text": "\(error)"]], "isError": true] }
    if args.str("action") == "control", (args.str("op") ?? "status") != "status" {
        return ["content": [["type": "text", "text": "An agent cannot take or release control. A person does that in the terminal: browserctl browser --backend B --session S control take|release."]],
                "isError": true, "structuredContent": ["effect": "refused", "kind": BrowserError.Kind.refused.rawValue, "code": "policy_blocked"]]
    }
    return call(args)
}

/// The structured part of an error answer: refused, or partial (mac-cu's effect values) when the action stopped after
/// some of its input went out, with that input.
func errorInfo(_ error: BrowserError) -> [String: Any] {
    var info: [String: Any] = ["effect": error.sent.isEmpty ? "refused" : "partial", "kind": error.kind.rawValue]
    if !error.sent.isEmpty { info["sent"] = error.sent }
    if let code = error.code { info["code"] = code }
    return info
}

/// The same part on the new list. A read has no effect. A write that went out is `sent`, also when its answer was lost;
/// `partial` lists the input of a write that stopped between two of its steps.
func errorInfo(_ error: BrowserError, action: String, writes: Bool) -> [String: Any] {
    var info = errorInfo(error)
    if !writes {
        info["effect"] = nil
        info["sent"] = nil
    } else if error.sent == [action] || error.code == "effect_unknown" {
        info["effect"] = "sent"
        info["sent"] = [action]
    }
    return info
}
