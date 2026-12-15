import Foundation
import CoreGraphics
import Darwin
import ImageIO
import SimBridge
import UniformTypeIdentifiers

/// GestureHub MCP server: line-delimited JSON-RPC 2.0 over stdio.
///
/// - v2 (default): 8 domain tools (`device`, `gesture`, `input`, `inspect`, `app`, `library`, `webinspector`, `physical`),
///   each multiplexed by `action`. Object results come back as `structuredContent` plus a one-line text summary
///   (≤ 140 characters, never the JSON again); text-native results (AX tree, logs) come back as text only.
/// - legacy (`legacyTools: true`, `gesturectl mcp --legacy-tools`): the original 41 tools, names and behavior unchanged.
///
/// Leases are tied to this process: when the session ends every lease it holds is released.
/// Physical-device calls never run on the main thread (CoreDevice finishes its init on the main queue).
public final class GestureMCPServer: @unchecked Sendable {
    public let owner: String
    public let legacyTools: Bool
    public let store: LeaseStore
    public let identity: AgentIdentity
    let sessions: SessionPresenceStore
    let handoffs: HandoffStore
    let budget: SimulatorBudgetInspector
    /// Devices the budget sees. nil: read them from the simulator hub. Tests inject a fixture so no host state leaks in.
    let budgetDevices: (() throws -> [SimulatorBudgetDevice])?

    private var hubStorage: SimulatorHub?
    private var controllers: [String: DeviceController] = [:]
    private var keepers: [String: LeaseKeeper] = [:]
    private let write: (Data) -> Void
    private let processStart: Double?
    private let startedAt = Date()
    private let presenceLock = NSLock()
    private var lastPresenceState: SessionActivityState = .idle
    private var heartbeatTimer: DispatchSourceTimer?

    // Physical devices: one manager and one XCTest session per device for the whole MCP session.
    private let physicalQueue = DispatchQueue(label: "gesturehub.mcp.physical")
    /// Bounds every `physical` call; a call that overran refuses the next ones until it returns.
    private let physicalGate: PhysicalCallGate
    private let physicalDevicectl: PhysicalDeviceManager.DeviceCtl?
    /// The one physical device this session allowed (`physical allow`). WebInspector device actions also check it.
    let physicalAllowance: PhysicalDeviceAllowanceStore
    private lazy var physical: PhysicalDeviceManager = {
        let manager = PhysicalDeviceManager(allowance: physicalAllowance, devicectl: physicalDevicectl)
        manager.allowance.onRelease = { [weak self] id in
            guard let self else { return }
            if let session = self.xctestSessions.removeValue(forKey: id) {
                session.stop()
            }
        }
        return manager
    }()
    private var xctestSessions: [UUID: PhysicalXCTestSession] = [:]
    private let webInspector: WebInspectorBackend

    /// - Parameters:
    ///   - budget, budgetDevices: injected by tests; default to the live inspector and the simulator hub.
    ///   - webInspector: injected by tests; defaults to `WebInspectorClient()`.
    ///   - physicalAllowance: the session's physical-device allowlist (shared with the `physical` tool).
    ///   - physicalDevicectl, physicalCallLimit: injected by tests; default to the real devicectl and
    ///     `PhysicalCallGate.defaultLimit` seconds per `physical` call.
    public init(hub: SimulatorHub?, owner: String, legacyTools: Bool = false, store: LeaseStore = .shared,
                identity: AgentIdentity = .detectedFromEnvironment(), output: ((Data) -> Void)? = nil,
                budget: SimulatorBudgetInspector? = nil, budgetDevices: (() throws -> [SimulatorBudgetDevice])? = nil,
                webInspector: WebInspectorBackend? = nil,
                physicalAllowance: PhysicalDeviceAllowanceStore = PhysicalDeviceAllowanceStore(),
                physicalDevicectl: PhysicalDeviceManager.DeviceCtl? = nil,
                physicalCallLimit: Double = PhysicalCallGate.defaultLimit) {
        self.hubStorage = hub
        self.owner = owner
        self.legacyTools = legacyTools
        self.store = store
        self.identity = identity
        self.sessions = SessionPresenceStore(directory: store.directory)
        self.processStart = ProcessLiveness.startTime(of: getpid())
        self.handoffs = HandoffStore(directory: store.directory, leases: store)
        self.budget = budget ?? SimulatorBudgetInspector(directory: store.directory)
        self.budgetDevices = budgetDevices
        self.webInspector = webInspector ?? WebInspectorClient()
        self.physicalAllowance = physicalAllowance
        self.physicalDevicectl = physicalDevicectl
        self.physicalGate = PhysicalCallGate(queue: physicalQueue, limit: physicalCallLimit)
        self.write = output ?? { try? FileHandle.standardOutput.write(contentsOf: $0) }
    }

    func hub() throws -> SimulatorHub {
        if let hubStorage { return hubStorage }
        let created = try SimulatorHub()
        hubStorage = created
        return created
    }

    // MARK: - Loop

