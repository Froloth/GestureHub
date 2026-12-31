// Remote Web Inspector client for WKWebView pages in iOS Simulator and USB-connected device apps, without Safari.
//
// - Simulator: connects to the `com.apple.webinspectord_sim.socket` Unix socket that launchd_sim owns.
// - Device: usbmuxd (`/var/run/usbmuxd`) → lockdown (port 62078, TLS with the pair record) → `com.apple.webinspector`.
// - Wire: each WIR message is a 4-byte big-endian length followed by a binary plist `{__selector, __argument}`.
// - Every URL, header, cookie, console and body text this file returns passes through `WebInspectorRedactor`.
import Foundation
import Darwin
import GestureCore
import Security

public struct WebInspectorError: LocalizedError, Sendable, CustomStringConvertible {
    public var message: String
    /// A change went out to the page and its answer did not come. It must not be repeated blindly.
    public internal(set) var isUnconfirmed = false
    /// A change had gone out to the page before this error came, so the call is not `cancelled`.
    public internal(set) var followsChange = false
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
    public var description: String { message }
}

// MARK: - Redaction and WIR framing (pure functions)

public enum WebInspectorRedactor {
    /// Header names hidden in full (lowercased).
    public static let sensitiveHeaderNames: Set<String> = ["authorization", "proxy-authorization", "set-cookie", "cookie"]
    /// A header whose lowercased name contains any of these is hidden in full.
    public static let sensitiveHeaderFragments = ["token", "secret", "auth", "ticket", "session", "credential",
                                                  "api-key", "apikey", "password", "passwd", "jwt", "bearer"]
    /// Query/fragment/form parameters whose values are hidden.
    public static let sensitiveQueryParameters = ["token", "access_token", "refresh_token", "id_token", "code", "ticket",
                                                  "secret", "client_secret", "api_key", "apikey", "key", "password", "passwd", "jwt"]
    /// Headers whose values are URLs: they keep their shape but lose sensitive parameters.
    public static let urlHeaderNames: Set<String> = ["location", "referer", "content-location"]
    public static let hidden = "<hidden>"

    public static func isSensitiveHeader(_ name: String) -> Bool {
        let n = name.lowercased()
        return sensitiveHeaderNames.contains(n) || sensitiveHeaderFragments.contains { n.contains($0) }
    }

    /// `Cookie` → cookie names only; `Location`/`Referer` → redacted URL; sensitive names → length only.
    public static func redactHeader(name: String, value: Any) -> String {
        let v = "\(value)", n = name.lowercased()
        if n == "cookie" { return redactCookieHeader(v) }
        if urlHeaderNames.contains(n) { return redactURL(v) }
        if isSensitiveHeader(n) { return "<\(v.count) characters hidden>" }
        return redactText(v)
    }

    public static func redactHeaders(_ headers: [String: Any]) -> [String: String] {
        Dictionary(uniqueKeysWithValues: headers.map { ($0.key, redactHeader(name: $0.key, value: $0.value)) })
    }

    /// `a=1; b=2` → `<cookies: a, b>`.
    public static func redactCookieHeader(_ value: String) -> String {
        let names = value.split(separator: ";").compactMap { pair -> String? in
            let name = pair.split(separator: "=", maxSplits: 1).first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
            return name.isEmpty ? nil : name
        }
        return "<cookies: \(names.joined(separator: ", "))>"
    }

    private static let paramPattern: NSRegularExpression = {
        let names = sensitiveQueryParameters.map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|")
        return try! NSRegularExpression(pattern: "(?i)((?:^|[?&#;\\s])(?:\(names))=)[^&#;\\s\"'<>]+", options: [.anchorsMatchLines])
    }()
    private static let userInfoPattern = try! NSRegularExpression(pattern: "(://[^/?#@\\s:]+:)[^/?#@\\s]+@")
    private static let authHeaderPattern = try! NSRegularExpression(pattern: "(?i)\\b(Bearer|Basic)\\s+[A-Za-z0-9\\-._~+/]+=*")
    private static let jsonSecretPattern = try! NSRegularExpression(
        pattern: "(?i)(\"[^\"]*(?:token|secret|password|passwd|auth|ticket|session|credential|api_key|apikey)[^\"]*\"\\s*:\\s*)\"(?:[^\"\\\\]|\\\\.)*\"")

    private static func replace(_ re: NSRegularExpression, in text: String, with template: String) -> String {
        re.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template)
    }

    /// Hides sensitive query/fragment parameter values and URL passwords.
    public static func redactURL(_ url: String) -> String {
        replace(userInfoPattern, in: replace(paramPattern, in: url, with: "$1\(hidden)"), with: "$1\(hidden)@")
    }

    /// Free text (console messages, header values): hides sensitive `name=value` pairs, Bearer/Basic credentials and URL passwords.
    public static func redactText(_ text: String) -> String {
        replace(authHeaderPattern, in: redactURL(text), with: "$1 \(hidden)")
    }

    /// Response bodies: also hides JSON string values whose key looks secret.
    public static func redactBody(_ body: String) -> String {
        replace(jsonSecretPattern, in: redactText(body), with: "$1\"\(hidden)\"")
    }

    // WIR framing

    public static let maxFrameLength = 1 << 28

    /// 4-byte big-endian length + payload.
    public static func frame(_ payload: Data) -> Data {
        withUnsafeBytes(of: UInt32(payload.count).bigEndian) { Data($0) } + payload
    }

    /// `{__selector, __argument}` as a binary plist, framed.
    public static func encodeWIRMessage(selector: String, argument: [String: Any]) throws -> Data {
        frame(try PropertyListSerialization.data(fromPropertyList: ["__selector": selector, "__argument": argument],
                                                 format: .binary, options: 0))
    }

    /// Decodes one unframed WIR plist payload.
    public static func decodeWIRPayload(_ payload: Data) throws -> (selector: String, argument: [String: Any]) {
        guard let dict = try PropertyListSerialization.propertyList(from: payload, format: nil) as? [String: Any],
              let selector = dict["__selector"] as? String else { throw WebInspectorError("A WIR message has no __selector.") }
        return (selector, dict["__argument"] as? [String: Any] ?? [:])
    }

    /// Decodes the first framed message in `buffer`. Returns nil when the buffer does not yet hold a whole frame.
    public static func decodeWIRFrame(_ buffer: Data) throws -> (selector: String, argument: [String: Any], consumed: Int)? {
        guard buffer.count >= 4 else { return nil }
        let start = buffer.startIndex
        let length = buffer[start..<start + 4].reduce(0) { $0 << 8 | Int($1) }
        guard length < maxFrameLength else { throw WebInspectorError("A frame is too long: \(length) bytes.") }
        guard buffer.count >= 4 + length else { return nil }
        let m = try decodeWIRPayload(Data(buffer[start + 4..<start + 4 + length]))
        return (m.selector, m.argument, 4 + length)
    }
}

// MARK: - Public model

public enum WebInspectorConnectionKind: String, Sendable, Codable { case simulator, device }

public struct WebInspectorTarget: Sendable, Hashable, Codable {
    public var connectionID: String
    public var connectionKind: WebInspectorConnectionKind
    public var deviceName: String
    public var osVersion: String
    public var appID: String
    public var appName: String
    public var bundleID: String
    /// false: the app is in the background and its page can stop answering.
    public var appActive: Bool
    public var pageID: Int
    public var title: String
    /// Redacted page URL.
    public var url: String
    public var type: String
    /// Another inspector (for example Safari) is attached.
    public var inspectorAttached: Bool
    /// Stable reference: `<connection>/<app>/<page>`.
    public var ref: String { "\(connectionID)/\(appID)/\(pageID)" }

    public init(connectionID: String, connectionKind: WebInspectorConnectionKind, deviceName: String, osVersion: String,
                appID: String, appName: String, bundleID: String, appActive: Bool, pageID: Int, title: String, url: String,
                type: String, inspectorAttached: Bool) {
        self.connectionID = connectionID
        self.connectionKind = connectionKind
        self.deviceName = deviceName
        self.osVersion = osVersion
        self.appID = appID
        self.appName = appName
        self.bundleID = bundleID
        self.appActive = appActive
        self.pageID = pageID
        self.title = title
        self.url = url
        self.type = type
        self.inspectorAttached = inspectorAttached
    }

    private enum CodingKeys: String, CodingKey {
        case connectionID, connectionKind, deviceName, osVersion, appID, appName, bundleID, appActive, pageID, title, url, type,
             inspectorAttached, ref
    }

