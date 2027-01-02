package import ABCore
package import ABProtocol
package import BrowserKit
import CoreFoundation
import Foundation
import HubCatalog

/// Parses and validates a unified v4 `browser` MCP call on `ToolList.new` and maps it to one `RPCMethod`.
package struct BrowserV4Command: Sendable {
    package let action: String
    package let session: SessionID
    package let profile: ProfileName?
    package let method: RPCMethod?
    package let params: [String: JSONValue]
    package let delegatesToResponseBody: Bool

    package var writes: Bool {
        guard let method else { return false }
        if method == .pageMedia { return (params["op"]?.stringValue ?? "status") != "status" }
        return CommandCatalog.descriptor(for: method).isMutating
    }
    package var helpCall: String { #"help {"tool":"browser","action":"\#(action)"}"# }
    package var opensSession: Bool {
        guard let method else { return false }
        let noOpen: Set<RPCMethod> = [
            .sessionList, .sessionClose, .sessionResume, .controlStatus, .controlWaitHumanDone
        ]
        return !noOpen.contains(method)
    }

    private static let entryByAction = Dictionary(
        uniqueKeysWithValues: BrowserV4Catalog.actions.map { ($0.action, $0) })

    package init(_ input: [String: Any]) throws {
        guard let rawAction = input["action"] as? String, !rawAction.isEmpty else {
            throw InputError("action", "Provide a v4 browser action name.", help: #"help {"tool":"browser"}"#)
        }
        guard let entry = Self.entryByAction[rawAction] else {
            throw InputError("action", "Unknown v4 browser action.", help: #"help {"tool":"browser"}"#)
        }
        let args = try Arguments(input, for: entry)
        action = rawAction
        let help = entry.helpCall
        do {
            let hasSession = entry.shape.fields.contains { $0.name == "session" }
            let resolvedProfile: ProfileName?
            let resolvedSession: SessionID
            if hasSession {
                let rawProfile = try args.value("profile", as: String.self)
                resolvedProfile = try rawProfile.map { name throws(ABError) in try ProfileName(name) }
                if let rawSession = try args.value("session", as: String.self) {
                    resolvedSession = try SessionID(rawSession)
                } else if let resolvedProfile {
                    resolvedSession = try SessionID(resolvedProfile.rawValue)
                } else {
                    resolvedSession = .default
                }
            } else {
                resolvedProfile = nil
                resolvedSession = .default
            }
            profile = resolvedProfile
            session = resolvedSession
            if rawAction == "response_body" {
                delegatesToResponseBody = true
                method = nil
                params = [:]
                return
            }
            delegatesToResponseBody = false
            let (rpc, wire) = try Self.translate(
                action: rawAction, input: input, session: resolvedSession, profile: resolvedProfile)
            try CommandCatalog.validate(.object(wire), for: rpc)
            try Self.prevalidate(rpc, .object(wire))
            method = rpc
            params = wire
        } catch let error as ABError {
            throw InputError("action " + rawAction, Self.guidance(error, action: rawAction), help: help)
        }
    }

    package var metadata: [String: Any] {
        var info: [String: Any] = ["engine": "chromium", "session": session.rawValue, "action": action]
        if let profile { info["profile"] = profile.rawValue }
        return info
    }

    package func answer(_ result: JSONValue, note: String?, resolvedSession: SessionID? = nil) throws -> [String: Any] {
        var info = metadata
        if let resolvedSession { info["session"] = resolvedSession.rawValue }
        let bytes = try JSONCoding.encode(result)
        info["result"] = try JSONSerialization.jsonObject(with: Data(bytes))
        if action == "wait" || action == "read" {
            info["effect"] = "verified"
        } else if let method, [.pageBack, .pageForward].contains(method), result["navigated"] == false {
            info["effect"] = "none"
        } else if writes {
            info["effect"] = "sent"
            info["sent"] = [action]
        }
        let text = (note.map { $0 + "\n" } ?? "") + (String(bytes: bytes, encoding: .utf8) ?? "")
        return ["content": [["type": "text", "text": text]], "structuredContent": info]
    }

    package func failure(_ error: ABError) -> [String: Any] {
        var info = metadata
        info["code"] = error.code.rawValue
        info["error"] = error.message
        if writes {
            info["effect"] = error.details?["sent"] != nil ? "sent" : "refused"
        }
        if let details = error.details,
           let encoded = try? JSONCoding.encode(JSONValue.object(details)),
           let object = try? JSONSerialization.jsonObject(with: Data(encoded)) {
            info["details"] = object
        }
        let hint = error.hint.map { "\nHint: \($0)" } ?? ""
        let access = fileAccessHint(error.message)
        return ["content": [["type": "text", "text": error.message + access + hint + "\n" + helpCall]],
                "structuredContent": info, "isError": true]
    }

    package func failure(_ error: BrowserError) -> [String: Any] {
        var info = metadata
        let code = error.code ?? error.kind.rawValue
        info["code"] = code
        info["kind"] = error.kind.rawValue
        info["error"] = error.message
        if writes, error.commandDispatched || !error.sent.isEmpty {
            info["effect"] = "sent"
            info["sent"] = [action]
        } else if writes {
            info["effect"] = "refused"
        }
        if let detailsJSON = error.detailsJSON,
           let object = try? JSONSerialization.jsonObject(with: detailsJSON) {
            info["details"] = object
        }
        let access = fileAccessHint(error.message)
        return ["content": [["type": "text", "text": error.message + access + "\n" + helpCall]],
                "structuredContent": info, "isError": true]
    }

    private func fileAccessHint(_ message: String) -> String {
        guard method != .cookieDelete else { return "" }
        let files = params["files"]?.arrayValue?.compactMap(\.stringValue) ?? []
        let keys = ["path", "saveAs", "outputPath", "outputDir"]
        let paths = files + keys.compactMap { params[$0]?.stringValue }
        for path in paths {
            let parts = path.split(separator: "/")
            guard let folder = parts.first(where: { $0 == "Desktop" || $0 == "Documents" }),
                  message.contains("/" + folder) else { continue }
            let access = files.contains(path) ? "read" : "write"
            return " If access was denied, grant GestureHub \(access) access to \(folder) in "
                + "System Settings > Privacy & Security > Files and Folders."
        }
        return ""
    }
}

extension BrowserV4Command {
    private static let ignoredKeys: Set<String> = ["action", "session", "profile", "engine", "behavior"]

    private static func translate(
        action: String, input: [String: Any], session: SessionID, profile: ProfileName?
    ) throws -> (RPCMethod, [String: JSONValue]) {
        let method = try resolveMethod(action: action, input: input)
        var wire: [String: JSONValue] = [:]
        if method != .sessionList { wire["session"] = .string(session.rawValue) }
        if method == .sessionOpen, let profile { wire["profile"] = .string(profile.rawValue) }
        for (key, value) in input where !ignoredKeys.contains(key) {
            if let handled = try translateSpecial(key: key, value: value, method: method, into: &wire), handled {
                continue
            }
            let mapped = wireKey(key)
            wire[mapped] = try jsonValue(from: value, key: key)
        }
        if method == .routeAdd, let behavior = input["behavior"] as? String {
            wire["action"] = .string(behavior)
        }
        if method == .pageOpen, wire["url"] == nil {
            throw InputError("url", "Provide a URL for \(action).", help: #"help {"tool":"browser","action":"open"}"#)
        }
        return (method, wire)
    }

    private static func jsonValue(from raw: Any, key: String) throws -> JSONValue {
        if raw is NSNull { return .null }
        if let string = raw as? String { return .string(string) }
        if let number = raw as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return .bool(number.boolValue) }
            let double = number.doubleValue
            guard double.isFinite else {
                throw InputError(key, "Unsupported non-finite number for \(key).", help: #"help {"tool":"browser"}"#)
            }
            return .number(double)
        }
        if let flag = raw as? Bool { return .bool(flag) }
        if let array = raw as? [Any] { return .array(try array.map { try jsonValue(from: $0, key: key) }) }
        if let dict = raw as? [String: Any] {
            var out: [String: JSONValue] = [:]
            for (entryKey, entryValue) in dict { out[entryKey] = try jsonValue(from: entryValue, key: entryKey) }
            return .object(out)
        }
        throw InputError(key, "Unsupported JSON value for \(key).", help: #"help {"tool":"browser"}"#)
    }

    private static func translateSpecial(
        key: String, value: Any, method: RPCMethod, into wire: inout [String: JSONValue]
    ) throws -> Bool? {
        if key == "scope",
           [.storageList, .storageGet, .storageSet, .storageDelete, .storageClear].contains(method),
           let scope = value as? String {
            guard scope == "local" || scope == "session" else {
                throw InputError("scope", "Use 'local' or 'session' for storage scope.",
                                 help: #"help {"tool":"browser","action":"storage"}"#)
            }
            wire["sessionStorage"] = .bool(scope == "session")
            return true
        }
        if key == "op" { return method != .pageMedia && method != .pageFeed }
        if key == "no_eval", method == .sessionOpen, let flag = value as? Bool {
            wire["allowEval"] = .bool(!flag)
            return true
        }
        if key == "state", method == .consoleCapture {
            wire["enabled"] = .bool((value as? String) == "on")
            return true
        }
        if key == "main_world" {
            if (value as? Bool) == true { wire["world"] = "main" }
            return true
        }
        if key == "kinds", let raw = value as? String {
            let list = try SessionEventKind.parseList(raw).map(\.rawValue).sorted()
            wire["kinds"] = .array(list.map(JSONValue.string))
            return true
        }
        if method == .pageWait || method == .downloadWait, key == "download" || key == "load" {
            if method == .pageWait, key == "load", (value as? Bool) == true { wire["load"] = true }
            return true
        }
        return false
    }

    private static func prevalidate(_ method: RPCMethod, _ params: JSONValue) throws {
        _ = try CLIValidation.tabID(params["tab"]?.stringValue)
        for key in ["target", "source", "destination"] {
            if let text = params[key]?.stringValue { _ = try ActionTarget(parsing: text) }
        }
        if method != .cookieDelete {
            for key in ["saveAs", "outputPath", "outputDir", "path"] {
                if let path = params[key]?.stringValue { try PathSandbox().validate(path, purpose: key) }
            }
        }
        for file in params["files"]?.arrayValue ?? [] {
            try PathSandbox().validate(file.stringValue ?? "", purpose: "upload")
        }
        try prevalidateMethod(method, params)
    }

    private static func guidance(_ error: ABError, action: String) -> String {
        let details = error.details ?? [:]
        if details["tab"] != nil { return "Use a tab id such as t1 from browser tabs." }
        if details["session"] != nil { return "Use 1-64 characters from A-Z, a-z, 0-9, . _ - without a leading dot." }
        if details["key"] != nil {
            return "Use a key such as Enter, Return, Insert, Tab, Escape, F1-F12, or Shift+Tab."
        }
        if details["target"] != nil { return "Use @eN from read, css=selector, text=substring, or role=button." }
        if details["url"] != nil { return "Use an HTTP or HTTPS URL, or about:blank." }
        if details["path"] != nil { return "Use an absolute file path without parent directory steps." }
        if action == "events" {
            return "Choose kinds from " + SessionEventKind.allCases.map(\.rawValue).joined(separator: ", ")
        }
        return "Invalid options. Check the required fields and combinations in help."
    }

    private static func prevalidateMethod(_ method: RPCMethod, _ params: JSONValue) throws {
        if method == .pageOpen, let url = params["url"]?.stringValue { _ = try PageURL(parsing: url) }
        if method == .pagePress { _ = try KeyPress(parsing: params["key"]?.stringValue ?? "") }
        if method == .pageFrames { _ = try params.decode(PageFramesParams.self).parsedTimestamps() }
        if method == .pageScroll { _ = try params.decode(PageScrollParams.self).scrollRequest() }
        if method == .pageWait { _ = try params.decode(PageWaitParams.self).waitSpec() }
        if method == .routeAdd { _ = try params.decode(RouteAddParams.self).routeAction() }
        if method == .emulateUserAgent {
            try EmulationState.validateUserAgent(params["userAgent"]?.stringValue ?? "")
        }
    }

    private static let keyAliases: [String: String] = [
        "output": "outputPath", "dx": "deltaX", "dy": "deltaY",
        "timeout_ms": "timeoutMs", "expected_generation": "expectedGeneration",
        "include_snapshot": "includeSnapshot", "double_click": "doubleClick",
        "full_page": "fullPage", "user_agent": "userAgent", "content_type": "contentType",
        "max_depth": "maxDepth", "max_tokens": "maxTokens", "time_seconds": "timeSeconds",
        "interval_seconds": "intervalSeconds", "output_dir": "outputDir",
        "sort_by": "sortBy", "max_items": "maxItems", "max_scrolls": "maxScrolls",
        "max_height": "maxHeight", "save_as": "saveAs",
        "allow_domains": "allowDomains", "deny_domains": "denyDomains"
    ]

    private static func wireKey(_ key: String) -> String { keyAliases[key] ?? key }

    private static let directMethods: [String: RPCMethod] = [
        "session_open": .sessionOpen, "session_list": .sessionList, "session_close": .sessionClose,
        "session_resume": .sessionResume, "session_relaunch": .sessionRelaunch,
        "open": .pageOpen, "navigate": .pageOpen, "back": .pageBack, "forward": .pageForward, "reload": .pageReload,
        "tabs": .tabList, "select_tab": .tabSwitch, "close_tab": .tabClose, "read": .pageRead,
        "click": .pageClick, "fill": .pageFill, "type": .pageType, "press": .pagePress, "select": .pageSelect,
        "hover": .pageHover, "drag": .pageDrag, "scroll": .pageScroll, "upload": .pageUpload,
        "media": .pageMedia, "transcript": .pageTranscript, "frames": .pageFrames, "feed": .pageFeed,
        "screenshot": .pageScreenshot, "pdf": .pagePDF, "js": .pageEval, "har": .networkHar,
        "events": .eventsList, "history": .historyList,
        "control": .controlStatus, "request_human": .controlRequestHuman, "wait_human_done": .controlWaitHumanDone
    ]

    private static let opMethods: [String: [String: RPCMethod]] = [
        "dialog": ["accept": .dialogAccept, "dismiss": .dialogDismiss, "status": .dialogStatus],
        "download": ["list": .downloadList, "wait": .downloadWait, "start": .downloadStart],
        "network": ["clear": .networkClear, "list": .networkList],
        "console": ["clear": .consoleClear, "capture": .consoleCapture, "list": .consoleList],
        "trace": ["stop": .traceStop, "start": .traceStart],
        "cookies": ["delete": .cookieDelete, "clear": .cookieClear, "list": .cookieList],
        "storage": ["get": .storageGet, "set": .storageSet, "delete": .storageDelete,
                    "clear": .storageClear, "list": .storageList],
        "permissions": ["reset": .permissionsReset, "geolocation": .permissionsGeolocation,
                        "grant": .permissionsGrant],
        "clipboard": ["write": .clipboardWrite, "read": .clipboardRead],
        "emulate": ["ua": .emulateUserAgent, "reset": .emulateReset, "viewport": .emulateViewport],
        "route": ["list": .routeList, "remove": .routeRemove, "clear": .routeClear, "add": .routeAdd],
        "bookmarks": ["add": .bookmarksAdd, "remove": .bookmarksRemove, "list": .bookmarksList]
    ]

    private static let defaultOp: [String: String] = [
        "dialog": "status", "download": "start", "network": "list", "console": "list", "trace": "start",
        "cookies": "list", "storage": "list", "permissions": "grant", "clipboard": "read",
        "emulate": "viewport", "route": "add", "bookmarks": "list"
    ]

    private static func resolveMethod(action: String, input: [String: Any]) throws -> RPCMethod {
        if action == "wait" { return (input["download"] as? Bool) == true ? .downloadWait : .pageWait }
        if let direct = directMethods[action] { return direct }
        if let table = opMethods[action] {
            let op = (input["op"] as? String) ?? defaultOp[action] ?? ""
            if let method = table[op] { return method }
        }
        throw InputError("action", "Unsupported v4 browser action '\(action)'.", help: #"help {"tool":"browser"}"#)
    }
}
