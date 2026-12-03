import Foundation
import CoreGraphics
import Darwin
import GestureKit
import SimBridge

/// `gesturectl mcp`: MCP(Model Context Protocol) 서버. 표준 입출력으로 줄 단위 JSON-RPC 2.0을 주고받는다.
///
/// 에이전트는 acquire_device로 기기를 빌려 token을 받고, 모든 조작 도구에 그 token을 준다.
/// 임대는 이 서버 프로세스에 묶이므로 세션이 끝나면(프로세스가 끝나면) 자동으로 풀린다.
final class MCPServer {
    let hub: SimulatorHub
    let owner: String
    let store = LeaseStore.shared
    private var controllers: [String: DeviceController] = [:]
    private var keepers: [String: LeaseKeeper] = [:]
    private let out = FileHandle.standardOutput

    init(hub: SimulatorHub, owner: String) {
        self.hub = hub
        self.owner = owner
    }

    static let instructions = """
    GestureHub는 Xcode 시뮬레이터(iPhone, iPad, Apple Watch, Apple TV, Apple Vision Pro)를 조작한다.
    여러 에이전트가 같은 기기를 동시에 조작하지 않도록 임대(lease)를 쓴다.
    1) list_devices로 기기와 사용 상태를 본다. 2) acquire_device로 기기를 빌려 token을 받는다
    (udid 대신 name/runtime/family 조건을 주면 빈 기기를 고르고, boot=true면 꺼진 기기를 켜고, create=true면 새로 만든다).
    3) 조작 도구에 token을 준다. 좌표는 화면 대비 0~1 비율(왼쪽 위가 0,0). 4) 끝나면 release_device.
    보호 기기는 빌릴 수 없다. 다른 에이전트가 쓰는 기기는 wait_seconds만큼 차례를 기다린다.
    맞는 기기가 없으면 list_device_types·create_device로 새로 만들고, 런타임이 없으면 list_runtimes(available=true)·install_runtime으로 받는다(임대 필요 없음).
    """

    // MARK: 루프