    /// Decodes the stored fields; `ref` is derived, so a `ref` in the input is ignored.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(connectionID: try c.decode(String.self, forKey: .connectionID),
                  connectionKind: try c.decode(WebInspectorConnectionKind.self, forKey: .connectionKind),
                  deviceName: try c.decode(String.self, forKey: .deviceName), osVersion: try c.decode(String.self, forKey: .osVersion),
                  appID: try c.decode(String.self, forKey: .appID), appName: try c.decode(String.self, forKey: .appName),
                  bundleID: try c.decode(String.self, forKey: .bundleID), appActive: try c.decode(Bool.self, forKey: .appActive),
                  pageID: try c.decode(Int.self, forKey: .pageID), title: try c.decode(String.self, forKey: .title),
                  url: try c.decode(String.self, forKey: .url), type: try c.decode(String.self, forKey: .type),
                  inspectorAttached: try c.decode(Bool.self, forKey: .inspectorAttached))
    }

    /// Encodes every stored field plus the computed `ref`, so JSON and MCP `structuredContent` always carry it.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(connectionID, forKey: .connectionID)
        try c.encode(connectionKind, forKey: .connectionKind)
        try c.encode(deviceName, forKey: .deviceName)
        try c.encode(osVersion, forKey: .osVersion)
        try c.encode(appID, forKey: .appID)
        try c.encode(appName, forKey: .appName)
        try c.encode(bundleID, forKey: .bundleID)
        try c.encode(appActive, forKey: .appActive)
        try c.encode(pageID, forKey: .pageID)
        try c.encode(title, forKey: .title)
        try c.encode(url, forKey: .url)
        try c.encode(type, forKey: .type)
        try c.encode(inspectorAttached, forKey: .inspectorAttached)
        try c.encode(ref, forKey: .ref)
    }
}

public struct WebInspectorDevice: Sendable, Hashable, Codable {
    public var id: String
    public var kind: WebInspectorConnectionKind
    public var name: String
    public var osVersion: String
    public var error: String?

    public init(id: String, kind: WebInspectorConnectionKind, name: String, osVersion: String, error: String? = nil) {
        self.id = id
        self.kind = kind
        self.name = name
        self.osVersion = osVersion
        self.error = error
    }
}

public struct WebInspectorListing: Sendable, Codable {
    public var devices: [WebInspectorDevice]
    public var targets: [WebInspectorTarget]

    public init(devices: [WebInspectorDevice], targets: [WebInspectorTarget]) {
        self.devices = devices
        self.targets = targets
    }
}

/// Which page to act on. Every non-nil field must match; the result must be exactly one page.
public struct WebInspectorQuery: Sendable, Hashable {
    /// Substring of the simulator UDID / device serial or its name.
    public var device: String?
    /// Substring of the app name, bundle ID or WIR app ID.
    public var app: String?
    /// An exact `ref`, or a substring of the page title or (redacted) URL.
    public var page: String?
    public init(device: String? = nil, app: String? = nil, page: String? = nil) {
        self.device = device
        self.app = app
        self.page = page
    }
}

public struct WebInspectorCaptureOptions: Sendable, Hashable {
    /// How long to collect events (0.5...60 seconds).
    public var seconds: Double
    /// Reload the page after enabling the domain.
    public var reload: Bool
    /// Navigate here after enabling the domain (wins over reload).
    public var url: String?
    /// Turn off the resource cache while collecting.
    public var disableCache: Bool
    public init(seconds: Double = 5, reload: Bool = false, url: String? = nil, disableCache: Bool = false) {
        self.seconds = seconds
        self.reload = reload
        self.url = url
        self.disableCache = disableCache
    }
}

public struct WebInspectorScreenshot: Sendable {
    public var imageData: Data
    public var mimeType: String
    /// Viewport size in CSS pixels.
    public var width: Int
    public var height: Int
}

public enum WebInspectorAction: Sendable, Hashable {
    case listTargets
    case evaluateJS(code: String, awaitPromise: Bool)
    case navigate(url: String)
    case reload
    case captureScreenshot
    case readConsole(WebInspectorCaptureOptions)
    case readNetwork(WebInspectorCaptureOptions, headers: Bool, bodies: Bool)
    case readCookies(name: String?, includeValues: Bool)

    public var name: String {
        switch self {
        case .listTargets: return "listTargets"
        case .evaluateJS: return "evaluateJS"
        case .navigate: return "navigate"
        case .reload: return "reload"
        case .captureScreenshot: return "captureScreenshot"
        case .readConsole: return "readConsole"
        case .readNetwork: return "readNetwork"
        case .readCookies: return "readCookies"
        }
    }
}

public enum WebInspectorResult: Sendable {
    case listing(WebInspectorListing)
    case text(String)
    case lines([String])
    case screenshot(WebInspectorScreenshot)
}

/// Called with the one resolved page before any page action runs. Throwing refuses the action.
public typealias WebInspectorAuthorizer = (WebInspectorTarget) throws -> Void

/// What the MCP server needs from a Web Inspector. `WebInspectorClient` is the live one; tests inject a fake.
public protocol WebInspectorBackend: AnyObject {
    /// Runs `action` on the single page `query` selects. For every action except `.listTargets` the backend must call
    /// `authorize` with that page after it is resolved and before the page is opened.
    func perform(_ action: WebInspectorAction, on query: WebInspectorQuery, authorize: WebInspectorAuthorizer?) throws -> WebInspectorResult
}

// MARK: - Client

public final class WebInspectorClient: WebInspectorBackend, @unchecked Sendable {
    /// Seconds to wait for one inspector command.
    public var commandTimeout: TimeInterval
    /// Seconds to wait for device app listings.
    public var discoveryTimeout: TimeInterval
    /// Also look at USB devices through usbmuxd.
    public var includeUSBDevices: Bool

    public init(commandTimeout: TimeInterval = 15, discoveryTimeout: TimeInterval = 3, includeUSBDevices: Bool = true) {
        self.commandTimeout = commandTimeout
        self.discoveryTimeout = discoveryTimeout
        self.includeUSBDevices = includeUSBDevices
    }

    public func perform(_ action: WebInspectorAction, on query: WebInspectorQuery = WebInspectorQuery()) throws -> WebInspectorResult {
        try perform(action, on: query, authorize: nil)
    }

    public func perform(_ action: WebInspectorAction, on query: WebInspectorQuery,
                        authorize: WebInspectorAuthorizer?) throws -> WebInspectorResult {
        let a = authorize
        switch action {
        case .listTargets:
            let listing = listTargets(device: query.device)
            if cancelled() { throw CancellationError() }
            return .listing(listing)
        case .evaluateJS(let code, let awaitPromise): return .text(try evaluateJS(code, awaitPromise: awaitPromise, on: query, authorize: a))
        case .navigate(let url): return .text(try navigate(to: url, on: query, authorize: a))
        case .reload: return .text(try reload(on: query, authorize: a))
        case .captureScreenshot: return .screenshot(try captureScreenshot(on: query, authorize: a))
        case .readConsole(let o): return .lines(try readConsole(on: query, options: o, authorize: a))
        case .readNetwork(let o, let h, let b): return .lines(try readNetwork(on: query, options: o, headers: h, bodies: b, authorize: a))
        case .readCookies(let name, let values): return .lines(try readCookies(on: query, name: name, includeValues: values, authorize: a))
        }
    }

    /// Pages that `query` selects among `targets`: device matches the connection ID or device name, app matches the app
    /// name, bundle ID or WIR app ID (substrings, case-insensitive); page is an exact `ref` or else a title/URL substring.
    public static func matching(_ targets: [WebInspectorTarget], query: WebInspectorQuery) -> [WebInspectorTarget] {
        var c = targets
        if let d = query.device?.lowercased() {
            c = c.filter { $0.connectionID.lowercased().contains(d) || $0.deviceName.lowercased().contains(d) }
        }
        if let a = query.app?.lowercased() {
            c = c.filter { t in [t.appName, t.bundleID, t.appID].contains { $0.lowercased().contains(a) } }
        }
        if let p = query.page {
            let exact = c.filter { $0.ref == p }
            c = exact.isEmpty ? c.filter { $0.title.localizedCaseInsensitiveContains(p) || $0.url.localizedCaseInsensitiveContains(p) } : exact
        }
        return c
    }

