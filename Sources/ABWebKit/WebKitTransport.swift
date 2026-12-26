internal import ABCore
internal import AppKit
public import BrowserKit
public import Foundation
internal import HubCatalog
internal import Synchronization
internal import WebKit

/// The WebKit backend under BrowserKit's `CDPEngine`: the few CDP commands that engine sends, answered by a WKWebView.
/// Scripts run only in a `WKContentWorld` of BrowserHub, so the page's own scripts see nothing. Input goes to the view
/// as macOS mouse and key events and as text insertion, which the page receives as trusted events. Nothing is clicked
/// or dispatched by script for those actions. Menu selection uses scripted events. Each input checks control first.
public final class WebKitTransport: CDPTransport, BrowserWindowFeedback {
    public let session: String
    /// The generation the caller saw when it arrived, for writes; nil for reads.
    public let expectedGeneration: Int?
    private let host: WebKitHost
    private let worlds: WorldStore

    public init(host: WebKitHost, session: String, expectedGeneration: Int?, worlds: WorldStore) {
        self.host = host
        (self.session, self.expectedGeneration, self.worlds) = (session, expectedGeneration, worlds)
    }

    public var world: IsolatedWorld? {
        get { worlds.get(session) }
        set { worlds.set(newValue, for: session) }
    }
    public var appName: String { "WebKit" }
    public var pid: pid_t? { nil }

    public func cdp(_ method: String, _ params: [String: Any]) throws -> [String: Any] {
        let encoded = try Self.encode(params)
        let owner = host, name = session, expected = expectedGeneration
        let dispatch = ActionDispatch()
        let lifts = WebKitCommands.lifts(params["type"] as? String)
        let reply: Data
        do {
            reply = try MainHop.run(seconds: method.hasPrefix("Input.") ? 10 : 25, delivers: lifts) { finish in
                WebKitCommands.run(method, encoded, target: (owner, name), admission: (expected, dispatch), finish)
            }
        } catch {
            var failure = Self.browserError(error, sent: [])
            // A release that is late still goes out.
            failure.commandDispatched = lifts || dispatch.expire()
            failure.contextMissing = error.contextMissing
            throw failure
        }
        return (try? JSONSerialization.jsonObject(with: reply)) as? [String: Any] ?? [:]
    }

    public func requests() throws -> [[String: Any]] {
        throw BrowserError(
            .unsupported, "The WebKit backend has no network inspection: WKWebView does not report requests.",
            code: "unsupported")
    }

    public func hidden() throws -> String? {
        let owner = host, name = session
        return try bridge { () throws(ABError) -> String? in
            let current = try owner.session(name)
            guard !current.window.isVisible else { return nil }
            guard current.presentation == .offscreen else {
                return "The window of this WebKit session is not shown, so it takes no input. Ask the user to show it."
            }
            // No call shows this window: the presentation is fixed when the session opens.
            return "This WebKit session is offscreen, so it takes no input. Open a session with a new name and "
                + "presentation visible (browserctl: --presentation visible), or ask the user to take control in "
                + "GestureHub and do this step."
        }
    }

    public func settleInput() {
        let owner = host, name = session, expected = expectedGeneration
        let _: Void? = try? MainHop.run(seconds: 0.25) { finish in
            guard let page = try? owner.session(name), page.window.isVisible, let view = page.selectedView,
                expected == nil || expected == page.control.generation else {
                finish(.success(()))
                return
            }
            view.evaluateJavaScript("0", in: nil, in: .defaultClient) { _ in finish(.success(())) }
        }
    }

    public func takeDialogs() -> [String] {
        let owner = host, name = session
        return (try? bridge { () throws(ABError) in try owner.session(name).dialogs.drain() }) ?? []
    }

    public func tabs() throws -> String {
        let owner = host, name = session
        let rows = try bridge { () throws(ABError) in
            let current = try owner.session(name)
            return current.tabs.map { tab in
                let mark = tab.id == current.selected ? " *" : ""
                return "\(tab.id)\(mark) \(tab.view.title ?? "") — \(tab.view.url?.absoluteString ?? "about:blank")"
            }
        }
        return "Tabs (id, * = the tab BrowserHub works on):\n" + rows.joined(separator: "\n")
    }

