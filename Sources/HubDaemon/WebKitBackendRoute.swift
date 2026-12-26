internal import ABChromium
internal import ABCore
internal import ABDaemon
internal import ABProtocol
internal import ABWebKit
public import BrowserKit
internal import Darwin
internal import Foundation
internal import HubCatalog
internal import Synchronization

/// `backend: "webkit"`: a WKWebView session in the daemon. Calls hop to the main thread with a deadline.
public final class WebKitBackendRoute: HostedEngine, Sendable {
    private let worlds = WorldStore()

    private let home: String
    private let store = Mutex<WebKitHost?>(nil)
    var host: WebKitHost {
        store.withLock { value in
            if let value { return value }
            // The next session of this name numbers its worlds from the start again.
            let created = WebKitHost(home: home, idleAfter: sessionIdleAfter) { [worlds] in worlds.forget($0) }
            value = created
            return created
        }
    }

    let sessionIdleAfter: Duration

    public init(home: String, sessionIdleAfter: Duration = .seconds(1800)) {
        self.home = home
        self.sessionIdleAfter = sessionIdleAfter
    }

    func closeAll(seconds: Double = 5) {
        guard let current = store.withLock({ value in defer { value = nil }; return value }) else { return }
        if Thread.isMainThread {
            MainActor.assumeIsolated { current.closeAll() }
        } else {
            try? MainHop.sync(seconds: seconds, owed: true) { current.closeAll() }
        }
        worlds.clear()
    }

    public func resource(_ args: [String: Any]) -> String {
        "browser:backend/webkit/" + ((try? BackendArguments.session(args).rawValue) ?? SessionID.default.rawValue)
    }

    public func arrival(_ args: [String: Any]) -> String? {
        guard let name = try? BackendArguments.session(args).rawValue else { return nil }
        let generation = try? MainHop.sync { () in self.host.generation(of: name) }
        return generation.map(String.init)
    }

    public func engine(action: String, args: [String: Any]) throws -> any BrowserEngine {
        let name = try BackendArguments.session(args).rawValue
        let profile = try BackendArguments.profile(args), presentation = try BackendArguments.presentation(args)
        let write = BackendActions.writes.contains(action), isNew = BrowserContext.current.list == .new
        let arrival = (args["_arrival"] as? String).flatMap(Int.init)
        let generation: Int = try BackendArguments.value(of: .webkit) { () throws(ABError) in
            try MainHop.sync { () throws(ABError) in
                try self.host.admit(
                    name, action: action, presentation: presentation, profile: profile, arrival: arrival,
                    checksQuit: isNew)
            }
        }
        let transport = WebKitTransport(
            host: host, session: name, expectedGeneration: write ? generation : nil, worlds: worlds)
        return CDPEngine(transport)
    }

    public func finished(action _: String, args _: [String: Any]) {}

    public func perform(action: String, args: [String: Any]) throws -> String? {
        let name = try BackendArguments.session(args).rawValue
        switch action {
        case "capabilities":
            let open = try? MainHop.sync { () in self.host.presentation(of: name) }
            let presentation = try BackendArguments.presentation(args) ?? open ?? .offscreen
            return BackendArguments.capabilities(.webkit, presentation: presentation)
        case "control":
            let request = try BackendArguments.control(args)
            let (op, owner, force) = (request.op, request.owner, request.force)
            return try BackendArguments.value(of: .webkit) { () throws(ABError) in
                try MainHop.sync { () throws(ABError) in
                    let ownerHost = self.host
                    switch op {
                    case "take":
                        let changed = try ownerHost.take(name, owner: owner)
                        return changed
                            ? "\(owner) controls webkit session \(name). "
                                + "Agent input and page reads are refused until release."
                            : "\(owner) already controls webkit session \(name)."
                    case "release":
                        try ownerHost.release(name, owner: owner, force: force)
                        return "Control of webkit session \(name) is back with the agent. "
                            + "The agent reads the page again before input."
                    default:
                        guard let summary = ownerHost.summaries().first(where: { $0.name == name }) else {
                            throw ABError(.sessionNotFound, "no webkit session \(name)")
                        }
                        return "webkit session \(name): "
                            + (summary.humanOwner.map { "\($0) controls it" } ?? "the agent controls it")
                            + ", generation \(summary.generation), \(summary.presentation.rawValue), profile "
                            + "\(summary.profile), \(summary.tabs) tab(s). \(summary.window)"
                    }
                }
            }
        default:
            return nil
        }
    }

    public func lease(_ args: [String: Any]) throws -> SessionLease? {
        let name = try BackendArguments.session(args).rawValue
        return try BackendArguments.value(of: .webkit) { () throws(ABError) in
            try MainHop.sync { () in
                SessionLease(
                    human: self.host.isControlled(name), generation: String(self.host.generation(of: name)))
            }
        }
    }

    public func generation(_ args: [String: Any]) -> String? { arrival(args) }

    public func pageRef(_ args: [String: Any], generation: String?, document: String) -> String? {
        guard let name = try? BackendArguments.session(args).rawValue, let generation else { return nil }
        return BackendRef(backend: .webkit, session: name, generation: generation, document: document).description
    }

    public func checkRef(_ ref: String, generation: String?, document: String?, args: [String: Any]) throws {
        try BackendArguments.checkRef(ref, backend: .webkit, generation: generation, document: document, args: args)
    }

    public func structured(_ args: [String: Any]) -> [String: Any] {
        var info: [String: Any] = ["backend": "webkit"]
        if let name = try? BackendArguments.session(args).rawValue { info["session"] = name }
        return info
    }

    public func sessionRows() -> [BackendSessionRow] {
        // A look at the sessions must not make the host of the first one.
        guard let current = store.withLock({ $0 }) else { return [] }
        let summaries = (try? MainHop.sync { () in current.summaries() }) ?? []
        return summaries.map { summary in
            BackendSessionRow(
                backend: "webkit", session: summary.name,
                detail: "\(summary.presentation.rawValue) · \(summary.profile)", person: summary.humanOwner)
        }
    }

    public func temporaryBrowser(_ args: [String: Any]) -> String? {
        guard let name = try? BackendArguments.session(args).rawValue, let current = store.withLock({ $0 }),
            let open = try? MainHop.sync({ () in current.summaries().first { $0.name == name } }),
            open.profile == ProfileChoice.privateName
        else { return nil }
        return "webkit/\(name)/\(open.lifetime)"
    }

    public func label(_ args: [String: Any]) -> String? {
        let name = (try? BackendArguments.session(args).rawValue) ?? SessionID.default.rawValue
        return "webkit session \"\(name)\" (WKWebView; no extension)"
    }

    public func quitText(_ args: [String: Any]) -> String {
        "Closed webkit session \"\((try? BackendArguments.session(args).rawValue) ?? SessionID.default.rawValue)\"."
    }
}