    /// The single page `query` selects. No match or more than one match is an error, never a guess.
    public static func resolve(_ targets: [WebInspectorTarget], query: WebInspectorQuery,
                               connectionErrors: [String] = []) throws -> WebInspectorTarget {
        let c = matching(targets, query: query)
        guard let pick = c.first else {
            throw WebInspectorError("No page matches. " + (connectionErrors.isEmpty ? "List the targets to see the pages."
                                                                                    : "Connection errors: " + connectionErrors.joined(separator: "; ")))
        }
        guard c.count == 1 else {
            throw WebInspectorError("\(c.count) pages match. Give one ref as the page:\n"
                + c.map { "  \($0.ref) \($0.type) \"\($0.title)\" \($0.url)" }.joined(separator: "\n"))
        }
        return pick
    }

    public func listTargets(device: String? = nil) -> WebInspectorListing {
        let conns = discoverConnections(device: device?.lowercased())
        defer { conns.forEach { $0.client?.close() } }
        return WebInspectorListing(
            devices: conns.map { WebInspectorDevice(id: $0.id, kind: $0.kind, name: $0.name, osVersion: $0.version, error: $0.error) },
            targets: conns.flatMap { c in c.apps.flatMap { a in (a.pages ?? []).map { Self.target(c, a, $0) } } })
    }

    /// Runs JavaScript in the page and returns the value as JSON text. The value itself is not redacted:
    /// the caller chose the expression.
    public func evaluateJS(_ code: String, awaitPromise: Bool = false, on query: WebInspectorQuery,
                           authorize: WebInspectorAuthorizer? = nil) throws -> String {
        guard !code.isEmpty else { throw WebInspectorError("evaluateJS needs code.") }
        return try withPage(query, authorize: authorize) { s, _ in
            var r = try s.evaluate(code, byValue: !awaitPromise, changes: true, timeout: commandTimeout)
            if awaitPromise, let res = r.dict("result"), res.str("className") == "Promise", let oid = res.str("objectId") {
                r = try s.command("Runtime.awaitPromise", ["promiseObjectId": oid, "returnByValue": true], changes: true,
                                  timeout: max(commandTimeout, 60))
            }
            let res = r.dict("result") ?? [:]
            if r.bool("wasThrown") == true { throw WebInspectorError("The JavaScript threw: \(res["description"] ?? res["value"] ?? "")") }
            if let v = res["value"] { return jsonText(v) }
            return res.str("type") == "undefined" ? "undefined" : "\(res["description"] ?? jsonText(res))"
        }
    }

    static func checkDispatch(_ reply: [String: Any]) throws {
        if reply.bool("wasThrown") == true {
            let result = reply.dict("result") ?? [:]
            throw WebInspectorError("The JavaScript threw: \(result["description"] ?? result["value"] ?? "")")
        }
    }

    func listingWait(_ kind: WebInspectorConnectionKind) -> TimeInterval {
        kind == .simulator ? max(discoveryTimeout, 12) : discoveryTimeout
    }

    /// Called on the caller's thread, before waiting for a paused simulator to list its pages.
    package var prepareSimulator: ((String) throws -> Void)?
    package var cancelled: () -> Bool = { false }
    /// Throws when the caller has lost its right to the USB device. Asked before the page opens and before each change of it.
    package var checkDevice: ((WebInspectorTarget, _ hasBegun: Bool) throws -> Void)?
    /// A command reserves the resolved simulator until the inspector session closes.
    package var access: ((WebInspectorTarget, () throws -> Void) throws -> Void)?

    public func navigate(to url: String, on query: WebInspectorQuery, authorize: WebInspectorAuthorizer? = nil) throws -> String {
        guard !url.isEmpty else { throw WebInspectorError("navigate needs url.") }
        return try withPage(query, authorize: authorize) { s, t in
            try Self.checkDispatch(s.evaluate("window.location.href = \(jsString(url))", changes: true, timeout: commandTimeout))
            return "Sent a navigation request from \(t.url) to \(WebInspectorRedactor.redactURL(url)). Loading not checked."
        }
    }

    public func reload(on query: WebInspectorQuery, authorize: WebInspectorAuthorizer? = nil) throws -> String {
        try withPage(query, authorize: authorize) { s, t in
            try Self.checkDispatch(s.command("Page.reload", changes: true, timeout: commandTimeout))
            return "Sent a reload request for \(t.url). Loading not checked."
        }
    }

    public func captureScreenshot(on query: WebInspectorQuery, authorize: WebInspectorAuthorizer? = nil) throws -> WebInspectorScreenshot {
        try withPage(query, authorize: authorize) { s, _ in
            let eval = try s.evaluate("[innerWidth, innerHeight]", timeout: commandTimeout)
            if eval.bool("wasThrown") == true { throw WebInspectorError("The page failed to report viewport size.") }
            let dims = eval.dict("result")?["value"] as? [Double] ?? [0, 0]
            guard dims.count == 2, dims[0].isFinite, dims[1].isFinite,
                  dims[0] > 0, dims[1] > 0, dims[0] <= 16_384, dims[1] <= 16_384 else {
                throw WebInspectorError("The page has no valid viewport size.")
            }
            let r = try s.command("Page.snapshotRect", ["x": 0, "y": 0, "width": dims[0], "height": dims[1], "coordinateSystem": "Viewport"],
                                  timeout: commandTimeout)
            guard let url = r.str("dataURL"), url.hasPrefix("data:"), let comma = url.firstIndex(of: ","),
                  let data = Data(base64Encoded: String(url[url.index(after: comma)...])), !data.isEmpty else {
                throw WebInspectorError("The page gave no picture.")
            }
            let mime = url.dropFirst(5).prefix { $0 != ";" && $0 != "," }
            return WebInspectorScreenshot(imageData: data, mimeType: mime.isEmpty ? "image/png" : String(mime),
                                          width: Int(dims[0]), height: Int(dims[1]))
        }
    }

    public func readConsole(on query: WebInspectorQuery, options: WebInspectorCaptureOptions = .init(),
                            authorize: WebInspectorAuthorizer? = nil) throws -> [String] {
        try withPage(query, authorize: authorize) { s, _ in
            try s.collect(domain: "Console", options, timeout: commandTimeout) { m, p in
                guard m == "Console.messageAdded", let msg = p.dict("message") else { return nil }
                let source = msg.str("url").map { " (\(WebInspectorRedactor.redactURL($0)):\(msg["line"] ?? 0))" } ?? ""
                return "\(msg["level"] ?? "log"): \(WebInspectorRedactor.redactText("\(msg["text"] ?? "")"))\(source)"
            }
        }
    }

    public func readNetwork(on query: WebInspectorQuery, options: WebInspectorCaptureOptions = .init(),
                            headers wantHeaders: Bool = false, bodies wantBodies: Bool = false,
                            authorize: WebInspectorAuthorizer? = nil) throws -> [String] {
        typealias R = WebInspectorRedactor
        return try withPage(query, authorize: authorize) { s, _ in
            let lock = NSLock()
            var urls: [String: String] = [:], bodyIDs: [String] = []
            func hdrs(_ mark: String, _ h: [String: Any]?) -> String {
                guard wantHeaders, let h else { return "" }
                return h.keys.sorted().map { "\n  \(mark) \($0): \(R.redactHeader(name: $0, value: h[$0]!))" }.joined()
            }
            func url(_ v: Any?) -> String { R.redactURL(v.map { "\($0)" } ?? "") }
            var lines = try s.collect(domain: "Network", options, timeout: commandTimeout) { method, p in
                let rid = p.str("requestId") ?? ""
                switch method {
                case "Network.requestWillBeSent":
                    let r = p.dict("request") ?? [:]
                    let redirect = p.dict("redirectResponse").map { rr in
                        let loc = rr.dict("headers")?.first { $0.key.lowercased() == "location" }?.value
                        return "↪ \(rr["status"] ?? "") \(url(rr["url"])) → \(url(loc))\(hdrs("<", rr.dict("headers")))\n"
                    } ?? ""
                    lock.withLock { urls[rid] = r.str("url") ?? "" }
                    return "\(redirect)→ \(r["method"] ?? "") \(url(r["url"])) [\(p["type"] ?? "")]\(hdrs(">", r.dict("headers")))"
                case "Network.responseReceived":
                    let r = p.dict("response") ?? [:]
                    if wantBodies, ["XHR", "Fetch"].contains(p.str("type") ?? "") { lock.withLock { bodyIDs.append(rid) } }
                    return "← \(r["status"] ?? "") \(url(r["url"])) [\(r["mimeType"] ?? ""),\(r["source"] ?? "?")]\(hdrs("<", r.dict("headers")))"
                case "Network.loadingFailed":
                    return "✗ \(p["errorText"] ?? "") \(url(lock.withLock { urls[rid] ?? rid }))"
                default: return nil
                }
            }
            let (ids, known) = lock.withLock { (bodyIDs, urls) }
            for id in ids {
                try s.checkCancelled()
                guard let r = try? s.command("Network.getResponseBody", ["requestId": id], timeout: 5), let body = r.str("body") else { continue }
                let shown = r.bool("base64Encoded") == true
                    ? "<base64, \(body.count) characters>"
                    : String(R.redactBody(body).prefix(500)).replacingOccurrences(of: "\n", with: " ")
                lines.append("body \(url(known[id] ?? id))\n  \(shown)")
            }
            return lines
        }
    }

