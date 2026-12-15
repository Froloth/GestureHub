import Foundation
import GestureKit
import SimBridge

// gesturectl - GestureHub 제스처 엔진의 명령줄 도구.

let usage = """
사용법: gesturectl [--udid <UDID>] <명령> [인자]

기기
  list [--json]                          시뮬레이터 목록(임대·보호 상태 포함)
  displays                               화면 포트별 정보(디버그)
  screenshot <파일.png|파일.jpg>          화면 저장(프레임버퍼에서 바로 읽음. .jpg는 1배 JPEG)

제스처 (좌표는 화면 대비 0~1 비율)
  tap <x> <y> [--fingers N] [--taps N] [--spacing S]
  longpress <x> <y> [--fingers N] [--duration 초]
  drag <x1> <y1> <x2> <y2> [--fingers N] [--duration 초] [--hold 초]
  swipe <up|down|left|right> [--at x y] [--fingers N] [--distance D] [--duration 초]
  pinch <x> <y> [--from R] [--to R] [--fingers N] [--duration 초]
  rotate <x> <y> [--degrees D] [--radius R] [--fingers N] [--duration 초]
  edge <top|bottom|left|right> [--at P] [--distance D]
  touch <began|moved|ended> <x,y> [<x,y> ...]     손가락 위치를 그대로 한 번 보냄

버튼·기타
  button <home|lock|side|siri|volumeUp|volumeDown|applePay> [--hold 초]
  hid <page> <usage> [--hold 초]         HID usage를 직접 누르기(예: 12 233 볼륨+, 12 48 전원, 11 45 동작 버튼)
  type [--keys] <텍스트>                영문·숫자·기호는 키, 한글 등은 붙여넣기(--keys: 한글도 두벌식 키로)
  keyboard [status]                      입력 언어와 기기 키보드 목록
  keyboard hardware on|off               Mac 키보드를 하드웨어 키보드로 연결(on) / 화면 키보드로 입력(off)
  keyboard toggle                        화면 키보드 보이기·숨기기
  keyboard next | language <ko|en|ja…>   입력 언어 바꾸기(입력창 포커스 없어도 됨)
  keyboard add|remove <ko_KR|ja_JP-Romaji…> | catalog   기기 키보드 추가·삭제, 추가할 수 있는 키보드 목록
  orientation <portrait|landscapeLeft|landscapeRight|portraitUpsideDown>
  hinge <closed|book|open|0~1|각도deg> [--duration 초]   접는 기기(iPhone Duo) 힌지
  crown [칸수]                           디지털 크라운 돌리기(Apple Watch, Vision Pro. 음수는 아래로)
  crown-press [--hold 초]                디지털 크라운 누르기
  side-button [--hold 초]                Apple Watch 사이드 버튼
  action-button [--hold 초]              동작 버튼(iPhone, Apple Watch Ultra)
  camera-control                         카메라 제어 버튼
  remote <up|down|left|right|select|back|playPause|home>   Apple TV 리모컨
  ui [appearance light|dark | content-size 크기 | contrast on|off]   화면 모드·글자 크기·대비(인자 없으면 지금 값)
  shake
  run <scenario.json>                    시나리오를 테스트로 실행(화면 확인 단계 판정)
      [--junit report.xml]               CI용 JUnit 리포트
      [--artifacts 폴더]                 스크린샷·차이 이미지 폴더(기본: <시나리오>.results)
      [--update-baselines]               기준 이미지를 지금 화면으로 다시 저장
      [--all-devices]                    부팅된 모든 시뮬레이터에서 차례로 실행
  export-xctest <scenario.json> [--bundle 앱ID] [--out 파일.swift]   XCUITest 코드로 내보내기
  example <파일.json>                     GestureLab용 예제 테스트 시나리오 만들기
  monkey --app <앱ID> [--count 100] [--seed 42] [--out 재현.json]     무작위 제스처로 크래시 찾기
  selftest [--only 이름일부]             GestureLab으로 표준 제스처 모음을 검증

여러 에이전트가 함께 쓸 때 (기기 임대)
  lease acquire [--udid U | --name 이름 --runtime 런타임 --family iPhone|iPad|watch|tv|vision]
                [--boot] [--create] [--ttl 900] [--wait 초] [--purpose 설명] [--pid PID] [--json]
                                         기기를 빌린다. 조건만 주면 빈 기기를 고르고, --boot는 꺼진 기기를 켜고,
                                         --create는 같은 종류의 새 기기를 만든다. 출력한 token을 이후 명령에 준다.
  lease release --lease T                 임대를 푼다(--udid U --force: 주인과 상관없이 풀기)
  lease renew --lease T [--ttl 초]        임대를 늘린다
  lease status --udid U | --lease T       누가 쓰고 있는지
  lease list [--json]                     빌린 기기 목록
  sessions [--json]                       활성 에이전트 세션·점유·대기열
  queue [--udid U] [--json]               기기별 사용 대기열
  protect --udid U [--note 설명]          보호 기기로 지정(에이전트가 빌릴 수 없음). unprotect로 해제
  pool list | pool prune                  GestureHub가 만든 풀 기기 보기·지우기
  mcp [--legacy-tools] [--no-app]         MCP 서버(stdio)로 동작. 기본은 도메인 도구 8개(v2),
                                          --legacy-tools는 예전 도구 41개를 그대로 쓴다

  조작 명령은 임대가 있어야 실행된다. --lease(또는 GESTUREHUB_LEASE)가 없으면 명령이 끝날 때까지
  짧은 임대를 자동으로 잡고, 다른 에이전트가 쓰는 중이면 --wait초(기본 30초)까지 차례를 기다린다.
  에이전트 이름은 --owner 또는 GESTUREHUB_AGENT로 정한다.

옵션
  --easing <linear|easeIn|easeOut|easeInOut>  움직임 속도 곡선
  --udid <UDID>     대상 시뮬레이터(생략하면 임대한 기기, GESTUREHUB_UDID, 비어 있는 첫 번째 부팅된 기기 순)
  --lease <token>   빌린 임대로 조작(GESTUREHUB_LEASE)
  --no-app          GestureHub.app 메뉴바 상주 자동 실행 끄기
  --json            결과를 JSON으로 출력(list, lease, sessions, queue, protect, pool)
  --apple-encoder   1~2손가락에 SimulatorKit의 메시지 생성 함수를 사용(비교용)
  --dump            보낸 마지막 터치 메시지 바이트를 출력
"""

