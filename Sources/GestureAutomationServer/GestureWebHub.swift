import Foundation
import CoreGraphics
import GestureCore
import HubCatalog
import Network
import PhysicalDeviceKit
import Security
import SimBridge
import SimulatorCoordination
import SimulatorEngine
import SimulatorTurbo
import WebInspectorKit

// MARK: - Cross-Platform Live Web Hub (Mac / Linux / Windows / Terminal HTTP & Browser Stream)

/// Mac·Linux·Windows 브라우저 및 원격 터미널에서 VM 없이 시뮬레이터를 실시간 미러링·조작하는 내장 HTTP 웹 허브.
public final class GestureWebHub: @unchecked Sendable {
    public static let shared = GestureWebHub()

    public struct Status: Codable, Equatable, Sendable {
        public var running: Bool
        public var host: String
        public var port: UInt16
        public var tokenRequired: Bool
        public var token: String?
        public var localURL: String
        public var lanURL: String?

        public init(running: Bool = false, host: String = "127.0.0.1", port: UInt16 = 8080,
                    tokenRequired: Bool = false, token: String? = nil, localURL: String = "", lanURL: String? = nil) {
            self.running = running
            self.host = host
            self.port = port
            self.tokenRequired = tokenRequired
            self.token = token
            self.localURL = localURL
            self.lanURL = lanURL
        }
    }

    public struct ScopedLink: Codable, Equatable, Sendable {
        public var token: String
        public var udid: String?
        public var allowControl: Bool
        public var expiresAt: Date
        public var localURL: String
        public var lanURL: String?
    }

    enum AuthScope {
        case full
        case scoped(udid: String?, allowControl: Bool)
    }

    private let lock = NSLock()
    private let serverQueue = DispatchQueue(label: "gesturehub.webhub", qos: .userInteractive)
    private let store: LeaseStore
    private let draining = DispatchGroup()
    private(set) var generation: CancellationFlag?
    private var listener: NWListener?
    private var hub: SimulatorHub?
    var inventory: (() -> [GHSimDeviceInfo])?

    private func devices() throws -> [GHSimDeviceInfo] {
        if let inventory { return inventory() }
        return try ensureHub().devices()
    }
    var controllerFactory: ((String) throws -> DeviceController)?
    var takePoolMember: ((DeviceQuery, String, AgentIdentity, TimeInterval) throws -> DeviceLease)?
    private var controllers: [String: DeviceController] = [:]
    private(set) var mcpServers: [String: GestureMCPServer] = [:]
    var didQueueMCP: ((String) -> Void)?
    private var ownerQueues: [String: DispatchQueue] = [:]
    var paused: (String) -> Bool = SimulatorFreezeManager.shared.isFrozen
    var wake: (String) throws -> Bool = { try !SimulatorFreezeManager.shared.thaw(udid: $0).frozen }
    private var scopedLinks: [String: ScopedLink] = [:]
    private var currentStatus = Status()

    public init(store: LeaseStore = .shared) {
        self.store = store
        if EngineEnvironment.shared.beforeSimulatorCommand == nil {
            SimulatorFreezeManager.installEngineHooks()
        }
    }

    public var status: Status {
        lock.lock()
        defer { lock.unlock() }
        return currentStatus
    }