    /// Cookie values are hidden (length only) unless `includeValues` is true.
    public func readCookies(on query: WebInspectorQuery, name filter: String? = nil, includeValues: Bool = false,
                            authorize: WebInspectorAuthorizer? = nil) throws -> [String] {
        let filter = filter?.lowercased()
        return try withPage(query, authorize: authorize) { s, _ in
            let fmt = DateFormatter()
            fmt.dateFormat = "yyyy-MM-dd HH:mm:ss"
            return (try s.command("Page.getCookies", timeout: commandTimeout).dicts("cookies") ?? [])
                .filter { c in filter.map { (c.str("name") ?? "").lowercased().contains($0) } ?? true }
                .sorted { "\($0["domain"] ?? "") \($0["name"] ?? "")" < "\($1["domain"] ?? "") \($1["name"] ?? "")" }
                .map { c -> String in
                    let flags = [c.bool("httpOnly") == true ? "HttpOnly" : nil, c.bool("secure") == true ? "Secure" : nil,
                                 c.str("sameSite").flatMap { $0 == "None" ? nil : "SameSite=\($0)" }].compactMap { $0 }
                    let exp = c.bool("session") == true ? "session"
                        : c.dbl("expires").map { fmt.string(from: Date(timeIntervalSince1970: $0 / 1000)) } ?? "?"
                    let val = c.str("value") ?? ""
                    return "\(c["name"] ?? "")  \(c["domain"] ?? "")\(c["path"] ?? "")  \(flags.isEmpty ? "-" : flags.joined(separator: ","))"
                        + "  expires=\(exp)  value=\(includeValues ? val : "<\(val.count) characters>")"
                }
        }
    }

    // MARK: Page selection

    private static func target(_ c: Connection, _ a: WebApp, _ p: WebPage) -> WebInspectorTarget {
        WebInspectorTarget(connectionID: c.id, connectionKind: c.kind, deviceName: c.name, osVersion: c.version,
                           appID: a.id, appName: a.name, bundleID: a.bundleID, appActive: a.isActive,
                           pageID: p.id, title: p.title, url: WebInspectorRedactor.redactURL(p.url),
                           type: p.type.replacingOccurrences(of: "WIRType", with: ""), inspectorAttached: p.inUse)
    }

    static func validateUSBPage(_ chosen: WebInspectorTarget, in current: [WebInspectorTarget]) throws {
        // Another inspector attaching or leaving does not change the selected page.
        guard current.contains(where: {
            $0.connectionID == chosen.connectionID && $0.appID == chosen.appID && $0.pageID == chosen.pageID
                && $0.title == chosen.title && $0.url == chosen.url
        }) else {
            throw WebInspectorError("The page changed while this call waited. Nothing was sent. List the pages again.")
        }
    }

    private func withPage<T>(_ query: WebInspectorQuery, authorize: WebInspectorAuthorizer?,
                             _ body: (RWIClient, WebInspectorTarget) throws -> T) throws -> T {
        let conns = discoverConnections(device: query.device?.lowercased())
        defer { conns.forEach { $0.client?.close() } }
        if cancelled() { throw CancellationError() }
        let found = conns.flatMap { cn in cn.apps.flatMap { a in (a.pages ?? []).map { (cn, Self.target(cn, a, $0)) } } }
        var errors = conns.compactMap { $0.error }
        if !includeUSBDevices { errors.append("USB devices were not searched because a lease, a token or --udid selects a simulator.") }
        let pick = try Self.resolve(found.map(\.1), query: query, connectionErrors: errors)
        guard let conn = found.first(where: { $0.1 == pick })?.0 else { throw WebInspectorError("No connection to \(pick.deviceName).") }
        // The gate sees the exact page that will be opened; a refusal stops before the page is touched.
        try authorize?(pick)
        guard let client = conn.client else { throw WebInspectorError("No connection to \(conn.name).") }
        func run() throws -> T {
            if cancelled() { throw CancellationError() }
            if pick.connectionKind == .device, authorize != nil {
                // Authorization may have waited for another USB writer. Use the
                // same connection's pushed listing, including any disconnect.
                let apps = client.waitForListings(timeout: 1, requireOpen: true)
                if cancelled() { throw CancellationError() }
                try Self.validateUSBPage(pick, in: apps.flatMap { app in
                    (app.pages ?? []).map { Self.target(conn, app, $0) }
                })
                client.checkAccess = { [checkDevice] in try checkDevice?(pick, $0) }
                try client.checkAccess(false)
            }
            client.openPage(appID: pick.appID, pageID: pick.pageID)
            defer { client.closePage(); Thread.sleep(forTimeInterval: 0.1) }
            if cancelled() { throw CancellationError() }
            do { return try body(client, pick) } catch var error as WebInspectorError {
                error.followsChange = client.hasChanged
                throw error
            }
        }
        guard let access else { return try run() }
        var result: T?
        try access(pick) { result = try run() }
        guard let result else { throw WebInspectorError("Page was not opened.") }
        return result
    }

    // MARK: Discovery

    struct Endpoint {
        let id, name: String, kind: WebInspectorConnectionKind, version: String
        let open: () throws -> (FDStream, String?, String?)
    }

    var simulatorServices = WebInspectorClient.findSimulators
    var usbServices: (() -> [Endpoint])?
    var simulatorInventory = WebInspectorClient.inventory

    private static func findSimulators() -> [Endpoint] {
        var simFound: [(udid: String, socket: String)] = [], pid = ""
        let lsof = String(decoding: (try? runTool("/usr/sbin/lsof", ["-aUc", "launchd_sim", "-F", "pn"])) ?? Data(), as: UTF8.self)
        let udidPattern = try! NSRegularExpression(pattern: "Devices/([0-9A-Fa-f-]{36})/")
        for line in lsof.split(separator: "\n") {
            if line.hasPrefix("p") { pid = String(line.dropFirst()); continue }
            guard line.hasPrefix("n"), line.hasSuffix("com.apple.webinspectord_sim.socket"), !pid.isEmpty,
                  let cmd = try? runTool("/bin/ps", ["-p", pid, "-o", "command="]) else { continue }
            let text = String(decoding: cmd, as: UTF8.self)
            guard let m = udidPattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let r = Range(m.range(at: 1), in: text) else { continue }
            let udid = text[r].uppercased()
            if !simFound.contains(where: { $0.udid == udid }) { simFound.append((udid, String(line.dropFirst()))) }
        }
        let names = simFound.isEmpty ? [:] : inventory()
        return simFound.map { f in
            Endpoint(id: f.udid, name: names[f.udid]?.0 ?? f.udid, kind: .simulator, version: names[f.udid]?.1 ?? "",
                     open: { (try FDStream.unix(f.socket), nil, nil) })
        }
    }

    private static func inventory() -> [String: (String, String)] {
        var names: [String: (String, String)] = [:]
        if let data = try? runTool("/usr/bin/xcrun", ["simctl", "list", "-j", "devices"]),
           let byRuntime = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["devices"] as? [String: [[String: Any]]] {
            for (rt, list) in byRuntime {
                let parts = (rt.split(separator: ".").last ?? "").split(separator: "-")
                let ver = parts.count > 1 ? parts.dropFirst().joined(separator: ".") : ""
                for d in list { if let u = d.str("udid"), let n = d.str("name") { names[u.uppercased()] = (n, ver) } }
            }
        }
        return names
    }

    private static func findUSBDevices(cancelled: @escaping () -> Bool) -> [Endpoint] {
        guard !cancelled() else { return [] }
        return ((try? Usbmux.devices()) ?? []).map { dev in
            Endpoint(id: dev.serial, name: dev.serial, kind: .device, version: "",
                     open: { try Usbmux.openWebInspector(dev, cancelled: cancelled) })
        }
    }