    /// Reads requests from stdin until EOF. The read loop runs off the main thread while the main run loop keeps
    /// serving the main queue, so CoreDevice and AX work never deadlocks on it.
    public func run(autoLaunchApp: Bool = true) throws {
        signal(SIGPIPE, SIG_IGN)
        if autoLaunchApp { GestureHubLauncher.ensureMenuBarAppRunning() }
        let pid = getpid()
        updatePresence(.idle)
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "gesturehub.mcp.presence", qos: .utility))
        timer.schedule(deadline: .now() + 30, repeating: 30, leeway: .seconds(2))
        timer.setEventHandler { [weak self] in self?.refreshPresenceHeartbeat() }
        timer.resume()
        heartbeatTimer = timer
        defer {
            heartbeatTimer?.cancel()
            heartbeatTimer = nil
            keepers.values.forEach { $0.stop() }
            keepers.removeAll()
            store.releaseAll(pid: pid)
            stopPhysicalSessions()
            sessions.remove(sessionID: identity.sessionID, pid: pid)
        }
        guard Thread.isMainThread else { readLoop(); return }
        let finished = GestureMCPFlag()
        Thread.detachNewThread { [self] in
            readLoop()
            finished.set()
        }
        let keepAlive = Timer(timeInterval: 3600, repeats: true) { _ in }
        RunLoop.main.add(keepAlive, forMode: .default)
        while !finished.isSet { _ = RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.2)) }
        keepAlive.invalidate()
    }

    private func currentLeasedUDIDs() -> [String] {
        let pid = getpid()
        return store.leases().filter {
            $0.pid == pid && ($0.owner == owner || $0.identity?.sessionID == identity.sessionID)
        }.map(\.udid)
    }

    func updatePresence(_ state: SessionActivityState) {
        presenceLock.withLock { lastPresenceState = state }
        sessions.update(AgentSessionRecord(
            identity: identity, owner: owner, pid: getpid(), processStart: processStart,
            startedAt: startedAt, lastSeenAt: Date(), state: state, leasedUDIDs: currentLeasedUDIDs()
        ))
    }

    private func refreshPresenceHeartbeat() {
        let state = presenceLock.withLock { lastPresenceState }
        sessions.update(AgentSessionRecord(
            identity: identity, owner: owner, pid: getpid(), processStart: processStart,
            startedAt: startedAt, lastSeenAt: Date(), state: state, leasedUDIDs: currentLeasedUDIDs()
        ))
    }

    private func readLoop() {
        while let line = readLine(strippingNewline: true) {
            guard !line.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            guard let data = line.data(using: .utf8),
                  let message = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                send(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "Parse error"]])
                continue
            }
            if let response = handleRequest(message) { send(response) }
        }
    }

    private func send(_ object: [String: Any]) {
        var data = Self.encode(object)
        data.append(0x0A)
        write(data)
    }

    /// Handles one JSON-RPC message. Returns nil for notifications (no `id`), e.g. `notifications/initialized`
    /// and `notifications/cancelled`.
    public func handleRequest(_ message: [String: Any]) -> [String: Any]? {
        let method = message["method"] as? String ?? ""
        guard !method.hasPrefix("notifications/"), let id = message["id"], !(id is NSNull) else { return nil }
        let params = message["params"] as? [String: Any] ?? [:]
        func result(_ r: [String: Any]) -> [String: Any] { ["jsonrpc": "2.0", "id": id, "result": r] }
        switch method {
        case "initialize":
            updatePresence(.idle)
            return result([
                "protocolVersion": params["protocolVersion"] as? String ?? "2025-06-18",
                "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": ["name": "gesturehub", "version": legacyTools ? "1.0" : "2.0"],
                "instructions": legacyTools ? Self.legacyInstructions : Self.instructions,
            ])
        case "ping":
            return result([:])
        case "tools/list":
            return result(["tools": Self.tools(legacy: legacyTools)])
        case "tools/call":
            let name = params["name"] as? String ?? ""
            let arguments = params["arguments"] as? [String: Any] ?? [:]
            do {
                if legacyTools {
                    return result(["content": try legacyCall(name, arguments), "isError": false])
                }
                return result(try call(name, arguments).payload)
            } catch {
                let prefix = legacyTools ? "오류: " : "Error: "
                return result(["content": [["type": "text", "text": prefix + error.localizedDescription]], "isError": true])
            }
        default:
            return ["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "Method not found: \(method)"]]
        }
    }

    // MARK: - Encoding

    /// Compact JSON: sorted keys, unescaped slashes, no pretty printing.
    public static func encode(_ object: Any) -> Data {
        (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed])) ?? Data("null".utf8)
    }

    public static func compactJSON(_ object: Any) -> String { String(decoding: encode(object), as: UTF8.self) }

    /// Longest summary line returned next to `structuredContent`.
    public static let summaryLimit = 140

    /// One-line summary of a structured result: identifying fields first, then the rest by key. Arrays become counts
    /// (`devices=17`), scalars `key=value` (long strings shortened), nested objects and nulls are left to `structuredContent`.
    public static func summarize(_ object: [String: Any]) -> String {
        let priority = ["token", "udid", "id", "identifier", "name", "action", "state", "status", "source", "revision"]
        let keys = priority.filter { object[$0] != nil } + object.keys.filter { !priority.contains($0) }.sorted()
        var parts: [String] = []
        for key in keys {
            guard let value = object[key] else { continue }
            switch value {
            case let list as [Any]: parts.append("\(key)=\(list.count)")
            case let n as NSNumber:
                parts.append("\(key)=\(CFGetTypeID(n) == CFBooleanGetTypeID() ? (n.boolValue ? "true" : "false") : n.stringValue)")
            case let text as String:
                let flat = text.replacingOccurrences(of: "\n", with: " ")
                parts.append("\(key)=\(flat.count > 48 ? flat.prefix(47) + "…" : flat)")
            default: continue // dictionaries, NSNull
            }
        }
        return clip(parts.isEmpty ? "ok: see structuredContent" : parts.joined(separator: ", "))
    }

    /// One line, at most `summaryLimit` characters; cuts at a field boundary when it can.
    static func clip(_ text: String) -> String {
        let line = text.replacingOccurrences(of: "\n", with: " ")
        guard line.count > summaryLimit else { return line }
        var head = String(line.prefix(summaryLimit - 1))
        if let comma = head.range(of: ", ", options: .backwards), head.distance(from: head.startIndex, to: comma.lowerBound) > summaryLimit / 2 {
            head = String(head[..<comma.lowerBound])
        }
        return head + "…"
    }

    /// Encodable value → JSONSerialization object (dates as ISO 8601).
    public static func jsonObject<T: Encodable>(_ value: T) -> Any { plain(value) }

    static func plain<T: Encodable>(_ value: T) -> Any {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(value),
              let object = try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed) else { return NSNull() }
        return object
    }

    /// One tool result. `data` becomes `structuredContent`; text is a one-line summary of it or a plain message.
    struct Output {
        var content: [[String: Any]]
        var data: [String: Any]?

        static func text(_ s: String) -> Output { Output(content: [["type": "text", "text": s]], data: nil) }
        static func object(_ d: [String: Any], summary: String? = nil) -> Output {
            Output(content: [["type": "text", "text": GestureMCPServer.clip(summary ?? GestureMCPServer.summarize(d))]], data: d)
        }
        static func image(_ data: Data, mime: String, note: String) -> Output {
            Output(content: [["type": "image", "data": data.base64EncodedString(), "mimeType": mime], ["type": "text", "text": note]], data: nil)
        }

        var payload: [String: Any] {
            var p: [String: Any] = ["content": content, "isError": false]
            if let data { p["structuredContent"] = data }
            return p
        }

        mutating func appendText(_ extra: String) {
            if let i = content.lastIndex(where: { $0["type"] as? String == "text" }), let t = content[i]["text"] as? String {
                content[i]["text"] = t + "\n" + extra
            } else {
                content.append(["type": "text", "text": extra])
            }
        }
    }

    // MARK: - Tool definitions

    public static let instructions = """
    GestureHub drives Xcode simulators (iPhone, iPad, Watch, TV, Vision Pro) and allowed physical devices.
    1) device list → device acquire (udid or name/runtime/family; boot, create) → token. 2) Pass token to gesture/input/inspect/app.
    3) device release when done. Coordinates: x,y are 0-1 fractions of the screen, origin top-left (physical: points).
    gesture/input/inspect/app need the token. Prefer inspect describe (AX tree, changes on repeat) or describe:true on
    gesture/input/app launch|open_url/ax_action (appends the AX delta) over screenshots; screenshots are 1x JPEG.
    Protected devices cannot be leased; busy ones wait wait_seconds. Ask a holder with device handoff_request; never force.
    Use device sessions to inspect active agents and queues; finish or release promptly when a Handoff: or Queue: line appears.
    library needs no lease. physical needs physical allow first and acts only on that one device.
    """

    static let legacyInstructions = """
    GestureHub는 Xcode 시뮬레이터(iPhone, iPad, Apple Watch, Apple TV, Apple Vision Pro)를 조작한다.
    여러 에이전트가 같은 기기를 동시에 조작하지 않도록 임대(lease)를 쓴다.
    1) list_devices로 기기와 사용 상태를 본다. 2) acquire_device로 기기를 빌려 token을 받는다
    (udid 대신 name/runtime/family 조건을 주면 빈 기기를 고르고, boot=true면 꺼진 기기를 켜고, create=true면 새로 만든다).
    3) 조작 도구에 token을 준다. 좌표는 화면 대비 0~1 비율(왼쪽 위가 0,0). 4) 끝나면 release_device.
    보호 기기는 빌릴 수 없다. 다른 에이전트가 쓰는 기기는 wait_seconds만큼 차례를 기다린다.
    맞는 기기가 없으면 list_device_types·create_device로 새로 만들고, 런타임이 없으면 list_runtimes(available=true)·install_runtime으로 받는다(임대 필요 없음).
    """

    public static func tools(legacy: Bool) -> [[String: Any]] { legacy ? legacyToolDefinitions : v2ToolDefinitions }

    private static let s: [String: Any] = ["type": "string"]
    private static let n: [String: Any] = ["type": "number"]
    private static let i: [String: Any] = ["type": "integer"]
    private static let b: [String: Any] = ["type": "boolean"]
    private static func e(_ values: [String]) -> [String: Any] { ["type": "string", "enum": values] }
    private static func tool(_ name: String, _ description: String, _ props: [String: [String: Any]], _ required: [String] = []) -> [String: Any] {
        ["name": name, "description": description, "inputSchema": ["type": "object", "properties": props, "required": required]]
    }

    static let deviceActions = ["list", "acquire", "release", "lease_status", "sessions", "budget", "handoff_request", "handoff_decline",
                                "handoff_release", "notices", "displays", "caps", "freeze", "thaw", "frozen", "telemetry", "saved", "pool"]
    static let gestureActions = ["tap", "long_press", "drag", "swipe", "pinch", "rotate", "edge_swipe", "touch",
                                 "vision_tap", "vision_drag", "vision_zoom", "vision_hover", "vision_camera"]
    static let inputActions = ["button", "control", "type", "keyboard_status", "hardware_keyboard", "toggle_keyboard",
                               "input_language", "add_keyboard", "orientation", "shake", "biometric", "pointer", "trackpad"]
    static let inspectActions = ["screenshot", "describe", "wait", "ax_action", "logs", "ocr", "audit", "ps", "profile", "benchmark", "compare"]
    static let appActions = ["launch", "terminate", "install", "open_url", "location", "push", "privacy", "status_bar", "ui_get",
                             "ui_appearance", "ui_content_size", "ui_contrast", "photos", "scenario", "sensor_replay",
                             "net", "app_cache", "env", "fidelity"]
    static let libraryActions = ["runtimes", "device_types", "create_device", "install_runtime", "job_status", "cancel_job",
                                 "catalog", "update_catalog", "pair"]
    static let webActions = ["list", "eval", "navigate", "reload", "screenshot", "console", "network", "cookies"]
    static let physicalActions = ["list", "allow", "release", "screenshot", "tap", "swipe", "button", "type", "sensor_replay",
                                  "xctest_start", "xctest_status", "xctest_ping", "xctest_activate", "xctest_describe",
                                  "xctest_wait", "xctest_tap", "xctest_type", "xctest_stop"]

    static var v2ToolDefinitions: [[String: Any]] {
        let obj: [String: Any] = ["type": "object"]
        return [
            tool("device", "Leases, freeze/thaw, telemetry, saved(op), pool(op).",
                 ["action": e(deviceActions), "op": s, "token": s, "udid": s, "name": s, "runtime": s, "family": s, "boot": b, "create": b,
                  "wait_seconds": n, "ttl_seconds": n, "note": s, "request_id": s, "to": s, "count": i],
                 ["action"]),
            tool("gesture", "Touch (x,y: 0-1, top-left). tap|long_press|drag|swipe|pinch|rotate|edge_swipe|touch; vision_*; describe:true.",
                 ["action": e(gestureActions), "token": s, "x": n, "y": n, "x2": n, "y2": n, "fingers": i, "taps": i, "seconds": n,
                  "direction": e(["up", "down", "left", "right"]), "distance": n, "from": n, "to": n, "degrees": n,
                  "edge": e(["top", "bottom", "left", "right"]), "phase": e(["began", "moved", "ended"]),
                  "points": ["type": "array", "items": ["type": "object", "properties": ["x": n, "y": n], "required": ["x", "y"]]],
                  "target": obj, "scale": n, "scroll": b, "op": e(["show", "reset", "set", "move", "turn", "orbit"]), "z": n, "pitch": n,
                  "describe": b],
                 ["action", "token"]),
            tool("input", "button, control, biometric, pointer, trackpad, type, keyboard, orientation.",
                 ["action": e(inputActions), "token": s, "button": e(HardwareButton.allCases.map(\.rawValue)), "hold": n,
                  "control": e(["hinge", "crown", "crown_press", "side_button", "action_button", "camera_control", "remote", "double_tap", "wrist_flick"]),
                  "value": n, "posture": e(HingePosture.allCases.map(\.rawValue)), "remote": e(RemoteButton.allCases.map(\.rawValue)),
                  "text": s, "mode": s, "connected": b, "language": s, "keyboard": s,
                  "orientation": e(DeviceOrientation.allCases.map(\.rawValue)), "x": n, "y": n, "dx": n, "dy": n, "describe": b],
                 ["action", "token"]),
            tool("inspect", "screenshot(guides,dual), describe(full,ocr), ocr, audit, ps, profile, benchmark, compare, wait, ax_action, logs.",
                 ["action": e(inspectActions), "token": s, "format": s, "max_size": n, "quality": n, "guides": b, "dual": b, "ocr": b,
                  "grid_step": n, "full": b, "target": obj, "seconds": n, "ax": e(SimulatorAXAction.allCases.map(\.rawValue)),
                  "describe": b, "bundle_id": s, "filter": s, "path": s, "tolerance": n, "console": b, "debug": b],
                 ["action", "token"]),
            tool("app", "launch|terminate|install|open_url|location|push|privacy|status_bar|ui_*|photos|scenario|sensor_replay|net(op)|app_cache(op)|env|fidelity.",
                 ["action": e(appActions), "op": s, "token": s, "bundle_id": s, "path": s, "url": s, "latitude": n, "longitude": n, "payload": s,
                  "service": s, "grant": b, "enabled": b, "status": i, "fail": s,
                  "mode": s, "size": e(ContentSize.allCases.map(\.rawValue)),
                  "paths": ["type": "array", "items": s], "timeline": s, "describe": b],
                 ["action", "token"]),
            tool("library", "No lease: runtimes, device_types, create_device, install_runtime, job_status, cancel_job, catalog, update_catalog, pair(op).",
                 ["action": e(libraryActions), "op": s, "available": b, "include_beta": b, "family": s, "runtime": s, "name": s, "device_type": s,
                  "boot": b, "platform": e(SimPlatform.allCases.map(\.rawValue)), "build": s, "dry_run": b, "job_id": s, "udid": s],
                 ["action"]),
            tool("webinspector", "WKWebView inspector: list, eval, navigate, reload, screenshot, console, network, cookies.",
                 ["action": e(webActions), "token": s, "device": s, "app": s, "page": s, "code": s, "await": b, "url": s, "seconds": n, "reload": b,
                  "headers": b, "bodies": b, "name": s, "values": b],
                 ["action"]),
            tool("physical", "Real device: allow(device UUID) first; screenshot|tap|swipe|button|type|sensor_replay|xctest_*.",
                 ["action": e(physicalActions), "device": s, "x": n, "y": n, "x2": n, "y2": n, "seconds": n, "max_size": n,
                  "button": e(PhysicalButton.allCases.map(\.rawValue)), "text": s, "bundle_id": s, "timeline": s,
                  "identifier": s, "label": s],
                 ["action"]),
        ]
    }

    // MARK: - Argument helpers

    static func double(_ args: [String: Any], _ key: String) -> Double? {
        guard let raw = args[key] else { return nil }
        let value: Double?
        if let n = raw as? NSNumber {
            guard CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
            value = n.doubleValue
        } else if let s = raw as? String {
            value = Double(s)
        } else {
            value = nil
        }
        guard let value, value.isFinite else { return nil }
        return value
    }

    static func int(_ args: [String: Any], _ key: String, min lo: Int = Int.min, max hi: Int = Int.max) -> Int? {
        guard let d = double(args, key) else { return nil }
        let rounded = d.rounded(.towardZero)
        guard rounded >= Double(Int.min), rounded <= Double(Int.max).nextDown else { return nil }
        return Swift.min(hi, Swift.max(lo, Int(rounded)))
    }

    static func required(_ args: [String: Any], _ key: String) throws -> Double {
        guard let v = double(args, key) else { throw GestureHubError("\(key) is required") }
        return v
    }

    static func string(_ args: [String: Any], _ key: String) throws -> String {
        guard let v = args[key] as? String, !v.isEmpty else { throw GestureHubError("\(key) is required") }
        return v
    }

    static func optionalString(_ args: [String: Any], _ key: String) -> String? {
        (args[key] as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    static func bool(_ args: [String: Any], _ key: String) -> Bool? {
        if let v = args[key] as? Bool { return v }
        if let v = args[key] as? NSNumber { return v.boolValue }
        if let v = args[key] as? String { return ["true", "1", "yes", "on"].contains(v.lowercased()) }
        return nil
    }

    /// Start point of a drag/swipe: x1,y1 when given, else x,y.
    static func start(_ args: [String: Any]) throws -> NPoint {
        if let x = double(args, "x1"), let y = double(args, "y1") { return NPoint(x, y) }
        return NPoint(try required(args, "x"), try required(args, "y"))
    }

    static func axQuery(_ raw: Any?) -> SimulatorAXQuery? {
        guard let t = raw as? [String: Any] else { return nil }
        let q = SimulatorAXQuery(label: optionalString(t, "label"), identifier: optionalString(t, "identifier"),
                                 value: optionalString(t, "value"), role: optionalString(t, "role"),
                                 index: int(t, "index", min: 0, max: 100_000), text: optionalString(t, "text"),
                                 exact: bool(t, "exact") ?? false)
        return q.isEmpty ? nil : q
    }

    // MARK: - Simulator lease helpers

    private func requireOwnLease(token: String) throws -> DeviceLease {
        guard let lease = store.lease(token: token) else { throw LeaseError.unknownToken(token) }
        // A leaked token from another session must not drive or release this session's devices.
        guard lease.pid == getpid() else {
            throw GestureHubError(legacyTools ? "이 token은 다른 세션의 임대입니다. acquire_device로 직접 빌리세요" : "This token belongs to another session; acquire your own")
        }
        return lease
    }

    private func controller(_ args: [String: Any]) throws -> (DeviceController, GestureRunner) {
        guard let token = args["token"] as? String, !token.isEmpty else {
            throw GestureHubError(legacyTools ? "token이 필요합니다. acquire_device로 먼저 기기를 빌리세요" : "token is required: device acquire first")
        }
        let lease = try requireOwnLease(token: token)
        try store.validate(token: token, udid: lease.udid, extend: 900)
        if let c = controllers[lease.udid], c.isConnected { return (c, GestureRunner(controller: c)) }
        let c = try hub().controller(udid: lease.udid)
        if c.isFoldable { c.followLitDisplay() }
        controllers[lease.udid] = c
        return (c, GestureRunner(controller: c))
    }

    private func acquire(_ args: [String: Any], withIdentity: Bool) throws -> DeviceLease {
        let hub = try hub()
        let (ttl, wait) = Self.leaseBounds(args)
        var request = LeaseStore.Request(udid: "", owner: owner, purpose: Self.optionalString(args, "purpose") ?? Self.optionalString(args, "note"), kind: .agent,
                                         ttl: ttl, pid: getpid(), wait: wait,
                                         identity: withIdentity ? identity : nil)
        let boot = Self.bool(args, "boot") ?? true
        let lease: DeviceLease
        if let udid = Self.optionalString(args, "udid") {
            request.udid = udid
            lease = try store.acquire(request, onWait: { [weak self] pos in
                self?.updatePresence(.waitingDevice(udid: udid, position: pos, purpose: request.purpose))
            })
            if boot, hub.devices().first(where: { $0.udid == udid })?.isBooted == false {
                do {
                    try budget.checkCanBoot(hub: hub, store: store)
                    try DevicePool.boot(udid: udid)
                } catch {
                    _ = try? store.release(token: lease.token)
                    throw error
                }
            }
        } else {
            let query = DeviceQuery(name: args["name"] as? String, runtime: args["runtime"] as? String, family: args["family"] as? String)
            lease = try DevicePool.acquire(hub: hub, store: store, query: query, template: request,
                                           options: .init(boot: boot, create: Self.bool(args, "create") ?? false),
                                           onWaitBudget: { [weak self] pos in
                                               self?.updatePresence(.waitingBudget(position: pos, purpose: request.purpose))
                                           })
        }
        keepers[lease.token] = LeaseKeeper(store: store, token: lease.token, ttl: request.ttl)
        return lease
    }

    /// `ttl_seconds` (default 900) clamped to 5...86_400 and `wait_seconds` (default 60) clamped to 0...3_600.
    /// Non-finite or non-numeric values fall back to the defaults (`double` already drops NaN and ±Infinity).
    static func leaseBounds(_ args: [String: Any]) -> (ttl: TimeInterval, wait: TimeInterval) {
        (LeaseStore.clampTTL(double(args, "ttl_seconds") ?? LeaseStore.defaultTTL),
         LeaseStore.clampWait(double(args, "wait_seconds") ?? 60))
    }

    private func dropLease(token: String) {
        keepers[token]?.stop()
        keepers[token] = nil
    }

    private func devicesJSON(_ args: [String: Any]) throws -> [[String: Any]] {
        let query = DeviceQuery(name: args["name"] as? String, runtime: args["runtime"] as? String, family: args["family"] as? String)
        let leases = Dictionary(store.leases().map { ($0.udid, $0) }, uniquingKeysWith: { a, _ in a })
        let queues = store.allQueues()
        let protected = Set(store.protections().map(\.udid))
        return try hub().devices().filter(query.matches).map { d -> [String: Any] in
            var item: [String: Any] = ["udid": d.udid, "name": d.name, "runtime": d.runtimeName, "state": d.stateName,
                                       "family": DeviceFamily(device: d).label, "protected": protected.contains(d.udid)]
            if let lease = leases[d.udid] {
                item["in_use_by"] = lease.identity?.label ?? lease.owner
                item["mine"] = lease.pid == getpid()
                if let p = lease.purpose { item["purpose"] = p }
            }
            let waiters = queues[d.udid] ?? []
            item["waiting_count"] = waiters.count
            if !waiters.isEmpty { item["queue"] = waiters.map(Self.queueEntryJSON) }
            return item
        }
    }

    func queueWaitersForMyLeases() -> [LeaseQueueEntry] {
        let myUDIDs = Set(currentLeasedUDIDs())
        guard !myUDIDs.isEmpty else { return [] }
        let queues = store.allQueues()
        return myUDIDs.sorted().flatMap { udid in
            (queues[udid] ?? []).filter { $0.identity?.sessionID != identity.sessionID || $0.owner != owner }
        }
    }

    /// Handoff notices addressed to this session (as holder or requester).
    func notices() -> [HandoffNotice] {
        var seen = Set<String>()
        var queries: [String] = []
        for candidate in [owner, identity.sessionID, identity.label, identity.agentName] where !candidate.isEmpty && !queries.contains(candidate) {
            queries.append(candidate)
        }
        return queries.flatMap { handoffs.pendingNotices(forOwner: $0) }
            .filter { seen.insert($0.id).inserted }
            .sorted { $0.at < $1.at }
    }

    private func withNotices(_ object: [String: Any]) -> [String: Any] {
        let pending = notices()
        let waiters = queueWaitersForMyLeases()
        guard !pending.isEmpty || !waiters.isEmpty else { return object }
        var out = object
        if !pending.isEmpty { out["notices"] = Self.plain(pending) }
        if !waiters.isEmpty { out["queue_waiters"] = waiters.map(Self.queueEntryJSON) }
        return out
    }

    func budgetJSON() -> [String: Any] {
        let snapshot: SimulatorBudgetSnapshot
        if let budgetDevices {
            snapshot = budget.snapshot(devices: (try? budgetDevices()) ?? [], store: store)
        } else if let hub = try? hub() {
            snapshot = budget.snapshot(hub: hub, store: store)
        } else {
            snapshot = budget.snapshot(devices: [], store: store)
        }
        func device(_ d: SimulatorBudgetDevice) -> [String: Any] {
            var item: [String: Any] = ["udid": d.udid, "name": d.name]
            let signals = snapshot.signals(for: d.udid)
            if !signals.isEmpty { item["owners"] = signals.map { "\($0.kind.rawValue):\($0.by)" } }
            return item
        }
        let l = snapshot.limits
        return ["limits": ["ceiling": l.ceiling, "max_booted": l.maxBooted, "memory_gib": l.memoryGiB,
                           "free_disk_gib": l.freeDiskGiB.map { $0 as Any } ?? NSNull(), "automatic": l.automatic],
                "booted": snapshot.booted.map(device), "previews": snapshot.previews.map(device),
                "total_booted": snapshot.totalBooted, "can_boot": snapshot.canBoot,
                "unreadable_claims": snapshot.unreadableClaims, "process_scan_failed": snapshot.processScanFailed]
    }

    // MARK: - v2 dispatch

    func call(_ name: String, _ args: [String: Any]) throws -> Output {
        let action = (args["action"] as? String) ?? ""
        let targetUDID = Self.optionalString(args, "udid")
            ?? Self.optionalString(args, "token").flatMap { store.lease(token: $0)?.udid }
        updatePresence(.busy(tool: name, action: action, udid: targetUDID))
        defer { updatePresence(.idle) }

        var output: Output
        switch name {
        case "device": output = try deviceTool(action, args)
        case "gesture": output = try gestureTool(action, args)
        case "input": output = try inputTool(action, args)
        case "inspect": output = try inspectTool(action, args)
        case "app": output = try appTool(action, args)
        case "library": output = try libraryTool(action, args)
        case "webinspector": output = try webInspectorTool(action, args)
        case "physical": output = try physicalGate.run(action) { try self.physicalTool(action, args) }
        default: throw GestureHubError("Unknown tool: \(name). Tools: device, gesture, input, inspect, app, library, webinspector, physical")
        }
        // Surface handoff requests and FIFO queue waiters to the holder on simulator calls; device tool results embed them already.
        if name != "device", name != "library", name != "physical", name != "webinspector" {
            let pending = notices()
            if !pending.isEmpty {
                output.appendText("Handoff: " + pending.map { "[\($0.requestID)] \($0.message)" }.joined(separator: " | "))
            }
            let waiters = queueWaitersForMyLeases()
            if !waiters.isEmpty {
                let grouped = Dictionary(grouping: waiters, by: \.udid)
                let text = grouped.keys.sorted().compactMap { udid -> String? in
                    guard let list = grouped[udid], !list.isEmpty else { return nil }
                    let labels = list.map { "#\($0.position) \($0.label)" }.joined(separator: ", ")
                    return "Queue: \(list.count) waiting on \(udid) (\(labels))"
                }.joined(separator: " | ")
                if !text.isEmpty { output.appendText(text) }
            }
        }
        return output
    }

    private func unknown(_ tool: String, _ action: String, _ valid: [String]) -> GestureHubError {
        GestureHubError("\(tool) action must be one of: \(valid.joined(separator: ", ")) (got \"\(action)\")")
    }

    private func deviceTool(_ action: String, _ args: [String: Any]) throws -> Output {
        switch action {
        case "list":
            return .object(withNotices(["devices": try devicesJSON(args)]))
        case "acquire":
            let lease = try acquire(args, withIdentity: true)
            let device = try? hub().devices().first { $0.udid == lease.udid }
            var info = Self.leaseJSON(lease, device: device)
            info["note"] = "Pass token to other tools; released when this MCP session ends."
            return .object(withNotices(info))
        case "release":
            let token = try Self.string(args, "token")
            if let existing = store.lease(token: token), existing.pid != getpid() {
                throw GestureHubError("This token belongs to another session; acquire your own")
            }
            dropLease(token: token)
            let lease = try store.release(token: token)
            if let lease { controllers[lease.udid] = nil }
            return .object(withNotices(["released": lease != nil, "udid": lease?.udid ?? NSNull()]))
        case "lease_status":
            let udid = try Self.string(args, "udid")
            let lease = store.lease(for: udid)
            let q = store.queue(for: udid)
            return .object(["udid": udid, "in_use": lease != nil, "protected": store.isProtected(udid),
                            "waiting": q.count, "queue": q.map(Self.queueEntryJSON),
                            "lease": lease.map { Self.leaseJSON($0) } ?? NSNull()])
        case "sessions":
            let active = sessions.activeSessions()
            let leases = store.leases()
            let queues = store.allQueues()
            let queueList = queues.values.flatMap { $0 }.sorted { ($0.udid, $0.position) < ($1.udid, $1.position) }
            let pending = handoffs.requests().filter { $0.status == .pending }
            let payload = withNotices([
                "sessions": active.map(Self.sessionRecordJSON),
                "leases": leases.map { Self.leaseJSON($0) },
                "queues": queueList.map(Self.queueEntryJSON),
                "handoffs": Self.plain(pending),
            ])
            return .object(payload, summary: "sessions=\(active.count), leases=\(leases.count), queued=\(queueList.count), handoffs=\(pending.count)")
        case "budget":
            return .object(budgetJSON())
        case "handoff_request":
            let request = try handoffs.requestHandoff(udid: try Self.string(args, "udid"), from: identity, reason: Self.optionalString(args, "reason") ?? Self.optionalString(args, "note"))
            return .object(["request": Self.plain(request)], summary: "request id=\(request.id) status=\(request.status.rawValue) udid=\(request.udid)")
        case "handoff_decline":
            let request = try handoffs.declineHandoff(requestID: try Self.string(args, "request_id"), by: identity, note: Self.optionalString(args, "note"))
            return .object(["request": Self.plain(request)], summary: "request id=\(request.id) status=\(request.status.rawValue) udid=\(request.udid)")
        case "handoff_release":
            let token = try Self.string(args, "token")
            _ = try requireOwnLease(token: token)
            let released = try handoffs.releaseTo(token: token, recipientOwner: try Self.string(args, "to"), store: store)
            dropLease(token: token)
            controllers[released.udid] = nil
            return .object(["released": released.udid, "to": try Self.string(args, "to")])
        case "notices":
            return .object(["notices": Self.plain(notices())])
        case "displays":
            let (c, _) = try controller(args)
            if c.isFoldable { c.followLitDisplay() }
            return .object(["displays": c.displays.map { ["screen_id": $0.screenID, "name": $0.name, "width": Int($0.pixelSize.width),
                                                          "height": Int($0.pixelSize.height), "current": $0.isCurrent] }])
        case "caps":
            let (c, _) = try controller(args)
            return .object(try c.probeCapabilities())
        case "freeze":
            let udid = try resolveDeviceUDID(args)
            let rep = try SimulatorFreezeManager.shared.freeze(udid: udid)
            return .object(["udid": rep.udid, "frozen": true, "processes": rep.affectedProcesses, "elapsed_ms": rep.elapsedMs])
        case "thaw":
            let udid = try resolveDeviceUDID(args)
            let rep = try SimulatorFreezeManager.shared.thaw(udid: udid)
            return .object(["udid": rep.udid, "frozen": false, "processes": rep.affectedProcesses, "elapsed_ms": rep.elapsedMs])
        case "frozen":
            return .object(["frozen": Array(SimulatorFreezeManager.shared.frozenUDIDs()).sorted()])
        case "telemetry":
            let booted = try hub().bootedDevices()
            let fleet = SimulatorTelemetry.shared.summary(bootedUDIDs: booted.map(\.udid), maxAge: 0)
            return .object([
                "running": fleet.runningCount, "frozen": fleet.frozenCount, "total_memory_mb": fleet.totalMemoryMB,
                "devices": booted.map { d -> [String: Any] in
                    let m = fleet.byUDID[d.udid] ?? SimulatorDeviceMetrics(udid: d.udid)
                    return ["udid": d.udid, "name": d.name, "memory_mb": m.memoryMB, "cpu_percent": m.cpuPercent,
                            "processes": m.processCount, "uptime": m.uptime, "frozen": m.isFrozen, "buffers": m.bufferMode]
                }
            ])
        case "saved", "saved_list", "saved_save", "saved_restore", "saved_delete":
            let op = action == "saved" ? (Self.optionalString(args, "op") ?? "list") : String(action.dropFirst(6))
            switch op {
            case "list":
                return .object(["states": Self.plain(SimulatorSavedStates.list(includeSizes: true))])
            case "save":
                let udid = try resolveDeviceUDID(args)
                let rec = try SimulatorSavedStates.save(udid: udid, name: try Self.string(args, "name"),
                                                        replace: Self.bool(args, "create") ?? true, hub: try hub())
                return .object(["saved": Self.plain(rec)], summary: "saved state \(rec.name) from \(rec.sourceUDID)")
            case "restore":
                let stateName = try Self.string(args, "name")
                let target = Self.optionalString(args, "udid") ?? Self.optionalString(args, "to") ?? "\(stateName)-restored"
                let outUDID = try SimulatorSavedStates.restore(name: stateName, targetDeviceNameOrUDID: target,
                                                               replace: true, bootAfter: Self.bool(args, "boot") ?? false,
                                                               hub: try hub())
                return .object(["udid": outUDID, "state": stateName])
            case "delete":
                let stateName = try Self.string(args, "name")
                try SimulatorSavedStates.delete(name: stateName)
                return .object(["deleted": stateName])
            default:
                throw GestureHubError("saved op: list, save, restore, delete")
            }
        case "pool", "pool_status", "pool_up", "pool_down":
            let op = action == "pool" ? (Self.optionalString(args, "op") ?? "status") : String(action.dropFirst(5))
            switch op {
            case "status":
                let st = WarmPoolManager.status(hub: try hub(), store: store)
                return .object(Self.plain(st) as? [String: Any] ?? [:])
            case "up":
                let q = DeviceQuery(name: Self.optionalString(args, "name"), runtime: Self.optionalString(args, "runtime"),
                                    family: Self.optionalString(args, "family") ?? "iPhone")
                let st = try WarmPoolManager.up(count: Self.int(args, "count", min: 1, max: 8) ?? 1,
                                                query: q, owner: owner, hub: try hub(), store: store)
                return .object(Self.plain(st) as? [String: Any] ?? [:])
            case "down":
                let removed = try WarmPoolManager.down(deleteDevices: Self.bool(args, "create") ?? false, hub: try hub(), store: store)
                return .object(["stopped": removed])
            default:
                throw GestureHubError("pool op: status, up, down")
            }
        default:
            throw unknown("device", action, Self.deviceActions)
        }
    }

    private func resolveDeviceUDID(_ args: [String: Any]) throws -> String {
        if let token = Self.optionalString(args, "token") {
            return try requireOwnLease(token: token).udid
        }
        return try Self.string(args, "udid")
    }

    /// Appends the AX delta when `describe` is true (after 0.25 s so the UI can settle).
    private func folded(_ c: DeviceController, _ args: [String: Any], _ output: Output) -> Output {
        guard Self.bool(args, "describe") == true else { return output }
        Thread.sleep(forTimeInterval: 0.25)
        var out = output
        do {
            out.appendText(try c.axDescribe(client: owner))
        } catch {
            out.appendText("AX unavailable: \(error.localizedDescription)")
        }
        return out
    }

    private func gestureTool(_ action: String, _ args: [String: Any]) throws -> Output {
        guard Self.gestureActions.contains(action) else { throw unknown("gesture", action, Self.gestureActions) }
        let (c, runner) = try controller(args)
        func play(_ spec: GestureSpec) throws -> Output {
            try runner.play(spec.plan(geometry: c.geometry))
            return .text("Done: \(spec.summary)")
        }
        let output: Output
        switch action {
        case "tap", "long_press":
            if action == "tap", let query = Self.axQuery(args["target"]) {
                let hit = try c.axTap(query: query, runner: runner)
                output = .text("Tapped [\(hit.index)] \(hit.summaryLine)")
                break
            }
            var spec = GestureSpec(kind: action == "tap" ? .tap : .longPress)
            spec.center = NPoint(try Self.required(args, "x"), try Self.required(args, "y"))
            if let f = Self.int(args, "fingers", min: 1, max: 10) { spec.fingers = f }
            if let t = Self.int(args, "taps", min: 1, max: 20) { spec.taps = t }
            if let s = Self.double(args, "seconds") { spec.pressDuration = s } else if action == "long_press" { spec.pressDuration = 1.0 }
            output = try play(spec)
        case "drag":
            var spec = GestureSpec(kind: .drag)
            spec.center = try Self.start(args)
            spec.end = NPoint(try Self.required(args, "x2"), try Self.required(args, "y2"))
            if let f = Self.int(args, "fingers", min: 1, max: 10) { spec.fingers = f }
            if let s = Self.double(args, "seconds") { spec.duration = s }
            output = try play(spec)
        case "swipe":
            var spec = GestureSpec(kind: .swipe)
            guard let dir = SwipeDirection(rawValue: try Self.string(args, "direction")) else { throw GestureHubError("direction: up, down, left, right") }
            spec.direction = dir
            if let x = Self.double(args, "x"), let y = Self.double(args, "y") { spec.center = NPoint(x, y) }
            if let f = Self.int(args, "fingers", min: 1, max: 10) { spec.fingers = f }
            if let d = Self.double(args, "distance") { spec.distance = d }
            output = try play(spec)
        case "pinch":
            var spec = GestureSpec(kind: .pinch)
            spec.center = NPoint(try Self.required(args, "x"), try Self.required(args, "y"))
            spec.startRadius = try Self.required(args, "from")
            spec.endRadius = try Self.required(args, "to")
            if let f = Self.int(args, "fingers", min: 2, max: 10) { spec.fingers = f }
            output = try play(spec)
        case "rotate":
            var spec = GestureSpec(kind: .rotate)
            spec.center = NPoint(try Self.required(args, "x"), try Self.required(args, "y"))
            spec.rotation = try Self.required(args, "degrees")
            if let f = Self.int(args, "fingers", min: 2, max: 10) { spec.fingers = f }
            output = try play(spec)
        case "edge_swipe":
            var spec = GestureSpec(kind: .edgeSwipe)
            guard let edge = ScreenEdge(rawValue: try Self.string(args, "edge")) else { throw GestureHubError("edge: top, bottom, left, right") }
            spec.edge = edge
            output = try play(spec)
        case "touch":
            guard let phase = TouchPhase(rawValue: try Self.string(args, "phase")) else { throw GestureHubError("phase: began, moved, ended") }
            let points = try (args["points"] as? [[String: Any]] ?? []).map { NPoint(try Self.required($0, "x"), try Self.required($0, "y")) }
            guard !points.isEmpty else { throw GestureHubError("points is empty") }
            try c.send(TouchSample(t: 0, phase: phase, points: points))
            output = .text("Sent \(phase.rawValue) with \(points.count) finger(s)")
        default:
            output = try visionGesture(action, args, c)
        }
        return folded(c, args, output)
    }

    private func visionGesture(_ action: String, _ args: [String: Any], _ c: DeviceController) throws -> Output {
        let input = try VisionInput(controller: c)
        switch action {
        case "vision_tap":
            let p = NPoint(try Self.required(args, "x"), try Self.required(args, "y"))
            try input.tap(at: p, hold: Self.double(args, "seconds") ?? 0.1)
            return .text("Looked and pinched at \(p)")
        case "vision_drag":
            let a = try Self.start(args)
            let z = NPoint(try Self.required(args, "x2"), try Self.required(args, "y2"))
            input.dragStyle = Self.bool(args, "scroll") == true ? .scroll : .follow
            try input.drag(from: a, to: z, duration: Self.double(args, "seconds") ?? 0.5)
            return .text("Pinch-dragged (\(input.dragStyle.rawValue)) \(a) → \(z)")
        case "vision_zoom":
            let p = NPoint(try Self.required(args, "x"), try Self.required(args, "y"))
            let scale = try Self.required(args, "scale")
            try input.zoom(at: p, scale: scale, rotation: Self.double(args, "degrees") ?? 0, duration: Self.double(args, "seconds") ?? 0.6)
            return .text(String(format: "Two-hand pinch %.2fx", scale))
        case "vision_hover":
            let p = NPoint(try Self.required(args, "x"), try Self.required(args, "y"))
            try input.hover(at: p)
            return .text("Gaze at \(p)")
        case "vision_camera":
            let x = Self.double(args, "x") ?? 0, y = Self.double(args, "y") ?? 0, z = Self.double(args, "z") ?? 0
            let yaw = Self.double(args, "degrees") ?? 0, pitch = Self.double(args, "pitch") ?? 0
            switch (args["op"] as? String) ?? "show" {
            case "show": break
            case "reset": try input.resetCamera()
            case "set": try input.setCamera(VisionCamera(x: x, y: y, z: z, yaw: yaw, pitch: pitch))
            case "move": try input.moveCamera(right: x, up: y, forward: z)
            case "turn": try input.rotateCamera(yaw: yaw, pitch: pitch)
            case "orbit": try input.orbitCamera(yaw: yaw, pitch: pitch, distance: Self.double(args, "distance") ?? 1.5)
            default: throw GestureHubError("op: show, reset, set, move, turn, orbit")
            }
            let cam = input.cameraState
            return .object(["x": cam.x, "y": cam.y, "z": cam.z, "yaw": cam.yaw, "pitch": cam.pitch])
        default:
            throw unknown("gesture", action, Self.gestureActions)
        }
    }

    private func inputTool(_ action: String, _ args: [String: Any]) throws -> Output {
        guard Self.inputActions.contains(action) else { throw unknown("input", action, Self.inputActions) }
        let (c, _) = try controller(args)
        let output: Output
        switch action {
        case "button":
            guard let button = HardwareButton(rawValue: try Self.string(args, "button")) else { throw GestureHubError("Unknown button") }
            try c.press(button, hold: Self.double(args, "hold") ?? 0.1)
            output = .text("Pressed \(button.rawValue)")
        case "control":
            output = try control(c, args)
        case "type":
            let mode = (args["mode"] as? String).flatMap(TextInputMode.init(rawValue:)) ?? .auto
            try c.type(try Self.string(args, "text"), mode: mode)
            output = .text("Typed")
        case "keyboard_status":
            let current = c.currentKeyboard()
            return .object(["current": current?.identifier ?? NSNull(), "current_label": current?.label ?? NSNull(),
                            "keyboards": c.keyboards().map { ["id": $0.identifier, "label": $0.label] }])
        case "hardware_keyboard":
            let on = Self.bool(args, "connected") ?? true
            try c.setHardwareKeyboard(connected: on)
            output = .text(on ? "Hardware keyboard connected (software keyboard hidden)" : "Software keyboard input")
        case "toggle_keyboard":
            try c.toggleSoftwareKeyboard()
            output = .text("Toggled the software keyboard")
        case "input_language":
            try c.setInputLanguage(try Self.string(args, "language"))
            output = .text("Input language: \(c.currentKeyboard()?.identifier ?? "?")")
        case "add_keyboard":
            let raw = try Self.string(args, "keyboard")
            let id = KeyboardCatalog.all.first { $0.identifier == raw || $0.identifier.hasPrefix(raw + "@") }?.identifier ?? raw
            try c.addKeyboard(id)
            output = .text("Added keyboard \(id)")
        case "orientation":
            guard let o = DeviceOrientation(rawValue: try Self.string(args, "orientation")) else { throw GestureHubError("Unknown orientation") }
            try c.setOrientation(o)
            output = .text("Orientation: \(o.rawValue)")
        case "biometric":
            let rawAct = Self.optionalString(args, "mode") ?? Self.optionalString(args, "text") ?? "match"
            let act = BiometricAction(rawValue: rawAct.lowercased()) ?? .match
            let kind = Self.optionalString(args, "keyboard").flatMap(BiometricKind.init(rawValue:)) ?? .face
            try SimulatorBiometrics.perform(udid: c.udid, session: c.session, action: act, kind: kind)
            output = .text("Biometric \(kind.rawValue): \(act.rawValue)")
        case "pointer":
            let pAct = Self.optionalString(args, "mode") ?? "click"
            let pt = try SimulatorDeterministicTools.pointer(
                controller: c, action: pAct,
                dx: Self.double(args, "dx"), dy: Self.double(args, "dy"),
                nx: Self.double(args, "x"), ny: Self.double(args, "y")
            )
            output = .object(["pointer": pAct, "x": pt.x, "y": pt.y])
        case "trackpad":
            let on = Self.bool(args, "connected") ?? true
            SimulatorDeterministicTools.setTrackpad(udid: c.udid, enabled: on)
            output = .text("Trackpad \(on ? "on" : "off")")
        default: // shake
            try c.shake()
            output = .text("Shook the device")
        }
        return folded(c, args, output)
    }

    private func control(_ c: DeviceController, _ args: [String: Any], legacy: Bool = false) throws -> Output {
        let hold = Self.double(args, "hold") ?? 0.1
        let control: DeviceControl
        switch try Self.string(args, "control") {
        case "hinge":
            let position: Double
            if let posture = (args["posture"] as? String).flatMap(HingePosture.init(rawValue:)) {
                position = posture.position
            } else if let value = Self.double(args, "value") {
                position = value
            } else if legacy {
                throw GestureHubError("value 값이 필요합니다")
            } else {
                guard let angle = c.liveHingeAngle() else { throw GestureHubError("No hinge angle: not a foldable, or no value/posture given") }
                return .object(["hinge_degrees": (angle * 10).rounded() / 10])
            }
            control = .hinge(position: position, duration: 0.4)
        case "crown": control = .crown(steps: Self.double(args, "value") ?? 1)
        case "crown_press": control = .crownPress(hold: hold)
        case "side_button": control = .sideButton(hold: hold)
        case "action_button": control = .actionButton(hold: hold)
        case "camera_control": control = .cameraControl
        case "double_tap", "doubletap": control = .watchGesture(.doubleTap)
        case "wrist_flick", "wristflick": control = .watchGesture(.wristFlick)
        case "remote":
            guard let button = RemoteButton(rawValue: (args["remote"] as? String) ?? (args["button"] as? String) ?? "") else {
                throw GestureHubError("remote: \(RemoteButton.allCases.map(\.rawValue).joined(separator: ", "))")
            }
            control = .remote(button)
        default: throw GestureHubError("Unknown control")
        }
        try c.apply(control)
        if !legacy, case .hinge(let position, _) = control {
            let live = c.liveHingeAngle()
            return .object(["hinge_target_degrees": (position * 1800).rounded() / 10,
                            "hinge_degrees": live.map { ($0 * 10).rounded() / 10 as Any } ?? NSNull(),
                            "display": c.currentDisplayRole ?? NSNull()])
        }
        return .text(legacy ? "완료: \(control.summary)" : "Done: \(control)")
    }

    private func inspectTool(_ action: String, _ args: [String: Any]) throws -> Output {
        guard Self.inspectActions.contains(action) else { throw unknown("inspect", action, Self.inspectActions) }
        let (c, _) = try controller(args)
        switch action {
        case "screenshot":
            if Self.bool(args, "dual") == true, let outPath = Self.optionalString(args, "path") {
                let dual = try FoldableDualScreenshot.capture(
                    controller: c, baseOutputURL: URL(fileURLWithPath: outPath),
                    settleSeconds: Self.double(args, "seconds") ?? 1.2
                )
                return .object(["folded": dual.foldedPath, "unfolded": dual.unfoldedPath, "elapsed_ms": dual.elapsedMs])
            }
            guard let surface = c.copySurface(), let full = SurfaceImage.cgImage(from: surface) else {
                throw GestureHubError("Could not read the screen")
            }
            let maxSide = Self.int(args, "max_size", min: 64, max: 8192) ?? Int(max(c.pointSize.width, c.pointSize.height).rounded())
            var image = SurfaceImage.resized(full, maxSide: maxSide)
            if Self.bool(args, "guides") == true {
                let elements = try c.axElements().elements.filter(\.isVisible)
                image = try SimulatorAXGuideRenderer.drawGuides(on: image, elements: elements,
                                                                 gridStep: Self.double(args, "grid_step").map { CGFloat($0) })
            }
            let png = (args["format"] as? String) == "png"
            let data = png ? try SurfaceImage.png(image) : try SurfaceImage.jpeg(image, quality: Self.double(args, "quality") ?? 0.72)
            return .image(data, mime: png ? "image/png" : "image/jpeg",
                          note: "\(image.width)x\(image.height) \(png ? "png" : "jpeg") \(data.count)B (screen \(Int(c.pixelSize.width))x\(Int(c.pixelSize.height))px)")
        case "describe":
            let full = Self.bool(args, "full") == true || (args["tree"] as? String) == "full"
            var desc = try c.axDescribe(client: owner, full: full)
            if Self.bool(args, "ocr") == true {
                let ocr = try SimulatorOCR.recognize(controller: c)
                let ocrLines = ocr.items.map { String(format: "[OCR %.2f,%.2f] %@", $0.centerX, $0.centerY, $0.text) }.joined(separator: "\n")
                desc += "\n--- Vision OCR (\(ocr.items.count) items, \(String(format: "%.1f", ocr.elapsedMs))ms) ---\n" + ocrLines
            }
            return .text(desc)
        case "ocr":
            let rep = try SimulatorOCR.recognize(controller: c)
            return .object(["elapsed_ms": rep.elapsedMs, "count": rep.items.count, "items": Self.plain(rep.items)])
        case "audit":
            let snap = try c.axElements()
            let rep = SimulatorAXAuditor.audit(elements: snap.elements, screenSize: snap.screenSize)
            return .object(["score": rep.score, "elements": snap.elements.count, "issues": Self.plain(rep.issues)])
        case "ps":
            let sort = Self.optionalString(args, "sort").flatMap(SimulatorProcessSort.init(rawValue:)) ?? .cpu
            let list = SimulatorProcessInspector.list(udid: c.udid, filter: Self.optionalString(args, "filter"), sortBy: sort)
            return .object(["count": list.count, "processes": Self.plain(list)])
        case "profile":
            let target = Self.optionalString(args, "bundle_id") ?? Self.optionalString(args, "filter") ?? "SpringBoard"
            let fmt = Self.optionalString(args, "format").flatMap(SimulatorProfileFormat.init(rawValue:)) ?? .speedscope
            let outURL = Self.optionalString(args, "path").map { URL(fileURLWithPath: $0) }
            let rep = try SimulatorProfiler.sample(udid: c.udid, target: target,
                                                   seconds: Self.int(args, "seconds", min: 1, max: 60) ?? 3,
                                                   format: fmt, outputURL: outURL)
            if fmt == .text && outURL == nil { return .text(rep.renderedOutput) }
            return .object(["pid": rep.pid, "process": rep.processName, "samples": rep.totalSamples,
                            "format": rep.format.rawValue, "path": rep.outputPath ?? NSNull(),
                            "hot_symbols": Self.plain(rep.hotSymbols)])
        case "benchmark":
            let rep = try SimulatorBenchmark.run(controller: c, samples: Self.int(args, "max_size", min: 1, max: 20) ?? 3, includeFreezeThaw: false)
            return .object(rep.toJSON())
        case "compare":
            let rep = try SimulatorDeterministicTools.compareScreen(
                controller: c,
                baselineURL: URL(fileURLWithPath: try Self.string(args, "path")),
                tolerance: Self.double(args, "tolerance") ?? 0.01,
                recordMissing: Self.bool(args, "full") ?? false
            )
            return .object(Self.plain(rep) as? [String: Any] ?? [:])
        case "wait":
            guard let query = Self.axQuery(args["target"]) else { throw GestureHubError("target is required") }
            let hit = try c.axWait(query: query, timeout: min(60, max(0, Self.double(args, "seconds") ?? Self.double(args, "timeout") ?? 10)))
            return .text("Found [\(hit.index)] \(hit.summaryLine)")
        case "ax_action":
            guard let query = Self.axQuery(args["target"]) else { throw GestureHubError("target is required") }
            let action = (args["ax"] as? String).flatMap(SimulatorAXAction.init(rawValue:)) ?? .press
            let hit = try c.axPerform(query: query, action: action)
            return folded(c, args, .text("\(action.rawValue) [\(hit.index)] \(hit.summaryLine)"))
        default: // logs
            let bundleID = try Self.string(args, "bundle_id")
            let seconds = min(15, max(0.5, Self.double(args, "seconds") ?? 3))
            let maxLines = 200
            let lock = NSLock()
            var lines: [String] = [], dropped = 0
            let collect: (String) -> Void = { line in
                lock.withLock { if lines.count < maxLines { lines.append(line) } else { dropped += 1 } }
            }
            if Self.bool(args, "console") == true {
                try c.launchWithConsolePTY(bundleID: bundleID, seconds: seconds, filter: Self.optionalString(args, "filter"), onLine: collect)
            } else {
                try c.streamAppLogs(bundleID: bundleID, filter: Self.optionalString(args, "filter"), seconds: seconds,
                                    includeDebug: Self.bool(args, "debug") ?? false, onLine: collect)
            }
            let (out, more) = lock.withLock { (lines, dropped) }
            let tail = more > 0 ? "\n… \(more) more line(s) dropped" : ""
            return .text(out.isEmpty ? "No log lines in \(seconds)s" : out.joined(separator: "\n") + tail)
        }
    }

    private func appTool(_ action: String, _ args: [String: Any]) throws -> Output {
        guard Self.appActions.contains(action) else { throw unknown("app", action, Self.appActions) }
        let (c, runner) = try controller(args)
        switch action {
        case "launch":
            try runner.launchAndWaitUntilReady(bundleID: try Self.string(args, "bundle_id"))
            return folded(c, args, .text("Launched"))
        case "terminate":
            try c.terminate(bundleID: try Self.string(args, "bundle_id"))
            return .text("Terminated")
        case "install":
            try Shell.run("/usr/bin/xcrun", ["simctl", "install", c.udid, try Self.string(args, "path")])
            return .text("Installed")
        case "open_url":
            try c.openURL(try Self.string(args, "url"))
            return folded(c, args, .text("Opened"))
        case "location":
            try c.setLocation(latitude: try Self.required(args, "latitude"), longitude: try Self.required(args, "longitude"))
            return .text("Location set")
        case "push":
            let payload: String
            if let object = args["payload"] as? [String: Any] { payload = Self.compactJSON(object) } else { payload = try Self.string(args, "payload") }
            try c.push(bundleID: try Self.string(args, "bundle_id"), payload: payload)
            return .text("Pushed")
        case "privacy":
            let grant = Self.bool(args, "grant") ?? true
            try c.privacy(grant: grant, service: try Self.string(args, "service"), bundleID: try Self.string(args, "bundle_id"))
            return .text(grant ? "Granted" : "Revoked")
        case "status_bar":
            let on = Self.bool(args, "enabled") ?? true
            try c.overrideStatusBar(on)
            return .text(on ? "Status bar overridden (9:41)" : "Status bar cleared")
        case "ui_get":
            let ui = c.uiSettings()
            return .object(["dark": ui.dark.map { $0 as Any } ?? NSNull(), "content_size": ui.contentSize?.rawValue ?? NSNull(),
                            "increase_contrast": ui.increaseContrast.map { $0 as Any } ?? NSNull()])
        case "ui_appearance":
            try c.setAppearance(dark: try Self.string(args, "mode") == "dark")
            return .text("Appearance changed")
        case "ui_content_size":
            guard let size = ContentSize(rawValue: try Self.string(args, "size")) else { throw GestureHubError("Unknown content size") }
            try c.setContentSize(size)
            return .text("Content size: \(size.rawValue)")
        case "ui_contrast":
            let on = Self.bool(args, "enabled") ?? false
            try c.setIncreaseContrast(on)
            return .text(on ? "Increase contrast on" : "Increase contrast off")
        case "photos":
            let paths = (args["paths"] as? [String]) ?? Self.optionalString(args, "path").map { [$0] } ?? []
            guard !paths.isEmpty else { throw GestureHubError("paths is required") }
            return .object(["added": try c.seedPhotos(imagePaths: paths)])
        case "scenario":
            let url = URL(fileURLWithPath: try Self.string(args, "path"))
            let report = runner.test(try Scenario.load(from: url), context: .beside(scenarioFile: url))
            return .object(["failures": report.failures, "steps": report.results.map { r -> [String: Any] in
                var step: [String: Any] = ["n": r.index + 1, "status": "\(r.status)", "summary": r.summary]
                if let m = r.message { step["message"] = m }
                return step
            }])
        case "net":
            let op = Self.optionalString(args, "op") ?? "log"
            switch op {
            case "capture":
                let msg = try SimulatorNetworkManager.shared.setCapture(
                    udid: c.udid, bundleID: try Self.string(args, "bundle_id"),
                    enabled: Self.bool(args, "enabled") ?? true, relaunch: Self.bool(args, "grant") ?? false
                )
                return .text(msg)
            case "log":
                let list = SimulatorNetworkManager.shared.logs(udid: c.udid, bundleID: Self.optionalString(args, "bundle_id"),
                                                               filter: Self.optionalString(args, "url"))
                return .object(["count": list.count, "events": Self.plain(list)])
            case "mock_add":
                let rule = try SimulatorNetworkManager.shared.addMock(
                    udid: c.udid, url: try Self.string(args, "url"), status: Self.int(args, "status"),
                    body: Self.optionalString(args, "payload"), latencyMs: nil, fail: Self.optionalString(args, "fail")
                )
                return .object(["mock": Self.plain(rule)], summary: "mock id=\(rule.id) url=\(rule.url)")
            case "mock_list":
                let rules = SimulatorNetworkManager.shared.listMocks(udid: c.udid)
                return .object(["count": rules.count, "mocks": Self.plain(rules)])
            case "mock_clear":
                try SimulatorNetworkManager.shared.clearMocks(udid: c.udid)
                return .text("Cleared network mocks")
            default:
                throw GestureHubError("net op: capture, log, mock_add, mock_list, mock_clear")
            }
        case "app_cache":
            let op = Self.optionalString(args, "op") ?? "inspect"
            switch op {
            case "inspect":
                let fp = try MachOAppCache.inspect(appURL: URL(fileURLWithPath: try Self.string(args, "path")))
                return .object(Self.plain(fp) as? [String: Any] ?? [:])
            case "diff":
                let d = try MachOAppCache.diff(udid: c.udid, appURL: URL(fileURLWithPath: try Self.string(args, "path")))
                return .object(Self.plain(d) as? [String: Any] ?? [:])
            case "install":
                let r = try MachOAppCache.installSmart(udid: c.udid, appURL: URL(fileURLWithPath: try Self.string(args, "path")),
                                                       ifChanged: Self.bool(args, "enabled") ?? true)
                return .object(["skipped": r.skipped, "bundle_id": r.fingerprint.bundleID, "elapsed_ms": r.elapsedMs])
            case "clear":
                return .object(["removed": MachOAppCache.clear(udid: c.udid)])
            default:
                throw GestureHubError("app_cache op: inspect, diff, install, clear")
            }
        case "env":
            let loc: (Double, Double)? = (Self.double(args, "latitude") != nil && Self.double(args, "longitude") != nil)
                ? (Self.double(args, "latitude")!, Self.double(args, "longitude")!) : nil
            let grants: [(String, String)]
            if let svc = Self.optionalString(args, "service"), let bid = Self.optionalString(args, "bundle_id") {
                grants = [(svc, bid)]
            } else { grants = [] }
            let applied = try SimulatorDeterministicTools.applyEnvironment(
                udid: c.udid, appearance: Self.optionalString(args, "mode"),
                language: Self.optionalString(args, "language"), locale: Self.optionalString(args, "locale"),
                timezone: Self.optionalString(args, "timezone"), location: loc, grants: grants,
                resetKeychain: Self.bool(args, "enabled") ?? false, restart: Self.bool(args, "relaunch") ?? false
            )
            return .object(["applied": applied])
        case "fidelity":
            let cur = try SimulatorDeterministicTools.fidelity(udid: c.udid, mode: Self.optionalString(args, "mode"))
            return .object(["fidelity": cur])
        default: // sensor_replay
            let token = try Self.string(args, "token")
            let stager = try SensorReplayStager(store: store)
            let receipt = try stager.stageSimulator(udid: c.udid, bundleID: try Self.string(args, "bundle_id"),
                                                    timeline: try Self.timeline(args),
                                                    requester: .init(owner: owner, leaseToken: token))
            return .object(["receipt": Self.plain(receipt)], summary: Self.receiptSummary(receipt))
        }
    }

    static func receiptSummary(_ r: SensorReplayStagingReceipt) -> String {
        "staged \(r.fileName) events=\(r.summary.eventCount) duration_ms=\(r.summary.durationMs) bytes=\(r.bytes)"
    }

    /// Timeline bytes from `timeline` (inline JSON string or object) or `path`.
    static func timeline(_ args: [String: Any]) throws -> Data {
        if let object = args["timeline"] as? [String: Any] { return encode(object) }
        if let text = optionalString(args, "timeline") {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("{") || trimmed.hasPrefix("[") { return Data(trimmed.utf8) }
            return try readBoundedTimelineFile(at: text)
        }
        return try readBoundedTimelineFile(at: try string(args, "path"))
    }

    private static func readBoundedTimelineFile(at path: String) throws -> Data {
        var st = stat()
        guard stat(path, &st) == 0 else {
            throw GestureHubError("Cannot read timeline file at \(path): \(String(cString: strerror(errno)))")
        }
        guard (st.st_mode & S_IFMT) == S_IFREG else {
            throw GestureHubError("Timeline path is not a regular file: \(path)")
        }
        guard st.st_size >= 0 && st.st_size <= Int64(SensorReplayTimeline.byteLimit) else {
            throw SensorReplayStagingError.tooLarge(bytes: Int(min(st.st_size, Int64(Int.max))))
        }
        return try Data(contentsOf: URL(fileURLWithPath: path))
    }

    private func libraryTool(_ action: String, _ args: [String: Any]) throws -> Output {
        if action == "pair" {
            let op = Self.optionalString(args, "op") ?? "list"
            switch op {
            case "list":
                return .object(["pairs": Self.plain(try SimulatorPairing.listPairs())])
            case "create":
                let id = try SimulatorPairing.pair(watchUDID: try Self.string(args, "udid"), phoneUDID: try Self.string(args, "name"))
                return .object(["pair_udid": id])
            case "unpair":
                let id = try Self.string(args, "udid")
                try SimulatorPairing.unpair(pairUDID: id)
                return .object(["unpaired": id])
            case "activate":
                let id = try Self.string(args, "udid")
                try SimulatorPairing.activate(pairUDID: id)
                return .object(["activated": id])
            default:
                throw GestureHubError("pair op: list, create, unpair, activate")
            }
        }
        let names = ["runtimes": "list_runtimes", "device_types": "list_device_types", "create_device": "create_device",
                     "install_runtime": "install_runtime", "job_status": "runtime_job_status", "cancel_job": "cancel_runtime_job",
                     "catalog": "device_catalog", "update_catalog": "update_device_catalog"]
        guard let name = names[action], let value = try DeviceLibraryTools.result(name, args) else {
            throw unknown("library", action, Self.libraryActions)
        }
        switch value {
        case let d as [String: Any]: return .object(d)
        case let list as [Any]: return .object([action == "job_status" ? "jobs" : action: list])
        case let s as String: return .text(s)
        default: return .text("\(value)")
        }
    }

    private func webInspectorTool(_ action: String, _ args: [String: Any]) throws -> Output {
        let query = WebInspectorQuery(device: Self.optionalString(args, "device"), app: Self.optionalString(args, "app"),
                                      page: Self.optionalString(args, "page"))
        let capture = WebInspectorCaptureOptions(seconds: min(60, max(0.5, Self.double(args, "seconds") ?? 5)),
                                                 reload: Self.bool(args, "reload") ?? false, url: Self.optionalString(args, "url"))
        let webAction: WebInspectorAction
        switch action {
        case "list":
            // Read-only: lists pages without opening any of them.
            guard case .listing(let listing) = try webInspector.perform(.listTargets, on: query, authorize: nil) else {
                throw GestureHubError("webinspector list returned no listing")
            }
            return .object(Self.plain(listing) as? [String: Any] ?? [:])
        case "eval": webAction = .evaluateJS(code: try Self.string(args, "code"), awaitPromise: Self.bool(args, "await") ?? false)
        case "navigate": webAction = .navigate(url: try Self.string(args, "url"))
        case "reload": webAction = .reload
        case "screenshot": webAction = .captureScreenshot
        case "console": webAction = .readConsole(capture)
        case "network": webAction = .readNetwork(capture, headers: Self.bool(args, "headers") ?? false, bodies: Self.bool(args, "bodies") ?? false)
        case "cookies": webAction = .readCookies(name: Self.optionalString(args, "name"), includeValues: Self.bool(args, "values") ?? false)
        default:
            throw unknown("webinspector", action, Self.webActions)
        }
        // The backend resolves exactly one page (no match or several matches is an error) and calls the gate with it
        // before it opens the page, so no action runs on a target this session may not touch.
        let token = Self.optionalString(args, "token")
        let result = try webInspector.perform(webAction, on: query) { [self] target in
            try self.authorizeWebInspector(target, token: token)
        }
        switch result {
        case .listing(let listing):
            return .object(Self.plain(listing) as? [String: Any] ?? [:])
        case .text(let text):
            return .text(text)
        case .lines(let lines):
            let empty: String
            switch action {
            case "console": empty = "No console messages"
            case "network": empty = "No network events"
            default: empty = "No cookies"
            }
            return .text(lines.isEmpty ? empty : lines.joined(separator: "\n"))
        case .screenshot(let shot):
            let (data, mime) = Self.reencodeJPEG(shot.imageData, maxSide: nil) ?? (shot.imageData, shot.mimeType)
            return .image(data, mime: mime, note: "viewport \(shot.width)x\(shot.height) css px, \(data.count)B")
        }
    }

    /// Access gate for every webinspector action except `list`.
    /// - Simulator page: this session must hold the simulator's lease (`token`, or any live lease of this process),
    ///   and the simulator must not be protected.
    /// - USB device page: the device must be the one this session allowed with `physical allow`.
    func authorizeWebInspector(_ target: WebInspectorTarget, token: String?) throws {
        let id = target.connectionID
        switch target.connectionKind {
        case .simulator:
            if store.protections().contains(where: { $0.udid.caseInsensitiveCompare(id) == .orderedSame }) {
                throw GestureHubError("webinspector refused: simulator \(id) is protected")
            }
            let lease: DeviceLease
            if let token {
                lease = try requireOwnLease(token: token)
                guard lease.udid.caseInsensitiveCompare(id) == .orderedSame else {
                    throw LeaseError.wrongDevice(token: token, leased: lease.udid, requested: id)
                }
            } else {
                let pid = getpid()
                guard let own = store.leases().first(where: { $0.pid == pid && $0.udid.caseInsensitiveCompare(id) == .orderedSame }) else {
                    throw GestureHubError("webinspector refused: simulator \(id) is not leased by this session; device acquire it first and pass token")
                }
                lease = own
            }
            try store.validate(token: lease.token, udid: lease.udid, extend: 900)
        case .device:
            guard let allowed = physicalAllowance.allowedDevice,
                  allowed.identifier.uuidString.caseInsensitiveCompare(id) == .orderedSame
                    || allowed.hardwareUDID.map({ $0.caseInsensitiveCompare(id) == .orderedSame }) == true else {
                throw GestureHubError("webinspector refused: device \(id) is not allowed in this session; physical allow it first")
            }
        }
    }

    /// PNG/other image bytes → JPEG (optionally shrunk). nil when the data is not a decodable image.
    static func reencodeJPEG(_ data: Data, maxSide: Int?, quality: Double = 0.72) -> (Data, String)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let shrunk = maxSide.map { SurfaceImage.resized(image, maxSide: $0) } ?? image
        guard let jpeg = try? SurfaceImage.jpeg(shrunk, quality: quality) else { return nil }
        return (jpeg, "image/jpeg")
    }

    // MARK: - Physical devices (always off the main thread)

    /// Runs `body` on `queue` and waits for it. On the main thread the wait turns the main run loop (default mode), so run loop
    /// sources and, at top level, main-queue blocks keep running; it never blocks main on a bare semaphore.
    /// Note: when the caller is itself inside a main-queue block, CF does not drain the main dispatch queue re-entrantly, so a
    /// body that waits on `DispatchQueue.main` work from there can still stall; call it from top level or a background thread.
    /// With `timeout` (seconds) it throws `GestureMCPTimedOut` when `body` has not returned by then; `body` keeps running.
    public static func offMain<T>(queue: DispatchQueue = .global(qos: .userInitiated), timeout: Double? = nil,
                                  _ body: @escaping () throws -> T) throws -> T {
        let box = GestureMCPBox<Result<T, Error>>()
        let done = DispatchSemaphore(value: 0)
        queue.async {
            box.value = Result { try body() }
            done.signal()
        }
        if Thread.isMainThread {
            let keepAlive = Timer(timeInterval: 3600, repeats: true) { _ in }
            RunLoop.main.add(keepAlive, forMode: .default)
            defer { keepAlive.invalidate() }
            let deadline = timeout.map { Date(timeIntervalSinceNow: $0) }
            while done.wait(timeout: .now()) == .timedOut {
                if let deadline, Date() >= deadline { throw GestureMCPTimedOut(seconds: timeout ?? 0) }
                if !RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.05)) {
                    Thread.sleep(forTimeInterval: 0.01)
                }
            }
        } else if let timeout {
            guard done.wait(timeout: .now() + max(0, timeout)) == .success else { throw GestureMCPTimedOut(seconds: timeout) }
        } else {
            done.wait()
        }
        return try box.value!.get()
    }

    private func physicalDevice(_ args: [String: Any]) throws -> PhysicalDeviceInfo {
        if let raw = Self.optionalString(args, "device") {
            return try physical.allowance.requireAllowed(try PhysicalDeviceAllowanceStore.parseIdentifier(raw))
        }
        guard let allowed = physical.allowance.allowedDevice else {
            throw PhysicalDeviceError.invalidArgument("No allowed device: physical allow(device UUID) first.")
        }
        return allowed
    }

    private func selector(_ args: [String: Any]) throws -> PhysicalXCTestSelector {
        if let id = Self.optionalString(args, "identifier") { return .identifier(id) }
        if let label = Self.optionalString(args, "label") { return .label(label) }
        throw PhysicalXCTestError.refused("identifier or label is required")
    }

    private func xctest(_ device: PhysicalDeviceInfo) throws -> PhysicalXCTestSession {
        guard let session = xctestSessions[device.identifier] else {
            throw PhysicalXCTestError.refused("No XCTest session: physical xctest_start first.")
        }
        return session
    }

    func physicalTool(_ action: String, _ args: [String: Any]) throws -> Output {
        precondition(!Thread.isMainThread, "physical calls must run off the main thread")
        func report(_ r: PhysicalInputReport) -> Output {
            .object(["action": r.action, "acknowledged": r.acknowledged, "message": r.message],
                    summary: r.acknowledged ? "\(r.action) sent; connection drained (\(r.barrierMilliseconds ?? 0) ms). Check the screen to confirm"
                                            : "\(r.action) submitted; delivery unconfirmed. Check the screen")
        }
        switch action {
        case "list":
            return .object(["devices": Self.plain(try physical.listDevices()),
                            "allowed": physical.allowance.allowedDevice.map { $0.identifier.uuidString } ?? NSNull()])
        case "allow":
            let allowed = try physical.allow(deviceID: try Self.string(args, "device"))
            return .object(["allowed": Self.plain(allowed)], summary: "allowed identifier=\(allowed.identifier.uuidString) platform=\(allowed.platform.rawValue)")
        case "release":
            let raw = try Self.optionalString(args, "device") ?? physicalDevice(args).identifier.uuidString
            if let id = UUID(uuidString: raw), let session = xctestSessions.removeValue(forKey: id) { session.stop() }
            return .object(["released": try physical.release(deviceID: raw)])
        case "screenshot":
            let device = try physicalDevice(args)
            let png = try physical.screenshot(deviceID: device.identifier)
            let maxSide = Self.int(args, "max_size", min: 64, max: 8192) ?? 1024
            let (data, mime) = Self.reencodeJPEG(png, maxSide: maxSide) ?? (png, "image/png")
            return .image(data, mime: mime, note: "\(device.name) \(data.count)B")
        case "tap":
            let device = try physicalDevice(args)
            return report(try physical.tap(deviceID: device.identifier, x: try Self.required(args, "x"), y: try Self.required(args, "y"),
                                           holdSeconds: Self.double(args, "seconds") ?? 0.05))
        case "swipe":
            let device = try physicalDevice(args)
            return report(try physical.swipe(deviceID: device.identifier,
                                             from: try Self.start(args).cgPoint,
                                             to: CGPoint(x: try Self.required(args, "x2"), y: try Self.required(args, "y2")),
                                             seconds: Self.double(args, "seconds") ?? 0.3))
        case "button":
            let device = try physicalDevice(args)
            guard let button = PhysicalButton(rawValue: try Self.string(args, "button")) else {
                throw PhysicalDeviceError.invalidArgument("button: \(PhysicalButton.allCases.map(\.rawValue).joined(separator: ", "))")
            }
            return report(try physical.press(button, deviceID: device.identifier, holdSeconds: Self.double(args, "seconds") ?? 0.1))
        case "type":
            let device = try physicalDevice(args)
            return report(try physical.type(try Self.string(args, "text"), deviceID: device.identifier))
        case "sensor_replay":
            let device = try physicalDevice(args)
            let receipt = try SensorReplayStager(store: store).stageDevice(
                identifier: device.identifier.uuidString, bundleID: try Self.string(args, "bundle_id"),
                timeline: try Self.timeline(args), requester: .init(owner: owner))
            return .object(["receipt": Self.plain(receipt)], summary: Self.receiptSummary(receipt))
        case "xctest_start":
            let device = try physicalDevice(args)
            if let old = xctestSessions.removeValue(forKey: device.identifier) { old.stop() }
            let session = try PhysicalXCTestSession.start(device: device, manager: physical, target: Self.optionalString(args, "bundle_id"))
            xctestSessions[device.identifier] = session
            return .object(["session": session.sessionID.uuidString, "transport": session.transportKind.rawValue, "state": session.state.rawValue])
        case "xctest_status":
            return .object(["state": try xctest(try physicalDevice(args)).status().rawValue])
        case "xctest_ping":
            return .text(try xctest(try physicalDevice(args)).ping())
        case "xctest_activate":
            try xctest(try physicalDevice(args)).activate()
            return .text("Activated")
        case "xctest_describe":
            let snapshot = try xctest(try physicalDevice(args)).describe()
            let lines = snapshot.elements.map { e in
                String(repeating: " ", count: e.depth) + "type=\(e.type) id=\(e.identifier) label=\(e.label)" + (e.value.map { " value=\($0)" } ?? "")
                    + (e.enabled ? "" : " disabled")
            }
            return .text(lines.joined(separator: "\n") + (snapshot.truncated ? "\n… truncated" : ""))
        case "xctest_wait":
            let found = try xctest(try physicalDevice(args)).wait(for: try selector(args), seconds: Self.double(args, "seconds") ?? 3)
            return .object(["found": found])
        case "xctest_tap":
            try xctest(try physicalDevice(args)).tap(try selector(args))
            return .text("Tapped")
        case "xctest_type":
            try xctest(try physicalDevice(args)).type(try Self.string(args, "text"), into: try selector(args))
            return .text("Typed")
        case "xctest_stop":
            let device = try physicalDevice(args)
            guard let session = xctestSessions.removeValue(forKey: device.identifier) else { return .object(["stopped": false]) }
            return .object(["stopped": true, "clean": session.stop()])
        default:
            throw unknown("physical", action, Self.physicalActions)
        }
    }

    private func stopPhysicalSessions() {
        do {
            try physicalGate.run("shutdown") {
                let sessions = Array(self.xctestSessions.values)
                self.xctestSessions.removeAll()
                sessions.forEach { $0.stop() }
            }
        } catch {
            // A stuck physical call holds the queue: end the xcodebuild runners this process launched, and nothing else.
            PhysicalRunnerProcesses.shared.terminateAll()
        }
    }

    // MARK: - JSON helpers shared with gesturectl

    public static func leaseJSON(_ lease: DeviceLease, device: GHSimDeviceInfo? = nil) -> [String: Any] {
        var out: [String: Any] = [
            "udid": lease.udid, "token": lease.token, "owner": lease.owner, "kind": lease.kind.rawValue,
            "pid": lease.pid, "expiresIn": Int(max(0, lease.remaining)),
            "acquiredAt": ISO8601DateFormatter().string(from: lease.acquiredAt),
        ]
        if let purpose = lease.purpose { out["purpose"] = purpose }
        if let identity = lease.identity { out["agent"] = identity.label }
        if let device {
            out["name"] = device.name
            out["runtime"] = device.runtimeName
            out["family"] = DeviceFamily(device: device).label
        }
        return out
    }

    public static func queueEntryJSON(_ entry: LeaseQueueEntry) -> [String: Any] {
        var out: [String: Any] = [
            "udid": entry.udid,
            "position": entry.position,
            "owner": entry.owner,
            "agent": entry.label,
            "pid": Int(entry.pid),
            "enqueuedAt": ISO8601DateFormatter().string(from: entry.enqueuedAt),
        ]
        if let purpose = entry.purpose { out["purpose"] = purpose }
        return out
    }

    public static func sessionRecordJSON(_ record: AgentSessionRecord) -> [String: Any] {
        let iso = ISO8601DateFormatter()
        var stateObj: [String: Any] = ["kind": record.state.kind, "summary": record.state.summary]
        switch record.state {
        case .idle:
            break
        case .busy(let tool, let action, let udid):
            stateObj["tool"] = tool
            if !action.isEmpty { stateObj["action"] = action }
            if let udid { stateObj["udid"] = udid }
        case .waitingDevice(let udid, let position, let purpose):
            stateObj["udid"] = udid
            stateObj["position"] = position
            if let purpose { stateObj["purpose"] = purpose }
        case .waitingBudget(let position, let purpose):
            stateObj["position"] = position
            if let purpose { stateObj["purpose"] = purpose }
        }
        return [
            "id": record.id,
            "agent": record.identity.agentName,
            "provider": record.identity.provider,
            "project": record.identity.project,
            "label": record.identity.label,
            "session_id": record.identity.sessionID,
            "owner": record.owner,
            "pid": Int(record.pid),
            "startedAt": iso.string(from: record.startedAt),
            "lastSeenAt": iso.string(from: record.lastSeenAt),
            "state": stateObj,
            "leased_udids": record.leasedUDIDs,
        ]
    }

    // MARK: - Legacy (41 tools)

    static var legacyToolDefinitions: [[String: Any]] {
        func str(_ d: String) -> [String: Any] { ["type": "string", "description": d] }
        func num(_ d: String) -> [String: Any] { ["type": "number", "description": d] }
        func choice(_ values: [String], _ d: String = "") -> [String: Any] { ["type": "string", "enum": values, "description": d] }
        let token: [String: Any] = ["type": "string", "description": "acquire_device로 받은 임대 token"]
        let point = ["x": num("0~1"), "y": num("0~1")]
        return [
            tool("list_devices", "시뮬레이터 목록과 각 기기의 사용(임대)·보호 상태", ["family": str("iPhone, iPad, watch, tv, vision"), "runtime": str("예: iOS 27.0"), "name": str("이름 일부")]),
            tool("acquire_device", "기기를 빌린다. udid 또는 조건(name/runtime/family)을 준다. 받은 token을 다른 도구에 준다",
                 ["udid": s, "name": str("기기 이름 일부(예: iPhone 17 Pro)"), "runtime": str("런타임 이름 일부(예: iOS 27.0)"),
                  "family": str("iPhone, iPad, watch, tv, vision"), "boot": ["type": "boolean", "description": "빈 기기가 없으면 꺼진 기기를 켠다(기본 true)"],
                  "create": ["type": "boolean", "description": "그래도 없으면 같은 종류의 새 기기를 만든다(기본 false)"],
                  "purpose": str("무엇에 쓰는지(다른 에이전트에게 보임)"), "wait_seconds": num("사용 중이면 기다릴 시간(기본 60)"),
                  "ttl_seconds": num("임대 길이(기본 900). 도구를 쓸 때마다 늘어난다")]),
            tool("release_device", "빌린 기기를 돌려준다", ["token": token], ["token"]),
            tool("lease_status", "기기를 누가 쓰고 있는지", ["udid": s], ["udid"]),
            tool("screenshot", "지금 화면을 PNG 이미지로", ["token": token, "max_size": num("긴 변 최대 픽셀(기본 1024)")], ["token"]),
            tool("tap", "탭(여러 손가락·여러 번 가능)", ["token": token, "x": n, "y": n, "fingers": i, "taps": i], ["token", "x", "y"]),
            tool("long_press", "길게 누르기", ["token": token, "x": n, "y": n, "seconds": n, "fingers": i], ["token", "x", "y"]),
            tool("drag", "끌기(손가락 여러 개 가능)", ["token": token, "x1": n, "y1": n, "x2": n, "y2": n, "fingers": i, "seconds": n], ["token", "x1", "y1", "x2", "y2"]),
            tool("swipe", "쓸기", ["token": token, "direction": choice(["up", "down", "left", "right"]), "x": n, "y": n, "fingers": i, "distance": num("0~1")], ["token", "direction"]),
            tool("pinch", "핀치(from/to는 손가락이 중심에서 떨어진 거리, 0~1)", ["token": token, "x": n, "y": n, "from": n, "to": n, "fingers": i], ["token", "x", "y", "from", "to"]),
            tool("rotate_gesture", "두 손가락 이상으로 돌리기", ["token": token, "x": n, "y": n, "degrees": n, "fingers": i], ["token", "x", "y", "degrees"]),
            tool("edge_swipe", "화면 가장자리에서 쓸기(홈으로 가기, 알림 센터 등 시스템 제스처)", ["token": token, "edge": choice(["top", "bottom", "left", "right"])], ["token", "edge"]),
            tool("touch", "손가락 위치를 그대로 한 번 보낸다(began → moved → ended 순서로 직접 조합)",
                 ["token": token, "phase": choice(["began", "moved", "ended"]), "points": ["type": "array", "items": ["type": "object", "properties": point, "required": ["x", "y"]]]], ["token", "phase", "points"]),
            tool("press_button", "하드웨어 버튼", ["token": token, "button": choice(HardwareButton.allCases.map(\.rawValue)), "hold": num("누르고 있을 초")], ["token", "button"]),
            tool("type_text", "글자 입력. 기본(auto)은 영문·숫자·기호를 키로, 한글 등 그 밖의 문자는 붙여넣기로 보낸다(정확함). mode=keys면 한글도 두벌식 키로 친다(IME 시험용)", ["token": token, "text": s, "mode": choice(TextInputMode.allCases.map(\.rawValue))], ["token", "text"]),
            tool("set_appearance", "화면 모드(라이트/다크)", ["token": token, "mode": choice(["light", "dark"])], ["token", "mode"]),
            tool("set_content_size", "글자 크기(Dynamic Type)", ["token": token, "size": choice(ContentSize.allCases.map(\.rawValue))], ["token", "size"]),
            tool("set_increase_contrast", "대비 높이기", ["token": token, "enabled": b], ["token", "enabled"]),
            tool("get_ui_settings", "지금 화면 모드·글자 크기·대비", ["token": token], ["token"]),
            tool("device_control", "기기군별 조작. hinge(접는 iPhone Duo, value 0~1 또는 posture), crown(Watch·Vision 크라운, value=칸 수), crown_press, side_button(Watch), action_button(iPhone·Watch Ultra), camera_control(iPhone), remote(Apple TV, button)",
                 ["token": token, "control": choice(["hinge", "crown", "crown_press", "side_button", "action_button", "camera_control", "remote"]),
                  "value": num("hinge 위치(0 닫힘~1 펼침) 또는 crown 칸 수"), "posture": choice(HingePosture.allCases.map(\.rawValue)),
                  "button": choice(RemoteButton.allCases.map(\.rawValue)), "hold": num("누르고 있을 초")], ["token", "control"]),
            tool("keyboard_status", "입력 언어와 기기 키보드 목록", ["token": token], ["token"]),
            tool("set_hardware_keyboard", "Mac 키보드를 하드웨어 키보드로 연결(true, 화면 키보드 숨김) / 화면 키보드로 입력(false)", ["token": token, "connected": b], ["token", "connected"]),
            tool("toggle_software_keyboard", "화면 키보드 보이기·숨기기", ["token": token], ["token"]),
            tool("set_input_language", "입력 언어 바꾸기(ko, en, ja 또는 키보드 식별자). 기기 키보드 목록에 있는 언어만. 반영까지 최대 2초 기다린다", ["token": token, "language": s], ["token", "language"]),
            tool("add_keyboard", "기기에 키보드 추가(예: ko_KR, ja_JP-Romaji)", ["token": token, "keyboard": s], ["token", "keyboard"]),
            tool("list_displays", "기기 화면 목록(접는 기기는 바깥·안쪽)과 지금 미러링하는 화면", ["token": token], ["token"]),
            tool("set_orientation", "기기 방향", ["token": token, "orientation": choice(DeviceOrientation.allCases.map(\.rawValue))], ["token", "orientation"]),
            tool("launch_app", "앱 실행(열리는 애니메이션이 끝날 때까지 기다림)", ["token": token, "bundle_id": s], ["token", "bundle_id"]),
            tool("terminate_app", "앱 종료", ["token": token, "bundle_id": s], ["token", "bundle_id"]),
            tool("install_app", "앱 설치(.app 경로)", ["token": token, "path": s], ["token", "path"]),
            tool("open_url", "URL 열기(딥 링크 포함)", ["token": token, "url": s], ["token", "url"]),
            tool("set_location", "위치 설정", ["token": token, "latitude": n, "longitude": n], ["token", "latitude", "longitude"]),
            tool("run_scenario", "GestureHub 시나리오(JSON 파일)를 테스트로 실행하고 결과를 돌려준다", ["token": token, "path": s], ["token", "path"]),
        ] + DeviceLibraryTools.definitions
    }

    private func text(_ s: String) -> [[String: Any]] { [["type": "text", "text": s]] }

    private func legacyGesture(_ args: [String: Any], _ spec: GestureSpec) throws -> [[String: Any]] {
        let (c, runner) = try controller(args)
        try runner.play(spec.plan(geometry: c.geometry))
        return text("완료: \(spec.summary)")
    }

    /// The original 41-tool behavior. Text output is compact JSON instead of pretty-printed.
    func legacyCall(_ name: String, _ args: [String: Any]) throws -> [[String: Any]] {
        let D = Self.double, R = Self.required, S = Self.string
        switch name {
        case "list_devices":
            return text(Self.compactJSON(try devicesJSON(args)))
        case "acquire_device":
            let lease = try acquire(args, withIdentity: false)
            let device = try? hub().devices().first { $0.udid == lease.udid }
            var info = Self.leaseJSON(lease, device: device)
            info["note"] = "이 token을 조작 도구에 주세요. 이 MCP 세션이 끝나면 자동으로 풀립니다."
            return text(Self.compactJSON(info))
        case "release_device":
            let token = try S(args, "token")
            if let existing = store.lease(token: token), existing.pid != getpid() {
                throw GestureHubError("이 token은 다른 세션의 임대입니다. acquire_device로 직접 빌리세요")
            }
            dropLease(token: token)
            let lease = try store.release(token: token)
            if let lease { controllers[lease.udid] = nil }
            return text(lease.map { "돌려줬습니다: \($0.udid)" } ?? "이미 풀린 임대입니다")
        case "lease_status":
            let udid = try S(args, "udid")
            let lease = store.lease(for: udid)
            return text(Self.compactJSON(["udid": udid, "in_use": lease != nil, "protected": store.isProtected(udid),
                                          "waiting": store.waiting(for: udid), "lease": lease.map { Self.leaseJSON($0) } ?? NSNull()]))
        case "screenshot":
            let (c, _) = try controller(args)
            guard let surface = c.copySurface(), let full = SurfaceImage.cgImage(from: surface) else { throw GestureHubError("화면을 읽지 못했습니다") }
            let image = SurfaceImage.resized(full, maxSide: Self.int(args, "max_size", min: 64, max: 8192) ?? 1024)
            let png = try SurfaceImage.png(image)
            return [["type": "image", "data": png.base64EncodedString(), "mimeType": "image/png"],
                    ["type": "text", "text": "\(image.width)×\(image.height) (원본 \(Int(c.pixelSize.width))×\(Int(c.pixelSize.height)))"]]
        case "tap", "long_press":
            var spec = GestureSpec(kind: name == "tap" ? .tap : .longPress)
            spec.center = NPoint(try R(args, "x"), try R(args, "y"))
            if let f = Self.int(args, "fingers", min: 1, max: 10) { spec.fingers = f }
            if let t = Self.int(args, "taps", min: 1, max: 20) { spec.taps = t }
            if let s = D(args, "seconds") { spec.pressDuration = s } else if name == "long_press" { spec.pressDuration = 1.0 }
            return try legacyGesture(args, spec)
        case "drag":
            var spec = GestureSpec(kind: .drag)
            spec.center = NPoint(try R(args, "x1"), try R(args, "y1"))
            spec.end = NPoint(try R(args, "x2"), try R(args, "y2"))
            if let f = D(args, "fingers") { spec.fingers = Int(f) }
            if let s = D(args, "seconds") { spec.duration = s }
            return try legacyGesture(args, spec)
        case "swipe":
            var spec = GestureSpec(kind: .swipe)
            guard let dir = SwipeDirection(rawValue: try S(args, "direction")) else { throw GestureHubError("direction은 up/down/left/right") }
            spec.direction = dir
            if let x = D(args, "x"), let y = D(args, "y") { spec.center = NPoint(x, y) }
            if let f = D(args, "fingers") { spec.fingers = Int(f) }
            if let d = D(args, "distance") { spec.distance = d }
            return try legacyGesture(args, spec)
        case "pinch":
            var spec = GestureSpec(kind: .pinch)
            spec.center = NPoint(try R(args, "x"), try R(args, "y"))
            spec.startRadius = try R(args, "from")
            spec.endRadius = try R(args, "to")
            if let f = D(args, "fingers") { spec.fingers = max(2, Int(f)) }
            return try legacyGesture(args, spec)
        case "rotate_gesture":
            var spec = GestureSpec(kind: .rotate)
            spec.center = NPoint(try R(args, "x"), try R(args, "y"))
            spec.rotation = try R(args, "degrees")
            if let f = D(args, "fingers") { spec.fingers = max(2, Int(f)) }
            return try legacyGesture(args, spec)
        case "edge_swipe":
            var spec = GestureSpec(kind: .edgeSwipe)
            guard let edge = ScreenEdge(rawValue: try S(args, "edge")) else { throw GestureHubError("edge는 top/bottom/left/right") }
            spec.edge = edge
            return try legacyGesture(args, spec)
        case "touch":
            let (c, _) = try controller(args)
            guard let phase = TouchPhase(rawValue: try S(args, "phase")) else { throw GestureHubError("phase는 began/moved/ended") }
            let points = try (args["points"] as? [[String: Any]] ?? []).map { NPoint(try R($0, "x"), try R($0, "y")) }
            guard !points.isEmpty else { throw GestureHubError("points가 비었습니다") }
            try c.send(TouchSample(t: 0, phase: phase, points: points))
            return text("보냄: \(phase.rawValue) \(points.count)손가락")
        default:
            if let result = try DeviceLibraryTools.call(name, args) { return result }
            return try legacyDeviceAction(name, args)
        }
    }

    private func legacyDeviceAction(_ name: String, _ args: [String: Any]) throws -> [[String: Any]] {
        let D = Self.double, R = Self.required, S = Self.string
        let (c, runner) = try controller(args)
        switch name {
        case "press_button":
            guard let button = HardwareButton(rawValue: try S(args, "button")) else { throw GestureHubError("알 수 없는 버튼") }
            try c.press(button, hold: D(args, "hold") ?? 0.1)
            return text("눌렀습니다: \(button.label)")
        case "type_text":
            try c.type(try S(args, "text"), mode: (args["mode"] as? String).flatMap(TextInputMode.init(rawValue:)) ?? .auto)
            return text("입력했습니다")
        case "set_appearance":
            try c.setAppearance(dark: try S(args, "mode") == "dark")
            return text("화면 모드를 바꿨습니다")
        case "set_content_size":
            guard let size = ContentSize(rawValue: try S(args, "size")) else { throw GestureHubError("알 수 없는 글자 크기") }
            try c.setContentSize(size)
            return text("글자 크기: \(size.label)")
        case "set_increase_contrast":
            let on = Self.bool(args, "enabled") ?? false
            try c.setIncreaseContrast(on)
            return text(on ? "대비 높이기 켬" : "대비 높이기 끔")
        case "get_ui_settings":
            let ui = c.uiSettings()
            return text(Self.compactJSON(["dark": ui.dark.map { $0 as Any } ?? NSNull(), "content_size": ui.contentSize?.rawValue ?? NSNull(),
                                          "increase_contrast": ui.increaseContrast.map { $0 as Any } ?? NSNull()] as [String: Any]))
        case "keyboard_status":
            let current = c.currentKeyboard()
            return text(Self.compactJSON(["current": current?.identifier ?? NSNull(), "current_label": current?.label ?? NSNull(),
                                          "keyboards": c.keyboards().map { ["id": $0.identifier, "label": $0.label] }] as [String: Any]))
        case "set_hardware_keyboard":
            let on = Self.bool(args, "connected") ?? true
            try c.setHardwareKeyboard(connected: on)
            return text(on ? "하드웨어 키보드 연결(화면 키보드 숨김)" : "화면 키보드로 입력")
        case "toggle_software_keyboard":
            try c.toggleSoftwareKeyboard()
            return text("화면 키보드를 보이거나 숨겼습니다")
        case "set_input_language":
            try c.setInputLanguage(try S(args, "language"))
            return text("입력 언어: \(c.currentKeyboard()?.label ?? "?")")
        case "add_keyboard":
            let raw = try S(args, "keyboard")
            let id = KeyboardCatalog.all.first { $0.identifier == raw || $0.identifier.hasPrefix(raw + "@") }?.identifier ?? raw
            try c.addKeyboard(id)
            return text("추가했습니다: \(InputKeyboard(id).label)")
        case "list_displays":
            if c.isFoldable { c.followLitDisplay() }
            return text(Self.compactJSON(c.displays.map { ["screen_id": $0.screenID, "name": $0.name, "width": Int($0.pixelSize.width),
                                                           "height": Int($0.pixelSize.height), "current": $0.isCurrent] }))
        case "device_control":
            return try control(c, args, legacy: true).content
        case "set_orientation":
            guard let o = DeviceOrientation(rawValue: try S(args, "orientation")) else { throw GestureHubError("알 수 없는 방향") }
            try c.setOrientation(o)
            return text("방향: \(o.label)")
        case "launch_app":
            try runner.launchAndWaitUntilReady(bundleID: try S(args, "bundle_id"))
            return text("실행했습니다")
        case "terminate_app":
            try c.terminate(bundleID: try S(args, "bundle_id"))
            return text("종료했습니다")
        case "install_app":
            try Shell.run("/usr/bin/xcrun", ["simctl", "install", c.udid, try S(args, "path")])
            return text("설치했습니다")
        case "open_url":
            try c.openURL(try S(args, "url"))
            return text("열었습니다")
        case "set_location":
            try c.setLocation(latitude: try R(args, "latitude"), longitude: try R(args, "longitude"))
            return text("위치를 바꿨습니다")
        case "run_scenario":
            let url = URL(fileURLWithPath: try S(args, "path"))
            let report = runner.test(try Scenario.load(from: url), context: .beside(scenarioFile: url))
            let lines = report.results.map { r in "\(r.status) \(r.index + 1). \(r.summary)\(r.message.map { " - \($0)" } ?? "")" }
            return text((report.failures == 0 ? "통과" : "실패 \(report.failures)건") + "\n" + lines.joined(separator: "\n"))
        default:
            throw GestureHubError("알 수 없는 도구: \(name)")
        }
    }
}

