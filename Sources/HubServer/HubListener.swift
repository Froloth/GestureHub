import ABCore
import BrowserKit
public import Foundation
package import GestureAutomationServer
import HubCatalog
public import HubCore
import HubInput
package import HubIPC
public import HubMCP
public import MacControl
import Synchronization

/// Called on the reader before enqueueing. Cancellation notifications act immediately and return nil.
public protocol HubArea: Sendable {
    func accepts(tool: String, action: String?) -> Bool
    func prepare(_ frame: Data) throws -> (@Sendable () -> HubReply?)?
    func interrupt()
    func close()
    func shutdown(until deadline: DispatchTime)
}

extension HubArea {
    public func interrupt() {}
}

public typealias AreaFactory = @Sendable (Hello, ClientConnection) throws -> [any HubArea]

private struct Worker: Sendable {
    let area: any HubArea
    let queue = DispatchQueue(label: "hub.area", qos: .userInitiated)
}

public final class HubListener: Sendable {
    private let listener: FrameListener
    private let sessions = LiveSessions()
    /// The menus of the app read and stop the use of real devices here.
    package let physical: PhysicalDeviceHost
    private let mac: MacHost?
    let browser: BrowserService

    package var macArea: HostedMac? { mac?.currentArea }
    public var hasMacSessions: Bool { macArea?.busy() == true }
    package var needsDrain: Bool { hasMacSessions || sessions.hasSessions || browser.needsDrain || physical.needsDrain }

    public convenience init(path: String, client: URL, version: String, helper: URL? = nil,
                            mac configuration: MacConfiguration? = nil) throws {
        let versions = Versions(app: version)
        if configuration != nil { _ = resolveLayoutKey(for: "a") }
        let host = configuration.map { config in MacHost { try HostedMac(config) } }
        let approvals = URL(fileURLWithPath: path).deletingLastPathComponent()
            .appendingPathComponent("physical-devices.json")
        let devices = PhysicalDeviceHost(approvals: approvals)
        try self.init(path: path, versions: versions, mac: host, physical: devices, verify: { channel in
            try channel.verifiedPeer(executable: client, identifier: "gesturectl")
        }, factory: { hello, connection in
            [try SimulatorArea(hello: hello, connection: connection, helper: helper, physical: devices)]
        })
    }

    package init(path: String, versions: Versions, mac: MacHost? = nil,
                 physical: PhysicalDeviceHost = PhysicalDeviceHost(),
                 verify: @escaping @Sendable (FrameChannel) throws -> Int32,
                 factory: @escaping AreaFactory) throws {
        self.mac = mac
        self.physical = physical
        let folder = URL(fileURLWithPath: path).deletingLastPathComponent()
        let production = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/GestureHub")
        let isolated = HostEnvironment.customState || folder.path != production.path
        let service = BrowserService(build: versions.app) {
            try BrowserSettings(state: folder, isolated: isolated)
        }
        self.browser = service
        var installed = false
        defer {
            if !installed {
                mac?.stop {}
                physical.closeApprovals()
            }
        }
        listener = try FramedChannels.listen(unixDomainSocketPath: path,
                                             owned: physical.openApprovals) { [sessions] channel in
            defer { channel.close() }
            do {
                let pid = try verify(channel)
                guard let data = try channel.read(deadline: .now() + 10) else { return }
                let hello = try JSONDecoder().decode(Hello.self, from: data)
                let client = ClientConnection(pid: pid, identity: hello.identity)
                let session = Session(channel: channel, versions: versions, hello: hello)
                try session.run(client, mac: mac, browser: service, factory: factory, sessions: sessions)
            } catch {
                NSLog("Hub connection closed: %@", error.localizedDescription)
                return
            }
        }
        installed = true
    }

    public func close() {
        // Closing lets another process own the approvals.
        physical.closeApprovals()
        listener.close()
    }

    public func shutdown() { shutdown(until: .now() + 5) }

    func shutdown(until deadline: DispatchTime) {
        close()
        sessions.interrupt()
        let ended = DispatchGroup()
        if let mac {
            ended.enter()
            mac.stop { ended.leave() }
        }
        ended.enter()
        Thread.detachNewThread { [browser] in
            browser.shutdown(until: deadline)
            ended.leave()
        }
        ended.enter()
        Thread.detachNewThread { [physical] in
            physical.shutdown(until: deadline)
            ended.leave()
        }
        sessions.shutdown(until: deadline)
        _ = ended.wait(timeout: deadline)
    }
}

private struct Session: Sendable {
    let channel: FrameChannel
    let versions: Versions
    let hello: Hello