    /// lsof, simctl and usbmux discovery may still be blocked when a caller disconnects.
    /// They return endpoint descriptions only. No page or inspector socket is opened by this work.
    private func discover<Value>(_ load: @escaping () -> Value) -> Value? {
        guard !cancelled() else { return nil }
        let lookup = InspectorLookup(load)
        while lookup.done.wait(timeout: .now() + 0.1) == .timedOut {
            if cancelled() { return nil }
        }
        return cancelled() ? nil : lookup.value
    }

    private func discoverConnections(device: String?) -> [Connection] {
        guard var eps = discover(simulatorServices) else { return [] }
        if let device {
            eps = eps.filter { $0.id.lowercased().contains(device) || $0.name.lowercased().contains(device) }
        }
        if cancelled() { return [] }
        if let device, eps.isEmpty, let (id, info) = discover(simulatorInventory)?.first(where: {
            $0.key.lowercased() == device || $0.value.0.lowercased() == device
        }) {
            return [Connection(id: id, kind: .simulator, name: info.0, version: info.1,
                               error: "Simulator is off or its Web Inspector service is unavailable.")]
        }
        if cancelled() { return [] }
        // The USB service learns names only by opening a connection. A simulator match needs none.
        if includeUSBDevices && (device == nil || eps.isEmpty) {
            let services = usbServices ?? { [cancelled] in Self.findUSBDevices(cancelled: cancelled) }
            eps += discover(services) ?? []
        }
        var results = [Connection?](repeating: nil, count: eps.count)
        for (i, ep) in eps.enumerated() where ep.kind == .simulator && !cancelled() {
            do { try prepareSimulator?(ep.id) }
            catch {
                results[i] = Connection(id: ep.id, kind: ep.kind, name: ep.name, version: ep.version, error: error.localizedDescription)
            }
        }
        let skipped = Set(results.indices.filter { results[$0] != nil })
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: eps.count) { i in
            guard !self.cancelled(), !skipped.contains(i) else { return }
            let ep = eps[i]
            var c = Connection(id: ep.id, kind: ep.kind, name: ep.name, version: ep.version)
            do {
                let (stream, name, version) = try ep.open()
                if self.cancelled() { stream.close(); return }
                c.name = name ?? c.name
                c.version = version ?? c.version
                let client = RWIClient(stream: stream, cancelled: self.cancelled)
                c.client = client
                c.apps = client.waitForListings(timeout: self.listingWait(ep.kind))
            } catch { c.error = "\(error)" }
            lock.withLock { results[i] = c }
        }
        // USB devices are matched after connecting, when their names are known; close any unmatched clients so their reader threads exit.
        let all = results.compactMap { $0 }
        guard let device else { return all }
        var matched: [Connection] = []
        for c in all {
            if c.id.lowercased().contains(device) || c.name.lowercased().contains(device) {
                matched.append(c)
            } else {
                c.client?.close()
            }
        }
        return matched
    }
}

// MARK: - Internals

/// The single reader accesses value only after the worker signals completion.
private final class InspectorLookup<Value>: @unchecked Sendable {
    let done = DispatchSemaphore(value: 0)
    private(set) var value: Value?
    private let load: () -> Value

    init(_ load: @escaping () -> Value) {
        self.load = load
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            value = self.load()
            done.signal()
        }
    }
}

private struct Connection {
    let id: String, kind: WebInspectorConnectionKind
    var name, version: String
    var client: RWIClient?
    var apps: [WebApp] = []
    var error: String?
}

private extension Dictionary where Key == String {
    func str(_ k: String) -> String? { self[k] as? String }
    func int(_ k: String) -> Int? { (self[k] as? NSNumber)?.intValue ?? self[k] as? Int }
    func dbl(_ k: String) -> Double? { (self[k] as? NSNumber)?.doubleValue }
    func bool(_ k: String) -> Bool? { self[k] as? Bool }
    func dict(_ k: String) -> [String: Any]? { self[k] as? [String: Any] }
    func dicts(_ k: String) -> [[String: Any]]? { self[k] as? [[String: Any]] }
}

private var errnoText: String { String(cString: strerror(errno)) }
private func dlog(_ s: @autoclosure () -> String) {
    if ProcessInfo.processInfo.environment["GESTUREHUB_WEBINSPECTOR_DEBUG"] != nil { fputs("[webinspector] \(s())\n", stderr) }
}
private func pollFD(_ fd: Int32, _ ev: Int32, _ ms: Int32 = 500) { var p = pollfd(fd: fd, events: Int16(ev), revents: 0); poll(&p, 1, ms) }
private func plistData(_ obj: Any, _ fmt: PropertyListSerialization.PropertyListFormat = .xml) throws -> Data {
    try PropertyListSerialization.data(fromPropertyList: obj, format: fmt, options: 0)
}
private func plistDict(_ data: Data) throws -> [String: Any] {
    try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] ?? [:]
}
private func jsString(_ s: String) -> String {
    String(decoding: (try? JSONSerialization.data(withJSONObject: s, options: [.fragmentsAllowed])) ?? Data("\"\"".utf8), as: UTF8.self)
}
private func jsonText(_ v: Any) -> String {
    guard let d = try? JSONSerialization.data(withJSONObject: v, options: [.fragmentsAllowed, .sortedKeys, .withoutEscapingSlashes]) else { return "\(v)" }
    return String(decoding: d, as: UTF8.self)
}
private func runTool(_ path: String, _ args: [String], input: Data? = nil) throws -> Data {
    let p = Process(), out = Pipe(), inp = Pipe()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    p.standardOutput = out
    p.standardError = FileHandle.nullDevice
    p.standardInput = inp
    try p.runTool()
    if let input { try? inp.fileHandleForWriting.write(contentsOf: input) }
    try? inp.fileHandleForWriting.close()
    let data = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    guard p.terminationStatus == 0 else { throw WebInspectorError("\(path) exited with \(p.terminationStatus).") }
    return data
}

// MARK: Socket stream (+ optional TLS)

final class FDStream {
    let fd: Int32
    private var tls: SSLContext?
    // Set during connection setup, before the stream is shared with the page reader.
    private var timeoutSeconds = 0
    private var closed = false
    private var fdClosed = false
    private var activeIO = 0
    private let fdLock = NSLock(), tlsLock = NSLock()

    init(fd: Int32) {
        self.fd = fd
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
    }
    deinit { close() }