// MARK: - Device library tools (no lease)

/// Runtime, device-type and catalog tools. They never drive a device, so they need no lease.
public enum DeviceLibraryTools {
    /// A background runtime install.
    final class JobRecord: @unchecked Sendable {
        let id: String
        let job: LibraryJob
        let lock = NSLock()
        var last: LibraryJob.Update?
        init(id: String, job: LibraryJob) { self.id = id; self.job = job }
        var snapshot: [String: Any] {
            lock.lock(); defer { lock.unlock() }
            return ["job_id": id, "command": job.commandLine, "running": job.isRunning,
                    "progress": last?.fraction.map { $0 as Any } ?? NSNull(), "message": last?.message ?? "",
                    "finished": last?.finished ?? false, "succeeded": last?.succeeded ?? false]
        }
    }

    private static let jobsLock = NSLock()
    nonisolated(unsafe) private static var jobs: [String: JobRecord] = [:]

    /// The 8 legacy tool definitions (names unchanged).
    public static var definitions: [[String: Any]] {
        func tool(_ name: String, _ description: String, _ props: [String: [String: Any]], _ required: [String] = []) -> [String: Any] {
            ["name": name, "description": description, "inputSchema": ["type": "object", "properties": props, "required": required]]
        }
        let platforms: [String: Any] = ["type": "string", "enum": SimPlatform.allCases.map(\.rawValue)]
        return [
            tool("list_runtimes", "설치된 시뮬레이터 런타임. available=true면 Apple 목록에서 내려받을 수 있는 런타임(설치 여부 포함)",
                 ["available": ["type": "boolean"], "include_beta": ["type": "boolean"]]),
            tool("list_device_types", "만들 수 있는 기기 종류(카탈로그로 정한 기기군·능력 포함). runtime을 주면 그 런타임이 지원하는 것만",
                 ["family": ["type": "string", "description": "iPhone, iPad, watch, tv, vision"],
                  "runtime": ["type": "string", "description": "예: iOS 27.0"]]),
            tool("create_device", "새 시뮬레이터 기기를 만든다(임대 필요 없음). 만든 뒤 acquire_device로 빌려 쓴다",
                 ["name": ["type": "string"], "device_type": ["type": "string", "description": "기기 종류 이름 또는 식별자(예: iPhone Duo)"],
                  "runtime": ["type": "string", "description": "런타임 이름 또는 식별자(예: iOS 27.0, 플랫폼 이름만 쓰면 최신)"],
                  "boot": ["type": "boolean", "description": "만든 뒤 부팅(기본 false)"]],
                 ["name", "device_type", "runtime"]),
            tool("install_runtime", "런타임을 내려받아 설치한다(수 GB, 뒤에서 실행). 진행은 runtime_job_status로 본다",
                 ["platform": platforms, "build": ["type": "string", "description": "빌드(비우면 이 Xcode에 맞는 최신)"],
                  "dry_run": ["type": "boolean", "description": "실행하지 않고 명령만 돌려준다"]], ["platform"]),
            tool("runtime_job_status", "런타임 설치 작업 진행률", ["job_id": ["type": "string"]]),
            tool("cancel_runtime_job", "런타임 설치 작업 취소", ["job_id": ["type": "string"]], ["job_id"]),
            tool("device_catalog", "기기 프로필 카탈로그 상태. device_type을 주면 그 기기에 적용되는 프로필(버튼 HID usage 등)",
                 ["device_type": ["type": "string"]]),
            tool("update_device_catalog", "원격 기기 카탈로그를 받아 적용한다", [:]),
        ]
    }