    func run(_ client: ClientConnection, mac: MacHost?, browser: BrowserService,
             factory: AreaFactory, sessions: LiveSessions) throws {
        if hello.startedAs == "browserctl", hello.versions.wire == versions.wire {
            try runBrowser(client, browser: browser, sessions: sessions)
            return
        }
        if hello.startedAs == "mac-cu", hello.versions.wire == versions.wire, let mac {
            try runMac(client, mac: mac, sessions: sessions)
            return
        }
        let refused = hello.versions.wire != versions.wire || hello.startedAs != "gesturectl"
        let reason = refused ? "Unsupported \(hello.startedAs) \(hello.versions.description) on \(versions.description)"
            : nil
        let welcome = Welcome(versions: versions, connection: client.id, refusal: reason)
        guard !refused, !versions.older(than: hello.versions) else {
            try channel.write(JSONEncoder().encode(welcome), deadline: .now() + 10)
            return
        }
        var workers = try factory(hello, client).map { Worker(area: $0) }
        let simulator = workers.compactMap { $0.area as? SimulatorArea }.first
        var joined: JoinedConnection?
        if hello.list == .new, let simulator {
            let hosts = JoinedConnection.Hosts(mac: mac, browser: browser, versions: versions)
            let connection = try JoinedConnection(client: client, hello: hello, channel: channel,
                                                  simulator: simulator, hosts: hosts)
            workers.append(Worker(area: connection))
            workers.append(Worker(area: connection.web))
            joined = connection
        }
        guard sessions.insert(client.id, channel: channel, areas: workers.map(\.area)) else { return }
        defer { sessions.remove(client.id) }
        let accepted = Welcome(versions: versions, connection: client.id, refusedTokens: simulator?.refusedTokens)
        try channel.write(JSONEncoder().encode(accepted), deadline: .now() + 10)
        if hello.handoff != true { simulator?.receivedRequest() }
        while let frame = try channel.read() {
            simulator?.receivedRequest()
            if let joined { _ = try joined.prepare(frame) } else { try dispatch(frame, workers: workers) }
        }
    }

    private func runBrowser(_ client: ClientConnection, browser: BrowserService, sessions: LiveSessions) throws {
        func welcome(_ reason: String? = nil) throws {
            let response = Welcome(versions: versions, connection: client.id, refusal: reason)
            try channel.write(JSONEncoder().encode(response), deadline: .now() + 10)
        }
        guard !versions.older(than: hello.versions) else { try welcome(); return }
        if hello.browser?.starts == nil {
            try welcome()
            try readSettings(browser)
            return
        }
        let generation: BrowserService.Generation
        do {
            guard let found = try browser.open(starts: hello.browser?.starts == true,
                                               home: hello.browserHome, pid: client.pid) else {
                try welcome("No BrowserHub daemon runs.")
                return
            }
            generation = found
        } catch let error as ABError {
            try welcome(error.message)
            return
        } catch {
            try welcome((error as? BrowserError)?.message ?? error.localizedDescription)
            return
        }
        let area = BrowserConnection(channel: channel, client: client, hello: hello, service: browser,
                                     generation: generation)
        guard sessions.insert(client.id, channel: channel, areas: [area]) else { return }
        defer { sessions.remove(client.id) }
        try area.run { try welcome() }
    }

    private func readSettings(_ browser: BrowserService) throws {
        guard let frame = try channel.read(deadline: .now() + 10),
              let request = try JSONSerialization.jsonObject(with: frame) as? [String: Any],
              let id = request["id"] else { return }
        guard request["method"] as? String == "browserctl/control",
              request["jsonrpc"] as? String == "2.0", request.count == 4,
              request["params"] as? [String: String] == ["word": "settings"] else {
            let error: [String: Any] = ["code": -32601, "message": "Method not found"]
            send(HubReply(GestureMCPServer.encode(["jsonrpc": "2.0", "id": id, "error": error])))
            return
        }
        let result = try browser.readSettings().environment
        send(HubReply(GestureMCPServer.encode(["jsonrpc": "2.0", "id": id, "result": result])))
    }

    private func rejectPrivate(_ frame: Data, methods: Set<String>) throws -> Bool {
        guard let request = try JSONSerialization.jsonObject(with: frame) as? [String: Any],
              let method = request["method"] as? String, methods.contains(method) else { return false }
        if let id = request["id"] {
            let error: [String: Any] = ["code": -32601, "message": "Method not found: " + method]
            let response = GestureMCPServer.encode(["jsonrpc": "2.0", "id": id, "error": error])
            send(HubReply(response))
        }
        return true
    }

