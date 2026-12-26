import Foundation
#if canImport(HubCore)
import HubCore
#endif

public struct MacAreaSnapshot {
    public let status: [String: Any]
    public let modes: [String: String]
    public let coordination: CoordinationSnapshot
    public let sessions: [(label: String, pid: Int32, current: (tool: String, target: String, started: Date)?,
                           queued: (resource: String, position: Int, since: Date)?)]
}

/// One owner of the process-wide desktop and its coordination callbacks. No transport or app lifecycle here.
public final class MacArea {
    private static let ownership = NSLock()
    private static weak var active: MacArea?
    private enum State { case stopped, running, resetting, stopping }
    private let lock = NSLock()
    private var state = State.stopped
    private var connections: [AgentSession] = []
    private var closing: [AgentSession] = []
    private var lifetime = DispatchGroup()
    private var draining: DispatchGroup?
    private var resetting: DispatchGroup?
    private var resetDeadline = DispatchTime.distantFuture
    private var drainClients: [AgentSession] = []
    private let publication = DispatchQueue(label: "mac-cu.queue-publication")
    private let relinquish: (() -> Void)?
    private let scheduleLimit: (TimeInterval, @escaping () -> Void) -> Void
    private var completions: [() -> Void] = []
    private let config: MacConfiguration
    private let services = MacServices()
    private let changed: () -> Void
    private let didQuit: () -> Void
    private let engine: MacEngine
    private let closeFocus: (AgentSession) -> Void

    public convenience init(configuration: MacConfiguration, changed: @escaping () -> Void = {},
                            didQuit: @escaping () -> Void = {}) {
        self.init(configuration: configuration, changed: changed, didQuit: didQuit, closeFocus: releaseDesktopFocus)
    }

    init(configuration: MacConfiguration, changed: @escaping () -> Void = {}, didQuit: @escaping () -> Void = {},
         engine: MacEngine = MacEngine(), relinquish: (() -> Void)? = nil,
         scheduleLimit: @escaping (TimeInterval, @escaping () -> Void) -> Void = { seconds, action in
             DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { action() }
         }, closeFocus: @escaping (AgentSession) -> Void) {
        self.engine = engine
        self.relinquish = relinquish
        self.scheduleLimit = scheduleLimit
        config = configuration
        self.changed = changed
        self.didQuit = didQuit
        self.closeFocus = closeFocus
    }

    public func start() throws { try start(publish: true) }

    func start(publish: Bool) throws {
        try lock.withLock {
            try Self.ownership.withLock {
                guard state == .stopped, Self.active == nil else { throw ToolError("Mac area is already running.") }
                try MacConfigurationSlot.process.install(config)
                try FileManager.default.createDirectory(at: config.support, withIntermediateDirectories: true)
                Self.active = self
            }
            if publish { services.companion.start(.init(socketURL: config.companion)) }
            coordination.onChange = { [weak self] in
                self?.publication.async { [weak self] in
                    self?.services.companion.setQueued(coordination.snapshot().totalWaiters > 0)
                    self?.changed()
                }
            }
            state = .running
        }
        changed()
    }

    public func open(identity: MacAgentIdentity?, version: String, closed: @escaping () -> Void = {},
                     writer: @escaping ([String: Any]) -> Void) -> AgentSession? {
        open(identity: identity, version: version, list: .old, closed: closed, writer: writer)
    }

    func open(identity: MacAgentIdentity?, version: String, list: CallerList, closed: @escaping () -> Void,
              writer: @escaping ([String: Any]) -> Void) -> AgentSession? {
        let client = AgentSession(services: services, identity: identity, version: version, list: list,
                                  changed: changed, closed: closed, writer: writer)
        let deadline = DispatchTime.now() + 5
        while true {
            lock.lock()
            if state == .running {
                lifetime.enter()
                connections.append(client)
                lock.unlock()
                break
            }
            let wait = resetting
            let group = draining
            let limit = resetDeadline
            lock.unlock()
            guard let wait, let group else { return nil }
            if wait.wait(timeout: min(deadline, limit)) == .timedOut {
                // Dispatch timers can be coalesced past the reset deadline. A waiting
                // reader can win the same once-only finish race as the timer.
                guard limit <= deadline else { return nil }
                finishDrain(group, deferCallbacks: true)
                guard wait.wait(timeout: deadline) == .success else { return nil }
            }
        }
        changed()
        return client
    }

    public func end(_ client: AgentSession) {
        let group = lock.withLock { () -> DispatchGroup? in
            guard let index = connections.firstIndex(where: { $0 === client }) else { return nil }
            closing.append(connections.remove(at: index))
            return lifetime
        }
        guard let group else { return }
        client.disconnect()
        finish(client, group: group)
    }