    /// Legacy form: text content (compact JSON for objects). nil when `name` is not a library tool.
    public static func call(_ name: String, _ args: [String: Any]) throws -> [[String: Any]]? {
        guard let value = try result(name, args) else { return nil }
        let text = (value as? String) ?? GestureMCPServer.compactJSON(value)
        return [["type": "text", "text": text]]
    }

    /// Structured result (dictionary, array or message). nil when `name` is not a library tool.
    public static func result(_ name: String, _ args: [String: Any]) throws -> Any? {
        func string(_ key: String) throws -> String {
            guard let v = args[key] as? String, !v.isEmpty else { throw GestureHubError("\(key) is required") }
            return v
        }
        func bool(_ key: String) -> Bool? { GestureMCPServer.bool(args, key) }
        switch name {
        case "list_runtimes":
            let installed = try DeviceLibrary.runtimes()
            if bool("available") == true {
                let beta = bool("include_beta") ?? false
                return try DeviceLibrary.downloadableRuntimes(installedBuilds: Set(installed.map(\.build)))
                    .filter { beta || !$0.isBeta }.map(LibraryJSON.downloadable)
            }
            return installed.map(LibraryJSON.runtime)

        case "list_device_types":
            var types = try DeviceLibrary.deviceTypes()
            if let family = args["family"] as? String, !family.isEmpty {
                let wanted = DeviceFamily(name: family)
                types = types.filter { $0.family == wanted }
            }
            if let runtime = args["runtime"] as? String, !runtime.isEmpty {
                guard let rt = DeviceLibrary.resolveRuntime(runtime, in: try DeviceLibrary.runtimes()) else {
                    throw GestureHubError("Runtime not found: \(runtime)")
                }
                let supported = Set(rt.supportedDeviceTypes)
                types = types.filter { supported.contains($0.identifier) }
            }
            return types.map(LibraryJSON.deviceType)

        case "create_device":
            let types = try DeviceLibrary.deviceTypes()
            let runtimes = try DeviceLibrary.runtimes()
            guard let type = DeviceLibrary.resolveDeviceType(try string("device_type"), in: types) else {
                throw GestureHubError("Device type not found; see device types")
            }
            guard let rt = DeviceLibrary.resolveRuntime(try string("runtime"), in: runtimes) else {
                throw GestureHubError("Runtime not found; see runtimes")
            }
            let deviceName = try string("name")
            let udid = try DeviceLibrary.createDevice(name: deviceName, deviceType: type.identifier, runtime: rt.identifier, runtimes: runtimes)
            let boot = bool("boot") ?? false
            if boot { try DevicePool.boot(udid: udid) }
            return ["udid": udid, "name": deviceName, "device_type": type.name, "runtime": rt.name, "booted": boot] as [String: Any]

        case "install_runtime":
            guard let platform = SimPlatform(name: try string("platform")) else { throw GestureHubError("platform: iOS, watchOS, tvOS, visionOS") }
            let command = DeviceLibrary.installCommand(platform: platform, build: args["build"] as? String)
            let dryRun = bool("dry_run") ?? false
            let job = LibraryJob(command: command, dryRun: dryRun)
            if dryRun { return ["dry_run": true, "command": job.commandLine] as [String: Any] }
            let record = JobRecord(id: String(UUID().uuidString.prefix(8)).lowercased(), job: job)
            jobsLock.withLock { jobs[record.id] = record }
            job.start { update in
                record.lock.lock()
                record.last = update
                record.lock.unlock()
            }
            return record.snapshot

        case "runtime_job_status":
            if let id = args["job_id"] as? String, !id.isEmpty {
                guard let record = jobsLock.withLock({ jobs[id] }) else { throw GestureHubError("No such job: \(id)") }
                return record.snapshot
            }
            return jobsLock.withLock { Array(jobs.values) }.map(\.snapshot)

        case "cancel_runtime_job":
            let id = try string("job_id")
            guard let record = jobsLock.withLock({ jobs[id] }) else { throw GestureHubError("No such job: \(id)") }
            record.job.cancel()
            return "Cancel requested: \(id)"

        case "device_catalog":
            let store = DeviceCatalogStore.shared
            if let query = args["device_type"] as? String, !query.isEmpty {
                let types = try DeviceLibrary.deviceTypes()
                let descriptor = DeviceLibrary.resolveDeviceType(query, in: types).map {
                    DeviceDescriptor(productFamily: $0.productFamily, deviceTypeIdentifier: $0.identifier,
                                     deviceTypeName: $0.name, modelIdentifier: $0.modelIdentifier)
                } ?? DeviceDescriptor(productFamily: query, deviceTypeName: query)
                return LibraryJSON.profile(store.resolve(descriptor), descriptor: descriptor)
            }
            let status = store.status
            return ["source": status.source.rawValue, "revision": status.revision, "builtin_revision": status.builtinRevision,
                    "profiles": status.profileCount, "remote_url": status.remoteURL.absoluteString] as [String: Any]

        case "update_device_catalog":
            return try DeviceCatalogStore.shared.update().message

        default:
            return nil
        }
    }
}