    static func unix(_ path: String) throws -> FDStream {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw WebInspectorError("No socket: \(errnoText)") }
        let stream = FDStream(fd: fd)
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let capacity = MemoryLayout.size(ofValue: addr.sun_path)
        let bytes = Array(path.utf8CString)
        guard bytes.count <= capacity else { throw WebInspectorError("The socket path is too long.") }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            bytes.withUnsafeBytes { raw.copyMemory(from: $0) }
        }
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard rc == 0 else { throw WebInspectorError("No connection to \(path): \(errnoText)") }
        return stream
    }

    private func beginIO() throws {
        try fdLock.withLock {
            guard !closed else { throw WebInspectorError("The connection closed.") }
            activeIO += 1
        }
    }

    private func endIO() {
        let shouldCloseFD: Bool = fdLock.withLock {
            activeIO -= 1
            guard closed && activeIO == 0 && !fdClosed else { return false }
            fdClosed = true
            return true
        }
        if shouldCloseFD {
            tlsLock.withLock {
                if let ctx = tls { _ = SSLClose(ctx); tls = nil }
            }
            Darwin.close(fd)
        }
    }

    func close() {
        let (shouldShutdown, shouldCloseFD): (Bool, Bool) = fdLock.withLock {
            let firstClose = !closed
            closed = true
            if activeIO == 0 && !fdClosed {
                fdClosed = true
                return (firstClose, true)
            }
            return (firstClose, false)
        }
        if shouldShutdown {
            shutdown(fd, SHUT_RDWR)
        }
        if shouldCloseFD {
            tlsLock.withLock {
                if let ctx = tls { _ = SSLClose(ctx); tls = nil }
            }
            Darwin.close(fd)
        }
    }

    func setTimeout(seconds: Int) throws {
        var tv = timeval(tv_sec: seconds, tv_usec: 0)
        for opt in [SO_RCVTIMEO, SO_SNDTIMEO] where setsockopt(fd, SOL_SOCKET, opt, &tv, socklen_t(MemoryLayout.size(ofValue: tv))) != 0 {
            throw WebInspectorError("Cannot set the USB socket timeout.")
        }
        timeoutSeconds = seconds
    }

    // Nonblocking TLS does not observe SO_RCVTIMEO. Bound the whole transfer, including retries.
    func waitForTLS(_ event: Int32, since start: DispatchTime) throws {
        guard timeoutSeconds > 0 else { pollFD(fd, event); return }
        let deadline = start + .seconds(timeoutSeconds)
        let now = DispatchTime.now()
        guard now < deadline else { throw WebInspectorError("The USB TLS transfer timed out.") }
        let remaining = (deadline.uptimeNanoseconds - now.uptimeNanoseconds) / 1_000_000
        pollFD(fd, event, Int32(min(500, max(1, remaining))))
        if DispatchTime.now() >= deadline { throw WebInspectorError("The USB TLS transfer timed out.") }
    }

    private func transfer(_ base: UnsafeMutableRawPointer, _ total: Int, write: Bool) throws {
        try beginIO()
        defer { endIO() }
        let start = DispatchTime.now()
        var off = 0
        while off < total {
            if fdLock.withLock({ closed }) { throw WebInspectorError("The connection closed.") }
            if let ctx = tlsLock.withLock({ tls }) {
                if timeoutSeconds > 0, DispatchTime.now() >= start + .seconds(timeoutSeconds) {
                    throw WebInspectorError("The USB TLS transfer timed out.")
                }
                var k = 0
                let st = tlsLock.withLock { write ? SSLWrite(ctx, base + off, total - off, &k) : SSLRead(ctx, base + off, total - off, &k) }
                off += k
                if !write && k > 0 { continue }
                if st == errSSLWouldBlock { try waitForTLS(write ? POLLOUT : POLLIN, since: start) }
                else if !write && (st == errSSLClosedGraceful || st == errSSLClosedAbort) { throw WebInspectorError("The connection closed.") }
                else if st != noErr { throw WebInspectorError("\(write ? "SSLWrite" : "SSLRead") failed (OSStatus \(st)).") }
            } else {
                let r = write ? Darwin.write(fd, base + off, total - off) : Darwin.read(fd, base + off, total - off)
                if r > 0 { off += r }
                else if r == 0 { throw WebInspectorError("The connection closed.") }
                else if r < 0 && errno != EINTR { throw WebInspectorError(errnoText) }
            }
        }
    }

    func readExactly(_ n: Int) throws -> Data {
        guard n > 0 else { return Data() }
        let chunkLimit = 65_536
        if n <= chunkLimit {
            var out = Data(count: n)
            try out.withUnsafeMutableBytes { try transfer($0.baseAddress!, n, write: false) }
            return out
        }
        var out = Data()
        out.reserveCapacity(min(n, 1_048_576))
        var scratch = [UInt8](repeating: 0, count: chunkLimit)
        var remaining = n
        while remaining > 0 {
            let step = min(remaining, chunkLimit)
            try scratch.withUnsafeMutableBytes { try transfer($0.baseAddress!, step, write: false) }
            out.append(scratch, count: step)
            remaining -= step
        }
        return out
    }

    func write(_ data: Data) throws {
        if !data.isEmpty { try data.withUnsafeBytes { try transfer(UnsafeMutableRawPointer(mutating: $0.baseAddress!), $0.count, write: true) } }
    }

    func readFrame() throws -> Data {
        let n = try readExactly(4).reduce(0) { $0 << 8 | Int($1) }
        guard n < WebInspectorRedactor.maxFrameLength else { throw WebInspectorError("A frame is too long: \(n) bytes.") }
        return try readExactly(n)
    }

    func writeFrame(_ payload: Data) throws { try write(WebInspectorRedactor.frame(payload)) }

    func startTLS(identity: SecIdentity, timeout: TimeInterval = 10) throws {
        try beginIO()
        defer { endIO() }
        guard let c = SSLCreateContext(nil, .clientSide, .streamType) else { throw WebInspectorError("No TLS context.") }
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        let readCb: SSLReadFunc = { conn, data, len in
            let stream = Unmanaged<FDStream>.fromOpaque(conn).takeUnretainedValue()
            let want = len.pointee
            while true {
                if stream.fdLock.withLock({ stream.closed }) { len.pointee = 0; return errSSLClosedAbort }
                let r = Darwin.read(stream.fd, data, want)
                if r > 0 { len.pointee = r; return r < want ? errSSLWouldBlock : noErr }
                if r < 0 && errno == EINTR { continue }
                len.pointee = 0
                return r == 0 ? errSSLClosedGraceful : (errno == EAGAIN ? errSSLWouldBlock : errSSLClosedAbort)
            }
        }
        let writeCb: SSLWriteFunc = { conn, data, len in
            let stream = Unmanaged<FDStream>.fromOpaque(conn).takeUnretainedValue()
            let want = len.pointee
            var off = 0
            let deadline = Date().addingTimeInterval(stream.timeoutSeconds > 0 ? Double(stream.timeoutSeconds) : 10)
            while off < want {
                if stream.fdLock.withLock({ stream.closed }) || Date() >= deadline { len.pointee = off; return errSSLClosedAbort }
                let r = Darwin.write(stream.fd, data + off, want - off)
                if r > 0 { off += r }
                else if r < 0 && errno == EINTR { continue }
                else if r < 0 && errno == EAGAIN { pollFD(stream.fd, POLLOUT, 250) }
                else { len.pointee = off; return errSSLClosedAbort }
            }
            len.pointee = off
            return noErr
        }
        for (st, what) in [
            (SSLSetIOFuncs(c, readCb, writeCb), "SSLSetIOFuncs"),
            (SSLSetConnection(c, Unmanaged.passUnretained(self).toOpaque()), "SSLSetConnection"),
            (SSLSetCertificate(c, [identity] as CFArray), "SSLSetCertificate"),
            (SSLSetProtocolVersionMin(c, .tlsProtocol1), "SSLSetProtocolVersionMin"),
            // lockdown presents a self-signed device certificate; the pair record is the trust anchor.
            (SSLSetSessionOption(c, .breakOnServerAuth, true), "SSLSetSessionOption"),
        ] where st != noErr { throw WebInspectorError("\(what) failed (OSStatus \(st)).") }
        let deadline = Date().addingTimeInterval(max(1, timeout))
        var r: OSStatus
        repeat {
            if Date() >= deadline { throw WebInspectorError("The TLS handshake timed out.") }
            r = SSLHandshake(c)
            if r == errSSLWouldBlock { pollFD(fd, POLLIN, 250) }
        } while r == errSSLWouldBlock || r == errSSLPeerAuthCompleted
        guard r == noErr else { throw WebInspectorError("The TLS handshake failed (OSStatus \(r)).") }
        tlsLock.withLock { tls = c }
    }
}

// MARK: usbmuxd and lockdown

private struct MuxDevice: Hashable { let id: Int, serial: String, isUSB: Bool }

private enum Usbmux {
    static let clientName = "gesturehub"

