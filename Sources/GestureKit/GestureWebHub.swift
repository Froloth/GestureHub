import Foundation
import CoreGraphics
import Network
import Security
import SimBridge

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

    private enum AuthScope {
        case full
        case scoped(udid: String?, allowControl: Bool)
    }

    private let lock = NSLock()
    private let serverQueue = DispatchQueue(label: "gesturehub.webhub", qos: .userInteractive)
    private var listener: NWListener?
    private var hub: SimulatorHub?
    private var controllers: [String: DeviceController] = [:]
    private var mcpServers: [String: GestureMCPServer] = [:]
    private var scopedLinks: [String: ScopedLink] = [:]
    private var currentStatus = Status()

    public init() {}

    public var status: Status {
        lock.lock()
        defer { lock.unlock() }
        return currentStatus
    }

    @discardableResult
    public func start(host: String = "127.0.0.1", port: UInt16 = 8080, token: String? = nil) throws -> Status {
        stop()
        let simHub = try? SimulatorHub()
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
        newListener.newConnectionHandler = { [weak self] conn in
            self?.handleConnection(conn)
        }
        newListener.start(queue: serverQueue)
        _ = ready.wait(timeout: .now() + 3.0)
        if let startError {
            newListener.cancel()
            throw GestureHubError("웹 허브 시작 실패: \(startError.localizedDescription)")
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
        self.listener = newListener
        self.controllers.removeAll()
        self.currentStatus = st
        lock.unlock()
        return st
    }

    public func stop() {
        lock.lock()
        let old = listener
        listener = nil
        controllers.removeAll()
        mcpServers.removeAll()
        scopedLinks.removeAll()
        currentStatus = Status()
        lock.unlock()
        old?.cancel()
    }

    /// 만료 시간(TTL)과 읽기 전용/조작 권한, 특정 기기 범위를 지정한 공유 링크를 발급한다.
    public func createScopedLink(udid: String? = nil, allowControl: Bool = false, ttlSeconds: TimeInterval = 1800) throws -> ScopedLink {
        let st = self.status
        guard st.running else {
            throw GestureHubError("웹 허브가 실행 중이 아닙니다 (먼저 gesturectl serve 또는 GUI 웹 허브를 켜세요)")
        }
        let tok = "ghs_" + Self.generateToken()
        let exp = Date().addingTimeInterval(max(30, min(86400 * 7, ttlSeconds)))
        let devQuery = (udid?.isEmpty == false) ? "&udid=\(udid!)" : ""
        let localURL = "http://127.0.0.1:\(st.port)/?token=\(tok)\(devQuery)"
        let lanIP = Self.primaryLANAddress()
        let lanURL = (st.host == "127.0.0.1" || st.host == "localhost") ? nil : lanIP.map { "http://\($0):\(st.port)/?token=\(tok)\(devQuery)" }
        let link = ScopedLink(token: tok, udid: udid?.isEmpty == true ? nil : udid, allowControl: allowControl,
                              expiresAt: exp, localURL: localURL, lanURL: lanURL)
        lock.lock()
        scopedLinks[tok] = link
        lock.unlock()
        return link
    }

    public static func parseTTL(_ raw: String?) -> TimeInterval {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return 1800 }
        if let plain = Double(raw) { return max(30, plain) }
        let low = raw.lowercased()
        let mult: Double
        let numPart: Substring
        if low.hasSuffix("d") { mult = 86400; numPart = low.dropLast() }
        else if low.hasSuffix("h") { mult = 3600; numPart = low.dropLast() }
        else if low.hasSuffix("m") { mult = 60; numPart = low.dropLast() }
        else if low.hasSuffix("s") { mult = 1; numPart = low.dropLast() }
        else { return 1800 }
        return max(30, (Double(numPart) ?? 30) * mult)
    }

    private func mcpServer(owner: String) -> GestureMCPServer {
        let clean = owner.isEmpty ? "remote-mcp" : owner
        lock.lock()
        if let hit = mcpServers[clean] {
            lock.unlock()
            return hit
        }
        let h = hub
        lock.unlock()
        let srv = GestureMCPServer(
            hub: h,
            owner: clean,
            legacyTools: false,
            identity: AgentIdentity(agentName: clean, provider: "remote-http", sessionID: "webhub-\(clean)")
        )
        lock.lock()
        mcpServers[clean] = srv
        lock.unlock()
        return srv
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

    private func controller(for udid: String) throws -> DeviceController {
        lock.lock()
        if let cached = controllers[udid], cached.session.isBooted {
            lock.unlock()
            return cached
        }
        lock.unlock()
        let h = try ensureHub()
        let c = try h.controller(udid: udid)
        lock.lock()
        controllers[udid] = c
        lock.unlock()
        return c
    }

    // MARK: - HTTP Connection Handling

    private func handleConnection(_ conn: NWConnection) {
        conn.start(queue: serverQueue)
        readHTTPRequest(conn: conn, buffer: Data())
    }

    private func readHTTPRequest(conn: NWConnection, buffer: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] chunk, _, isComplete, error in
            guard let self else { conn.cancel(); return }
            var acc = buffer
            if let chunk { acc.append(chunk) }
            if let headerEnd = acc.range(of: Data("\r\n\r\n".utf8)) {
                let headerData = acc[..<headerEnd.lowerBound]
                let headerStr = String(data: headerData, encoding: .utf8) ?? ""
                let contentLength = Self.parseContentLength(headerStr)
                let bodyStart = headerEnd.upperBound
                let receivedBody = acc.count - bodyStart
                if receivedBody >= contentLength || isComplete || acc.count > 4_000_000 {
                    let body = acc.subdata(in: bodyStart..<min(acc.count, bodyStart + contentLength))
                    self.dispatchHTTP(conn: conn, header: headerStr, body: body)
                    return
                }
            }
            if isComplete || error != nil || acc.count > 4_000_000 {
                conn.cancel()
                return
            }
            self.readHTTPRequest(conn: conn, buffer: acc)
        }
    }

    private static func parseContentLength(_ header: String) -> Int {
        for line in header.split(separator: "\r\n") {
            let parts = line.split(separator: ":", maxSplits: 1)
            if parts.count == 2 && parts[0].trimmingCharacters(in: .whitespaces).lowercased() == "content-length" {
                return max(0, min(4_000_000, Int(parts[1].trimmingCharacters(in: .whitespaces)) ?? 0))
            }
        }
        return 0
    }

    private func dispatchHTTP(conn: NWConnection, header: String, body: Data) {
        let lines = header.split(separator: "\r\n")
        guard let first = lines.first else { conn.cancel(); return }
        let reqParts = first.split(separator: " ")
        guard reqParts.count >= 2 else { conn.cancel(); return }
        let method = String(reqParts[0])
        let rawTarget = String(reqParts[1])

        guard let comps = URLComponents(string: "http://localhost" + rawTarget) else {
            sendJSON(conn, status: 400, ["ok": false, "error": "Bad URL"])
            return
        }
        let path = comps.path
        let query = Dictionary(uniqueKeysWithValues: (comps.queryItems ?? []).map { ($0.name, $0.value ?? "") })

        // 헤더 파싱 및 토큰/공유 링크 권한 검증
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            let kv = line.split(separator: ":", maxSplits: 1)
            if kv.count == 2 {
                headers[kv[0].trimmingCharacters(in: .whitespaces).lowercased()] = kv[1].trimmingCharacters(in: .whitespaces)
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

        let st = self.status
        let authScope: AuthScope
        if let sup = supplied, sup.hasPrefix("ghs_") {
            lock.lock()
            let link = scopedLinks[sup]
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

        switch (method, path) {
        case ("GET", "/"):
            sendHTML(conn, Self.consoleHTML)
        case ("GET", "/api/status"):
            sendJSON(conn, status: 200, ["ok": true, "host": st.host, "port": Int(st.port), "localURL": st.localURL, "lanURL": st.lanURL ?? NSNull()])
        case ("GET", "/api/devices"):
            handleListDevices(conn, scope: authScope)
        case ("GET", "/api/frame"):
            handleFrame(conn, query: query, scope: authScope)
        case ("GET", "/api/screenshot"):
            handleScreenshotPNG(conn, query: query, scope: authScope)
        case ("POST", "/api/action"):
            handleAction(conn, body: body, scope: authScope)
        case ("POST", "/api/link"):
            guard case .full = authScope else {
                sendJSON(conn, status: 403, ["ok": false, "error": "Full access required to issue share links"])
                return
            }
            handleCreateLink(conn, body: body)
        case ("POST", "/api/mcp"):
            guard case .full = authScope else {
                sendJSON(conn, status: 403, ["ok": false, "error": "Full access required for MCP"])
                return
            }
            handleMCP(conn, headers: headers, body: body)
        case ("POST", "/api/v1/exec"):
            handleRemoteExec(conn, body: body, scope: authScope)
        default:
            sendJSON(conn, status: 404, ["ok": false, "error": "Not found"])
        }
    }

    private func checkDeviceAllowed(_ udid: String, scope: AuthScope, needsControl: Bool) -> String? {
        if case .scoped(let allowedUDID, let allowControl) = scope {
            if needsControl && !allowControl {
                return "Read-only share link (pass --control when generating link to enable input)"
            }
            if let allowedUDID, allowedUDID.caseInsensitiveCompare(udid) != .orderedSame {
                return "Share link is scoped to device \(allowedUDID)"
            }
        }
        return nil
    }

    private func handleListDevices(_ conn: NWConnection, scope: AuthScope) {
        guard let h = try? ensureHub() else {
            sendJSON(conn, status: 200, ["ok": true, "readOnly": false, "runningCount": 0, "frozenCount": 0, "totalMemory": "0 MB", "devices": []])
            return
        }
        var all = h.devices()
        if case .scoped(let allowedUDID?, _) = scope {
            all = all.filter { $0.udid.caseInsensitiveCompare(allowedUDID) == .orderedSame }
        }
        let bootedUDIDs = all.filter(\.isBooted).map(\.udid)
        let fleet = SimulatorTelemetry.shared.summary(bootedUDIDs: bootedUDIDs, maxAge: 1.0)
        let list: [[String: Any]] = all.map { d in
            let m = fleet.byUDID[d.udid]
            return [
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

    private func handleScreenshotPNG(_ conn: NWConnection, query: [String: String], scope: AuthScope) {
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
            let png = try c.screenshotPNG()
            let headers = [
                "HTTP/1.1 200 OK",
                "Content-Type: image/png",
                "Content-Length: \(png.count)",
                "Cache-Control: no-store",
                "Connection: close",
                "",
                ""
            ].joined(separator: "\r\n")
            var payload = Data(headers.utf8)
            payload.append(png)
            conn.send(content: payload, completion: .contentProcessed { _ in conn.cancel() })
        } catch {
            sendJSON(conn, status: 500, ["ok": false, "error": error.localizedDescription])
        }
    }

    private func handleCreateLink(_ conn: NWConnection, body: Data) {
        let json = ((try? JSONSerialization.jsonObject(with: body)) as? [String: Any]) ?? [:]
        let udid = json["udid"] as? String
        let allowControl = (json["control"] as? Bool) ?? false
        let ttl = Self.parseTTL(json["ttl"] as? String)
        do {
            let link = try createScopedLink(udid: udid, allowControl: allowControl, ttlSeconds: ttl)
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
            sendJSON(conn, status: 500, ["ok": false, "error": error.localizedDescription])
        }
    }

    private func handleMCP(_ conn: NWConnection, headers: [String: String], body: Data) {
        guard let message = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] else {
            sendJSON(conn, status: 400, ["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "Parse error"]])
            return
        }
        let owner = headers["x-gesturehub-owner"] ?? "remote-mcp"
        let srv = mcpServer(owner: owner)
        if let reply = srv.handleRequest(message) {
            sendJSON(conn, status: 200, reply)
        } else {
            // Notification message (no reply payload needed)
            sendJSON(conn, status: 200, ["ok": true])
        }
    }

    private func handleRemoteExec(_ conn: NWConnection, body: Data, scope: AuthScope) {
        guard let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
              let cmd = json["cmd"] as? String else {
            sendJSON(conn, status: 400, ["ok": false, "error": "Missing cmd"])
            return
        }
        guard let h = try? ensureHub() else {
            sendJSON(conn, status: 500, ["ok": false, "error": "SimulatorHub unavailable"])
            return
        }

        let readOnlyCmds: Set<String> = ["devices", "telemetry", "frozen", "ocr", "ax", "ax_audit", "ps", "net_log", "net_mock_list", "saved_list", "pool_status", "pairs"]
        let needsControl = !readOnlyCmds.contains(cmd)
        if case .scoped(_, let allowControl) = scope, needsControl && !allowControl {
            sendJSON(conn, status: 403, ["ok": false, "error": "Read-only share link"])
            return
        }

        func targetUDID(requireBooted: Bool = true) throws -> String {
            if let raw = json["udid"] as? String, !raw.isEmpty {
                if let hit = h.devices().first(where: { $0.udid.caseInsensitiveCompare(raw) == .orderedSame || $0.name.caseInsensitiveCompare(raw) == .orderedSame }) {
                    if let denied = checkDeviceAllowed(hit.udid, scope: scope, needsControl: needsControl) {
                        throw GestureHubError(denied)
                    }
                    return hit.udid
                }
                return raw
            }
            if case .scoped(let allowedUDID?, _) = scope { return allowedUDID }
            if requireBooted, let first = h.bootedDevices().first(where: { !LeaseStore.shared.isProtected($0.udid) }) ?? h.bootedDevices().first {
                return first.udid
            }
            throw GestureHubError("No target simulator specified (pass --udid)")
        }

        do {
            switch cmd {
            case "telemetry":
                let booted = h.bootedDevices()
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
            case "benchmark":
                let c = try controller(for: try targetUDID())
                let samples = (json["samples"] as? Int) ?? 5
                let rep = try SimulatorBenchmark.run(controller: c, samples: samples, includeFreezeThaw: (json["freezeTest"] as? Bool) ?? false)
                sendJSON(conn, status: 200, ["ok": true, "benchmark": rep.toJSON()])
            case "ocr":
                let c = try controller(for: try targetUDID())
                let rep = try SimulatorOCR.recognize(controller: c)
                sendJSON(conn, status: 200, ["ok": true, "elapsedMs": rep.elapsedMs, "items": GestureMCPServer.jsonObject(rep.items)])
            case "ocr_tap":
                let udid = try targetUDID()
                guard !LeaseStore.shared.isProtected(udid) else { throw GestureHubError("Protected device") }
                SimulatorFreezeManager.shared.thawIfNeeded(udid: udid)
                let c = try controller(for: udid)
                let rep = try SimulatorOCR.recognize(controller: c)
                let query = (json["text"] as? String) ?? ""
                guard let hit = SimulatorOCR.findMatch(query: query, exact: (json["exact"] as? Bool) ?? false, in: rep) else {
                    throw GestureHubError("OCR 텍스트를 찾지 못했습니다: \(query)")
                }
                var tap = GestureSpec(kind: .tap)
                tap.center = NPoint(hit.centerX, hit.centerY)
                try GestureRunner(controller: c).run(.gesture(tap))
                sendJSON(conn, status: 200, ["ok": true, "tapped": hit.text, "x": hit.centerX, "y": hit.centerY])
            case "ax":
                let c = try controller(for: try targetUDID())
                var text = try c.axDescribe(client: "webhub", full: (json["full"] as? Bool) ?? true)
                if (json["ocr"] as? Bool) == true {
                    let ocr = try SimulatorOCR.recognize(controller: c)
                    text += "\n--- Vision OCR ---\n" + ocr.items.map { String(format: "[%.2f,%.2f] %@", $0.centerX, $0.centerY, $0.text) }.joined(separator: "\n")
                }
                sendJSON(conn, status: 200, ["ok": true, "text": text])
            case "ax_audit":
                let c = try controller(for: try targetUDID())
                let snap = try c.axElements()
                let rep = SimulatorAXAuditor.audit(elements: snap.elements, screenSize: snap.screenSize)
                sendJSON(conn, status: 200, ["ok": true, "score": rep.score, "elements": snap.elements.count, "issues": GestureMCPServer.jsonObject(rep.issues)])
            case "ps":
                let udid = try targetUDID()
                let sort = (json["sort"] as? String).flatMap(SimulatorProcessSort.init(rawValue:)) ?? .cpu
                let procs = SimulatorProcessInspector.list(udid: udid, filter: json["filter"] as? String, sortBy: sort)
                sendJSON(conn, status: 200, ["ok": true, "count": procs.count, "processes": GestureMCPServer.jsonObject(procs)])
            case "profile":
                let udid = try targetUDID()
                let target = (json["target"] as? String) ?? "SpringBoard"
                let secs = (json["seconds"] as? Int) ?? 3
                let fmt = (json["format"] as? String).flatMap(SimulatorProfileFormat.init(rawValue:)) ?? .speedscope
                let rep = try SimulatorProfiler.sample(udid: udid, target: target, seconds: secs, format: fmt, outputURL: nil)
                sendJSON(conn, status: 200, [
                    "ok": true, "pid": rep.pid, "processName": rep.processName, "totalSamples": rep.totalSamples,
                    "format": rep.format.rawValue, "hotSymbols": GestureMCPServer.jsonObject(rep.hotSymbols),
                    "output": rep.renderedOutput
                ])
            case "net_capture":
                let udid = try targetUDID(requireBooted: false)
                let msg = try SimulatorNetworkManager.shared.setCapture(
                    udid: udid, bundleID: (json["bundleID"] as? String) ?? "",
                    enabled: (json["enabled"] as? Bool) ?? true, relaunch: (json["relaunch"] as? Bool) ?? false
                )
                sendJSON(conn, status: 200, ["ok": true, "message": msg])
            case "net_log":
                let udid = try targetUDID(requireBooted: false)
                let logs = SimulatorNetworkManager.shared.logs(udid: udid, bundleID: json["bundleID"] as? String, filter: json["filter"] as? String)
                sendJSON(conn, status: 200, ["ok": true, "count": logs.count, "events": GestureMCPServer.jsonObject(logs)])
            case "net_mock_add":
                let udid = try targetUDID(requireBooted: false)
                let rule = try SimulatorNetworkManager.shared.addMock(
                    udid: udid, url: (json["url"] as? String) ?? "", status: json["status"] as? Int,
                    body: json["body"] as? String, latencyMs: json["latencyMs"] as? Int, fail: json["fail"] as? String
                )
                sendJSON(conn, status: 200, ["ok": true, "mock": GestureMCPServer.jsonObject(rule)])
            case "net_mock_list":
                let udid = try targetUDID(requireBooted: false)
                let rules = SimulatorNetworkManager.shared.listMocks(udid: udid)
                sendJSON(conn, status: 200, ["ok": true, "count": rules.count, "mocks": GestureMCPServer.jsonObject(rules)])
            case "net_mock_clear":
                let udid = try targetUDID(requireBooted: false)
                try SimulatorNetworkManager.shared.clearMocks(udid: udid)
                sendJSON(conn, status: 200, ["ok": true])
            case "saved_list":
                sendJSON(conn, status: 200, ["ok": true, "states": GestureMCPServer.jsonObject(SimulatorSavedStates.list(includeSizes: true))])
            case "saved_save":
                let rec = try SimulatorSavedStates.save(udid: try targetUDID(requireBooted: false),
                                                        name: (json["name"] as? String) ?? "snapshot",
                                                        replace: (json["replace"] as? Bool) ?? true, hub: h)
                sendJSON(conn, status: 200, ["ok": true, "saved": GestureMCPServer.jsonObject(rec)])
            case "saved_restore":
                let stateName = (json["name"] as? String) ?? ""
                let target = (json["target"] as? String) ?? "\(stateName)-restored"
                let out = try SimulatorSavedStates.restore(name: stateName, targetDeviceNameOrUDID: target,
                                                           replace: (json["replace"] as? Bool) ?? true,
                                                           bootAfter: (json["boot"] as? Bool) ?? false, hub: h)
                sendJSON(conn, status: 200, ["ok": true, "udid": out])
            case "saved_delete":
                try SimulatorSavedStates.delete(name: (json["name"] as? String) ?? "")
                sendJSON(conn, status: 200, ["ok": true])
            case "pool_status":
                let st = WarmPoolManager.status(hub: h)
                sendJSON(conn, status: 200, ["ok": true, "pool": GestureMCPServer.jsonObject(st)])
            case "pool_up":
                let q = DeviceQuery(name: json["model"] as? String, runtime: json["runtime"] as? String, family: (json["family"] as? String) ?? "iPhone")
                let st = try WarmPoolManager.up(count: (json["count"] as? Int) ?? 1, query: q, hub: h)
                sendJSON(conn, status: 200, ["ok": true, "pool": GestureMCPServer.jsonObject(st)])
            case "pool_take":
                let q = DeviceQuery(name: json["model"] as? String, runtime: json["runtime"] as? String, family: json["family"] as? String)
                let lease = try WarmPoolManager.take(query: q, owner: (json["owner"] as? String) ?? "remote-cli",
                                                     ttl: (json["ttl"] as? Double) ?? 900, hub: h)
                sendJSON(conn, status: 200, ["ok": true, "lease": GestureMCPServer.leaseJSON(lease)])
            case "pool_release":
                let rel = try WarmPoolManager.release(token: json["token"] as? String, udid: json["udid"] as? String)
                sendJSON(conn, status: 200, ["ok": true, "released": rel ?? NSNull()])
            case "pool_down":
                let n = try WarmPoolManager.down(deleteDevices: (json["delete"] as? Bool) ?? false, hub: h)
                sendJSON(conn, status: 200, ["ok": true, "stopped": n])
            case "env":
                let udid = try targetUDID(requireBooted: false)
                var loc: (Double, Double)?
                if let lat = json["latitude"] as? Double, let lon = json["longitude"] as? Double { loc = (lat, lon) }
                let applied = try SimulatorDeterministicTools.applyEnvironment(
                    udid: udid, appearance: json["appearance"] as? String,
                    language: json["language"] as? String, locale: json["locale"] as? String,
                    timezone: json["timezone"] as? String, location: loc,
                    resetKeychain: (json["resetKeychain"] as? Bool) ?? false,
                    restart: (json["restart"] as? Bool) ?? false
                )
                sendJSON(conn, status: 200, ["ok": true, "applied": applied])
            case "fidelity":
                let udid = try targetUDID(requireBooted: false)
                let mode = try SimulatorDeterministicTools.fidelity(udid: udid, mode: json["mode"] as? String)
                sendJSON(conn, status: 200, ["ok": true, "mode": mode])
            case "pairs":
                sendJSON(conn, status: 200, ["ok": true, "pairs": GestureMCPServer.jsonObject(try SimulatorPairing.listPairs())])
            default:
                sendJSON(conn, status: 400, ["ok": false, "error": "Unknown remote cmd: \(cmd)"])
            }
        } catch {
            sendJSON(conn, status: 500, ["ok": false, "error": error.localizedDescription])
        }
    }

    private func handleAction(_ conn: NWConnection, body: Data, scope: AuthScope) {
        guard let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
              let udid = json["udid"] as? String, !udid.isEmpty,
              let op = json["op"] as? String else {
            sendJSON(conn, status: 400, ["ok": false, "error": "Invalid JSON body"])
            return
        }
        if let denied = checkDeviceAllowed(udid, scope: scope, needsControl: true) {
            sendJSON(conn, status: 403, ["ok": false, "error": denied])
            return
        }
        do {
            switch op {
            case "boot":
                try SimulatorLifecycle.boot(udid: udid)
                sendJSON(conn, status: 200, ["ok": true, "message": "Booted"])
                return
            case "shutdown":
                try SimulatorLifecycle.shutdown(udid: udid)
                sendJSON(conn, status: 200, ["ok": true, "message": "Stopped"])
                return
            case "restart":
                try SimulatorLifecycle.restart(udid: udid)
                sendJSON(conn, status: 200, ["ok": true, "message": "Restarted"])
                return
            case "freeze":
                let r = try SimulatorFreezeManager.shared.freeze(udid: udid)
                sendJSON(conn, status: 200, ["ok": true, "elapsedMs": r.elapsedMs, "processes": r.affectedProcesses])
                return
            case "thaw":
                let r = try SimulatorFreezeManager.shared.thaw(udid: udid)
                sendJSON(conn, status: 200, ["ok": true, "elapsedMs": r.elapsedMs, "processes": r.affectedProcesses])
                return
            default:
                break
            }

            // 입력 명령은 보호 기기/에이전트 임대를 존중한다(짧은 command 임대).
            if LeaseStore.shared.isProtected(udid) {
                sendJSON(conn, status: 403, ["ok": false, "error": "Protected device"])
                return
            }
            SimulatorFreezeManager.shared.thawIfNeeded(udid: udid)
            let c = try controller(for: udid)
            let runner = GestureRunner(controller: c)

            switch op {
            case "tap":
                let x = (json["x"] as? Double) ?? 0.5
                let y = (json["y"] as? Double) ?? 0.5
                let fingers = max(1, min(5, (json["fingers"] as? Int) ?? 1))
                var spec = GestureSpec(kind: .tap)
                spec.center = NPoint(x, y).clamped
                spec.fingers = fingers
                try runner.run(.gesture(spec))
            case "drag":
                let x1 = (json["x1"] as? Double) ?? 0.5
                let y1 = (json["y1"] as? Double) ?? 0.7
                let x2 = (json["x2"] as? Double) ?? 0.5
                let y2 = (json["y2"] as? Double) ?? 0.3
                let fingers = max(1, min(5, (json["fingers"] as? Int) ?? 1))
                var spec = GestureSpec(kind: .drag)
                spec.center = NPoint(x1, y1).clamped
                spec.end = NPoint(x2, y2).clamped
                spec.fingers = fingers
                spec.duration = 0.28
                try runner.run(.gesture(spec))
            case "pinch":
                let scale = (json["scale"] as? Double) ?? 1.5
                var spec = GestureSpec(kind: .pinch)
                spec.center = NPoint((json["x"] as? Double) ?? 0.5, (json["y"] as? Double) ?? 0.5).clamped
                spec.startRadius = scale >= 1 ? 0.10 : 0.26
                spec.endRadius = scale >= 1 ? 0.26 : 0.10
                spec.fingers = max(2, min(5, (json["fingers"] as? Int) ?? 2))
                try runner.run(.gesture(spec))
            case "button":
                let raw = (json["button"] as? String) ?? "home"
                if let btn = HardwareButton(rawValue: raw) {
                    try c.press(btn, hold: 0.1)
                }
            case "rotate":
                let dir = (json["direction"] as? String) ?? "right"
                let state = SimulatorRotationState.current(udid: udid)
                let order = DeviceOrientation.clockwiseOrder
                let idx = (state.reference ?? .portrait).clockwiseIndex
                let next = order[(idx + (dir == "left" ? 3 : 1)) % 4]
                try c.setDeviceOrientation(next)
            case "hinge":
                let deg = max(0, min(180, (json["angle"] as? Double) ?? 180))
                try c.setHinge(position: deg / 180.0, duration: 0.35)
            case "type":
                if let text = json["text"] as? String, !text.isEmpty {
                    try c.type(text)
                }
            case "biometric":
                let act = BiometricAction(rawValue: (json["action"] as? String) ?? "match") ?? .match
                try SimulatorBiometrics.perform(udid: udid, session: c.session, action: act, kind: .face)
            default:
                sendJSON(conn, status: 400, ["ok": false, "error": "Unknown op: \(op)"])
                return
            }
            sendJSON(conn, status: 200, ["ok": true])
        } catch {
            sendJSON(conn, status: 500, ["ok": false, "error": error.localizedDescription])
        }
    }

    private func sendJSON(_ conn: NWConnection, status: Int, _ obj: [String: Any]) {
        let data = (try? JSONSerialization.data(withJSONObject: obj)) ?? Data("{}".utf8)
        let statusText = status == 200 ? "OK" : (status == 401 ? "Unauthorized" : "Error")
        let hdr = [
            "HTTP/1.1 \(status) \(statusText)",
            "Content-Type: application/json; charset=utf-8",
            "Content-Length: \(data.count)",
            "Cache-Control: no-store",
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
            "Content-Length: \(data.count)",
            "Cache-Control: no-store",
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

    private static let consoleHTML = """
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
      footer.left-foot{padding:10px 12px;border-top:1px solid var(--border);font-size:11.5px;color:var(--muted)}
    </style>
    </head>
    <body>
    <header>
      <div><strong>GestureHub</strong> <span style="color:var(--muted)" id="crumb">/ 기기 선택</span></div>
      <div class="row">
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
      <div class="dock">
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
      <div>
        <div class="sec-title">Foldable Hinge (Duo)</div>
        <input type="range" min="0" max="180" step="5" value="180" style="width:100%" onchange="act('hinge',{angle:Number(this.value)})"/>
        <div class="row" style="margin-top:6px">
          <button class="btn" onclick="act('hinge',{angle:0})">Closed</button>
          <button class="btn" onclick="act('hinge',{angle:100})">Half open</button>
          <button class="btn" onclick="act('hinge',{angle:180})">Open</button>
        </div>
      </div>
      <div>
        <div class="sec-title">Keyboard Input</div>
        <div class="row">
          <input id="txt" type="text" placeholder="보낼 텍스트 (한/영/이모지)" onkeydown="if(event.key==='Enter')sendTxt()"/>
          <button class="btn primary" onclick="sendTxt()">전송</button>
        </div>
      </div>
      <div>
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
          <button class="btn" onclick="runProfile()">Speedscope</button>
        </div>
        <div class="row" style="margin-top:6px">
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
    let cur = '', fingers = 1, downPt = null, streaming = false, devices = [];
    function setFingers(n){ fingers = n; }
    async function loadDevs(){
      const r = await fetch('/api/devices'+(tok?'?token='+encodeURIComponent(tok):''), {headers:hdrs});
      const d = await r.json();
      if(!d.ok) return;
      devices = d.devices || [];
      document.getElementById('fleet').textContent = `● ${d.runningCount} running · ${d.totalMemory}`;
      if(!cur){ const b = devices.find(x=>x.booted); if(b) cur = b.udid; }
      const box = document.getElementById('devs');
      box.innerHTML = '';
      for(const x of devices.slice(0,40)){
        const el = document.createElement('div');
        el.className = 'dev-item' + (x.udid===cur?' active':'');
        const dot = x.frozen ? 'ice' : (x.booted ? 'on' : '');
        el.innerHTML = `<span><span class="dot ${dot}"></span>${x.name}</span><span style="color:var(--muted);font-size:11px">${x.booted?x.memoryLabel:x.runtime}</span>`;
        el.onclick = ()=>{ cur = x.udid; if(!x.booted) act('boot'); loadDevs(); };
        box.appendChild(el);
      }
      const sel = devices.find(x=>x.udid===cur);
      if(sel){
        document.getElementById('crumb').textContent = `/ ${sel.name} · ${sel.runtime} · ${sel.frozen?'Frozen':(sel.booted?'Running':'Stopped')}`;
        document.getElementById('kv').innerHTML =
          `<span>Memory</span><span>${sel.memoryLabel}</span>`+
          `<span>CPU</span><span>${sel.cpuLabel}</span>`+
          `<span>Up for</span><span>${sel.uptime}</span>`+
          `<span>Processes</span><span>${sel.processes}</span>`+
          `<span>Buffers</span><span>Shared · IOSurface</span>`;
      }
      if(!streaming && sel && sel.booted) streamLoop();
    }
    async function act(op, extra={}){
      if(!cur) return;
      await fetch('/api/action'+(tok?'?token='+encodeURIComponent(tok):''), {method:'POST',headers:hdrs,body:JSON.stringify({udid:cur,op,...extra})});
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
      out.textContent = `OCR (${(d.elapsedMs||0).toFixed(1)}ms):\n` + (d.items||[]).map(i=>`• ${i.text} (${(i.centerX ?? (i.x + i.width*0.5)).toFixed(2)},${(i.centerY ?? (i.y + i.height*0.5)).toFixed(2)})`).join('\n');
    }
    async function runPS(){
      const out = document.getElementById('diagOut');
      const d = await execV1('ps');
      if(!d.ok){ out.textContent = d.error || '실패'; return; }
      out.textContent = (d.processes||[]).slice(0,15).map(p=>`${p.pid}  ${p.cpuPercent.toFixed(1)}%  ${p.rssMB.toFixed(0)}MB  ${p.name}`).join('\n');
    }
    async function runProfile(){
      const out = document.getElementById('diagOut'); out.textContent = 'CPU 샘플링 중 (2초)…';
      const d = await execV1('profile', {target:'SpringBoard', seconds:2, format:'speedscope'});
      if(!d.ok){ out.textContent = d.error || '실패'; return; }
      const blob = new Blob([d.output], {type:'application/json'});
      const a = document.createElement('a'); a.href = URL.createObjectURL(blob); a.download = `${d.processName}.speedscope.json`; a.click();
      out.textContent = `Speedscope 다운로드 완료 (${d.totalSamples} samples)\n` + (d.hotSymbols||[]).slice(0,6).map(s=>`${s.percent}% ${s.symbol}`).join('\n');
    }
    async function addMock(){
      const u = document.getElementById('mockUrl').value.trim(); if(!u) return;
      const d = await execV1('net_mock_add', {url:u, status:503, body:'{"error":"mocked"}'});
      document.getElementById('diagOut').textContent = d.ok ? `Mock 추가됨: ${u} -> 503` : (d.error||'실패');
    }
    async function clearMocks(){
      await execV1('net_mock_clear');
      document.getElementById('diagOut').textContent = '모든 네트워크 Mock 규칙을 초기화했습니다.';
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
          }
        }catch(_){}
        await new Promise(r=>setTimeout(r, 90));
      }
      streaming = false;
    }
    loadDevs();
    setInterval(loadDevs, 2500);
    </script>
    </body></html>
    """
}