/// JSON shapes for library objects, shared by the MCP server and gesturectl.
public enum LibraryJSON {
    public static func runtime(_ r: SimRuntimeSummary) -> [String: Any] {
        ["identifier": r.identifier, "name": r.name, "version": r.version, "build": r.build,
         "platform": r.platform?.rawValue ?? NSNull(), "available": r.isAvailable, "deviceTypes": r.supportedDeviceTypes.count]
    }

    public static func downloadable(_ r: DownloadableRuntime) -> [String: Any] {
        ["name": r.name, "platform": r.platform.rawValue, "version": r.version, "build": r.build, "size": r.fileSize,
         "beta": r.isBeta, "installed": r.isInstalled, "architectures": r.architectures,
         "installCommand": DeviceLibrary.installCommand(for: r).dropFirst().joined(separator: " ")]
    }

    public static func deviceType(_ t: SimDeviceTypeSummary) -> [String: Any] {
        ["identifier": t.identifier, "name": t.name, "productFamily": t.productFamily, "model": t.modelIdentifier,
         "family": t.family.rawValue, "familyLabel": t.family.label, "features": t.features, "knownFamily": t.knownFamily,
         "minRuntime": t.minRuntimeVersion]
    }

    public static func profile(_ p: ResolvedDeviceProfile, descriptor: DeviceDescriptor) -> [String: Any] {
        var buttons: [String: Any] = [:]
        for (key, usage) in p.buttons { buttons[key] = ["page": usage.page, "usage": usage.usage] }
        var crown: Any = NSNull()
        if let c = p.crown {
            crown = ["kind": c.kind.rawValue, "press": c.press.map { ["page": $0.page, "usage": $0.usage] as [String: Any] } ?? NSNull()] as [String: Any]
        }
        return ["deviceType": descriptor.deviceTypeIdentifier, "name": descriptor.deviceTypeName, "family": p.family.rawValue,
                "familyLabel": p.familyLabel, "matchedFamilyRule": p.matchedFamilyRule, "profiles": p.profileIDs,
                "touch": p.touch, "multiTouch": p.multiTouch, "hardwareKeyboard": p.hardwareKeyboard, "remote": p.remote,
                "hinge": p.hinge.map { $0 as Any } ?? NSNull(), "crown": crown, "buttons": buttons,
                "displays": p.displayCount.map { $0 as Any } ?? NSNull(), "features": p.featureLabels]
    }
}