    private static func request(_ msg: [String: Any]) throws -> (stream: FDStream, reply: [String: Any]) {
        let s = try FDStream.unix("/var/run/usbmuxd")
        do {
            try s.setTimeout(seconds: 5)
            let body = try plistData(msg.merging(["ClientVersionString": clientName, "ProgName": clientName]) { $1 })
            // usbmuxd header: length, version 1, message 8 (plist), tag 1 — little endian.
            try s.write([UInt32(16 + body.count), 1, 8, 1].map(\.littleEndian).withUnsafeBytes { Data($0) } + body)
            let len = Int(UInt32(littleEndian: try s.readExactly(16).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }))
            guard (16...16_777_216).contains(len) else { throw WebInspectorError("Invalid usbmuxd reply length.") }
            return (s, try plistDict(s.readExactly(len - 16)))
        } catch {
            s.close()
            throw error
        }
    }

    static func devices() throws -> [MuxDevice] {
        let (s, reply) = try request(["MessageType": "ListDevices"])
        defer { s.close() }
        var bySerial: [String: MuxDevice] = [:]
        for d in reply.dicts("DeviceList") ?? [] {
            guard let p = d.dict("Properties"), let id = p.int("DeviceID"), let serial = p.str("SerialNumber") else { continue }
            let dev = MuxDevice(id: id, serial: serial, isUSB: p.str("ConnectionType") == "USB")
            if bySerial[serial] == nil || dev.isUSB { bySerial[serial] = dev }
        }
        return bySerial.values.sorted { $0.serial < $1.serial }
    }

    private static func connect(_ dev: MuxDevice, port: UInt16, timeoutSeconds: Int = 5) throws -> FDStream {
        let (s, r) = try request(["MessageType": "Connect", "DeviceID": dev.id, "PortNumber": Int(port.byteSwapped)])
        guard r.int("Number") == 0 else {
            s.close()
            throw WebInspectorError("The device refused port \(port) (usbmuxd code \(r["Number"] ?? "?")).")
        }
        try s.setTimeout(seconds: timeoutSeconds)
        return s
    }

    static func openWebInspector(_ dev: MuxDevice, cancelled: () -> Bool) throws -> (FDStream, String, String) {
        func check() throws {
            if cancelled() { throw CancellationError() }
        }
        try check()
        let pairReply: [String: Any]
        do {
            let (ps, reply) = try request(["MessageType": "ReadPairRecord", "PairRecordID": dev.serial])
            defer { ps.close() }
            pairReply = reply
        }
        guard let data = pairReply["PairRecordData"] as? Data,
              let p = try? plistDict(data), let hostID = p.str("HostID"), let buid = p.str("SystemBUID"),
              let cert = p["HostCertificate"] as? Data, let key = p["HostPrivateKey"] as? Data else {
            throw WebInspectorError("The device is not paired with this Mac. Unlock it and choose Trust This Computer.")
        }
        // The pair record holds PEM key + certificate; Security imports them as an in-memory PKCS#12 identity.
        try check()
        let p12 = try runTool("/usr/bin/openssl", ["pkcs12", "-export", "-passout", "pass:x"], input: key + Data("\n".utf8) + cert)
        var items: CFArray?
        try check()
        let st = SecPKCS12Import(p12 as CFData, [kSecImportExportPassphrase as String: "x", kSecImportToMemoryOnly as String: true] as CFDictionary, &items)
        guard st == errSecSuccess, let first = (items as? [[String: Any]])?.first?[kSecImportItemIdentity as String] else {
            throw WebInspectorError("The pair certificate did not import as a SecIdentity (OSStatus \(st)).")
        }
        let identity = first as! SecIdentity
        try check()
        let s = try connect(dev, port: 62078, timeoutSeconds: 5)
        defer { s.close() }
        func rpc(_ req: [String: Any]) throws -> [String: Any] {
            try check()
            try s.writeFrame(plistData(req.merging(["Label": clientName]) { $1 }))
            let d = try plistDict(s.readFrame())
            if let e = d.str("Error") { throw WebInspectorError("lockdown \(req["Request"] ?? ""): \(e)") }
            return d
        }
        _ = try rpc(["Request": "QueryType"])
        if try rpc(["Request": "StartSession", "HostID": hostID, "SystemBUID": buid]).bool("EnableSessionSSL") == true {
            try check()
            try s.startTLS(identity: identity)
        }
        let values = try rpc(["Request": "GetValue"]).dict("Value") ?? [:]
        let svc = try rpc(["Request": "StartService", "Service": "com.apple.webinspector"])
        guard let rawPort = svc.int("Port"), let port = UInt16(exactly: rawPort), port > 0 else {
            throw WebInspectorError("No valid port for the webinspector service.")
        }
        try check()
        let conn = try connect(dev, port: port, timeoutSeconds: 5)
        do {
            if svc.bool("EnableServiceSSL") == true {
                try check()
                try conn.startTLS(identity: identity)
            }
            try check()
            try conn.setTimeout(seconds: 0)
            return (conn, values.str("DeviceName") ?? dev.serial, values.str("ProductVersion") ?? "")
        } catch {
            conn.close()
            throw error
        }
    }
}

// MARK: Remote Web Inspector protocol and page session

private struct WebPage { let id: Int; var title, url, type: String; var inUse: Bool }
private struct WebApp { let id: String; var name, bundleID: String; var isProxy, isActive: Bool; var pages: [WebPage]? }

private final class RWIClient {
    let connID = UUID().uuidString
    private let stream: FDStream, writeLock = NSLock(), cond = NSCondition()
    private var apps: [String: WebApp] = [:], partial: [String: Data] = [:], replies: [Int: (result: [String: Any], error: String?)] = [:]
    private var gotAppList = false, closed = false, lastActivity = Date(), enabledDomains: [String] = []
    private var pageApp: String?, pageID = 0, sender = "", targetID: String?, nextID = 0
    private var onEvent: ((String, [String: Any]) -> Void)?
    /// A command that changes the page or its loading went out on this connection.
    private var changed = false
    private static let outerBase = 1_000_000

    private let cancelled: () -> Bool
    /// Throws when the caller may not change this page any more.
    var checkAccess: (_ hasBegun: Bool) throws -> Void = { _ in }

    init(stream: FDStream, cancelled: @escaping () -> Bool) {
        self.cancelled = cancelled
        self.stream = stream
        Thread.detachNewThread { [self] in
            while autoreleasepool(invoking: { () -> Bool in
                guard let frame = try? stream.readFrame(), let m = try? WebInspectorRedactor.decodeWIRPayload(frame) else { return false }
                handle(m.selector, m.argument)
                return true
            }) {}
            cond.withLock { closed = true; cond.broadcast() }
        }
        send("_rpc_reportIdentifier:")
        send("_rpc_getConnectedApplications:")
    }

    func close() { stream.close() }

    private func send(_ sel: String, _ args: [String: Any] = [:]) {
        let payload = args.merging(["WIRConnectionIdentifierKey": connID]) { old, _ in old }
        if let frame = try? WebInspectorRedactor.encodeWIRMessage(selector: sel, argument: payload) {
            writeLock.withLock { try? stream.write(frame) }
        }
    }

    private func sendPage(_ sel: String, _ extra: [String: Any] = [:]) {
        let (app, page, snd) = cond.withLock { (pageApp ?? "", pageID, sender) }
        send(sel, ["WIRApplicationIdentifierKey": app, "WIRPageIdentifierKey": page, "WIRSenderKey": snd].merging(extra) { $1 })
    }

    private func requestListing(_ a: WebApp) { if !a.isProxy { send("_rpc_forwardGetListing:", ["WIRApplicationIdentifierKey": a.id]) } }

    private static func parseApp(_ d: [String: Any]) -> WebApp? {
        guard let id = d.str("WIRApplicationIdentifierKey") else { return nil }
        return WebApp(id: id, name: d.str("WIRApplicationNameKey") ?? id, bundleID: d.str("WIRApplicationBundleIdentifierKey") ?? "",
                      isProxy: d.bool("WIRIsApplicationProxyKey") ?? false, isActive: (d.int("WIRIsApplicationActiveKey") ?? 2) >= 2, pages: nil)
    }

    private func handle(_ sel: String, _ args: [String: Any]) {
        dlog("← \(sel)")
        let appID = args.str("WIRApplicationIdentifierKey")
        switch sel {
        case "_rpc_reportConnectedApplicationList:":
            let list = (args["WIRApplicationDictionaryKey"] as? [String: [String: Any]] ?? [:]).values.compactMap(Self.parseApp)
            cond.withLock { apps = Dictionary(list.map { ($0.id, $0) }) { $1 }; gotAppList = true }
            list.forEach(requestListing)
        case "_rpc_applicationConnected:", "_rpc_applicationUpdated:":
            guard var a = Self.parseApp(args) else { break }
            cond.withLock { a.pages = apps[a.id]?.pages; apps[a.id] = a }
            if sel == "_rpc_applicationConnected:" { requestListing(a) }
        case "_rpc_applicationDisconnected:":
            if let appID {
                cond.withLock { apps[appID] = nil }
                partial = partial.filter { !$0.key.hasPrefix("\(appID)\0") }
            }
        case "_rpc_applicationSentListing:":
            guard let appID else { break }
            let pages = (args["WIRListingKey"] as? [String: [String: Any]] ?? [:]).values.compactMap { d -> WebPage? in
                guard let pid = d.int("WIRPageIdentifierKey") else { return nil }
                return WebPage(id: pid, title: d.str("WIRTitleKey") ?? "", url: d.str("WIRURLKey") ?? "",
                               type: d.str("WIRTypeKey") ?? "", inUse: d["WIRConnectionIdentifierKey"] != nil)
            }.sorted { $0.id < $1.id }
            cond.withLock { apps[appID]?.pages = pages }
        case "_rpc_applicationSentData:":
            guard let appID else { break }
            let partialKey = "\(appID)\0\(args.str("WIRDestinationKey") ?? "")"
            var data = args["WIRMessageDataKey"] as? Data
            if let part = args["WIRPartialMessageKey"] as? Data {
                let current = partial[partialKey]?.count ?? 0
                if current + part.count <= WebInspectorRedactor.maxFrameLength {
                    partial[partialKey, default: Data()].append(part)
                } else {
                    partial.removeValue(forKey: partialKey)
                }
            } else if let fin = args["WIRFinalMessageKey"] as? Data {
                let head = partial.removeValue(forKey: partialKey) ?? Data()
                if head.count + fin.count <= WebInspectorRedactor.maxFrameLength { data = head + fin }
            }
            let (wantApp, wantSender) = cond.withLock { (pageApp, sender) }
            if let data, appID == wantApp, args.str("WIRDestinationKey").map({ $0 == wantSender }) ?? true,
               let text = String(data: data, encoding: .utf8) { receivePage(text) }
        default: break
        }
        cond.withLock { lastActivity = Date(); cond.broadcast() }
    }