    @discardableResult
    public func start(host: String = "127.0.0.1", port: UInt16 = 8080, token: String? = nil) throws -> Status {
        stop()
        let simHub = controllerFactory == nil ? (try? SimulatorHub()) : nil
        let isLoopback = (host == "127.0.0.1" || host == "localhost" || host == "::1")
        let effectiveToken: String?
        if let token, !token.isEmpty {
            effectiveToken = token
        } else if !isLoopback {
            effectiveToken = Self.generateToken()
        } else {
            effectiveToken = nil
        }

        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        if isLoopback {
            params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port) ?? 8080)
        }
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            throw GestureHubError("Invalid port: \(port)")
        }
        let newListener = isLoopback ? try NWListener(using: params) : try NWListener(using: params, on: nwPort)

        let ready = DispatchSemaphore(value: 0)
        var startError: Error?
        newListener.stateUpdateHandler = { state in
            switch state {
            case .ready:
                ready.signal()
            case .failed(let err):
                startError = err
                ready.signal()
            default:
                break
            }
        }
        let generation = CancellationFlag()
        newListener.newConnectionHandler = { [weak self] conn in
            self?.handleConnection(conn, generation: generation)
        }
        newListener.start(queue: serverQueue)
        _ = ready.wait(timeout: .now() + 3.0)
        if let startError {
            newListener.cancel()
            throw GestureHubError("The web hub did not start: \(startError.localizedDescription)")
        }

        let actualPort = newListener.port?.rawValue ?? port
        let suffix = effectiveToken.map { "?token=\($0)" } ?? ""
        let localURL = "http://127.0.0.1:\(actualPort)/\(suffix)"
        let lanIP = isLoopback ? nil : Self.primaryLANAddress()
        let lanURL = lanIP.map { "http://\($0):\(actualPort)/\(suffix)" }

        let st = Status(
            running: true,
            host: host,
            port: actualPort,
            tokenRequired: effectiveToken != nil,
            token: effectiveToken,
            localURL: localURL,
            lanURL: lanURL
        )
        lock.lock()
        self.hub = simHub
        self.generation = generation
        self.listener = newListener
        self.controllers.removeAll()
        self.currentStatus = st
        lock.unlock()
        return st
    }

    public func stop() { beginStop(exiting: false) }

    private func beginStop(exiting: Bool) {
        lock.lock()
        let old = listener
        listener = nil
        generation?.cancel()
        generation = nil
        let servers = mcpServers.values
        let devices = controllers.values
        draining.enter()
        controllers.removeAll()
        mcpServers.removeAll()
        ownerQueues.removeAll()
        scopedLinks.removeAll()
        currentStatus = Status()
        lock.unlock()
        old?.cancel()
        for server in servers {
            DispatchQueue.global(qos: .userInitiated).async(group: draining) {
                if exiting { server.finishForExit() } else { server.closeConnection() }
            }
        }
        DispatchQueue.global(qos: .userInitiated).async(group: draining) {
            for device in devices { device.closeInput() }
        }
        draining.leave()
    }

    public func stopAndWait(exiting: Bool = false) {
        beginStop(exiting: exiting)
        draining.wait()
    }

    /// 만료 시간(TTL)과 읽기 전용/조작 권한, 특정 기기 범위를 지정한 공유 링크를 발급한다.
    public func createScopedLink(udid: String? = nil, allowControl: Bool = false, ttlSeconds: TimeInterval = 1800) throws -> ScopedLink {
        let (st, generation) = lock.withLock { (currentStatus, self.generation) }
        return try createScopedLink(udid: udid, allowControl: allowControl, ttlSeconds: ttlSeconds,
                                    caller: .web, status: st, generation: generation)
    }

    private func createScopedLink(udid: String?, allowControl: Bool, ttlSeconds: TimeInterval, caller: SimulatorCaller,
                                  status st: Status, generation: CancellationFlag?) throws -> ScopedLink {
        let ended = GestureHubError("The web hub is not running. Start it with `gesturectl serve` or in the app.")
        guard st.running else { throw ended }
        let udid = try udid.flatMap { value in
            value.isEmpty ? nil : try resolveSimulator(value, in: devices(), changing: true, caller: caller).udid
        }
        let tok = "ghs_" + Self.generateToken()
        let exp = Date().addingTimeInterval(max(30, min(86400 * 7, ttlSeconds.isFinite ? ttlSeconds : 1800)))
        let devQuery = udid.flatMap { $0.isEmpty ? nil : "&udid=\($0)" } ?? ""
        let localURL = "http://127.0.0.1:\(st.port)/?token=\(tok)\(devQuery)"
        let lanIP = Self.primaryLANAddress()
        let lanURL = (st.host == "127.0.0.1" || st.host == "localhost") ? nil : lanIP.map { "http://\($0):\(st.port)/?token=\(tok)\(devQuery)" }
        let link = ScopedLink(token: tok, udid: udid?.isEmpty == true ? nil : udid, allowControl: allowControl,
                              expiresAt: exp, localURL: localURL, lanURL: lanURL)
        lock.lock()
        defer { lock.unlock() }
        guard let generation, self.generation === generation else { throw ended }
        scopedLinks[tok] = link
        return link
    }

    public static func parseTTL(_ raw: String?) -> TimeInterval {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return 1800 }
        if let plain = Double(raw) { return plain.isFinite ? max(30, plain) : 1800 }
        let low = raw.lowercased()
        let mult: Double
        let numPart: Substring
        if low.hasSuffix("d") { mult = 86400; numPart = low.dropLast() }
        else if low.hasSuffix("h") { mult = 3600; numPart = low.dropLast() }
        else if low.hasSuffix("m") { mult = 60; numPart = low.dropLast() }
        else if low.hasSuffix("s") { mult = 1; numPart = low.dropLast() }
        else { return 1800 }
        guard let n = Double(numPart.trimmingCharacters(in: .whitespaces)), (n * mult).isFinite else { return 1800 }
        return max(30, n * mult)
    }

    /// The lifetime that a command gives: a whole number of seconds, or one with a unit. Other text gives nil, because a
    /// person who types it must see the mistake. The hub itself takes the default for such text.
    package static func linkSeconds(_ text: String) -> Int? {
        guard text.wholeMatch(of: #/[0-9]+ ?[smhd]?/#) != nil else { return nil }
        let factor = switch text.last {
        case "m": 60
        case "h": 3_600
        case "d": 86_400
        default: 1
        }
        guard let number = Int(text.prefix(while: \.isNumber)) else { return nil }
        let (seconds, overflow) = number.multipliedReportingOverflow(by: factor)
        return !overflow && (30...604_800).contains(seconds) ? seconds : nil
    }

    private func mcpSession(owner clean: String, generation: CancellationFlag) -> (GestureMCPServer, DispatchQueue)? {
        lock.lock()
        defer { lock.unlock() }
        guard self.generation === generation else { return nil }
        let queue = ownerQueues[clean] ?? DispatchQueue(label: "gesturehub.webhub.mcp")
        ownerQueues[clean] = queue
        if let hit = mcpServers[clean] { return (hit, queue) }
        let h = hub
        let srv = GestureMCPServer(
            hub: h,
            owner: clean,
            list: .simulator,
            store: store,
            connection: .init(pid: getpid(), identity: AgentIdentity(
                agentName: clean, provider: "remote-http", sessionID: "webhub-\(clean)")),
            heartbeat: false, controllerFactory: controllerFactory
        )
        mcpServers[clean] = srv
        return (srv, queue)
    }

    private func ensureHub() throws -> SimulatorHub {
        lock.lock()
        if let existing = hub {
            lock.unlock()
            return existing
        }
        lock.unlock()
        let created = try SimulatorHub()
        lock.lock()
        hub = created
        lock.unlock()
        return created
    }

    // Keep the old session reachable by stop() until the last restart command has returned.
    func discardController(for udid: String, generation: CancellationFlag) {
        let old = lock.withLock { () -> DeviceController? in
            guard self.generation === generation else { return nil }
            return controllers.removeValue(forKey: udid.uppercased())
        }
        old?.closeInput()
    }

    func controller(for udid: String) throws -> DeviceController {
        let udid = udid.uppercased()
        let (cached, generation) = lock.withLock { (controllers[udid], self.generation) }
        if let cached, cached.session.isBooted { return cached }
        let c = try controllerFactory?(udid) ?? ensureHub().controller(udid: udid)
        lock.lock()
        guard let generation, generation === self.generation else {
            lock.unlock()
            c.closeInput()
            throw CancellationError()
        }
        controllers[udid] = c
        lock.unlock()
        return c
    }

    // MARK: - HTTP Connection Handling

    var didAcceptConnection: (() -> Void)?

    private func handleConnection(_ conn: NWConnection, generation: CancellationFlag) {
        didAcceptConnection?()
        conn.start(queue: serverQueue)
        readHTTPRequest(conn: conn, buffer: Data(), generation: generation)
    }

    private func readHTTPRequest(conn: NWConnection, buffer: Data, generation: CancellationFlag) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] chunk, _, isComplete, error in
            guard let self, !generation.isCancelled else { conn.cancel(); return }
            var acc = buffer
            if let chunk { acc.append(chunk) }
            if let headerEnd = acc.range(of: Data("\r\n\r\n".utf8)) {
                let headerData = acc[..<headerEnd.lowerBound]
                guard headerData.count <= Self.largestHeader, let headerStr = String(data: headerData, encoding: .utf8),
                      let contentLength = Self.parseContentLength(headerStr) else {
                    self.sendJSON(conn, status: 400, ["ok": false, "error": "Invalid HTTP headers"])
                    return
                }
                let bodyStart = headerEnd.upperBound
                if acc.count - bodyStart >= contentLength {
                    let body = acc.subdata(in: bodyStart..<(bodyStart + contentLength))
                    self.dispatchHTTP(conn: conn, header: headerStr, body: body, generation: generation)
                    return
                }
            } else if acc.count > Self.largestHeader + 3 {
                // Three bytes of the end mark may be there already. Nobody has shown a token yet, so keep no more.
                self.sendJSON(conn, status: 400, ["ok": false, "error": "Invalid HTTP headers"])
                return
            }
            if isComplete || error != nil {
                conn.cancel()
                return
            }
            self.readHTTPRequest(conn: conn, buffer: acc, generation: generation)
        }
    }

    private static let largestHeader = 65_536

    static func parseContentLength(_ header: String) -> Int? {
        var length: Int?
        for line in header.split(separator: "\r\n").dropFirst() {
            let parts = line.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, !parts[0].isEmpty,
                  parts[0].utf8.allSatisfy({ (33...126).contains($0) }),
                  parts[1].utf8.allSatisfy({ $0 == 9 || ($0 >= 32 && $0 != 127) }) else { return nil }
            let name = parts[0].lowercased()
            guard name != "transfer-encoding" else { return nil }
            if name == "content-length" {
                let value = parts[1].trimmingCharacters(in: .whitespaces)
                guard length == nil, value.utf8.allSatisfy({ (48...57).contains($0) }),
                      let count = Int(value), count <= 4_000_000 else { return nil }
                length = count
            }
        }
        return length ?? 0
    }

    static func acceptsHost(_ host: String?, origin: String?, requiresToken: Bool) -> Bool {
        if requiresToken { return true }
        if host == nil { return origin == nil }
        guard let host = host?.lowercased(), !host.isEmpty, host.utf8.allSatisfy({ $0 > 32 && $0 < 127 }),
              !host.contains(where: { "/?#@\\,".contains($0) }) else { return false }
        do {
            let loopback = ["localhost", "127.0.0.1", "[::1]"]
            guard loopback.contains(where: { address in
                if host == address { return true }
                guard host.hasPrefix(address + ":") else { return false }
                let port = host.dropFirst(address.count + 1)
                return port.allSatisfy(\.isNumber) && UInt16(port) != nil
            }) else { return false }
        }
        guard let origin = origin?.lowercased() else { return true }
        return origin == "http://" + host || origin == "https://" + host
    }

    private func dispatchHTTP(conn: NWConnection, header: String, body: Data, generation: CancellationFlag) {
        // A stopped listener has an empty status. Never authorize an old connection against that
        // status or against the settings of a later listener.
        guard let st = lock.withLock({ self.generation === generation ? currentStatus : nil }) else {
            conn.cancel()
            return
        }
        let lines = header.split(separator: "\r\n")
        guard let first = lines.first else { conn.cancel(); return }
        let reqParts = first.split(separator: " ")
        guard reqParts.count >= 2 else { conn.cancel(); return }
        let method = String(reqParts[0])
        let rawTarget = String(reqParts[1])

        guard rawTarget.hasPrefix("/"), let comps = URLComponents(string: "http://localhost" + rawTarget) else {
            sendJSON(conn, status: 400, ["ok": false, "error": "Bad URL"])
            return
        }
        let path = comps.path
        let query = Dictionary((comps.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first })

        // 헤더 파싱 및 토큰/공유 링크 권한 검증
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            let kv = line.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            if kv.count == 2 {
                let key = kv[0].trimmingCharacters(in: .whitespaces).lowercased()
                if ["host", "origin"].contains(key), headers[key] != nil, st.token == nil {
                    sendJSON(conn, status: 400, ["ok": false, "error": "Repeated request authority"])
                    return
                }
                headers[key] = kv[1].trimmingCharacters(in: .whitespaces)
            }
        }
        var supplied = query["token"]
        if supplied == nil {
            if let auth = headers["authorization"], auth.lowercased().hasPrefix("bearer ") {
                supplied = String(auth.dropFirst(7)).trimmingCharacters(in: .whitespaces)
            } else if let xtok = headers["x-gesturehub-token"] {
                supplied = xtok
            }
        }

        guard !generation.isCancelled else { conn.cancel(); return }
        guard Self.acceptsHost(headers["host"], origin: method == "POST" || headers["host"] == nil ? headers["origin"] : nil,
                               requiresToken: st.token != nil) else {
            sendJSON(conn, status: 403, ["ok": false, "error": "Host or Origin refused. Start the hub with a token to use another host name."])
            return
        }
        let authScope: AuthScope
        if let sup = supplied, sup.hasPrefix("ghs_") {
            lock.lock()
            let link = self.generation === generation ? scopedLinks[sup] : nil
            lock.unlock()
            guard let link else {
                sendJSON(conn, status: 401, ["ok": false, "error": "Invalid share link"])
                return
            }
            if Date() > link.expiresAt {
                lock.lock()
                scopedLinks.removeValue(forKey: sup)
                lock.unlock()
                sendJSON(conn, status: 401, ["ok": false, "error": "Share link expired"])
                return
            }
            authScope = .scoped(udid: link.udid, allowControl: link.allowControl)
        } else if let requiredToken = st.token {
            guard supplied == requiredToken else {
                if path == "/" {
                    sendHTML(conn, Self.authPromptHTML)
                } else {
                    sendJSON(conn, status: 401, ["ok": false, "error": "Unauthorized token"])
                }
                return
            }
            authScope = .full
        } else {
            authScope = .full
        }

        let owner = headers["x-gesturehub-owner"].map { $0.removingPercentEncoding ?? $0 }
        switch (method, path) {
        case ("GET", "/"):
            sendHTML(conn, Self.consoleHTML)
        case ("GET", "/api/status"):
            var data: [String: Any] = ["ok": true, "host": st.host, "port": Int(st.port)]
            if case .full = authScope {
                data["localURL"] = st.localURL
                data["lanURL"] = st.lanURL ?? NSNull()
            }
            sendJSON(conn, status: 200, data)
        case ("GET", "/api/devices"):
            handleListDevices(conn, scope: authScope)
        case ("GET", "/api/frame"):
            handleFrame(conn, query: query, scope: authScope)
        case ("GET", "/api/screenshot"):
            handleScreenshotPNG(conn, query: query, scope: authScope, requiresToken: st.token != nil, headers: headers, caller: owner == nil ? .web : .remote)
        case ("POST", "/api/action"):
            handleAction(conn, body: body, scope: authScope, owner: owner, cancel: generation)
        case ("POST", "/api/link"):
            guard case .full = authScope else {
                sendJSON(conn, status: 403, ["ok": false, "error": "Full access required to issue share links"])
                return
            }
            handleCreateLink(conn, body: body, caller: owner == nil ? .web : .remote, status: st, generation: generation)
        case ("POST", "/api/mcp"):
            guard case .full = authScope else {
                sendJSON(conn, status: 403, ["ok": false, "error": "Full access required for MCP"])
                return
            }
            let name = owner.flatMap { $0.isEmpty ? nil : $0 } ?? "remote-mcp"
            guard let message = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else {
                sendJSON(conn, status: 400, ["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "Parse error"]])
                return
            }
            if message["method"] as? String == "gesturehub/close" {
                let server = lock.withLock { self.generation === generation ? mcpServers.removeValue(forKey: name) : nil }
                DispatchQueue.global().async { [self] in
                    server?.closeConnection()
                    sendJSON(conn, status: 200, ["ok": true])
                }
                return
            }
            // A queued call belongs to this connection even if the owner closes and reconnects.
            guard let (server, queue) = mcpSession(owner: name, generation: generation) else { conn.cancel(); return }
            queue.async { [self] in handleMCP(conn, server: server, message: message) }
            didQueueMCP?(name)
        case ("POST", "/api/v1/exec"):
            handleRemoteExec(conn, body: body, scope: authScope, owner: owner, cancel: generation)
        default:
            sendJSON(conn, status: 404, ["ok": false, "error": "Not found"])
        }
    }

    func checkDeviceAllowed(_ udid: String, scope: AuthScope, needsControl: Bool) -> String? {
        if case .scoped(let allowedUDID, let allowControl) = scope {
            if needsControl && !allowControl {
                return "Read-only share link. Ask the person for a link with control."
            }
            if let allowedUDID, allowedUDID.caseInsensitiveCompare(udid) != .orderedSame {
                return "Share link is scoped to device \(allowedUDID)"
            }
        }
        return nil
    }

    private struct OutsideLink: LocalizedError {
        var errorDescription: String? { "Simulator outside this share link." }
    }

    /// The request names no simulator, or not one alone. The caller has to repair the request.
    private struct WrongTarget: LocalizedError {
        let errorDescription: String?
    }

    /// null and an empty text mean "not given". Another type is an error: without it the hub would choose a simulator.
    private static func target(in json: [String: Any]) throws -> String? {
        guard let value = json["udid"], !(value is NSNull) else { return nil }
        guard let text = value as? String else { throw WrongTarget(errorDescription: "udid must be text.") }
        return text.isEmpty ? nil : text
    }

    private func resolve(_ raw: String, scope: AuthScope, changing: Bool, caller: SimulatorCaller) throws -> String {
        if controllerFactory != nil && inventory == nil {
            if checkDeviceAllowed(raw, scope: scope, needsControl: false) != nil { throw OutsideLink() }
            return raw
        }
        let all = try devices()
        if case .scoped(let id?, _) = scope {
            guard let hit = all.first(where: { $0.udid == id }),
                  [hit.udid, hit.name].contains(where: { $0.caseInsensitiveCompare(raw) == .orderedSame }) else { throw OutsideLink() }
            return id
        }
        do {
            return try resolveSimulator(raw, in: all, changing: changing, caller: caller).udid
        } catch {
            throw WrongTarget(errorDescription: error.localizedDescription)
        }
    }

    private func handleListDevices(_ conn: NWConnection, scope: AuthScope) {
        var all: [GHSimDeviceInfo]
        let view: (leases: [DeviceLease], protected: Set<String>)
        do {
            view = try store.view()
            all = try devices()
        } catch {
            sendJSON(conn, status: 500, ["ok": false, "error": error.localizedDescription])
            return
        }
        if case .scoped(let allowedUDID?, _) = scope {
            all = all.filter { $0.udid.caseInsensitiveCompare(allowedUDID) == .orderedSame }
        }
        let bootedUDIDs = all.filter(\.isBooted).map(\.udid)
        let fleet = inventory == nil ? SimulatorTelemetry.shared.summary(bootedUDIDs: bootedUDIDs, maxAge: 1.0) : SimulatorFleetSummary()
        let list: [[String: Any]] = all.map { d in
            let m = fleet.byUDID[d.udid]
            let held = view.leases.first { $0.udid == d.udid.uppercased() }
            return [
                "in_use": held != nil, "protected": view.protected.contains(d.udid.uppercased()),
                "holder": held?.owner ?? "", "purpose": held?.purpose ?? "",
                "udid": d.udid,
                "name": d.name,
                "runtime": d.runtimeName,
                "family": d.productFamily,
                "booted": d.isBooted,
                "frozen": m?.isFrozen ?? false,
                "memoryLabel": m?.memoryLabel ?? "—",
                "cpuLabel": m?.cpuLabel ?? "—",
                "uptime": m?.uptime ?? "—",
                "processes": m?.processCount ?? 0
            ]
        }
        let readOnly: Bool
        if case .scoped(_, let allowControl) = scope { readOnly = !allowControl } else { readOnly = false }
        sendJSON(conn, status: 200, [
            "ok": true,
            "readOnly": readOnly,
            "runningCount": fleet.runningCount,
            "frozenCount": fleet.frozenCount,
            "totalMemory": fleet.totalMemoryLabel,
            "devices": list
        ])
    }

    private func wakeForRead(_ id: String, scope: AuthScope, caller: SimulatorCaller = .web, token: String? = nil) throws {
        if case .scoped(_, false) = scope, paused(id) { throw GestureHubError("Simulator \(id) is paused.") }
        try store.wakeForRead(caller, udid: id, token: token, paused: paused, wake: wake)
    }

    private func resume(_ id: String) throws {
        if paused(id), try !wake(id) { throw GestureHubError("Simulator \(id) is still paused.") }
    }

    private func handleFrame(_ conn: NWConnection, query: [String: String], scope: AuthScope) {
        guard let udid = query["udid"], !udid.isEmpty else {
            sendJSON(conn, status: 400, ["ok": false, "error": "Missing udid"])
            return
        }
        if let denied = checkDeviceAllowed(udid, scope: scope, needsControl: false) {
            sendJSON(conn, status: 403, ["ok": false, "error": denied])
            return
        }
        do {
            let c = try controller(for: udid)
            let maxSide = Int(query["maxSide"] ?? "") ?? 1080
            let jpeg = try c.fastStreamJPEG(maxSide: max(320, min(2160, maxSide)), quality: 0.74)
            let px = c.pixelSize
            let headers = [
                "HTTP/1.1 200 OK",
                "Content-Type: image/jpeg",
                "Content-Length: \(jpeg.count)",
                "Cache-Control: no-store",
                "Referrer-Policy: no-referrer",
                "X-Screen-Width: \(Int(px.width))",
                "X-Screen-Height: \(Int(px.height))",
                "Connection: close",
                "",
                ""
            ].joined(separator: "\r\n")
            var payload = Data(headers.utf8)
            payload.append(jpeg)
            conn.send(content: payload, completion: .contentProcessed { _ in conn.cancel() })
        } catch {
            sendJSON(conn, status: 500, ["ok": false, "error": error.localizedDescription])
        }
    }

    private func bootedTarget(in devices: [GHSimDeviceInfo], needsControl: Bool) throws -> String? {
        let view = try store.view()
        let busy = view.protected.union(view.leases.map(\.udid))
        let booted = devices.filter(\.isBooted)
        let free = booted.first { !busy.contains($0.udid.uppercased()) }
        return (free ?? (needsControl ? nil : booted.first))?.udid
    }

    private func handleScreenshotPNG(_ conn: NWConnection, query: [String: String], scope: AuthScope,
                                     requiresToken: Bool, headers: [String: String], caller: SimulatorCaller) {
        do {
            let source = headers["x-gesturehub-lease"].map {
                WebRequest.Lease(token: $0, inherited: headers["x-gesturehub-lease-default"] == "1")
            }
            let supplied = try source.flatMap { input -> DeviceLease? in
                if let lease = try store.view().leases.first(where: { $0.token == input.token }) { return lease }
                if !input.inherited { throw LeaseError.unknownToken(input.token) }
                return nil
            }
            let udid: String
            if let raw = query["udid"], !raw.isEmpty {
                udid = try resolve(raw, scope: scope, changing: false, caller: caller)
            } else if let lease = supplied {
                udid = lease.udid
            } else if let fallback = query["default_udid"], !fallback.isEmpty {
                udid = try resolve(fallback, scope: scope, changing: false, caller: caller)
            } else if case .scoped(let id?, _) = scope {
                udid = id
            } else if source != nil, let first = try bootedTarget(in: devices(), needsControl: false) {
                udid = first
            } else {
                sendJSON(conn, status: 400, ["ok": false, "error": "Missing udid"])
                return
            }
            guard checkDeviceAllowed(udid, scope: scope, needsControl: false) == nil else { throw OutsideLink() }
            if !requiresToken {
                if let supplied, supplied.udid != udid.uppercased(), source?.inherited == false {
                    throw LeaseError.wrongDevice(token: supplied.token, leased: supplied.udid, requested: udid)
                }
                guard !paused(udid) else { throw GestureHubError("Simulator \(udid) is paused.") }
            } else {
                let selected = try source?.select(.read, target: udid, store: store)
                try wakeForRead(udid, scope: scope, caller: caller, token: selected)
            }
            let c = try controller(for: udid)
            let png = try c.screenshotPNG()
            let headers = [
                "HTTP/1.1 200 OK",
                "Content-Type: image/png",
                "X-GestureHub-UDID: \(udid)",
                "Content-Length: \(png.count)",
                "Cache-Control: no-store",
                "Referrer-Policy: no-referrer",
                "Connection: close",
                "",
                ""
            ].joined(separator: "\r\n")
            var payload = Data(headers.utf8)
            payload.append(png)
            conn.send(content: payload, completion: .contentProcessed { _ in conn.cancel() })
        } catch {
            sendJSON(conn, status: Self.status(error), ["ok": false, "error": error.localizedDescription])
        }
    }

    private func handleCreateLink(_ conn: NWConnection, body: Data, caller: SimulatorCaller, status: Status,
                                  generation: CancellationFlag) {
        let body = body.isEmpty ? Data("{}".utf8) : body
        guard let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              json["udid"] == nil || json["udid"] is NSNull || json["udid"] is String else {
            sendJSON(conn, status: 400, ["ok": false, "error": "Expected a link request with an optional simulator identifier."])
            return
        }
        // `as? Bool` also takes the number 1. A wrong value must not give a link with control.
        let control = json["control"] ?? false
        guard control is NSNull || CFGetTypeID(control as CFTypeRef) == CFBooleanGetTypeID() else {
            sendJSON(conn, status: 400, ["ok": false, "error": "control must be true or false."])
            return
        }
        let udid = json["udid"] as? String
        let allowControl = (control as? Bool) ?? false
        let seconds = (json["ttl"] as? NSNumber).flatMap { CFGetTypeID($0) == CFBooleanGetTypeID() ? nil : $0.stringValue }
        let ttl = Self.parseTTL(json["ttl"] as? String ?? seconds)
        do {
            let link = try createScopedLink(udid: udid, allowControl: allowControl, ttlSeconds: ttl, caller: caller,
                                            status: status, generation: generation)
            sendJSON(conn, status: 200, [
                "ok": true,
                "token": link.token,
                "udid": link.udid ?? NSNull(),
                "allowControl": link.allowControl,
                "expiresAt": ISO8601DateFormatter().string(from: link.expiresAt),
                "localURL": link.localURL,
                "lanURL": link.lanURL ?? NSNull()
            ])
        } catch {
            sendJSON(conn, status: 400, ["ok": false, "error": error.localizedDescription])
        }
    }

    private func handleMCP(_ conn: NWConnection, server: GestureMCPServer, message: [String: Any]) {
        if let reply = server.handleRequest(message) {
            sendJSON(conn, status: 200, reply)
        } else {
            // Notification message (no reply payload needed)
            sendJSON(conn, status: 200, ["ok": true])
        }
    }

    package static let lifecycle: Set<String> = ["boot", "shutdown", "restart", "freeze", "thaw"]

    static func scopeError(command: String, scope: AuthScope) -> String? {
        if case .scoped = scope, command == "fidelity" { return "Graphics quality applies to all simulators." }
        if case .scoped(let id?, _) = scope,
           ["telemetry", "frozen", "pairs"].contains(command) || command.hasPrefix("saved_") || command.hasPrefix("pool_") {
            return "This command is outside the share link for \(id)."
        }
        return nil
    }

    static func force(_ json: [String: Any], remote: Bool, scope: AuthScope) throws -> Bool {
        guard let value = json["force"] else { return false }
        guard let flag = value as? NSNumber, CFGetTypeID(flag) == CFBooleanGetTypeID() else {
            throw GestureHubError("force must be true or false.")
        }
        guard flag.boolValue else { return false }
        guard case .full = scope, !remote else { throw GestureHubError("Only the person at the hub can force a takeover.") }
        return true
    }

    func lifecycle(_ op: String, udid: String, caller: SimulatorCaller, force: Bool, token: String? = nil, owner: String? = nil,
                   cancel: CancellationFlag) throws -> [String: Any] {
        try store.withAccess(caller, devices: [udid], intent: .operate, token: token, force: force,
                             owner: owner ?? "web", purpose: op, cancel: cancel) { _ in
            switch op {
            case "boot":
                try SimulatorLifecycle.boot(udid: udid, cancel: cancel)
                return ["ok": true, "message": "Booted"]
            case "shutdown":
                defer { discardController(for: udid, generation: cancel) }
                try SimulatorLifecycle.shutdown(udid: udid)
                return ["ok": true, "message": "Stopped"]
            case "restart":
                defer { discardController(for: udid, generation: cancel) }
                if try ensureHub().isBooted(udid: udid) {
                    try SimulatorLifecycle.restart(controller: controller(for: udid), cancel: cancel)
                } else {
                    try SimulatorLifecycle.restart(udid: udid, cancel: cancel)
                }
                return ["ok": true, "message": "Restarted"]
            case "freeze", "thaw":
                let manager = SimulatorFreezeManager.shared
                let report = try op == "freeze" ? manager.freeze(udid: udid) : manager.thaw(udid: udid)
                return ["ok": true, "frozen": report.frozen, "elapsedMs": report.elapsedMs, "processes": report.affectedProcesses]
            default: throw GestureHubError("Unknown lifecycle command")
            }
        }
    }

    private func handleRemoteExec(_ conn: NWConnection, body: Data, scope: AuthScope, owner: String?, cancel: CancellationFlag) {
        guard let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
              let cmd = json["cmd"] as? String else {
            sendJSON(conn, status: 400, ["ok": false, "error": "Missing cmd"])
            return
        }
        let readOnlyCmds: Set<String> = ["devices", "telemetry", "frozen", "ocr", "ax", "ax_audit", "ps", "net_log", "net_mock_list", "saved_list", "pool_status", "pairs"]
        let needsControl = !readOnlyCmds.contains(cmd)
        if case .scoped(_, let allowControl) = scope, needsControl && !allowControl {
            sendJSON(conn, status: 403, ["ok": false, "error": "Read-only share link"])
            return
        }

        if let denied = Self.scopeError(command: cmd, scope: scope) {
            sendJSON(conn, status: 403, ["ok": false, "error": denied])
            return
        }
        do {
            let source = try WebRequest.lease(json)
            let use: CommandLease.Use = cmd == "pool_down" ? .poolDown : (needsControl ? .operate : .read)
            let token = try source?.select(use, store: store)
            let caller: SimulatorCaller = owner != nil ? .remote : .web
            func targetUDID(requireBooted: Bool = true) throws -> String {
                let all = try devices()
                let id: String
                if let raw = try Self.target(in: json) {
                    id = try resolve(raw, scope: scope, changing: needsControl, caller: owner != nil ? .remote : .web)
                } else if let token {
                    guard let held = try store.checkedLease(token: token) else { throw LeaseError.unknownToken(token) }
                    id = held.udid
                } else if !needsControl, let fallback = source?.defaultUDID {
                    id = try resolve(fallback, scope: scope, changing: false, caller: owner == nil ? .web : .remote)
                } else if case .scoped(let allowedUDID?, _) = scope {
                    id = allowedUDID
                } else {
                    guard requireBooted, let hit = try bootedTarget(in: all, needsControl: needsControl) else {
                        throw GestureHubError("No target simulator specified. " + caller.listCure)
                    }
                    id = hit
                }
                guard checkDeviceAllowed(id, scope: scope, needsControl: needsControl) == nil else { throw OutsideLink() }
                guard all.contains(where: { $0.udid == id }) else { throw GestureHubError("Simulator no longer available.") }
                return id
            }
            let fields = try WebRequest.read(cmd, json)
            let force = try Self.force(json, remote: owner != nil, scope: scope)
            if Self.lifecycle.contains(cmd) {
                let id = try targetUDID(requireBooted: cmd == "freeze")
                let answer = try lifecycle(cmd, udid: id, caller: caller, force: force, token: token, owner: owner, cancel: cancel)
                sendJSON(conn, status: 200, answer)
                return
            }
            if !WebRequest.deviceCommands.contains(cmd) {
                let arguments = fields
                let udid = try targetUDID(requireBooted: !WebRequest.worksWhenOff.contains(cmd))
                func execute() throws -> [String: Any] {
                    try run(cmd, arguments, udid: udid, isBooted: devices().contains { $0.udid == udid && $0.isBooted }, cancel: cancel)
                }
                let answer: [String: Any]
                if needsControl {
                    answer = try store.withAccess(caller, devices: [udid], token: token, owner: owner ?? "web", purpose: cmd, cancel: cancel) { _ in
                        try resume(udid)
                        return try execute()
                    }
                } else {
                    let selected = try source?.select(.read, target: udid, store: store)
                    try wakeForRead(udid, scope: scope, caller: caller, token: selected)
                    answer = try execute()
                }
                sendJSON(conn, status: 200, answer.merging(["ok": true]) { $1 })
                return
            }
            switch cmd {
            case "pairs":
                sendJSON(conn, status: 200, ["ok": true, "pairs": GestureMCPServer.jsonObject(try SimulatorPairing.listPairs())])
            case "telemetry":
                let booted = try devices().filter(\.isBooted)
                let fleet = SimulatorTelemetry.shared.summary(bootedUDIDs: booted.map(\.udid), maxAge: 0)
                sendJSON(conn, status: 200, [
                    "ok": true, "running": fleet.runningCount, "frozen": fleet.frozenCount,
                    "totalMemoryMB": fleet.totalMemoryMB,
                    "devices": booted.map { d -> [String: Any] in
                        let m = fleet.byUDID[d.udid] ?? SimulatorDeviceMetrics(udid: d.udid)
                        return ["udid": d.udid, "name": d.name, "runtime": d.runtimeName, "memoryMB": m.memoryMB,
                                "cpuPercent": m.cpuPercent, "processes": m.processCount, "uptime": m.uptime,
                                "frozen": m.isFrozen, "buffers": m.bufferMode]
                    }
                ])
            case "frozen":
                sendJSON(conn, status: 200, ["ok": true, "frozen": Array(SimulatorFreezeManager.shared.frozenUDIDs()).sorted()])
            case "saved_list":
                let listing = SimulatorSavedStates.listing()
                var result: [String: Any] = ["ok": true, "states": GestureMCPServer.jsonObject(listing.states)]
                if !listing.incomplete.isEmpty { result["incomplete"] = listing.incomplete }
                sendJSON(conn, status: 200, result)
            case "saved_save":
                let id = try targetUDID(requireBooted: false)
                var grant: String?
                let rec = try store.withAccess(caller, devices: [id], token: token, force: force, owner: owner ?? "web", purpose: cmd,
                                               cancel: cancel, granted: { grant = $0.first?.token }) { _ in
                    return try SimulatorSavedStates.save(udid: id, name: fields.require("snapshot"),
                                                  replace: fields.require("overwrite"), hub: ensureHub(), store: store, token: grant,
                                                  beforeShutdown: { discardController(for: $0, generation: cancel) }, cancel: cancel)
                }
                sendJSON(conn, status: 200, ["ok": true, "saved": GestureMCPServer.jsonObject(rec)])
            case "saved_restore":
                let stateName = try SimulatorSavedStates.checkedName(fields.require("snapshot"))
                let out = try SimulatorSavedStates.restoreChecked(name: stateName, destination: fields.value("to_udid"),
                    replace: fields.require("overwrite"), bootAfter: fields.require("boot"), hub: ensureHub(),
                    store: store, caller: caller, force: force, token: token, owner: owner ?? "web",
                    beforeRestore: { discardController(for: $0, generation: cancel) }, cancel: cancel)
                sendJSON(conn, status: 200, ["ok": true, "udid": out, "state": stateName])
            case "saved_delete":
                let name = try SimulatorSavedStates.checkedName(fields.require("snapshot"))
                try SimulatorSavedStates.delete(name: name)
                sendJSON(conn, status: 200, ["ok": true, "deleted": name])
            case "pool_status":
                let st = WarmPoolManager.status(hub: try ensureHub(), store: store)
                sendJSON(conn, status: 200, ["ok": true, "pool": GestureMCPServer.jsonObject(st)])
            case "pool_up":
                let q = try DeviceQuery(name: fields.value("name"), runtime: fields.value("runtime"), family: fields.value("family"))
                let st = try WarmPoolManager.up(count: fields.require("pool_size"), query: q, owner: owner ?? "web", hub: ensureHub(), store: store, cancel: cancel)
                sendJSON(conn, status: 200, ["ok": true, "pool": GestureMCPServer.jsonObject(st)])
            case "pool_take":
                let q = try DeviceQuery(name: fields.value("name"), runtime: fields.value("runtime"), family: fields.value("family"))
                let name: String = try fields.require("owner")
                let identity = AgentIdentity(agentName: name, provider: "remote-http", sessionID: name)
                let ttl: TimeInterval = try fields.require("ttl_seconds")
                let lease = try takePoolMember?(q, name, identity, ttl) ?? WarmPoolManager.take(
                    query: q, owner: name, identity: identity, ttl: ttl, hub: ensureHub(), store: store, cancel: cancel)
                sendJSON(conn, status: 200, ["ok": true, "lease": GestureMCPServer.leaseJSON(lease)])
            case "pool_release":
                let token: String? = try fields.value("token")
                let given: String? = try fields.value("udid")
                guard (token?.isEmpty == false && given == nil && !force) ||
                        (token == nil && force && given != nil) else {
                    throw GestureHubError("Give token only, or udid with force.")
                }
                let id = force ? try targetUDID(requireBooted: false) : nil
                let rel = try WarmPoolManager.release(token: token, udid: id, force: force, store: store)
                sendJSON(conn, status: 200, ["ok": true, "released": rel ?? NSNull()])
            case "pool_down":
                let n = try WarmPoolManager.down(deleteDevices: fields.require("delete"), hub: ensureHub(), store: store,
                                                 caller: caller, token: token, inherited: source?.inherited == true, force: force, owner: owner, cancel: cancel)
                sendJSON(conn, status: 200, ["ok": true, "stopped": n])
            default:
                sendJSON(conn, status: 400, ["ok": false, "error": "Unknown remote cmd: \(cmd)"])
            }
        } catch {
            sendJSON(conn, status: Self.status(error), ["ok": false, "error": error.localizedDescription])
        }
    }

    /// 400 for wrong input, which is found before anything happens.
    private static func status(_ error: any Error) -> Int {
        if error is OutsideLink || error.localizedDescription.contains("is protected") { return 403 }
        return error is InputError || error is WrongTarget ? 400 : 500
    }

    private func handleAction(_ conn: NWConnection, body: Data, scope: AuthScope, owner: String?, cancel: CancellationFlag) {
        guard let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
              let op = json["op"] as? String else {
            sendJSON(conn, status: 400, ["ok": false, "error": "Invalid JSON body"])
            return
        }
        do {
            let token = try WebRequest.lease(json)?.select(.operate, store: store)
            let id: String
            if let raw = try Self.target(in: json) {
                id = try resolve(raw, scope: scope, changing: true, caller: owner != nil ? .remote : .web)
            } else if let token, let lease = try store.checkedLease(token: token) {
                id = lease.udid
            } else {
                sendJSON(conn, status: 400, ["ok": false, "error": "Give a simulator or a valid lease."])
                return
            }
            if let denied = checkDeviceAllowed(id, scope: scope, needsControl: true) {
                sendJSON(conn, status: 403, ["ok": false, "error": denied])
                return
            }
            let caller: SimulatorCaller = owner != nil ? .remote : .web
            if Self.lifecycle.contains(op) {
                _ = try WebRequest.read(op, json)
                let force = try Self.force(json, remote: owner != nil, scope: scope)
                sendJSON(conn, status: 200, try lifecycle(op, udid: id, caller: caller, force: force, token: token, owner: owner, cancel: cancel))
                return
            }
            guard WebRequest.actions.contains(op) else {
                sendJSON(conn, status: 400, ["ok": false, "error": "Unknown op: \(op)"])
                return
            }
            let arguments = try WebRequest.read(op, json)
            try store.withAccess(caller, devices: [id], token: token, owner: owner ?? "web", purpose: op, cancel: cancel) { _ in
                try resume(id)
                try play(op, arguments, on: controller(for: id), cancel: cancel)
            }
            if cancel.isCancelled {
                if op == "rotate" { throw GestureHubError("Cancelled after sending the rotation") }
                throw CancellationError()
            }
            sendJSON(conn, status: 200, ["ok": true])
        } catch {
            sendJSON(conn, status: Self.status(error), ["ok": false, "error": error.localizedDescription])
        }
    }

    private func sendJSON(_ conn: NWConnection, status: Int, _ obj: [String: Any]) {
        let data = (JSONSerialization.isValidJSONObject(obj) ? try? JSONSerialization.data(withJSONObject: obj) : nil) ?? Data("{}".utf8)
        let statusText = status == 200 ? "OK" : (status == 401 ? "Unauthorized" : "Error")
        let hdr = [
            "HTTP/1.1 \(status) \(statusText)",
            "Content-Type: application/json; charset=utf-8",
            "Content-Length: \(data.count)",
            "Cache-Control: no-store",
            "Referrer-Policy: no-referrer",
            "Connection: close",
            "",
            ""
        ].joined(separator: "\r\n")
        var payload = Data(hdr.utf8)
        payload.append(data)
        conn.send(content: payload, completion: .contentProcessed { _ in conn.cancel() })
    }

    private func sendHTML(_ conn: NWConnection, _ html: String) {
        let data = Data(html.utf8)
        let hdr = [
            "HTTP/1.1 200 OK",
            "Content-Type: text/html; charset=utf-8",
            "X-Frame-Options: DENY",
            "Content-Length: \(data.count)",
            "Cache-Control: no-store",
            "Referrer-Policy: no-referrer",
            "Connection: close",
            "",
            ""
        ].joined(separator: "\r\n")
        var payload = Data(hdr.utf8)
        payload.append(data)
        conn.send(content: payload, completion: .contentProcessed { _ in conn.cancel() })
    }

    private static func generateToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 18)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func primaryLANAddress() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(first) }
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let cur = ptr {
            let flags = Int32(cur.pointee.ifa_flags)
            if (flags & (IFF_UP | IFF_RUNNING)) == (IFF_UP | IFF_RUNNING), (flags & IFF_LOOPBACK) == 0,
               let addr = cur.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) {
                let name = String(cString: cur.pointee.ifa_name)
                if name.hasPrefix("en") || name.hasPrefix("utun") || name.hasPrefix("bridge") {
                    var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                        let ip = String(cString: host)
                        if !ip.hasPrefix("169.254.") { return ip }
                    }
                }
            }
            ptr = cur.pointee.ifa_next
        }
        return nil
    }

    private static let authPromptHTML = """
    <!DOCTYPE html><html lang="ko"><head><meta charset="utf-8"/><title>GestureHub Web Hub</title>
    <style>body{margin:0;background:#0d0e11;color:#eef1f6;font-family:system-ui,-apple-system,sans-serif;display:grid;place-items:center;height:100vh}
    form{background:#161920;border:1px solid #282e3c;padding:24px;border-radius:14px;width:340px;display:flex;flex-direction:column;gap:12px}
    input{background:#0c0e13;border:1px solid #2d3446;color:#fff;padding:10px;border-radius:8px}
    button{background:#3b82f6;color:#fff;border:0;padding:10px;border-radius:8px;font-weight:600;cursor:pointer}</style></head>
    <body><form onsubmit="event.preventDefault();location.search='?token='+encodeURIComponent(document.getElementById('t').value)">
    <h3 style="margin:0">GestureHub Web Hub</h3><p style="margin:0;font-size:13px;color:#94a3b8">접근 토큰을 입력하세요 (Linux / Windows / 원격 브라우저)</p>
    <input id="t" type="password" placeholder="Access Token" autofocus required/><button type="submit">연결</button></form></body></html>
    """

    static let consoleHTML = """
    <!DOCTYPE html>
    <html lang="ko">
    <head>
    <meta charset="utf-8"/>
    <meta name="viewport" content="width=device-width,initial-scale=1"/>
    <title>GestureHub Web Hub</title>
    <style>
      :root{--bg:#0e0f12;--panel:#15171c;--border:#242832;--text:#eceff4;--muted:#8b93a5;--accent:#3b82f6;--ok:#22c55e;--ice:#38bdf8}
      *{box-sizing:border-box}
      body{margin:0;background:var(--bg);color:var(--text);font-family:system-ui,-apple-system,Segoe UI,Roboto,sans-serif;height:100vh;display:grid;grid-template-columns:250px 1fr 310px;grid-template-rows:48px 1fr}
      header{grid-column:1/-1;background:var(--panel);border-bottom:1px solid var(--border);display:flex;align-items:center;justify-content:space-between;padding:0 16px;font-size:13px}
      aside.left{background:var(--panel);border-right:1px solid var(--border);display:flex;flex-direction:column;overflow:hidden}
      .dev-list{flex:1;overflow-y:auto;padding:8px}
      .dev-item{padding:9px 10px;border-radius:8px;cursor:pointer;margin-bottom:4px;font-size:12.5px;display:flex;align-items:center;justify-content:space-between}
      .dev-item:hover{background:#1d2028}
      .dev-item.active{background:#212737;border:1px solid #33415c}
      .dot{width:8px;height:8px;border-radius:50%;background:#52525b;display:inline-block;margin-right:7px}
      .dot.on{background:var(--ok)}
      .dot.ice{background:var(--ice)}
      main{display:flex;align-items:center;justify-content:center;gap:14px;position:relative;overflow:hidden;background:#0b0c0f}
      .bezel{background:#050507;border:2px solid #3a3f4b;border-radius:38px;padding:10px;box-shadow:0 24px 60px rgba(0,0,0,.65);max-height:86vh;display:flex}
      #screen{max-height:82vh;max-width:58vw;border-radius:28px;cursor:crosshair;user-select:none;-webkit-user-drag:none;display:block}
      .dock{display:flex;flex-direction:column;gap:8px}
      .pill{background:#181b22;border:1px solid var(--border);border-radius:18px;padding:6px;display:flex;flex-direction:column;gap:4px}
      .pill button{width:34px;height:32px;border:0;border-radius:10px;background:transparent;color:var(--text);cursor:pointer;font-size:14px}
      .pill button:hover{background:#262b36}
      aside.right{background:var(--panel);border-left:1px solid var(--border);padding:14px;overflow-y:auto;font-size:12.5px;display:flex;flex-direction:column;gap:14px}
      .kv{display:grid;grid-template-columns:92px 1fr;row-gap:6px;font-size:12px}
      .kv span:nth-child(odd){color:var(--muted)}
      .btn{background:#222631;border:1px solid var(--border);color:var(--text);padding:6px 10px;border-radius:7px;font-size:12px;cursor:pointer}
      .btn:hover{background:#2c3240}
      .btn.primary{background:var(--accent);border-color:var(--accent);color:#fff}
      .row{display:flex;gap:6px;flex-wrap:wrap}
      input[type=text]{background:#0c0e13;border:1px solid var(--border);color:#fff;padding:7px 9px;border-radius:7px;flex:1;font-size:12px}
      .sec-title{font-size:11px;text-transform:uppercase;letter-spacing:.05em;color:var(--muted);margin-bottom:6px;font-weight:600}
      /* A read-only link shows what it may do: look. The class goes away once the hub allows control. */
      body.read-only .control{display:none}
      #streamErr{position:absolute;bottom:14px;left:14px;right:14px;text-align:center;font-size:12.5px;color:#fca5a5}
      footer.left-foot{padding:10px 12px;border-top:1px solid var(--border);font-size:11.5px;color:var(--muted)}
    </style>
    </head>
    <body class="read-only">
    <header>
      <div><strong>GestureHub</strong> <span style="color:var(--muted)" id="crumb">/ 기기 선택</span></div>
      <div class="row control">
        <button class="btn" onclick="act('freeze')">Freeze (0% CPU)</button>
        <button class="btn" onclick="act('thaw')">Thaw</button>
        <button class="btn" onclick="act('restart')">Restart</button>
        <button class="btn" onclick="act('shutdown')">Stop</button>
      </div>
    </header>
    <aside class="left">
      <div class="dev-list" id="devs"></div>
      <footer class="left-foot" id="fleet">연결 중…</footer>
    </aside>
    <main>
      <div class="bezel"><img id="screen" alt="Simulator"/></div>
      <div id="streamErr" role="status"></div>
      <div class="dock control">
        <div class="pill">
          <button title="홈" onclick="act('button',{button:'home'})">⌂</button>
          <button title="잠금" onclick="act('button',{button:'lock'})">🔒</button>
          <button title="볼륨 +" onclick="act('button',{button:'volumeUp'})">＋</button>
          <button title="볼륨 -" onclick="act('button',{button:'volumeDown'})">－</button>
          <button title="왼쪽 회전" onclick="act('rotate',{direction:'left'})">↺</button>
          <button title="오른쪽 회전" onclick="act('rotate',{direction:'right'})">↻</button>
        </div>
        <div class="pill">
          <button title="1손가락" id="f1" onclick="setFingers(1)">1</button>
          <button title="2손가락" id="f2" onclick="setFingers(2)">2</button>
          <button title="3손가락" id="f3" onclick="setFingers(3)">3</button>
          <button title="핀치 확대" onclick="act('pinch',{scale:1.6})">⊕</button>
          <button title="핀치 축소" onclick="act('pinch',{scale:0.6})">⊖</button>
        </div>
      </div>
    </main>
    <aside class="right">
      <div>
        <div class="sec-title">Telemetry</div>
        <div class="kv" id="kv"></div>
      </div>
      <div class="control">
        <div class="sec-title">Foldable Hinge (Duo)</div>
        <input type="range" min="0" max="180" step="5" value="180" style="width:100%" onchange="act('hinge',{angle:Number(this.value)})"/>
        <div class="row" style="margin-top:6px">
          <button class="btn" onclick="act('hinge',{angle:0})">Closed</button>
          <button class="btn" onclick="act('hinge',{angle:100})">Half open</button>
          <button class="btn" onclick="act('hinge',{angle:180})">Open</button>
        </div>
      </div>
      <div class="control">
        <div class="sec-title">Keyboard Input</div>
        <div class="row">
          <input id="txt" type="text" placeholder="보낼 텍스트 (한/영/이모지)" onkeydown="if(event.key==='Enter')sendTxt()"/>
          <button class="btn primary" onclick="sendTxt()">전송</button>
        </div>
      </div>
      <div class="control">
        <div class="sec-title">Face ID / Touch ID</div>
        <div class="row">
          <button class="btn" onclick="act('biometric',{action:'enroll'})">등록</button>
          <button class="btn" onclick="act('biometric',{action:'match'})">일치 ✓</button>
          <button class="btn" onclick="act('biometric',{action:'nomatch'})">불일치 ✕</button>
        </div>
      </div>
      <div>
        <div class="sec-title">Vision OCR · Profiler · Net Mock</div>
        <div class="row">
          <button class="btn" onclick="runOCR()">Vision OCR</button>
          <button class="btn" onclick="runPS()">프로세스(ps)</button>
          <button class="btn control" onclick="runProfile()">Speedscope</button>
        </div>
        <div class="row control" style="margin-top:6px">
          <input id="mockUrl" type="text" placeholder="Mock URL 패턴 (예: *api*)" />
          <button class="btn" onclick="addMock()">503 Mock</button>
          <button class="btn" onclick="clearMocks()">초기화</button>
        </div>
        <pre id="diagOut" style="margin:8px 0 0;background:#0c0e13;border:1px solid var(--border);border-radius:7px;padding:8px;max-height:170px;overflow:auto;font-size:11px;white-space:pre-wrap;color:#cbd5e1"></pre>
      </div>
    </aside>
    <script>
    const tok = new URLSearchParams(location.search).get('token') || '';
    const hdrs = tok ? {'Content-Type':'application/json','X-GestureHub-Token':tok} : {'Content-Type':'application/json'};
    let cur = '', fingers = 1, downPt = null, streaming = false, devices = [], readOnly = true;
    function setFingers(n){ fingers = n; }
    async function loadDevs(){
      const r = await fetch('/api/devices'+(tok?'?token='+encodeURIComponent(tok):''), {headers:hdrs});
      const d = await r.json();
      if(!d.ok) return;
      devices = d.devices || [];
      readOnly = d.readOnly !== false;
      document.body.classList.toggle('read-only', readOnly);
      document.getElementById('fleet').textContent = `● ${d.runningCount} running · ${d.totalMemory}`;
      if(!cur){
        const b = devices.find(x=>x.booted && !x.protected && !x.in_use) || devices.find(x=>x.booted);
        if(b) cur = b.udid;
      }
      const box = document.getElementById('devs');
      box.replaceChildren();
      for(const x of devices.slice(0,40)){
        const el = document.createElement('div');
        el.className = 'dev-item' + (x.udid===cur?' active':'');
        const dot = x.frozen ? 'ice' : (x.booted ? 'on' : '');
        const name = document.createElement('span'), badge = document.createElement('span');
        badge.className = 'dot ' + dot;
        name.append(badge, x.name);
        const details = document.createElement('span');
        details.style.cssText = 'color:var(--muted);font-size:11px';
        details.textContent = [x.protected && 'Protected', x.in_use && ('In use by ' + x.holder + ' ' + x.purpose),
          x.booted ? x.memoryLabel : x.runtime].filter(Boolean).join(' · ');
        el.append(name, details);
        el.onclick = ()=>{ cur = x.udid; if(!x.booted && !readOnly) act('boot'); loadDevs(); };
        box.appendChild(el);
      }
      const sel = devices.find(x=>x.udid===cur);
      if(sel){
        document.getElementById('crumb').textContent = `/ ${sel.name} · ${sel.runtime} · ${sel.frozen?'Frozen':(sel.booted?'Running':'Stopped')}`;
        const rows = ['Memory', sel.memoryLabel, 'CPU', sel.cpuLabel, 'Up for', sel.uptime,
          'Processes', sel.processes, 'Buffers', 'Shared · IOSurface'];
        document.getElementById('kv').replaceChildren(...rows.map(text => {
          const cell = document.createElement('span'); cell.textContent = String(text); return cell;
        }));
      }
      if(!streaming && sel && sel.booted) streamLoop();
    }
    async function act(op, extra={}){
      if(!cur || readOnly) return;
      const response = await fetch('/api/action'+(tok?'?token='+encodeURIComponent(tok):''), {method:'POST',headers:hdrs,body:JSON.stringify({udid:cur,op,...extra})});
      const result = await response.json();
      if (!result.ok) {
        if (!extra.force && ['boot','shutdown','restart','freeze','thaw'].includes(op) &&
            result.error?.includes('is in use') && confirm(result.error + ' Force takeover and end the current lease?')) {
          return act(op, {...extra, force:true});
        }
        alert(result.error);
      }
      setTimeout(loadDevs, 250);
    }
    function sendTxt(){ const el=document.getElementById('txt'); if(el.value){ act('type',{text:el.value}); el.value=''; } }
    async function execV1(cmd, extra={}){
      const r = await fetch('/api/v1/exec'+(tok?'?token='+encodeURIComponent(tok):''), {method:'POST',headers:hdrs,body:JSON.stringify({cmd,udid:cur,...extra})});
      return await r.json();
    }
    async function runOCR(){
      const out = document.getElementById('diagOut'); out.textContent = 'Vision OCR 분석 중…';
      const d = await execV1('ocr');
      if(!d.ok){ out.textContent = d.error || '실패'; return; }
      out.textContent = `OCR (${(d.elapsedMs||0).toFixed(1)}ms):\n` + (d.items||[]).map(i=>`• ${i.text} (${(i.centerX ?? (i.x + i.width*0.5)).toFixed(2)},${(i.centerY ?? (i.y + i.height*0.5)).toFixed(2)})`).join('\\n');
    }
    async function runPS(){
      const out = document.getElementById('diagOut');
      const d = await execV1('ps');
      if(!d.ok){ out.textContent = d.error || '실패'; return; }
      out.textContent = (d.processes||[]).slice(0,15).map(p=>`${p.pid}  ${p.cpuPercent.toFixed(1)}%  ${p.rssMB.toFixed(0)}MB  ${p.name}`).join('\\n');
    }
    async function runProfile(){
      const out = document.getElementById('diagOut'); out.textContent = 'CPU 샘플링 중 (2초)…';
      const d = await execV1('profile', {target:'SpringBoard', seconds:2, format:'speedscope'});
      if(!d.ok){ out.textContent = d.error || '실패'; return; }
      const blob = new Blob([d.output], {type:'application/json'});
      const a = document.createElement('a'); a.href = URL.createObjectURL(blob); a.download = `${d.processName}.speedscope.json`; a.click();
      out.textContent = `Speedscope 다운로드 완료 (${d.totalSamples} samples)\n` + (d.hotSymbols||[]).slice(0,6).map(s=>`${s.percent}% ${s.symbol}`).join('\\n');
    }
    async function addMock(){
      const u = document.getElementById('mockUrl').value.trim(); if(!u) return;
      const d = await execV1('net_mock_add', {url:u, status:503, body:'{"error":"mocked"}'});
      document.getElementById('diagOut').textContent = d.ok ? `Mock 추가됨: ${u} -> 503` : (d.error||'실패');
    }
    async function clearMocks(){
      const d = await execV1('net_mock_clear');
      document.getElementById('diagOut').textContent = d.ok ? '모든 네트워크 Mock 규칙을 초기화했습니다.' : (d.error||'실패');
    }
    const img = document.getElementById('screen');
    function norm(e){ const r=img.getBoundingClientRect(); return {x:Math.max(0,Math.min(1,(e.clientX-r.left)/r.width)), y:Math.max(0,Math.min(1,(e.clientY-r.top)/r.height))}; }
    img.onpointerdown = e => { downPt = norm(e); };
    img.onpointerup = e => {
      if(!downPt) return;
      const up = norm(e);
      if(Math.hypot(up.x-downPt.x, up.y-downPt.y) < 0.02) act('tap',{x:up.x,y:up.y,fingers});
      else act('drag',{x1:downPt.x,y1:downPt.y,x2:up.x,y2:up.y,fingers});
      downPt = null;
    };
    async function streamLoop(){
      streaming = true;
      while(cur){
        const sel = devices.find(x=>x.udid===cur);
        if(!sel || !sel.booted){ streaming=false; return; }
        let problem = '';
        try{
          const q = `?udid=${encodeURIComponent(cur)}&t=${Date.now()}` + (tok?`&token=${encodeURIComponent(tok)}`:'');
          const r = await fetch('/api/frame'+q);
          if(r.ok){
            const blob = await r.blob();
            const u = URL.createObjectURL(blob);
            const prev = img.dataset.blob;
            img.src = u;
            img.dataset.blob = u;
            if(prev) URL.revokeObjectURL(prev);
          } else {
            const d = await r.json().catch(()=>({}));
            problem = d.error || `HTTP ${r.status}`;
          }
        }catch(e){ problem = 'GestureHub에 연결할 수 없습니다.'; }
        document.getElementById('streamErr').textContent = problem && `화면을 받지 못해 다시 시도합니다: ${problem}`;
        await new Promise(r=>setTimeout(r, problem ? 1000 : 90));
      }
      streaming = false;
    }
    loadDevs();
    setInterval(loadDevs, 2500);
    </script>
    </body></html>
    """
}