    func run() throws {
        signal(SIGPIPE, SIG_IGN)
        let pid = getpid()
        defer { store.releaseAll(pid: pid) }
        while let line = readLine(strippingNewline: true) {
            guard !line.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            guard let data = line.data(using: .utf8),
                  let message = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                send(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "JSON을 읽지 못했습니다"]])
                continue
            }
            handle(message)
        }
    }

    private func send(_ object: [String: Any]) {
        guard var data = try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes]) else { return }
        data.append(0x0A)
        out.write(data)
    }

    private func handle(_ message: [String: Any]) {
        let method = message["method"] as? String ?? ""
        let id = message["id"]
        let params = message["params"] as? [String: Any] ?? [:]
        guard let id else { return } // 알림(notifications/initialized 등)은 답하지 않는다.
        switch method {
        case "initialize":
            let version = params["protocolVersion"] as? String ?? "2025-06-18"
            send(["jsonrpc": "2.0", "id": id, "result": [
                "protocolVersion": version,
                "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": ["name": "gesturehub", "version": "1.0"],
                "instructions": Self.instructions,
            ]])
        case "ping":
            send(["jsonrpc": "2.0", "id": id, "result": [:]])
        case "tools/list":
            send(["jsonrpc": "2.0", "id": id, "result": ["tools": Self.tools]])
        case "tools/call":
            let name = params["name"] as? String ?? ""
            let arguments = params["arguments"] as? [String: Any] ?? [:]
            do {
                let content = try call(name, arguments)
                send(["jsonrpc": "2.0", "id": id, "result": ["content": content, "isError": false]])
            } catch {
                send(["jsonrpc": "2.0", "id": id, "result": [
                    "content": [["type": "text", "text": "오류: \(error.localizedDescription)"]], "isError": true]])
            }
        default:
            send(["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "지원하지 않는 메서드: \(method)"]])
        }
    }

    // MARK: 도구 정의

    private static func schema(_ properties: [String: [String: Any]], required: [String] = []) -> [String: Any] {
        ["type": "object", "properties": properties, "required": required]
    }
    private static let token: [String: Any] = ["type": "string", "description": "acquire_device로 받은 임대 token"]
    private static let num: [String: Any] = ["type": "number"]
    private static let int: [String: Any] = ["type": "integer"]
    private static let str: [String: Any] = ["type": "string"]
    private static let bool: [String: Any] = ["type": "boolean"]
    private static func num(_ d: String) -> [String: Any] { ["type": "number", "description": d] }
    private static func str(_ d: String) -> [String: Any] { ["type": "string", "description": d] }
    private static func choice(_ values: [String], _ d: String = "") -> [String: Any] { ["type": "string", "enum": values, "description": d] }

    static var tools: [[String: Any]] {
        let point = ["x": num("0~1"), "y": num("0~1")]
        func tool(_ name: String, _ description: String, _ props: [String: [String: Any]], _ required: [String] = []) -> [String: Any] {
            ["name": name, "description": description, "inputSchema": schema(props, required: required)]
        }
        return [
            tool("list_devices", "시뮬레이터 목록과 각 기기의 사용(임대)·보호 상태", ["family": str("iPhone, iPad, watch, tv, vision"), "runtime": str("예: iOS 27.0"), "name": str("이름 일부")]),
            tool("acquire_device", "기기를 빌린다. udid 또는 조건(name/runtime/family)을 준다. 받은 token을 다른 도구에 준다",
                 ["udid": str, "name": str("기기 이름 일부(예: iPhone 17 Pro)"), "runtime": str("런타임 이름 일부(예: iOS 27.0)"),
                  "family": str("iPhone, iPad, watch, tv, vision"), "boot": ["type": "boolean", "description": "빈 기기가 없으면 꺼진 기기를 켠다(기본 true)"],
                  "create": ["type": "boolean", "description": "그래도 없으면 같은 종류의 새 기기를 만든다(기본 false)"],
                  "purpose": str("무엇에 쓰는지(다른 에이전트에게 보임)"), "wait_seconds": num("사용 중이면 기다릴 시간(기본 60)"),
                  "ttl_seconds": num("임대 길이(기본 900). 도구를 쓸 때마다 늘어난다")]),
            tool("release_device", "빌린 기기를 돌려준다", ["token": token], ["token"]),
            tool("lease_status", "기기를 누가 쓰고 있는지", ["udid": str], ["udid"]),
            tool("screenshot", "지금 화면을 PNG 이미지로", ["token": token, "max_size": num("긴 변 최대 픽셀(기본 1024)")], ["token"]),
            tool("tap", "탭(여러 손가락·여러 번 가능)", ["token": token, "x": num, "y": num, "fingers": int, "taps": int], ["token", "x", "y"]),
            tool("long_press", "길게 누르기", ["token": token, "x": num, "y": num, "seconds": num, "fingers": int], ["token", "x", "y"]),
            tool("drag", "끌기(손가락 여러 개 가능)", ["token": token, "x1": num, "y1": num, "x2": num, "y2": num, "fingers": int, "seconds": num], ["token", "x1", "y1", "x2", "y2"]),
            tool("swipe", "쓸기", ["token": token, "direction": choice(["up", "down", "left", "right"]), "x": num, "y": num, "fingers": int, "distance": num("0~1")], ["token", "direction"]),
            tool("pinch", "핀치(from/to는 손가락이 중심에서 떨어진 거리, 0~1)", ["token": token, "x": num, "y": num, "from": num, "to": num, "fingers": int], ["token", "x", "y", "from", "to"]),
            tool("rotate_gesture", "두 손가락 이상으로 돌리기", ["token": token, "x": num, "y": num, "degrees": num, "fingers": int], ["token", "x", "y", "degrees"]),
            tool("edge_swipe", "화면 가장자리에서 쓸기(홈으로 가기, 알림 센터 등 시스템 제스처)", ["token": token, "edge": choice(["top", "bottom", "left", "right"])], ["token", "edge"]),
            tool("touch", "손가락 위치를 그대로 한 번 보낸다(began → moved → ended 순서로 직접 조합)",
                 ["token": token, "phase": choice(["began", "moved", "ended"]), "points": ["type": "array", "items": schema(point, required: ["x", "y"])]], ["token", "phase", "points"]),
            tool("press_button", "하드웨어 버튼", ["token": token, "button": choice(HardwareButton.allCases.map(\.rawValue)), "hold": num("누르고 있을 초")], ["token", "button"]),
            tool("type_text", "글자 입력. 기본(auto)은 영문·숫자·기호를 키로, 한글 등 그 밖의 문자는 붙여넣기로 보낸다(정확함). mode=keys면 한글도 두벌식 키로 친다(IME 시험용)", ["token": token, "text": str, "mode": choice(TextInputMode.allCases.map(\.rawValue))], ["token", "text"]),
            tool("set_appearance", "화면 모드(라이트/다크)", ["token": token, "mode": choice(["light", "dark"])], ["token", "mode"]),
            tool("set_content_size", "글자 크기(Dynamic Type)", ["token": token, "size": choice(ContentSize.allCases.map(\.rawValue))], ["token", "size"]),
            tool("set_increase_contrast", "대비 높이기", ["token": token, "enabled": bool], ["token", "enabled"]),
            tool("get_ui_settings", "지금 화면 모드·글자 크기·대비", ["token": token], ["token"]),
            tool("device_control", "기기군별 조작. hinge(접는 iPhone Duo, value 0~1 또는 posture), crown(Watch·Vision 크라운, value=칸 수), crown_press, side_button(Watch), action_button(iPhone·Watch Ultra), camera_control(iPhone), remote(Apple TV, button)",
                 ["token": token, "control": choice(["hinge", "crown", "crown_press", "side_button", "action_button", "camera_control", "remote"]),
                  "value": num("hinge 위치(0 닫힘~1 펼침) 또는 crown 칸 수"), "posture": choice(HingePosture.allCases.map(\.rawValue)),
                  "button": choice(RemoteButton.allCases.map(\.rawValue)), "hold": num("누르고 있을 초")], ["token", "control"]),
            tool("keyboard_status", "입력 언어와 기기 키보드 목록", ["token": token], ["token"]),
            tool("set_hardware_keyboard", "Mac 키보드를 하드웨어 키보드로 연결(true, 화면 키보드 숨김) / 화면 키보드로 입력(false)", ["token": token, "connected": bool], ["token", "connected"]),
            tool("toggle_software_keyboard", "화면 키보드 보이기·숨기기", ["token": token], ["token"]),
            tool("set_input_language", "입력 언어 바꾸기(ko, en, ja 또는 키보드 식별자). 기기 키보드 목록에 있는 언어만. 반영까지 최대 2초 기다린다", ["token": token, "language": str], ["token", "language"]),
            tool("add_keyboard", "기기에 키보드 추가(예: ko_KR, ja_JP-Romaji)", ["token": token, "keyboard": str], ["token", "keyboard"]),
            tool("list_displays", "기기 화면 목록(접는 기기는 바깥·안쪽)과 지금 미러링하는 화면", ["token": token], ["token"]),
            tool("set_orientation", "기기 방향", ["token": token, "orientation": choice(DeviceOrientation.allCases.map(\.rawValue))], ["token", "orientation"]),
            tool("launch_app", "앱 실행(열리는 애니메이션이 끝날 때까지 기다림)", ["token": token, "bundle_id": str], ["token", "bundle_id"]),
            tool("terminate_app", "앱 종료", ["token": token, "bundle_id": str], ["token", "bundle_id"]),
            tool("install_app", "앱 설치(.app 경로)", ["token": token, "path": str], ["token", "path"]),
            tool("open_url", "URL 열기(딥 링크 포함)", ["token": token, "url": str], ["token", "url"]),
            tool("set_location", "위치 설정", ["token": token, "latitude": num, "longitude": num], ["token", "latitude", "longitude"]),
            tool("run_scenario", "GestureHub 시나리오(JSON 파일)를 테스트로 실행하고 결과를 돌려준다", ["token": token, "path": str], ["token", "path"]),
        ] + DeviceLibraryTools.definitions
    }

    // MARK: 도구 실행

    private func controller(_ args: [String: Any]) throws -> (DeviceController, GestureRunner) {
        guard let token = args["token"] as? String else { throw GestureHubError("token이 필요합니다. acquire_device로 먼저 기기를 빌리세요") }
        guard let lease = store.lease(token: token) else { throw LeaseError.unknownToken(token) }
        // 다른 세션이 빌린 token은 받지 않는다(token이 새어도 남의 기기를 조작하지 못하게).
        guard lease.pid == getpid() else { throw GestureHubError("이 token은 다른 세션의 임대입니다. acquire_device로 직접 빌리세요") }
        try store.validate(token: token, udid: lease.udid, extend: 900)
        if let c = controllers[lease.udid], c.isConnected { return (c, GestureRunner(controller: c)) }
        let c = try hub.controller(udid: lease.udid)
        if c.isFoldable { c.followLitDisplay() }
        controllers[lease.udid] = c
        return (c, GestureRunner(controller: c))
    }

    private func text(_ s: String) -> [[String: Any]] { [["type": "text", "text": s]] }

    private func double(_ args: [String: Any], _ key: String) -> Double? {
        if let v = args[key] as? Double { return v }
        if let v = args[key] as? Int { return Double(v) }
        if let v = args[key] as? NSNumber { return v.doubleValue }
        if let v = args[key] as? String { return Double(v) }
        return nil
    }

    private func required(_ args: [String: Any], _ key: String) throws -> Double {
        guard let v = double(args, key) else { throw GestureHubError("\(key) 값이 필요합니다") }
        return v
    }

    private func string(_ args: [String: Any], _ key: String) throws -> String {
        guard let v = args[key] as? String, !v.isEmpty else { throw GestureHubError("\(key) 값이 필요합니다") }
        return v
    }

    private func gesture(_ args: [String: Any], _ spec: GestureSpec) throws -> [[String: Any]] {
        let (c, runner) = try controller(args)
        let seq = spec.plan(geometry: c.geometry)
        try runner.play(seq)
        return text("완료: \(spec.summary)")
    }

    func call(_ name: String, _ args: [String: Any]) throws -> [[String: Any]] {
        switch name {
        case "list_devices":
            let query = DeviceQuery(name: args["name"] as? String, runtime: args["runtime"] as? String, family: args["family"] as? String)
            let leases = Dictionary(uniqueKeysWithValues: store.leases().map { ($0.udid, $0) })
            let protected = Set(store.protections().map(\.udid))
            let items = hub.devices().filter(query.matches).map { d -> [String: Any] in
                var item: [String: Any] = ["udid": d.udid, "name": d.name, "runtime": d.runtimeName, "state": d.stateName,
                                           "family": DeviceFamily(device: d).label, "protected": protected.contains(d.udid)]
                if let lease = leases[d.udid] {
                    item["in_use_by"] = lease.owner
                    item["mine"] = lease.pid == getpid()
                    if let p = lease.purpose { item["purpose"] = p }
                }
                return item
            }
            return text(jsonString(items))

        case "acquire_device":
            var request = LeaseStore.Request(udid: "", owner: owner, purpose: args["purpose"] as? String, kind: .agent,
                                             ttl: double(args, "ttl_seconds") ?? 900, pid: getpid(), wait: double(args, "wait_seconds") ?? 60)
            let lease: DeviceLease
            if let udid = args["udid"] as? String, !udid.isEmpty {
                request.udid = udid
                lease = try store.acquire(request)
                if hub.devices().first(where: { $0.udid == udid })?.isBooted == false, (args["boot"] as? Bool) ?? true {
                    try DevicePool.boot(udid: udid)
                }
            } else {
                let query = DeviceQuery(name: args["name"] as? String, runtime: args["runtime"] as? String, family: args["family"] as? String)
                lease = try DevicePool.acquire(hub: hub, store: store, query: query, template: request,
                                               options: .init(boot: (args["boot"] as? Bool) ?? true, create: (args["create"] as? Bool) ?? false))
            }
            keepers[lease.token] = LeaseKeeper(store: store, token: lease.token, ttl: request.ttl)
            let device = hub.devices().first { $0.udid == lease.udid }
            var info = leaseJSON(lease, device: device)
            info["note"] = "이 token을 조작 도구에 주세요. 이 MCP 세션이 끝나면 자동으로 풀립니다."
            return text(jsonString(info))

        case "release_device":
            let token = try string(args, "token")
            keepers[token]?.stop()
            keepers[token] = nil
            let lease = try store.release(token: token)
            if let lease { controllers[lease.udid] = nil }
            return text(lease == nil ? "이미 풀린 임대입니다" : "돌려줬습니다: \(lease!.udid)")

        case "lease_status":
            let udid = try string(args, "udid")
            let lease = store.lease(for: udid)
            return text(jsonString(["udid": udid, "in_use": lease != nil, "protected": store.isProtected(udid),
                                    "waiting": store.waiting(for: udid), "lease": lease.map { leaseJSON($0) } ?? NSNull()]))

        case "screenshot":
            let (c, _) = try controller(args)
            guard let surface = c.copySurface(), var image = SurfaceImage.cgImage(from: surface) else {
                throw GestureHubError("화면을 읽지 못했습니다")
            }
            let maxSize = double(args, "max_size") ?? 1024
            image = Self.scaled(image, maxSide: maxSize) ?? image
            let png = try SurfaceImage.png(image)
            return [["type": "image", "data": png.base64EncodedString(), "mimeType": "image/png"],
                    ["type": "text", "text": "\(image.width)×\(image.height) (원본 \(Int(c.pixelSize.width))×\(Int(c.pixelSize.height)))"]]

        case "tap", "long_press":
            var spec = GestureSpec(kind: name == "tap" ? .tap : .longPress)
            spec.center = NPoint(try required(args, "x"), try required(args, "y"))
            if let f = double(args, "fingers") { spec.fingers = Int(f) }
            if let t = double(args, "taps") { spec.taps = Int(t) }
            if let s = double(args, "seconds") { spec.pressDuration = s } else if name == "long_press" { spec.pressDuration = 1.0 }
            return try gesture(args, spec)

        case "drag":
            var spec = GestureSpec(kind: .drag)
            spec.center = NPoint(try required(args, "x1"), try required(args, "y1"))
            spec.end = NPoint(try required(args, "x2"), try required(args, "y2"))
            if let f = double(args, "fingers") { spec.fingers = Int(f) }
            if let s = double(args, "seconds") { spec.duration = s }
            return try gesture(args, spec)

        case "swipe":
            var spec = GestureSpec(kind: .swipe)
            guard let dir = SwipeDirection(rawValue: try string(args, "direction")) else { throw GestureHubError("direction은 up/down/left/right") }
            spec.direction = dir
            if let x = double(args, "x"), let y = double(args, "y") { spec.center = NPoint(x, y) }
            if let f = double(args, "fingers") { spec.fingers = Int(f) }
            if let d = double(args, "distance") { spec.distance = d }
            return try gesture(args, spec)

        case "pinch":
            var spec = GestureSpec(kind: .pinch)
            spec.center = NPoint(try required(args, "x"), try required(args, "y"))
            spec.startRadius = try required(args, "from")
            spec.endRadius = try required(args, "to")
            if let f = double(args, "fingers") { spec.fingers = max(2, Int(f)) }
            return try gesture(args, spec)

        case "rotate_gesture":
            var spec = GestureSpec(kind: .rotate)
            spec.center = NPoint(try required(args, "x"), try required(args, "y"))
            spec.rotation = try required(args, "degrees")
            if let f = double(args, "fingers") { spec.fingers = max(2, Int(f)) }
            return try gesture(args, spec)

        case "edge_swipe":
            var spec = GestureSpec(kind: .edgeSwipe)
            guard let edge = ScreenEdge(rawValue: try string(args, "edge")) else { throw GestureHubError("edge는 top/bottom/left/right") }
            spec.edge = edge
            return try gesture(args, spec)

        case "touch":
            let (c, _) = try controller(args)
            guard let phase = TouchPhase(rawValue: try string(args, "phase")) else { throw GestureHubError("phase는 began/moved/ended") }
            let raw = args["points"] as? [[String: Any]] ?? []
            let points = try raw.map { NPoint(try required($0, "x"), try required($0, "y")) }
            guard !points.isEmpty else { throw GestureHubError("points가 비었습니다") }
            try c.send(TouchSample(t: 0, phase: phase, points: points))
            return text("보냄: \(phase.rawValue) \(points.count)손가락")

        default:
            // 기기 라이브러리 도구(런타임·기기 만들기·카탈로그)는 임대가 필요 없다.
            if let result = try DeviceLibraryTools.call(name, args) { return result }
            return try callDeviceAction(name, args)
        }
    }

    private func callDeviceAction(_ name: String, _ args: [String: Any]) throws -> [[String: Any]] {
        let (c, runner) = try controller(args)
        switch name {
        case "press_button":
            guard let button = HardwareButton(rawValue: try string(args, "button")) else { throw GestureHubError("알 수 없는 버튼") }
            try c.press(button, hold: double(args, "hold") ?? 0.1)
            return text("눌렀습니다: \(button.label)")
        case "type_text":
            let mode = (args["mode"] as? String).flatMap(TextInputMode.init(rawValue:)) ?? .auto
            try c.type(try string(args, "text"), mode: mode)
            return text("입력했습니다")
        case "set_appearance":
            try c.setAppearance(dark: try string(args, "mode") == "dark")
            return text("화면 모드를 바꿨습니다")
        case "set_content_size":
            guard let size = ContentSize(rawValue: try string(args, "size")) else { throw GestureHubError("알 수 없는 글자 크기") }
            try c.setContentSize(size)
            return text("글자 크기: \(size.label)")
        case "set_increase_contrast":
            let on = (args["enabled"] as? Bool) ?? false
            try c.setIncreaseContrast(on)
            return text(on ? "대비 높이기 켬" : "대비 높이기 끔")
        case "get_ui_settings":
            let ui = c.uiSettings()
            return text(jsonString(["dark": ui.dark.map { $0 as Any } ?? NSNull(), "content_size": ui.contentSize?.rawValue ?? NSNull(),
                                    "increase_contrast": ui.increaseContrast.map { $0 as Any } ?? NSNull()]))
        case "keyboard_status":
            let current = c.currentKeyboard()
            return text(jsonString(["current": current?.identifier ?? NSNull(), "current_label": current?.label ?? NSNull(),
                                    "keyboards": c.keyboards().map { ["id": $0.identifier, "label": $0.label] }]))
        case "set_hardware_keyboard":
            let on = (args["connected"] as? Bool) ?? true
            try c.setHardwareKeyboard(connected: on)
            return text(on ? "하드웨어 키보드 연결(화면 키보드 숨김)" : "화면 키보드로 입력")
        case "toggle_software_keyboard":
            try c.toggleSoftwareKeyboard()
            return text("화면 키보드를 보이거나 숨겼습니다")
        case "set_input_language":
            try c.setInputLanguage(try string(args, "language"))
            return text("입력 언어: \(c.currentKeyboard()?.label ?? "?")")
        case "add_keyboard":
            let raw = try string(args, "keyboard")
            let id = KeyboardCatalog.all.first { $0.identifier == raw || $0.identifier.hasPrefix(raw + "@") }?.identifier ?? raw
            try c.addKeyboard(id)
            return text("추가했습니다: \(InputKeyboard(id).label)")
        case "list_displays":
            if c.isFoldable { c.followLitDisplay() }
            return text(jsonString(c.displays.map { ["screen_id": $0.screenID, "name": $0.name, "width": Int($0.pixelSize.width),
                                                     "height": Int($0.pixelSize.height), "current": $0.isCurrent] }))
        case "device_control":
            let hold = double(args, "hold") ?? 0.1
            let control: DeviceControl
            switch try string(args, "control") {
            case "hinge":
                let position: Double
                if let posture = (args["posture"] as? String).flatMap(HingePosture.init(rawValue:)) {
                    position = posture.position
                } else {
                    position = try required(args, "value")
                }
                control = .hinge(position: position, duration: 0.4)
            case "crown": control = .crown(steps: double(args, "value") ?? 1)
            case "crown_press": control = .crownPress(hold: hold)
            case "side_button": control = .sideButton(hold: hold)
            case "action_button": control = .actionButton(hold: hold)
            case "camera_control": control = .cameraControl
            case "remote":
                guard let b = RemoteButton(rawValue: try string(args, "button")) else { throw GestureHubError("알 수 없는 리모컨 버튼") }
                control = .remote(b)
            default: throw GestureHubError("알 수 없는 control")
            }
            try c.apply(control)
            return text("완료: \(control.summary)")
        case "set_orientation":
            guard let o = DeviceOrientation(rawValue: try string(args, "orientation")) else { throw GestureHubError("알 수 없는 방향") }
            try c.setOrientation(o)
            return text("방향: \(o.label)")
        case "launch_app":
            try runner.launchAndWaitUntilReady(bundleID: try string(args, "bundle_id"))
            return text("실행했습니다")
        case "terminate_app":
            try c.terminate(bundleID: try string(args, "bundle_id"))
            return text("종료했습니다")
        case "install_app":
            try Shell.run("/usr/bin/xcrun", ["simctl", "install", c.udid, try string(args, "path")])
            return text("설치했습니다")
        case "open_url":
            try c.openURL(try string(args, "url"))
            return text("열었습니다")
        case "set_location":
            try c.setLocation(latitude: try required(args, "latitude"), longitude: try required(args, "longitude"))
            return text("위치를 바꿨습니다")
        case "run_scenario":
            let url = URL(fileURLWithPath: try string(args, "path"))
            let scenario = try Scenario.load(from: url)
            let report = runner.test(scenario, context: .beside(scenarioFile: url))
            let lines = report.results.map { r in "\(r.status) \(r.index + 1). \(r.summary)\(r.message.map { " - \($0)" } ?? "")" }
            return text((report.failures == 0 ? "통과" : "실패 \(report.failures)건") + "\n" + lines.joined(separator: "\n"))
        default:
            throw GestureHubError("알 수 없는 도구: \(name)")
        }
    }

    private func jsonString(_ object: Any) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    static func scaled(_ image: CGImage, maxSide: Double) -> CGImage? {
        let longest = Double(max(image.width, image.height))
        guard longest > maxSide, maxSide > 0 else { return nil }
        let scale = maxSide / longest
        let w = Int(Double(image.width) * scale), h = Int(Double(image.height) * scale)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }
}