    private func finish(_ client: AgentSession, group: DispatchGroup, closeAtDrain: Bool = false) {
        // Wait for all accepted lines to enqueue their work before queuing the final teardown.
        client.inbound.notify(queue: .global()) {
            client.finishConnection(closeFocus: self.closeFocus) {
                self.lock.withLock { self.closing.removeAll { $0 === client } }
                if !closeAtDrain { client.closed() }
                group.leave()
                self.changed()
            }
        }
    }

    public func stop(completion: @escaping () -> Void = {}) {
        drain(reopen: false, completion: completion)
    }

    public var hasSessions: Bool {
        lock.withLock { !connections.isEmpty || !closing.isEmpty || draining != nil }
    }

    private func drain(reopen: Bool, quitter: AgentSession? = nil, completion: @escaping () -> Void) {
        let batch = lock.withLock { () -> ([AgentSession], DispatchGroup)? in
            if let quitter {
                let clients = state == .running ? connections : drainClients
                guard clients.contains(where: { $0 === quitter }) else { return nil }
            }
            if state == .stopped { DispatchQueue.global().async { completion() }; return nil }
            completions.append(completion)
            guard state == .running else {
                if !reopen { state = .stopping }
                return nil
            }
            state = reopen ? .resetting : .stopping
            if reopen {
                resetDeadline = .now() + 5
                resetting = DispatchGroup()
                resetting?.enter()
            } else { relinquish?() }
            if config.hosted { drainClients = connections }
            draining = lifetime
            closing += connections
            defer { connections.removeAll(); lifetime = DispatchGroup() }
            return (connections, lifetime)
        }
        guard let (clients, group) = batch else { return }
        fenceMacSessions(clients)
        clients.forEach { finish($0, group: group, closeAtDrain: config.hosted) }
        // The old worker keeps its own grants until it really returns. A later drain has its own group.
        let complete = { [self] in finishDrain(group) }
        group.notify(queue: .global(), execute: complete)
        scheduleLimit(Double(MacLimits.quitSeconds), complete)
    }

    private var finishing = false
    private func finishDrain(_ group: DispatchGroup, deferCallbacks: Bool = false) {
        guard lock.withLock({
            guard draining === group, !finishing else { return false }
            finishing = true
            return true
        }) else { return }
        services.tutor.stopAll()
        let callbacks = lock.withLock {
            finishing = false
            draining = nil
            if state == .stopping {
                coordination.onChange = nil
                services.companion.stop()
                Self.ownership.withLock { Self.active = nil }
                state = .stopped
            } else {
                state = .running
            }
            resetting?.leave()
            resetting = nil
            // Reply to every joining quitter before EOF. At the limit only the
            // transport ends. Workers retain their closing rows and grants.
            let callbacks = completions + drainClients.map(\.closed)
            completions.removeAll()
            drainClients.removeAll()
            return callbacks
        }
        changed()
        if deferCallbacks {
            DispatchQueue.global().async { callbacks.forEach { $0() } }
        } else {
            callbacks.forEach { $0() }
        }
    }