    func waitForListings(timeout: TimeInterval, quiet: TimeInterval = 1.0, requireOpen: Bool = false) -> [WebApp] {
        let deadline = Date().addingTimeInterval(timeout)
        return cond.withLock {
            while !closed && !cancelled() {
                let until = gotAppList ? min(deadline, lastActivity.addingTimeInterval(quiet)) : deadline
                if Date() >= until { break }
                _ = cond.wait(until: min(until, Date().addingTimeInterval(0.1)))
            }
            if requireOpen && closed { return [] }
            return apps.values.sorted { $0.id < $1.id }
        }
    }

    func openPage(appID: String, pageID: Int) {
        cond.withLock { pageApp = appID; self.pageID = pageID; sender = UUID().uuidString; targetID = nil }
        sendPage("_rpc_forwardSocketSetup:", ["WIRAutomaticallyPause": false])
        let end = Date().addingTimeInterval(2)
        cond.withLock {
            while targetID == nil && !closed && !cancelled() && Date() < end {
                _ = cond.wait(until: min(end, Date().addingTimeInterval(0.1)))
            }
        }
    }

    func closePage() {
        sendPage("_rpc_forwardDidClose:")
        cond.withLock { pageApp = nil }
    }

    private func rawSend(_ obj: [String: Any]) {
        guard let d = try? JSONSerialization.data(withJSONObject: obj) else { return }
        dlog("→ \(String(decoding: d, as: UTF8.self).prefix(300))")
        sendPage("_rpc_forwardSocketData:", ["WIRSocketDataKey": d])
    }

    private func targetCmd(_ method: String, _ tid: String, id: Int, message: String? = nil) {
        rawSend(["id": id, "method": method, "params": message.map { ["targetId": tid, "message": $0] } ?? ["targetId": tid]])
    }

    var hasChanged: Bool { cond.withLock { changed } }

    /// `cancelled` promises that nothing was changed, so after a change a cancellation is `unconfirmed`.
    func checkCancelled() throws {
        guard cancelled() else { return }
        guard hasChanged else { throw CancellationError() }
        throw Self.unconfirmed("The call was cancelled after a change had gone out to the page.")
    }

    private static func unconfirmed(_ reason: String) -> WebInspectorError {
        var error = WebInspectorError(reason + " The page may have done it. Look at the page before you repeat the call.")
        error.isUnconfirmed = true
        return error
    }

    /// - Parameter changes: the command does more than read. Its answer counts even after a cancellation, and without one nobody
    ///   knows what the page did.
    @discardableResult
    func command(_ method: String, _ params: [String: Any] = [:], changes: Bool = false, timeout: TimeInterval) throws -> [String: Any] {
        let (id, tid): (Int, String?) = cond.withLock {
            nextID += 1
            if method.hasSuffix(".enable") { enabledDomains.append(String(method.dropLast(".enable".count))) }
            return (nextID, targetID)
        }
        let msg: [String: Any] = params.isEmpty ? ["id": id, "method": method] : ["id": id, "method": method, "params": params]
        try checkCancelled()
        if changes {
            do { try checkAccess(hasChanged) } catch {
                // A refusal promises that nothing went out, so after an earlier change of this call it is `unconfirmed`.
                guard hasChanged else { throw error }
                throw Self.unconfirmed("After a change had gone out to the page, the call was stopped: \(error.localizedDescription)")
            }
            cond.withLock { changed = true }
        }
        if let tid {
            targetCmd("Target.sendMessageToTarget", tid, id: id + Self.outerBase,
                      message: String(decoding: try JSONSerialization.data(withJSONObject: msg), as: UTF8.self))
        } else { rawSend(msg) }
        let deadline = Date().addingTimeInterval(timeout)
        let reply = cond.withLock {
            while replies[id] == nil, Date() < deadline, !closed, !cancelled() {
                _ = cond.wait(until: min(deadline, Date().addingTimeInterval(0.1)))
            }
            return replies.removeValue(forKey: id)
        }
        if reply == nil || !changes { try checkCancelled() }
        guard let reply else {
            let reason = "No answer to \(method) in \(Int(timeout)) seconds. The app can be in the background, "
                + "or the web view is not on the screen (about:blank, for example), so the page does not run."
            throw changes ? Self.unconfirmed(reason) : WebInspectorError(reason)
        }
        if let e = reply.error { throw WebInspectorError("\(method): \(e)") }
        return reply.result
    }

    func evaluate(_ expr: String, byValue: Bool = true, changes: Bool = false, timeout: TimeInterval) throws -> [String: Any] {
        try command("Runtime.evaluate", ["expression": expr, "returnByValue": byValue, "includeCommandLineAPI": true],
                    changes: changes, timeout: timeout)
    }

    func collect(domain: String, _ options: WebInspectorCaptureOptions, timeout: TimeInterval,
                 format: @escaping (String, [String: Any]) -> String?) throws -> [String] {
        let lock = NSLock()
        var lines: [String] = []
        cond.withLock { onEvent = { m, p in if let line = format(m, p) { lock.withLock { lines.append(line) } } } }
        defer { cond.withLock { onEvent = nil } }
        try command("\(domain).enable", timeout: timeout)
        if options.disableCache {
            if domain != "Network" { try command("Network.enable", timeout: timeout) }
            try command("Network.setResourceCachingDisabled", ["disabled": true], changes: true, timeout: timeout)
        }
        defer {
            if options.disableCache { _ = try? command("Network.setResourceCachingDisabled", ["disabled": false], timeout: 3) }
        }
        if let url = options.url {
            try WebInspectorClient.checkDispatch(evaluate("window.location.href = \(jsString(url))", changes: true, timeout: timeout))
        } else if options.reload {
            try WebInspectorClient.checkDispatch(command("Page.reload", changes: true, timeout: timeout))
        }
        let waitEnd = Date().addingTimeInterval(min(max(options.seconds, 0.5), 60))
        cond.withLock {
            while !closed && !cancelled() && Date() < waitEnd {
                _ = cond.wait(until: min(waitEnd, Date().addingTimeInterval(0.1)))
            }
        }
        try checkCancelled()
        return lock.withLock { lines }
    }

    private func receivePage(_ text: String) {
        dlog("← \(text.prefix(300))")
        guard let m = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] else { return }
        if let method = m.str("method") {
            let p = m.dict("params") ?? [:]
            switch method {
            case "Target.targetCreated":
                let info = p.dict("targetInfo") ?? [:]
                guard info.str("type") == "page", let id = info.str("targetId") else { break }
                let provisional = info.bool("isProvisional") == true
                if provisional {
                    // A provisional target (cross-origin navigation) needs the enabled domains again.
                    for (i, d) in cond.withLock({ enabledDomains }).enumerated() {
                        targetCmd("Target.sendMessageToTarget", id, id: 950_000 + i, message: "{\"id\":\(900_000 + i),\"method\":\"\(d).enable\"}")
                    }
                } else { cond.withLock { targetID = id; cond.broadcast() } }
                if info.bool("isPaused") == true { targetCmd("Target.resume", id, id: provisional ? 999_998 : 999_999) }
            case "Target.didCommitProvisionalTarget": cond.withLock { targetID = p.str("newTargetId") }
            case "Target.dispatchMessageFromTarget": if let inner = p.str("message") { receivePage(inner) }
            case "Target.targetDestroyed": break
            default: cond.withLock { onEvent }?(method, p)
            }
        } else if let id = m.int("id") {
            let isOuter = id >= Self.outerBase, err = m.dict("error")?.str("message")
            guard !isOuter || err != nil else { return }
            cond.withLock { replies[isOuter ? id - Self.outerBase : id] = (m.dict("result") ?? [:], err); cond.broadcast() }
        }
    }
}