    private func runMac(_ client: ClientConnection, mac: MacHost, sessions: LiveSessions) throws {
        let welcome = Welcome(versions: versions, connection: client.id)
        if versions.older(than: hello.versions) {
            try channel.write(JSONEncoder().encode(welcome), deadline: .now() + 10)
            return
        }
        let reader: MacReader
        do {
            reader = try mac.open(client, channel: channel)
        } catch {
            let refused = Welcome(versions: versions, connection: client.id, refusal: error.localizedDescription)
            try channel.write(JSONEncoder().encode(refused), deadline: .now() + 10)
            return
        }
        let area = MacConnection(reader: reader)
        guard sessions.insert(client.id, channel: channel, areas: [area]) else { return }
        defer { sessions.remove(client.id) }
        try channel.write(JSONEncoder().encode(welcome), deadline: .now() + 10)
        while let frame = try channel.read() {
            if try rejectPrivate(frame, methods: ["browserctl/control"]) { continue }
            _ = try area.prepare(frame)
        }
    }

    private func dispatch(_ frame: Data, workers: [Worker]) throws {
        if try rejectPrivate(frame, methods: ["browserctl/control", "mac-cu/control"]) { return }
        guard let request = try JSONSerialization.jsonObject(with: frame) as? [String: Any] else {
            throw ChannelError.invalidFrame
        }
        let method = request["method"] as? String
        if method == "notifications/cancelled" {
            let note = GestureMCPServer.encode([
                "method": "notifications/cancelled", "params": request["params"] ?? [:]
            ])
            for worker in workers { _ = try worker.area.prepare(note) }
            return
        }
        try legacy(frame, request, workers)
    }

    private func legacy(_ frame: Data, _ request: [String: Any], _ workers: [Worker]) throws {
        let method = request["method"] as? String
        let params = request["params"] as? [String: Any]
        let tool = params?["name"] as? String ?? ""
        let action = (params?["arguments"] as? [String: Any])?["action"] as? String
        let target = workers.first { $0.area.accepts(tool: tool, action: action) }
        if method == "tools/call", target == nil, hello.versions.catalog != versions.catalog {
            let name = action.map { tool + "." + $0 } ?? tool
            let message = "Unknown \(name). Client \(hello.versions.description). Server \(versions.description)"
            let content = [["type": "text", "text": message]]
            let result: [String: Any] = ["isError": true, "content": content]
            let error = GestureMCPServer.encode(["id": request["id"] ?? NSNull(), "jsonrpc": "2.0", "result": result])
            workers.first?.queue.async { send(HubReply(error)) }
            return
        }
        if let worker = target ?? workers.first { try submit(frame, to: worker) }
    }

    private func submit(_ frame: Data, to worker: Worker) throws {
        guard let work = try worker.area.prepare(frame) else { return }
        worker.queue.async {
            if let reply = work() { send(reply) }
        }
    }

    private func send(_ reply: HubReply) {
        do {
            try channel.write(JSONEncoder().encode(reply), deadline: .now() + 30)
        } catch { channel.close() }
    }
}

final class SimulatorArea: HubArea {
    let refusedTokens: [String]
    private let provisional: Mutex<Bool>

    func receivedRequest() { provisional.withLock { $0 = false } }

    let server: GestureMCPServer
    let tools: [String: Set<String>]

    init(hello: Hello, connection: ClientConnection, helper: URL?, physical: PhysicalDeviceHost? = nil) throws {
        provisional = Mutex(true)
        server = GestureMCPServer(hub: nil, owner: hello.owner, list: hello.list,
                                  physicalHost: physical, connection: connection)
        if let helper {
            server.makeHelper = { token in
                let session = HelperSession(hello: hello, client: connection, token: token)
                return try DeviceProcess(binary: helper, session: session)
            }
        }
        var supported: [String: Set<String>] = [:]
        for tool in GestureMCPServer.tools(on: hello.list) {
            guard let name = tool["name"] as? String else { continue }
            let schema = tool["inputSchema"] as? [String: Any]
            let fields = schema?["properties"] as? [String: Any]
            let selector = fields?["action"] as? [String: Any]
            supported[name] = Set(selector?["enum"] as? [String] ?? [])
        }
        tools = supported
        do {
            try server.resume(tokens: hello.tokens)
            let held = Set(server.heldTokens)
            refusedTokens = hello.tokens.filter { !held.contains($0) }
        } catch {
            server.closeConnection(keepingLeases: hello.handoff == true)
            throw error
        }
    }

    func accepts(tool: String, action: String?) -> Bool {
        guard let actions = tools[tool] else { return false }
        guard let action else { return true }
        return actions.isEmpty || actions.contains(action)
    }

    func prepare(_ frame: Data) throws -> (@Sendable () -> HubReply?)? {
        guard let work = try server.prepareFrame(frame) else { return nil }
        return {
            guard let response = work() else { return nil }
            return HubReply(response, tokens: self.server.heldTokens)
        }
    }

    func close() {
        if provisional.withLock({ $0 }) {
            server.closeConnection(keepingLeases: true)
        } else {
            _ = server.finishForExit()
        }
    }

    func shutdown(until deadline: DispatchTime) { server.shutdown(until: deadline) }
}