    public func handle(_ msg: [String: Any], for conn: AgentSession, peer: Int32 = 0) {
        #if canImport(HubApproval)
        if config.hosted, msg.str("method") == MacCommand.method, MacCommand(request: msg)?.word == .quit {
            drain(reopen: true, quitter: conn) { conn.replyToQuit(MacCommand.response(0)) }
            return
        }
        #endif
        guard lock.withLock({
            guard state == .running, connections.contains(where: { $0 === conn }) else { return false }
            conn.inbound.enter()
            return true
        }) else { return }
        defer { conn.inbound.leave() }
        #if canImport(HubApproval)
        if config.hosted, msg.str("method") == MacCommand.method {
            guard let command = MacCommand(request: msg) else {
                conn.write(["jsonrpc": "2.0", "id": msg["id"] ?? NSNull(), "error": ["code": -32602, "message": "Invalid mac-cu command."]])
                return
            }
            conn.dispatchQueue.async {
                if !conn.isDisconnected { conn.write(command.run(self, client: conn)) }
            }
            return
        }
        #endif
        switch msg.str("mac-cu") {
        case "hello":
            if !config.hosted {
                let agent = msg.str("agent") ?? "?"
                let id = agentIdentity(hello: msg, agent: agent, peer: peer)
                conn.statusLock.withLock { conn.agent = agent; conn.version = msg.str("version") ?? ""; conn.identity = id }
            }
            conn.write(["mac-cu": "hello", "version": config.version])
            changed()
        case "status":
            conn.write(snapshot(excluding: conn.activityID).status)
        case "quit":
            drain(reopen: relinquish == nil, completion: didQuit)
        case "permissions":
            conn.dispatchQueue.async {
                guard !conn.isDisconnected else { return }
                conn.write(PermissionRequests().reply(conn))
            }
        case .some: break
        case nil:
            if msg.str("method") == "notifications/cancelled" {
                if let id = msg.dict("params")?["requestId"] { conn.cancelRequest(id) }; return
            }
            // tutor wait blocks up to 120 s on the user; serve it beside the connection worker so other calls keep running.
            if msg.str("method") == "tools/call", let id = msg["id"], let params = msg.dict("params"), params.str("name") == "tutor",
               let args = params.dict("arguments"), args.str("action") == "wait" {
                DispatchQueue.global(qos: .userInitiated).async(group: conn.waits) {
                    defer { conn.forget(id) }
                    let call = MacCall(conn, on: conn.list, isCancelled: { conn.isCancelled(id) }, request: id)
                    let result = tutorWaitResult(args, call: call, run: self.engine.wait)
                    conn.write(["jsonrpc": "2.0", "id": id, "result": result])
                }
                return
            }
            #if canImport(HubCatalog)
            // Beside the worker too: help waits for no other call, enters no queue and asks nobody.
            if msg.str("method") == "tools/call", let id = msg["id"], let params = msg.dict("params"), params.str("name") == "help" {
                DispatchQueue.global(qos: .userInitiated).async(group: conn.waits) {
                    defer { conn.forget(id) }
                    let result = macHelpResult(params.dict("arguments") ?? [:], for: conn, self.engine.probe)
                    conn.write(["jsonrpc": "2.0", "id": id, "result": result])
                }
                return
            }
            #endif
            conn.dispatchQueue.async {
                if let reply = conn.performRequest(msg, on: conn.list, run: self.engine.run) { conn.write(reply) }
            }
        }
    }

    public func bringTutorFront() { services.tutor.bringFront() }
    public func stopTutor() { services.tutor.stop(event: "user_close") }
    public func releaseFocus(_ id: String) {
        guard let held = desktopHold, held.owner.activityID.uuidString == id else { return }
        held.requestRelease()
    }

    public func snapshot(excluding sessionID: UUID? = nil) -> MacAreaSnapshot {
        let (clients, running) = lock.withLock { (connections + closing, state == .running) }
        let sessions = clients.map { c in
            c.statusLock.withLock { (c.identity?.label ?? c.agent, c.identity?.pid ?? 0, c.current, c.queuedState) }
        }
        let sessionRows = clients.compactMap { c -> [String: Any]? in
            c.statusLock.withLock { () -> [String: Any]? in
                if c.activityID == sessionID { return nil }
                if c.identity == nil && c.agent == "?" { return nil }
                var row: [String: Any] = [
                    "id": c.activityID.uuidString,
                    "agent": c.identity?.agent ?? c.agent,
                    "project": c.identity?.project ?? "",
                    "label": c.identity?.label ?? c.agent,
                    "pid": Int(c.identity?.pid ?? 0),
                    "alive": !c.isDisconnected && (c.identity.map { isProcessAlive(pid: $0.pid, start: $0.processStart) } ?? true),
                    "connectedAt": Int(c.connectedAt.timeIntervalSince1970),
                ]
                if let cur = c.current {
                    row["state"] = "busy"; row["tool"] = cur.tool; row["target"] = cur.target
                    row["elapsedSeconds"] = (Date().timeIntervalSince(cur.started) * 10).rounded() / 10
                } else if let q = c.queuedState {
                    row["state"] = "queued"; row["resource"] = q.resource; row["position"] = q.position
                    row["elapsedSeconds"] = (Date().timeIntervalSince(q.since) * 10).rounded() / 10
                } else {
                    row["state"] = "idle"
                }
                return row
            }
        }
        var payload = coordination.statusJSON(sessions: sessionRows)
        payload["mac-cu"] = "status"
        payload["version"] = config.version
        payload["running"] = running
        if let tutor = services.tutor.menuStatus { payload["tutor"] = tutor }
        return MacAreaSnapshot(status: payload, modes: modes(at: config.modes), coordination: coordination.snapshot(), sessions: sessions)
    }
}

func fenceMacSessions(_ sessions: [AgentSession]) {
    for client in sessions { client.disconnect() }
}


struct MacEngine {
    var run: ([String: Any], MacCall) -> [String: Any]? = handle
    var wait: ([String: Any], MacCall) throws -> [String: Any] = { try tutorTool($0, call: $1) }
    /// The question for an app that a browser of the connection asks: name and bundle ID.
    var ask: (String, String, MacCall) throws -> Void = { try approve($0, bundleID: $1, call: $2) }
    #if canImport(HubCatalog)
    /// What the live states of `help` read.
    var probe = MacProbe()
    #endif
}