    public func nav(_ action: String, _ argument: String) throws {
        let owner = host, name = session, expected = expectedGeneration
        let url: URL?
        if action == "open" || action == "navigate" {
            do {
                url = URL(string: try PageURL(parsing: argument).rawValue)
            } catch {
                throw Self.browserError(error, sent: [])
            }
        } else {
            url = nil
        }
        let dispatch = ActionDispatch()
        defer { world = nil }
        do {
            try MainHop.run(seconds: 15) { finish in
                do throws(ABError) {
                    let current = try owner.session(name)
                    try WebKitCommands.admitWrite(current, expectedGeneration: expected)
                    try WebKitCommands.navigate(
                        current, action, destination: (argument, url), dispatch: dispatch, finish: finish)
                } catch {
                    finish(.failure(error))
                }
            }
        } catch {
            let started = dispatch.expire()
            if error.details?["noHistory"] == .bool(true) { throw BrowserError.noHistory(action) }
            let failure = Self.browserError(error, sent: started ? [action] : [])
            if started && action == "open" {
                throw BrowserError(
                    failure.kind, "WebKit kept the tab. " + failure.message, sent: [action], code: failure.code)
            }
            throw failure
        }
    }

    public func quit() throws {
        let owner = host, name = session, expected = expectedGeneration
        var closed = false
        do {
            try MainHop.sync(begun: { closed = $0 }, { () throws(ABError) in
                // Asked in the step that closes: the session of a person, or of a later control, stays open.
                if expected != nil {
                    try WebKitCommands.admitWrite(
                        owner.session(name), expectedGeneration: expected, action: "quit")
                }
                try owner.close(name)
            })
        } catch {
            var failure = Self.browserError(error, sent: [])
            failure.commandDispatched = closed && [.timeout, .interrupted].contains(error.code)
            throw failure
        }
        world = nil
    }

    private func bridge<T: Sendable>(_ body: @escaping @MainActor @Sendable () throws(ABError) -> T) throws -> T {
        do {
            return try MainHop.sync { () throws(ABError) in try body() }
        } catch {
            throw Self.browserError(error, sent: [])
        }
    }

    private static func encode(_ params: [String: Any]) throws -> Data {
        guard JSONSerialization.isValidJSONObject(params),
            let data = try? JSONSerialization.data(withJSONObject: params)
        else { throw BrowserError(.invalidRequest, "The command parameters are not JSON.") }
        return data
    }

    /// The `browser` tool's error for a WebKit host error. A timeout after input went out has an unknown effect.
    static func browserError(_ error: ABError, sent: [String]) -> BrowserError {
        let kind: BrowserError.Kind =
            switch error.code {
            case .invalidArguments: .invalidRequest
            case .timeout: .timeout
            case .sessionNotFound, .targetNotFound: .missingTab
            case .policyBlocked, .humanRequired, .profileInUse, .staleRef, .interrupted: .refused
            case .engineError where error.message.contains("unsupported"): .unsupported
            default: .browser
            }
        var message = error.message + " [\(error.code.rawValue)]"
        if BrowserContext.current.list == .new, error.code == .humanRequired {
            message += "\n" + BackendControl.webKitHandback
        } else if let hint = error.hint {
            message += "\nhint: " + hint
        }
        let unknown = error.code == .timeout && !sent.isEmpty
        return BrowserError(kind, message, sent: sent, code: unknown ? "effect_unknown" : error.code.rawValue)
    }
}

/// BrowserHub's isolated world per WebKit session, kept between calls.
public final class WorldStore: Sendable {
    private let worlds = Mutex<[String: IsolatedWorld]>([:])
    public init() {}
    public func clear() { worlds.withLock { $0.removeAll() } }
    public func forget(_ session: String) { set(nil, for: session) }
    func get(_ session: String) -> IsolatedWorld? { worlds.withLock { $0[session] } }
    func set(_ world: IsolatedWorld?, for session: String) { worlds.withLock { $0[session] = world } }
}