struct CLIError: Error, CustomStringConvertible {
    var description: String
}

var args = Array(CommandLine.arguments.dropFirst())

func takeOption(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    let value = args[i + 1]
    args.removeSubrange(i...(i + 1))
    return value
}

func takeFlag(_ name: String) -> Bool {
    guard let i = args.firstIndex(of: name) else { return false }
    args.remove(at: i)
    return true
}

func takePair(_ name: String) -> (Double, Double)? {
    guard let i = args.firstIndex(of: name), i + 2 < args.count,
          let a = Double(args[i + 1]), let b = Double(args[i + 2]) else { return nil }
    args.removeSubrange(i...(i + 2))
    return (a, b)
}

func double(_ s: String?) throws -> Double? {
    guard let s else { return nil }
    guard let v = Double(s) else { throw CLIError(description: "숫자가 아닙니다: \(s)") }
    return v
}

func positional(_ index: Int, _ what: String) throws -> String {
    guard index < args.count else { throw CLIError(description: "\(what)이(가) 필요합니다\n\n\(usage)") }
    return args[index]
}

func run() throws {
    if args.isEmpty || args.contains("--help") || args.contains("-h") {
        print(usage)
        print(turboUsage)
        print(deviceLibraryUsage)
        print(serviceUsage)
        print(visionUsage)
        return
    }
    var udidOption = takeOption("--udid")
    let leaseToken = takeOption("--lease") ?? ProcessInfo.processInfo.environment["GESTUREHUB_LEASE"].flatMap { $0.isEmpty ? nil : $0 }
    let owner = agentName(takeOption("--owner"))
    let json = takeFlag("--json")
    let ttl = try double(takeOption("--ttl"))
    let waitOption = try double(takeOption("--wait"))
    let purpose = takeOption("--purpose")
    let bootFlag = takeFlag("--boot")
    let createFlag = takeFlag("--create")
    let forceFlag = takeFlag("--force")
    let noAppFlag = takeFlag("--no-app")
    let pidOption = try double(takeOption("--pid")).map { Int32($0) }
    let nameOption = takeOption("--name")
    let runtimeOption = takeOption("--runtime")
    let familyOption = takeOption("--family")
    let noteOption = takeOption("--note")
    let appleEncoder = takeFlag("--apple-encoder")
    let dump = takeFlag("--dump")
    let fingers = try double(takeOption("--fingers")).map { Int($0) }
    let taps = try double(takeOption("--taps")).map { Int($0) }
    let spacing = try double(takeOption("--spacing"))
    let duration = try double(takeOption("--duration"))
    let hold = try double(takeOption("--hold"))
    let distance = try double(takeOption("--distance"))
    let from = try double(takeOption("--from"))
    let to = try double(takeOption("--to"))
    let degrees = try double(takeOption("--degrees"))
    let radius = try double(takeOption("--radius"))
    let only = takeOption("--only")
    let junit = takeOption("--junit")
    let artifacts = takeOption("--artifacts")
    let updateBaselines = takeFlag("--update-baselines")
    let allDevices = takeFlag("--all-devices")
    let bundleOption = takeOption("--bundle") ?? takeOption("--app")
    let outPath = takeOption("--out")
    let count = try double(takeOption("--count")).map { Int($0) }
    let seed = try double(takeOption("--seed")).map { UInt64($0) }
    let easing = takeOption("--easing").flatMap(Easing.init(rawValue:))
    let edgeRaw = try double(takeOption("--edge-raw"))
    let at2 = takePair("--at")
    let at1 = at2 == nil ? try double(takeOption("--at")) : nil

    let hub = try SimulatorHub()
    let command = args.removeFirst()

    if !noAppFlag, !["sessions", "queue", "list", "devices", "example", "export-xctest", "mcp", "telemetry", "frozen", "pair", "serve", "ps", "saved", "app-cache"].contains(command) {
        GestureHubLauncher.ensureMenuBarAppRunning()
    }

    if try runTurboServiceCommand(command, hub: hub, udidOption: udidOption, leaseToken: leaseToken,
                                  outPath: outPath, bundleOption: bundleOption, ttlOption: ttl, bootFlag: bootFlag, json: json) {
        return
    }

    if try runCoordinationCommand(command, hub: hub, udidOption: udidOption, owner: owner, json: json, ttl: ttl,
                                  wait: waitOption, purpose: purpose, token: leaseToken, boot: bootFlag, create: createFlag,
                                  force: forceFlag, pidOption: pidOption, name: nameOption, runtime: runtimeOption,
                                  family: familyOption, note: noteOption) {
        return
    }

    if try runDeviceLibraryCommand(command, hub: hub, json: json, family: familyOption, runtime: runtimeOption, boot: bootFlag) {
        return
    }

    if try runServiceCommand(command, hub: hub, owner: owner, json: json, udidOption: udidOption, leaseToken: leaseToken,
                             note: noteOption, app: bundleOption) {
        return
    }

    if command == "mcp" {
        try MCPServer.run(hub: hub, owner: owner, legacyTools: takeFlag("--legacy-tools"), autoLaunchApp: !noAppFlag)
        return
    }

    if command == "list" || command == "devices" {
        let store = LeaseStore.shared
        let leases = Dictionary(uniqueKeysWithValues: store.leases().map { ($0.udid, $0) })
        let protected = Set(store.protections().map(\.udid))
        if json {
            printJSON(hub.devices().map { d -> [String: Any] in
                var item: [String: Any] = ["udid": d.udid, "name": d.name, "runtime": d.runtimeName, "state": d.stateName,
                                           "booted": d.isBooted, "family": DeviceFamily(device: d).label,
                                           "deviceType": d.deviceTypeName, "protected": protected.contains(d.udid)]
                if let lease = leases[d.udid] { item["lease"] = leaseJSON(lease) }
                return item
            })
            return
        }
        for d in hub.devices() {
            var status = ""
            if protected.contains(d.udid) { status += "  [보호]" }
            if let lease = leases[d.udid] { status += "  [사용 중: \(lease.owner)]" }
            print("\(d.isBooted ? "●" : "○") \(d.name)\t\(d.runtimeName)\t\(d.udid)\t\(d.stateName)\(status)")
        }
        return
    }

    if command == "example" {
        let path = try positional(0, "저장할 파일")
        var drag = GestureSpec(kind: .drag)
        drag.fingers = 3
        drag.center = NPoint(0.5, 0.7)
        drag.end = NPoint(0.5, 0.4)
        var pinch = GestureSpec(kind: .pinch)
        pinch.center = NPoint(0.5, 0.55)
        let scenario = Scenario(name: "GestureLab 예제 테스트", steps: [
            ScenarioStep(.statusBarOverride(true), pauseAfter: 0.3),
            ScenarioStep(.terminateApp(LabSuite.bundleID), pauseAfter: 0.5),
            ScenarioStep(.launchApp(LabSuite.bundleID), pauseAfter: 1.5),
            ScenarioStep(.gesture(drag)),
            ScenarioStep(.gesture(pinch)),
            // 화면 아래 로그는 인식기가 이벤트를 찍는 순서에 따라 매번 달라지므로 손가락 궤적 영역만 비교한다.
            ScenarioStep(.expectScreen(name: "3손가락-드래그-후-핀치", tolerance: 0.01,
                                       region: ScreenRegion(x: 0, y: 0.12, width: 1, height: 0.6)), pauseAfter: 0),
            ScenarioStep(.captureScreenshot(name: "끝"), pauseAfter: 0),
            ScenarioStep(.statusBarOverride(false), pauseAfter: 0),
        ])
        try scenario.save(to: URL(fileURLWithPath: path))
        print("예제 시나리오 저장: \(path)")
        return
    }

    if command == "export-xctest" {
        let path = try positional(0, "시나리오 파일")
        let scenario = try Scenario.load(from: URL(fileURLWithPath: path))
        let code = XCUITestExporter.swift(scenario, bundleID: bundleOption)
        if let outPath {
            try code.write(toFile: outPath, atomically: true, encoding: .utf8)
            print("XCUITest 저장: \(outPath)")
        } else {
            print(code)
        }
        return
    }

    if command == "run" && allDevices {
        let path = try positional(0, "시나리오 파일")
        let url = URL(fileURLWithPath: path)
        let scenario = try Scenario.load(from: url)
        var reports: [ScenarioReport] = []
        for device in hub.bootedDevices() where !LeaseStore.shared.isProtected(device.udid) {
            print("▸ \(device.name) (\(device.runtimeName))")
            let lease = try LeaseStore.shared.acquire(.init(udid: device.udid, owner: owner, purpose: "시나리오 \(scenario.name)",
                                                            kind: .command, ttl: 3600, pid: getpid(), wait: waitOption ?? 30))
            defer { _ = try? LeaseStore.shared.release(token: lease.token) }
            let runner = GestureRunner(controller: try hub.controller(udid: device.udid))
            var context = ScenarioRunContext.beside(scenarioFile: url)
            // 기기마다 화면 크기가 다르므로 기준 이미지를 기기별로 나눈다.
            context.baselineDirectory = context.baselineDirectory?.appendingPathComponent(XCUITestExporter.identifier(device.name))
            context.artifactDirectory = (artifacts.map { URL(fileURLWithPath: $0) } ?? context.artifactDirectory)?
                .appendingPathComponent(XCUITestExporter.identifier(device.name))
            context.updateBaselines = updateBaselines
            reports.append(runner.test(scenario, context: context, onResult: printResult))
        }
        try finish(reports, junit: junit)
        return
    }

    let store = LeaseStore.shared
    if udidOption == nil, let leaseToken {
        guard let lease = store.lease(token: leaseToken) else { throw LeaseError.unknownToken(leaseToken) }
        udidOption = lease.udid
    }
    let udid: String
    if let udidOption {
        udid = udidOption
    } else if let env = ProcessInfo.processInfo.environment["GESTUREHUB_UDID"], !env.isEmpty {
        udid = env
    } else if let first = hub.bootedDevices().first(where: { !store.isProtected($0.udid) && store.lease(for: $0.udid) == nil }) {
        udid = first.udid
    } else if hub.bootedDevices().isEmpty {
        throw CLIError(description: "부팅된 시뮬레이터가 없습니다")
    } else {
        throw CLIError(description: "비어 있는 부팅된 시뮬레이터가 없습니다(모두 보호 기기이거나 다른 에이전트가 사용 중). gesturectl list로 확인하세요")
    }

    // 조작 명령은 임대가 있어야 한다. 임대가 없으면 이 명령이 끝날 때까지만 잡는다.
    var commandLease: DeviceLease?
    if commandNeedsLease(command, sub: args.first) {
        if let leaseToken {
            try store.validate(token: leaseToken, udid: udid, extend: 300)
        } else {
            commandLease = try store.acquire(.init(udid: udid, owner: owner, purpose: command, kind: .command,
                                                   ttl: 3600, pid: getpid(), wait: waitOption ?? 30))
        }
    }
    defer { if let commandLease { _ = try? store.release(token: commandLease.token) } }

    let controller = try hub.controller(udid: udid)
    controller.session.useCustomTouchEncoder = !appleEncoder
    // 접는 기기는 지금 켜진 화면을 미러링·입력 대상으로 삼는다.
    if controller.isFoldable { controller.followLitDisplay() }
    let runner = GestureRunner(controller: controller)

    func arg(_ i: Int, _ what: String) throws -> Double {
        let s = try positional(i, what)
        guard let v = Double(s) else { throw CLIError(description: "\(what)은(는) 숫자여야 합니다: \(s)") }
        return v
    }

    func perform(_ spec: GestureSpec) throws {
        var spec = spec
        if let easing { spec.easing = easing }
        let seq = spec.plan(geometry: controller.geometry)
        try runner.play(seq)
        print("완료: \(spec.summary) (\(seq.samples.count)개 샘플, \(String(format: "%.2f", seq.duration))초)")
    }

    switch command {
    case "displays":
        for d in controller.displays {
            print("\(d.isCurrent ? "▸" : " ") screen \(d.screenID)  \(d.name)  \(Int(d.pixelSize.width))×\(Int(d.pixelSize.height))  \(d.uniqueID)")
        }
        if args.contains("--brightness") {
            for b in controller.displayBrightness() { print(String(format: "  screen %u 밝기 %.3f", b.screenID, b.brightness)) }
        }
        if args.contains("--debug") {
            print("  마스크 \(controller.session.framebufferMaskURL?.lastPathComponent ?? "없음") · 기본 회전 \(controller.session.currentNativeRotation)° · 터치 대상 0x\(String(controller.session.touchTarget(), radix: 16))")
            for line in controller.session.debugDisplays() { print(line) }
        }

    case "vision":
        try runVisionCommand(controller, duration: duration, hold: hold, distance: distance, dump: dump)
        return

    case "crown":
        let steps = Double(args.first ?? "1") ?? 1
        try controller.apply(.crown(steps: steps))
        print("크라운 \(steps)칸")

    case "crown-press":
        try controller.apply(.crownPress(hold: hold ?? 0.1))
        print("크라운을 눌렀습니다")

    case "side-button":
        try controller.apply(.sideButton(hold: hold ?? 0.1))
        print("사이드 버튼을 눌렀습니다")

    case "action-button":
        try controller.apply(.actionButton(hold: hold ?? 0.1))
        print("동작 버튼을 눌렀습니다")

    case "camera-control":
        try controller.apply(.cameraControl)
        print("카메라 제어를 눌렀습니다")

    case "watch-gesture":
        let raw = (try positional(0, "제스처(doubletap|wristflick)")).lowercased()
        guard let g = WatchHandGesture(rawValue: raw) else {
            throw CLIError(description: "watch-gesture: doubletap | wristflick")
        }
        try controller.apply(.watchGesture(g))
        print("Watch 손 제스처: \(g.label)")

    case "biometric":
        let kindOpt = takeOption("--kind").flatMap { BiometricKind(rawValue: $0.lowercased()) } ?? .face
        let rawAct = (try positional(0, "동작(enroll|unenroll|match|nomatch)")).lowercased()
        guard let act = BiometricAction(rawValue: rawAct) else {
            throw CLIError(description: "biometric 동작: enroll | unenroll | match | nomatch")
        }
        try SimulatorBiometrics.perform(udid: controller.udid, session: controller.session, action: act, kind: kindOpt)
        if json { printJSON(["udid": controller.udid, "kind": kindOpt.rawValue, "action": act.rawValue]) }
        else { print("\(kindOpt.label): \(act.label)") }

    case "remote":
        guard let button = RemoteButton(rawValue: try positional(0, "리모컨 버튼")) else {
            throw CLIError(description: "리모컨 버튼: \(RemoteButton.allCases.map(\.rawValue).joined(separator: ", "))")
        }
        try controller.apply(.remote(button))
        print("리모컨: \(button.label)")

    case "keyboard":
        let sub = args.isEmpty ? "status" : args.removeFirst()
        switch sub {
        case "status":
            let current = controller.currentKeyboard()
            print("입력 언어: \(current?.label ?? "알 수 없음")")
            for k in controller.keyboards() { print("  \(k.identifier == current?.identifier ? "▸" : " ") \(k.label)\t\(k.identifier)") }
        case "hardware":
            let on = (args.first ?? "on") != "off"
            try controller.setHardwareKeyboard(connected: on)
            print(on ? "Mac 키보드를 하드웨어 키보드로 연결했습니다(화면 키보드 숨김)" : "하드웨어 키보드 연결을 끊었습니다(화면 키보드로 입력)")
        case "toggle":
            try controller.toggleSoftwareKeyboard()
            print("화면 키보드를 보이거나 숨겼습니다")
        case "caps":
            try controller.key(0x39, down: true); Thread.sleep(forTimeInterval: 0.05); try controller.key(0x39, down: false)
            print("Caps Lock을 눌렀습니다(입력창에 포커스가 있으면 영문↔비영문이 바뀝니다)")
        case "next":
            print("입력 언어: \(try controller.nextInputLanguage().label)")
        case "language":
            let target = try positional(0, "언어(ko, en, ja 또는 키보드 식별자)")
            try controller.setInputLanguage(target)
            print("입력 언어: \(controller.currentKeyboard()?.label ?? target)")
        case "add":
            let raw = try positional(0, "키보드(ko_KR 같은 모드나 식별자)")
            let id = KeyboardCatalog.all.first { $0.identifier == raw || $0.identifier.hasPrefix(raw + "@") }?.identifier ?? raw
            try controller.addKeyboard(id)
            print("추가했습니다: \(InputKeyboard(id).label)")
        case "remove":
            let raw = try positional(0, "키보드")
            guard let k = controller.keyboards().first(where: { $0.identifier == raw || $0.mode == raw }) else { throw CLIError(description: "기기에 없는 키보드: \(raw)") }
            try controller.removeKeyboard(k.identifier)
            print("지웠습니다: \(k.label)")
        case "catalog":
            for e in KeyboardCatalog.all { print("\(e.label)\t\(e.identifier)") }
        default:
            throw CLIError(description: "keyboard [status | hardware on|off | toggle | next | caps | language <ko|en|ja…> | add <ko_KR…> | remove <ko_KR…> | catalog]")
        }

    case "ui":
        let sub = args.first
        if sub == nil {
            let ui = controller.uiSettings()
            print("화면 모드: \(ui.dark.map { $0 ? "다크" : "라이트" } ?? "지원 안 함")")
            print("글자 크기: \(ui.contentSize?.label ?? "지원 안 함")")
            print("대비 높이기: \(ui.increaseContrast.map { $0 ? "켬" : "끔" } ?? "지원 안 함")")
        } else if sub == "appearance", args.count > 1 {
            try controller.setAppearance(dark: args[1] == "dark")
            print("화면 모드: \(args[1])")
        } else if sub == "content-size", args.count > 1, let size = ContentSize(rawValue: args[1]) {
            try controller.setContentSize(size)
            print("글자 크기: \(size.label)")
        } else if sub == "contrast", args.count > 1 {
            try controller.setIncreaseContrast(args[1] == "on")
            print("대비 높이기: \(args[1])")
        } else {
            throw CLIError(description: "ui [appearance light|dark] [content-size <\(ContentSize.allCases.map(\.rawValue).joined(separator: "|"))>] [contrast on|off]")
        }

    case "hinge":
        let raw = try positional(0, "위치(closed|book|open 또는 0~1, 각도는 예: 90deg)")
        let position: Double
        if let posture = HingePosture(rawValue: raw) {
            position = posture.position
        } else if raw.hasSuffix("deg"), let deg = Double(raw.dropLast(3)) {
            position = deg / 180
        } else if let value = Double(raw) {
            position = value
        } else {
            throw CLIError(description: "위치는 closed, book, open, 0~1 숫자, 또는 90deg 같은 각도")
        }
        try controller.setHinge(position: position, duration: duration ?? 0.4)
        let screen = controller.displays.first(where: \.isCurrent)
        let live = controller.liveHingeAngle().map { String(format: " · 실제 %.1f°", $0) } ?? ""
        print(String(format: "힌지 %.0f°%@ · 켜진 화면: %@ (%@)", position * 180, live, controller.currentDisplayRole ?? "?", screen?.name ?? "?"))

    case "screenshot":
        let dual = takeFlag("--dual")
        let settle = Double(takeOption("--settle") ?? "") ?? 1.2
        let path: String
        if let outPath { path = outPath } else { path = try positional(0, "저장할 파일 경로") }
        if dual {
            let rep = try FoldableDualScreenshot.capture(controller: controller, baseOutputURL: URL(fileURLWithPath: path), settleSeconds: settle)
            if json {
                printJSON(GestureMCPServer.jsonObject(rep))
            } else {
                print("듀얼 스크린샷 저장 완료 (\(String(format: "%.0f", rep.elapsedMs)) ms):")
                print("  커버(닫힘): \(rep.foldedPath)")
                print("  메인(펼침): \(rep.unfoldedPath)")
            }
        } else if ["jpg", "jpeg"].contains(URL(fileURLWithPath: path).pathExtension.lowercased()) {
            // JPEG는 1배(포인트 크기)로 줄여 저장한다.
            let shot = try controller.screenshotJPEG()
            try shot.data.write(to: URL(fileURLWithPath: path))
            print("저장: \(path) (\(shot.width)×\(shot.height), JPEG \(shot.data.count)바이트)")
        } else {
            try controller.screenshotPNG().write(to: URL(fileURLWithPath: path))
            print("저장: \(path) (\(Int(controller.pixelSize.width))×\(Int(controller.pixelSize.height)))")
        }

    case "tap", "longpress":
        var spec = GestureSpec(kind: command == "tap" ? .tap : .longPress)
        spec.center = NPoint(try arg(0, "x"), try arg(1, "y"))
        if let fingers { spec.fingers = fingers }
        if let taps { spec.taps = taps }
        if let spacing { spec.spacing = spacing }
        if let duration, command == "longpress" { spec.pressDuration = duration }
        try perform(spec)

    case "drag":
        var spec = GestureSpec(kind: .drag)
        spec.center = NPoint(try arg(0, "x1"), try arg(1, "y1"))
        spec.end = NPoint(try arg(2, "x2"), try arg(3, "y2"))
        if let fingers { spec.fingers = fingers }
        if let spacing { spec.spacing = spacing }
        if let duration { spec.duration = duration }
        if let hold { spec.holdBefore = hold }
        try perform(spec)

    case "swipe":
        var spec = GestureSpec(kind: .swipe)
        guard let dir = SwipeDirection(rawValue: try positional(0, "방향")) else { throw CLIError(description: "방향은 up/down/left/right") }
        spec.direction = dir
        if let at2 { spec.center = NPoint(at2.0, at2.1) }
        if let fingers { spec.fingers = fingers }
        if let spacing { spec.spacing = spacing }
        if let distance { spec.distance = distance }
        if let duration { spec.duration = duration }
        try perform(spec)

    case "pinch":
        var spec = GestureSpec(kind: .pinch)
        spec.center = NPoint(try arg(0, "x"), try arg(1, "y"))
        if let from { spec.startRadius = from }
        if let to { spec.endRadius = to }
        if let fingers { spec.fingers = fingers }
        if let duration { spec.duration = duration }
        try perform(spec)

    case "rotate":
        var spec = GestureSpec(kind: .rotate)
        spec.center = NPoint(try arg(0, "x"), try arg(1, "y"))
        if let degrees { spec.rotation = degrees }
        if let radius { spec.startRadius = radius; spec.endRadius = radius }
        if let fingers { spec.fingers = fingers }
        if let duration { spec.duration = duration }
        try perform(spec)

    case "edge":
        var spec = GestureSpec(kind: .edgeSwipe)
        guard let edge = ScreenEdge(rawValue: try positional(0, "가장자리")) else { throw CLIError(description: "가장자리는 top/bottom/left/right") }
        spec.edge = edge
        if let at1 { spec.center = (edge == .top || edge == .bottom) ? NPoint(at1, 0.5) : NPoint(0.5, at1) }
        if let distance { spec.distance = distance }
        if let duration { spec.duration = duration }
        try perform(spec)

    case "touch":
        guard let phase = TouchPhase(rawValue: try positional(0, "단계")) else { throw CLIError(description: "단계는 began/moved/ended") }
        let points = try args.dropFirst().map { item -> NPoint in
            let parts = item.split(separator: ",").compactMap { Double($0) }
            guard parts.count == 2 else { throw CLIError(description: "좌표는 x,y 형식: \(item)") }
            return NPoint(parts[0], parts[1])
        }
        guard !points.isEmpty else { throw CLIError(description: "좌표가 필요합니다") }
        if let raw = edgeRaw {
            let bridgePhase: GHTouchPhase = phase == .began ? .began : (phase == .moved ? .moved : .ended)
            try controller.session.sendTouches(points.map { NSValue(point: $0.cgPoint) }, phase: bridgePhase,
                                               edge: GHTouchEdge(rawValue: Int(raw)) ?? .none)
        } else {
            try controller.send(TouchSample(t: 0, phase: phase, points: points))
        }
        print("보냄: \(phase.rawValue) \(points)")

    case "button":
        guard let button = HardwareButton(rawValue: try positional(0, "버튼")) else {
            throw CLIError(description: "버튼: \(HardwareButton.allCases.map(\.rawValue).joined(separator: ", "))")
        }
        try controller.press(button, hold: hold ?? 0.1)
        print("눌렀습니다: \(button.label)")

    case "hid":
        guard let page = UInt32(try positional(0, "page")), let usage = UInt32(try positional(1, "usage")) else {
            throw CLIError(description: "page와 usage는 숫자여야 합니다")
        }
        try controller.hidUsage(page: page, usage: usage, down: true)
        Thread.sleep(forTimeInterval: hold ?? 0.1)
        try controller.hidUsage(page: page, usage: usage, down: false)
        print("HID \(page)/\(usage) 눌렀습니다")

    case "type":
        // --keys: 한글도 두벌식 키로 친다(IME 조합 시험용). 기본은 영문·기호는 키, 그 밖은 붙여넣기.
        let keysMode = args.contains("--keys")
        try controller.type(args.filter { $0 != "--keys" }.joined(separator: " "), mode: keysMode ? .keys : .auto)
        print("입력했습니다")

    case "orientation":
        guard let o = DeviceOrientation(rawValue: try positional(0, "방향")) else { throw CLIError(description: "방향 값이 올바르지 않습니다") }
        try controller.setOrientation(o)
        print("화면 방향: \(o.label)")

    case "shake":
        try controller.shake()
        print("흔들었습니다")

    case "run":
        let path = try positional(0, "시나리오 파일")
        let url = URL(fileURLWithPath: path)
        let scenario = try Scenario.load(from: url)
        var context = ScenarioRunContext.beside(scenarioFile: url)
        if let artifacts { context.artifactDirectory = URL(fileURLWithPath: artifacts) }
        context.updateBaselines = updateBaselines
        print("▸ \(scenario.name) · \(controller.name)")
        let report = runner.test(scenario, context: context, onResult: printResult)
        try finish([report], junit: junit)

    case "monkey":
        guard let bundle = bundleOption else { throw CLIError(description: "--app <번들 ID>가 필요합니다") }
        var config = MonkeyConfig(bundleID: bundle)
        if let count { config.count = count }
        if let seed { config.seed = seed }
        print("▸ 몽키 테스트: \(bundle) · \(config.count)번 · 시드 \(config.seed)")
        let report = try Monkey.run(runner: runner, config: config) { i, spec in
            print(String(format: "  %3d  %@", i + 1, spec.summary))
        }
        let out = URL(fileURLWithPath: outPath ?? "monkey-\(report.seed).json")
        try report.reproduction.save(to: out)
        if report.crashed {
            print("✗ \(report.executed)번째 제스처 뒤 앱이 종료됐습니다. 재현 시나리오: \(out.path)")
            if let log = report.crashLog { print("  크래시 로그: \(log.path)") }
            exit(1)
        }
        print("✓ \(report.executed)번 제스처 동안 앱이 살아 있었습니다. 시나리오: \(out.path)")

    case "selftest":
        let log = try GestureLabLog(udid: udid)
        log.relaunchAndWait(udid: udid)
        var cases = LabSuite.standard()
        if let only { cases = cases.filter { $0.name.contains(only) } }
        let results = try runner.runLabSuite(cases, log: log) { _, result in
            let mark = result.passed ? "PASS" : "FAIL"
            print("\(mark)  \(result.name)")
            if !result.passed {
                print("      없음: \(result.missing.joined(separator: " | "))")
                print("      관찰: \(result.observed.joined(separator: " | "))")
            }
        }
        let passed = results.filter(\.passed).count
        print("\n결과: \(passed)/\(results.count) 통과")
        if passed != results.count { exit(1) }

    default:
        guard try runSimulatorExtraCommand(command, controller: controller, runner: runner, owner: owner, json: json,
                                           leaseToken: leaseToken ?? commandLease?.token) else {
            throw CLIError(description: "알 수 없는 명령: \(command)\n\n\(usage)")
        }
    }

    if dump, let data = controller.session.lastTouchMessage {
        print("마지막 터치 메시지 \(data.count)바이트")
        let bytes = [UInt8](data)
        stride(from: 0, to: bytes.count, by: 16).forEach { off in
            let line = bytes[off..<min(off + 16, bytes.count)].map { String(format: "%02x", $0) }.joined(separator: " ")
            print(String(format: "  %04x  %@", off, line))
        }
    }
}

func printResult(_ r: StepResult) {
    let mark: String
    switch r.status {
    case .passed: mark = "✓"
    case .failed: mark = "✗"
    case .skipped: mark = "–"
    case .recorded: mark = "●"
    }
    let message = r.message.map { "  - \($0)" } ?? ""
    print(String(format: "  %@ %2d. %@%@", mark, r.index + 1, r.summary, message))
    for a in r.artifacts where r.status == .failed { print("       \(a.path)") }
}

func finish(_ reports: [ScenarioReport], junit: String?) throws {
    if let junit {
        try JUnitReport.xml(reports).write(toFile: junit, atomically: true, encoding: .utf8)
        print("JUnit 리포트: \(junit)")
    }
    let failures = reports.reduce(0) { $0 + $1.failures }
    let total = reports.reduce(0) { $0 + $1.results.count }
    print(failures == 0 ? "결과: 통과 (\(total)단계)" : "결과: 실패 \(failures)/\(total)단계")
    if failures > 0 { exit(1) }
}

do {
    try run()
} catch {
    FileHandle.standardError.write(Data("오류: \(error.localizedDescription)\n".utf8))
    exit(1)
}
