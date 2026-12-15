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

    private let lock = NSLock()
    private let serverQueue = DispatchQueue(label: "gesturehub.webhub", qos: .userInteractive)
    private var listener: NWListener?
    private var hub: SimulatorHub?
    private var controllers: [String: DeviceController] = [:]
    private var currentStatus = Status()

    private init() {}

    public var status: Status {
        lock.lock()
        defer { lock.unlock() }
        return currentStatus
    }

    @discardableResult
    public func start(host: String = "127.0.0.1", port: UInt16 = 8080, token: String? = nil) throws -> Status {
        stop()
        let simHub = try SimulatorHub()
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
        currentStatus = Status()
        lock.unlock()
        old?.cancel()
    }

    private func controller(for udid: String) throws -> DeviceController {
        lock.lock()
        if let cached = controllers[udid], cached.session.isBooted {
            lock.unlock()
            return cached
        }
        let h = hub
        lock.unlock()
        guard let h else { throw GestureHubError("SimulatorHub unavailable") }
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
                if receivedBody >= contentLength || isComplete || acc.count > 512_000 {
                    let body = acc.subdata(in: bodyStart..<min(acc.count, bodyStart + contentLength))
                    self.dispatchHTTP(conn: conn, header: headerStr, body: body)
                    return
                }
            }
            if isComplete || error != nil || acc.count > 512_000 {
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
                return max(0, min(512_000, Int(parts[1].trimmingCharacters(in: .whitespaces)) ?? 0))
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

        // 토큰 검증(LAN 노출 시 필수)
        let st = self.status
        if let requiredToken = st.token {
            var supplied = query["token"]
            if supplied == nil {
                for line in lines.dropFirst() {
                    let kv = line.split(separator: ":", maxSplits: 1)
                    if kv.count == 2 {
                        let k = kv[0].trimmingCharacters(in: .whitespaces).lowercased()
                        let v = kv[1].trimmingCharacters(in: .whitespaces)
                        if k == "authorization", v.lowercased().hasPrefix("bearer ") {
                            supplied = String(v.dropFirst(7)).trimmingCharacters(in: .whitespaces)
                        } else if k == "x-gesturehub-token" {
                            supplied = v
                        }
                    }
                }
            }
            if supplied != requiredToken {
                if path == "/" {
                    sendHTML(conn, Self.authPromptHTML)
                } else {
                    sendJSON(conn, status: 401, ["ok": false, "error": "Unauthorized token"])
                }
                return
            }
        }

        switch (method, path) {
        case ("GET", "/"):
            sendHTML(conn, Self.consoleHTML)
        case ("GET", "/api/devices"):
            handleListDevices(conn)
        case ("GET", "/api/frame"):
            handleFrame(conn, query: query)
        case ("POST", "/api/action"):
            handleAction(conn, body: body)
        default:
            sendJSON(conn, status: 404, ["ok": false, "error": "Not found"])
        }
    }

    private func handleListDevices(_ conn: NWConnection) {
        lock.lock()
        let h = hub
        lock.unlock()
        guard let h else {
            sendJSON(conn, status: 500, ["ok": false, "error": "Hub unavailable"])
            return
        }
        let all = h.devices()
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
        sendJSON(conn, status: 200, [
            "ok": true,
            "runningCount": fleet.runningCount,
            "frozenCount": fleet.frozenCount,
            "totalMemory": fleet.totalMemoryLabel,
            "devices": list
        ])
    }

    private func handleFrame(_ conn: NWConnection, query: [String: String]) {
        guard let udid = query["udid"], !udid.isEmpty else {
            sendJSON(conn, status: 400, ["ok": false, "error": "Missing udid"])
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

    private func handleAction(_ conn: NWConnection, body: Data) {
        guard let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
              let udid = json["udid"] as? String, !udid.isEmpty,
              let op = json["op"] as? String else {
            sendJSON(conn, status: 400, ["ok": false, "error": "Invalid JSON body"])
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