// MARK: - Small thread helpers

final class GestureMCPFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.withLock { value } }
    func set() { lock.withLock { value = true } }
}

final class GestureMCPBox<T>: @unchecked Sendable {
    var value: T?
}

/// `GestureMCPServer.offMain(timeout:)` gave up waiting; the body may still be running.
public struct GestureMCPTimedOut: Error, Sendable { public let seconds: Double }

/// Runs `physical` calls one at a time on `queue` and never waits longer than `limit` seconds for one.
/// A call that overran keeps running (CoreDevice and devicectl cannot be cancelled safely), so until it returns the next
/// calls are refused at once instead of queueing behind it.
public final class PhysicalCallGate: @unchecked Sendable {
    /// Seconds. Longer than the slowest healthy call (XCTest over devicectl files, about 45 s), well under client timeouts.
    public static let defaultLimit: Double = 60
    static let inputActions: Set<String> = ["tap", "swipe", "button", "type", "xctest_tap", "xctest_type", "xctest_activate"]

    let queue: DispatchQueue
    let limit: Double
    private let lock = NSLock()
    private var stuck: (action: String, since: Date, token: GestureMCPFlag)?

    init(queue: DispatchQueue, limit: Double) {
        self.queue = queue
        self.limit = limit
    }

    func run<T>(_ action: String, _ body: @escaping () throws -> T) throws -> T {
        if let s = lock.withLock({ stuck }) {
            throw PhysicalDeviceError.unreachable("an earlier physical \(s.action) call is still waiting on the device after "
                + "\(Int(-s.since.timeIntervalSinceNow)) seconds, so this call was refused")
        }
        let finished = GestureMCPFlag(), started = Date()
        do {
            return try GestureMCPServer.offMain(queue: queue, timeout: limit) {
                defer {
                    self.lock.withLock {
                        finished.set()
                        if self.stuck?.token === finished { self.stuck = nil }
                    }
                }
                return try body()
            }
        } catch is GestureMCPTimedOut {
            lock.withLock { if !finished.isSet { stuck = (action, started, finished) } }
            let input = Self.inputActions.contains(action)
                ? "; delivery is unconfirmed, so check the screen before repeating the input" : ""
            throw PhysicalDeviceError.unreachable("physical \(action) did not finish within \(Int(limit)) seconds\(input)")
        }
    }
}
