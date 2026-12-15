import Foundation
import GestureKit
import SimBridge

// 기기 라이브러리 명령: 런타임 목록·설치, 기기 종류, 새 기기 만들기, 기기 카탈로그.
// 기기를 조작하지 않으므로 임대가 필요 없다.

let deviceLibraryUsage = """
기기 라이브러리 (임대 필요 없음)
  runtimes [--available] [--beta] [--json]          설치된 런타임(--available: Apple 목록에서 내려받을 수 있는 런타임)
  runtime install <ios|watchos|tvos|visionos> [--build 빌드] [--dry-run]
                                                    런타임 내려받기·설치(xcodebuild -downloadPlatform, 진행률 표시, Ctrl-C로 취소)
  runtime add <파일.dmg> [--dry-run]                 내려받아 둔 런타임 디스크 이미지 추가
  devicetypes [--family F] [--runtime R] [--json]   기기 종류(카탈로그로 정한 기기군·능력 포함)
  create <이름> <기기 종류> <런타임> [--boot] [--json]   새 기기 만들기(예: create "내 Duo" "iPhone Duo" "iOS 27.0")
  catalog [show] [--builtin] [--json]               기기 프로필 카탈로그 상태(--builtin: 앱 기본 카탈로그 JSON)
  catalog update [--url 주소]                       원격 카탈로그 받기
  catalog resolve <기기 종류>                       기기 종류에 적용되는 프로필
  catalog clear                                     받아 둔 카탈로그를 지우고 앱 기본값 쓰기
  catalog validate <파일.json>                      카탈로그 파일 검사
"""

/// 기기 라이브러리 명령을 처리했으면 true.
func runDeviceLibraryCommand(_ command: String, hub: SimulatorHub, json: Bool, family: String?, runtime: String?,
                             boot: Bool) throws -> Bool {
    switch command {
    case "runtimes":
        let available = takeFlag("--available")
        let beta = takeFlag("--beta")
        let installed = try DeviceLibrary.runtimes()
        if available {
            let list = try DeviceLibrary.downloadableRuntimes(installedBuilds: Set(installed.map(\.build)))
                .filter { beta || !$0.isBeta }
            if json {
                printJSON(list.map(downloadableJSON))
            } else if list.isEmpty {
                print("내려받을 수 있는 런타임이 없습니다")
            } else {
                for r in list {
                    print("\(r.isInstalled ? "✓" : " ") \(r.name)\t\(r.platform.rawValue)\t\(r.version)\t\(r.build)\t\(r.sizeLabel)")
                }
                print("\n설치: gesturectl runtime install <플랫폼> --build <빌드>")
            }
        } else if json {
            printJSON(installed.map(runtimeJSON))
        } else {
            for r in installed {
                print("\(r.isAvailable ? "●" : "○") \(r.name)\t\(r.build)\t\(r.identifier)\t기기 종류 \(r.supportedDeviceTypes.count)개")
            }
        }
        return true

    case "runtime":
        let sub = args.isEmpty ? "" : args.removeFirst()
        let dryRun = takeFlag("--dry-run")
        let build = takeOption("--build")
        let jobCommand: [String]
        switch sub {
        case "install":
            guard let raw = args.first, let platform = SimPlatform(name: raw) else {
                throw CLIError(description: "runtime install <ios|watchos|tvos|visionos> [--build 빌드]")
            }
            jobCommand = DeviceLibrary.installCommand(platform: platform, build: build)
        case "add":
            guard let path = args.first else { throw CLIError(description: "runtime add <파일.dmg>") }
            guard FileManager.default.fileExists(atPath: path) else { throw CLIError(description: "파일이 없습니다: \(path)") }
            jobCommand = DeviceLibrary.addImageCommand(path: path)
        default:
            throw CLIError(description: "runtime 하위 명령: install | add")
        }
        let job = LibraryJob(command: jobCommand, dryRun: dryRun)
        if !dryRun { installInterruptHandler(job) }
        if !json { print("▸ \(job.commandLine)") }
        let result = job.runBlocking { update in
            guard !json, !update.finished else { return }
            if let fraction = update.fraction {
                print(String(format: "\r%5.1f%%  %@", fraction * 100, String(update.message.prefix(80))), terminator: "")
                fflush(stdout)
            } else {
                print(update.message)
            }
        }
        if json {
            printJSON(["command": jobCommand, "dryRun": dryRun, "succeeded": result.succeeded, "cancelled": result.cancelled,
                       "message": result.message])
        } else {
            print("\n\(result.message)")
        }
        if !result.succeeded { exit(result.cancelled ? 130 : 1) }
        return true

    case "devicetypes":
        var types = try DeviceLibrary.deviceTypes()
        if let family, !family.isEmpty {
            let wanted = DeviceFamily(name: family)
            types = types.filter { $0.family == wanted }
        }
        if let runtime, !runtime.isEmpty {
            let runtimes = try DeviceLibrary.runtimes()
            guard let rt = DeviceLibrary.resolveRuntime(runtime, in: runtimes) else {
                throw CLIError(description: "런타임을 찾지 못했습니다: \(runtime)")
            }
            let supported = Set(rt.supportedDeviceTypes)
            types = types.filter { supported.contains($0.identifier) }
        }
        if json {
            printJSON(types.map(deviceTypeJSON))
        } else {
            for t in types {
                let mark = t.knownFamily ? " " : "?"
                print("\(mark) \(t.name)\t\(t.family.label)\t\(t.modelIdentifier)\t\(t.identifier)\t\(t.features.joined(separator: ", "))")
            }
        }
        return true

    case "create":
        guard args.count >= 3 else { throw CLIError(description: "create <이름> <기기 종류> <런타임>\n예: create \"GH Test Duo\" \"iPhone Duo\" \"iOS 27.0\"") }
        let name = args[0]
        let types = try DeviceLibrary.deviceTypes()
        let runtimes = try DeviceLibrary.runtimes()
        guard let type = DeviceLibrary.resolveDeviceType(args[1], in: types) else {
            throw CLIError(description: "기기 종류를 찾지 못했습니다: \(args[1]) (gesturectl devicetypes로 확인)")
        }
        guard let rt = DeviceLibrary.resolveRuntime(args[2], in: runtimes) else {
            throw CLIError(description: "런타임을 찾지 못했습니다: \(args[2]) (gesturectl runtimes로 확인)")
        }
        let udid = try DeviceLibrary.createDevice(name: name, deviceType: type.identifier, runtime: rt.identifier, runtimes: runtimes)
        if boot { try DevicePool.boot(udid: udid) }
        if json {
            printJSON(["udid": udid, "name": name, "deviceType": type.identifier, "runtime": rt.identifier, "booted": boot])
        } else {
            print("만들었습니다: \(name) (\(type.name), \(rt.name)) \(udid)\(boot ? " - 부팅함" : "")")
        }
        return true

    case "catalog":
        let sub = args.isEmpty ? "show" : args.removeFirst()
        let store = DeviceCatalogStore.shared
        switch sub {
        case "show":
            if takeFlag("--builtin") {
                print(String(decoding: try DeviceCatalog.builtin.encoded(), as: UTF8.self))
                return true
            }
            let status = store.status
            if json {
                printJSON(["source": status.source.rawValue, "revision": status.revision, "builtinRevision": status.builtinRevision,
                           "updated": status.updated ?? NSNull(), "profiles": status.profileCount,
                           "remoteURL": status.remoteURL.absoluteString, "cache": store.cacheURL.path,
                           "lastChecked": status.lastChecked.map { ISO8601DateFormatter().string(from: $0) } ?? NSNull()])
            } else {
                print("출처: \(status.source.label)  revision \(status.revision) (앱 기본값 \(status.builtinRevision))  \(status.updated ?? "")")
                print("프로필 \(status.profileCount)개, 기기군 규칙 \(store.catalog.families.count)개")
                print("원격: \(status.remoteURL.absoluteString)")
                print("캐시: \(store.cacheURL.path)")
                if let checked = status.lastChecked { print("마지막 확인: \(checked)") }
            }
        case "update":
            let url = takeOption("--url").map(DeviceCatalogStore.url(from:))
            let result = try store.update(from: url)
            if json { printJSON(["result": result.message, "revision": store.status.revision]) } else { print(result.message) }
        case "resolve":
            guard let query = args.first else { throw CLIError(description: "catalog resolve <기기 종류>") }
            let types = try DeviceLibrary.deviceTypes()
            let descriptor: DeviceDescriptor
            if let type = DeviceLibrary.resolveDeviceType(query, in: types) {
                descriptor = DeviceDescriptor(productFamily: type.productFamily, deviceTypeIdentifier: type.identifier,
                                              deviceTypeName: type.name, modelIdentifier: type.modelIdentifier)
            } else {
                // 아직 없는 기기 종류: productFamily로 보고 짐작한다(예: "iPhone").
                descriptor = DeviceDescriptor(productFamily: query, deviceTypeName: query)
            }
            let profile = store.resolve(descriptor)
            if json {
                printJSON(profileJSON(profile, descriptor: descriptor))
            } else {
                print("\(descriptor.deviceTypeName): \(profile.familyLabel)\(profile.matchedFamilyRule ? "" : " (이름으로 짐작)")")
                print("프로필: \(profile.profileIDs.isEmpty ? "기기군 기본값" : profile.profileIDs.joined(separator: ", "))")
                print("능력: \(profile.featureLabels.joined(separator: ", "))")
                for (key, usage) in profile.buttons.sorted(by: { $0.key < $1.key }) {
                    print(String(format: "  %@ 버튼: page 0x%X usage 0x%X", key, usage.page, usage.usage))
                }
            }
        case "clear":
            store.clearCache()
            print("받아 둔 카탈로그를 지웠습니다. 앱 기본값(revision \(store.status.revision))을 씁니다")
        case "validate":
            guard let path = args.first else { throw CLIError(description: "catalog validate <파일.json>") }
            let catalog = try DeviceCatalog.decode(try Data(contentsOf: URL(fileURLWithPath: path)))
            print("올바른 카탈로그입니다: revision \(catalog.revision), 기기군 \(catalog.families.count)개, 프로필 \(catalog.profiles.count)개")
        default:
            throw CLIError(description: "catalog 하위 명령: show | update | resolve | clear | validate")
        }
        return true

    default:
        return false
    }
}

/// Ctrl-C를 받으면 설치를 멈추고 끝낸다.
private func installInterruptHandler(_ job: LibraryJob) {
    signal(SIGINT, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: SIGINT, queue: .global())
    source.setEventHandler {
        print("\n취소하는 중…")
        job.cancel()
    }
    source.resume()
    retainedSignalSources.append(source)
}

nonisolated(unsafe) private var retainedSignalSources: [DispatchSourceSignal] = []

// MARK: JSON (shapes live in GestureKit.LibraryJSON so the MCP server and CLI agree)

func runtimeJSON(_ r: SimRuntimeSummary) -> [String: Any] { LibraryJSON.runtime(r) }
func downloadableJSON(_ r: DownloadableRuntime) -> [String: Any] { LibraryJSON.downloadable(r) }
func deviceTypeJSON(_ t: SimDeviceTypeSummary) -> [String: Any] { LibraryJSON.deviceType(t) }
func profileJSON(_ p: ResolvedDeviceProfile, descriptor: DeviceDescriptor) -> [String: Any] { LibraryJSON.profile(p, descriptor: descriptor) }

// MARK: - 진단·협력·웹·실기기 명령

let serviceUsage = """
진단 (임대 없이 읽기: ax describe·wait, logs, caps / 임대 필요: ax tap·action, console, photos, sensor-replay)
  ax [describe [--full]]                            화면 접근성(AX) 트리. 같은 에이전트가 다시 부르면 바뀐 줄만
  ax wait|tap <조건> [--timeout 10]                  조건에 맞는 요소를 기다리기 / 가운데를 탭
  ax action <조건> [press|increment|decrement|escape]  요소에 AX 동작을 직접 보내기
      조건: --label L --identifier I --value V --role R --text T --index N [--exact]
  logs <번들 ID> [--seconds 3] [--filter 단어] [--debug]   앱 통합 로그(최대 --seconds초)
  console <번들 ID> [--seconds 10] [--filter 단어]          앱을 다시 띄워 stdout/stderr 보기
  caps [--json]                                     기기 능력(devicectl 정보·화면)
  photos <파일...>                                   사진 보관함에 이미지·동영상 넣기
  app launch <번들 ID> [--scheme S] [--build-root 폴더] [--reinstall]
                                                    설치돼 있지 않으면(또는 --reinstall) 빌드된 시뮬레이터 .app을 찾아 설치한 뒤 실행
                                                    (찾는 곳: --build-root, GESTUREHUB_BUILD_ROOTS(콜론 구분), Xcode DerivedData)
  app install <앱.app>                               .app 설치
  record <파일.mov> [--seconds 10] [--codec hevc|h264] [--display 화면ID]
                                                    화면 녹화(simctl io recordVideo, 임대 없이 읽기). 접는 기기는 켜진 화면을 녹화.
                                                    켜지지 않은 기기는 녹화하지 않고 오류
  sensor-replay <번들 ID> <timeline.json> [--device 실기기UUID]   센서 리플레이 타임라인을 앱 Documents에 올리기

협력·자원 (임대 필요 없음)
  budget [--json]                                   호스트 자원 예산과 켜진 시뮬레이터·점유 단서
  budget --would-boot [--udid U] [--set default|previews] [--json]
                                                    한 대 더 켜도 되는지(전역 예산 훅용). 언제나 한 줄 JSON을 내고
                                                    자리가 있으면 종료 코드 0, 꽉 찼으면 3
  handoff list | notices                            기기 넘김 요청 기록 / 나에게 온 알림
  handoff request --udid U [--note 이유]            쓰는 중인 기기를 달라고 요청(강제로 빼앗지 않음)
  handoff decline <요청ID> [--note 이유]            요청 거절
  handoff release --lease T --recipient 받는이       임대를 풀고 받는 쪽에 알리기

웹 인스펙터 (Safari 없이 WKWebView·Safari 페이지, 임대 필요 없음)
  webinspector list [--device D]
  webinspector eval <JS>|navigate <URL>|reload|screenshot <파일>|console|network|cookies
               [--device D] [--app A] [--page P] [--seconds 5] [--reload-page] [--headers] [--bodies] [--values]

실기기 iPhone·iPad·Apple Watch (명령마다 지정한 UUID 한 대만 허용)
  physical list [--json]
  physical screenshot <UUID> <파일>
  physical tap <UUID> <x> <y>                       좌표는 세로 화면 포인트
  physical swipe <UUID> <x1> <y1> <x2> <y2> [--seconds 0.3]
  physical button <UUID> <home|lock|side|volumeUp|volumeDown>
  physical type <UUID> <글자>                        US 키 배열 글자만
"""

/// 화면에 기대지 않는 명령(budget, handoff, webinspector, physical, 실기기 sensor-replay). 처리했으면 true.
func runServiceCommand(_ command: String, hub: SimulatorHub, owner: String, json: Bool, udidOption: String?, leaseToken: String?,
                       note: String?, app: String?) throws -> Bool {
    switch command {
    case "budget":
        let wouldBoot = takeFlag("--would-boot")
        let setRaw = takeOption("--set")
        if wouldBoot {
            try runWouldBoot(hub: hub, udid: udidOption, setRaw: setRaw)
            return true
        }
        let snapshot = SimulatorBudgetInspector.shared.snapshot(hub: hub, store: .shared)
        if json {
            let l = snapshot.limits
            printJSON(["limits": ["ceiling": l.ceiling, "maxBooted": l.maxBooted, "memoryGiB": l.memoryGiB,
                                  "freeDiskGiB": l.freeDiskGiB.map { $0 as Any } ?? NSNull(), "automatic": l.automatic],
                       "booted": snapshot.booted.map { ["udid": $0.udid, "name": $0.name,
                                                        "owners": snapshot.signals(for: $0.udid).map { "\($0.kind.rawValue):\($0.by)" }] },
                       "previews": snapshot.previews.map { ["udid": $0.udid, "name": $0.name] },
                       "totalBooted": snapshot.totalBooted, "canBoot": snapshot.canBoot,
                       "unreadableClaims": snapshot.unreadableClaims, "processScanFailed": snapshot.processScanFailed] as [String: Any])
        } else {
            let l = snapshot.limits
            print("켜진 시뮬레이터 \(snapshot.totalBooted)대 · 한도 \(l.ceiling)대(일반 \(l.maxBooted)대) · \(snapshot.canBoot ? "더 켤 수 있음" : "꽉 참")")
            print(snapshot.detail)
        }
        return true

    case "handoff":
        let store = HandoffStore.shared
        let me = AgentIdentity.detectedFromEnvironment()
        let sub = args.isEmpty ? "list" : args.removeFirst()
        func show(_ r: HandoffRequest) {
            if json { printJSON(GestureMCPServer.jsonObject(r)) }
            else { print("\(r.id)  \(r.status.rawValue)  \(r.udid)  \(r.from.label)\(r.reason.map { " - \($0)" } ?? "")") }
        }
        switch sub {
        case "list":
            let requests = store.requests()
            if json { printJSON(requests.map(GestureMCPServer.jsonObject)) }
            else if requests.isEmpty { print("넘김 요청이 없습니다") }
            else { requests.forEach(show) }
        case "notices":
            var seen = Set<String>()
            let notices = (store.pendingNotices(forOwner: owner) + store.pendingNotices(forOwner: me.sessionID)).filter { seen.insert($0.id).inserted }
            if json { printJSON(notices.map(GestureMCPServer.jsonObject)) }
            else if notices.isEmpty { print("알림이 없습니다") }
            else { notices.forEach { print("[\($0.kind.rawValue)] \($0.message)  (\($0.requestID))") } }
        case "request":
            guard let udid = udidOption else { throw CLIError(description: "handoff request --udid <UDID> [--note 이유]") }
            show(try store.requestHandoff(udid: udid, from: me, reason: note))
        case "decline":
            guard let id = args.first else { throw CLIError(description: "handoff decline <요청ID> [--note 이유]") }
            show(try store.declineHandoff(requestID: id, by: me, note: note))
        case "release":
            guard let leaseToken, let recipient = takeOption("--recipient") else {
                throw CLIError(description: "handoff release --lease <token> --recipient <받는 에이전트>")
            }
            let lease = try store.releaseTo(token: leaseToken, recipientOwner: recipient)
            if json { printJSON(["released": lease.udid, "to": recipient]) } else { print("풀고 \(recipient)에게 알렸습니다: \(lease.udid)") }
        default:
            throw CLIError(description: "handoff 하위 명령: list | notices | request | decline | release")
        }
        return true

    case "webinspector":
        try runWebInspectorCommand(json: json, app: app)
        return true

    case "record":
        try runRecordCommand(hub: hub, udidOption: udidOption, leaseToken: leaseToken, json: json)
        return true

    case "physical":
        try GestureMCPServer.offMain { try runPhysicalCommand(json: json) }
        return true

    case "sensor-replay":
        guard let device = takeOption("--device") else { return false } // 시뮬레이터는 임대를 잡은 뒤 처리한다.
        guard args.count >= 2 else { throw CLIError(description: "sensor-replay <번들 ID> <timeline.json> --device <실기기 UUID>") }
        let bundleID = args[0], data = try Data(contentsOf: URL(fileURLWithPath: args[1]))
        let receipt = try GestureMCPServer.offMain { () -> SensorReplayStagingReceipt in
            let manager = PhysicalDeviceManager()
            let info = try manager.allow(deviceID: device)
            return try SensorReplayStager().stageDevice(identifier: info.identifier.uuidString, bundleID: bundleID, timeline: data,
                                                        requester: .init(owner: owner))
        }
        printReceipt(receipt, json: json)
        return true

    default:
        return false
    }
}

/// `budget --would-boot`: the host PreToolUse budget hook reads the JSON and the exit code (0 allowed, 3 full).
/// The output is always one line of JSON (with or without `--json`) so a text reply never reads as "allowed".
private func runWouldBoot(hub: SimulatorHub, udid: String?, setRaw: String?) throws {
    var set: SimulatorBootSet?
    if let setRaw {
        guard let parsed = SimulatorBootSet(rawValue: setRaw) else {
            throw CLIError(description: "--set은 default 또는 previews입니다: \(setRaw)")
        }
        set = parsed
    }
    let store = LeaseStore.shared
    let snapshot = SimulatorBudgetInspector.shared.snapshot(hub: hub, store: store)
    let report = snapshot.wouldBoot(udid: udid, set: set)
    let ancestors = SimulatorBudgetInspector.ancestors(of: getpid(), in: SimulatorBudgetInspector.readProcesses())
    let mine = SimulatorBudgetSnapshot.mine(leases: store.leases(), identity: .detectedFromEnvironment(), ancestors: ancestors)
    printJSON(snapshot.hookJSON(mine: mine, wouldBoot: report))
    fflush(stdout)
    if report.exitCode != SimulatorWouldBootReport.exitAllowed { exit(report.exitCode) }
}

/// The simulator a lease-free command acts on: --udid, the lease's device, GESTUREHUB_UDID, then the first booted free device.
private func resolveSimulatorUDID(hub: SimulatorHub, udidOption: String?, leaseToken: String?) throws -> String {
    if let udidOption { return udidOption }
    if let leaseToken {
        guard let lease = LeaseStore.shared.lease(token: leaseToken) else { throw LeaseError.unknownToken(leaseToken) }
        return lease.udid
    }
    if let env = ProcessInfo.processInfo.environment["GESTUREHUB_UDID"], !env.isEmpty { return env }
    let store = LeaseStore.shared
    if let first = hub.bootedDevices().first(where: { !store.isProtected($0.udid) && store.lease(for: $0.udid) == nil }) {
        return first.udid
    }
    throw CLIError(description: "녹화할 시뮬레이터를 --udid로 지정하세요(비어 있는 부팅된 기기가 없습니다)")
}

/// `record <file.mov>`: simctl io recordVideo for --seconds, on the lit screen of a foldable. An unbooted device is an error.
private func runRecordCommand(hub: SimulatorHub, udidOption: String?, leaseToken: String?, json: Bool) throws {
    let seconds = try double(takeOption("--seconds")) ?? 10
    let codec = takeOption("--codec") ?? "hevc"
    var display = takeOption("--display")
    guard let path = args.first else {
        throw CLIError(description: "record <파일.mov> [--seconds 10] [--codec hevc|h264] [--display 화면ID]")
    }
    let udid = try resolveSimulatorUDID(hub: hub, udidOption: udidOption, leaseToken: leaseToken)
    let info = hub.devices().first { $0.udid.caseInsensitiveCompare(udid) == .orderedSame }
    try SimulatorDiagnostics.requireBootedForRecording(udid: udid, isBooted: info?.isBooted)
    if display == nil, let controller = try? hub.controller(udid: udid), controller.isFoldable,
       let screen = controller.followLitDisplay() {
        display = String(screen)
    }
    // Ctrl-C stops the recording cleanly. The handler goes in only after simctl is running: an ignored SIGINT set
    // before the spawn could be inherited by simctl, which then could not finalize the movie on SIGINT.
    let cancel = CancellationFlag()
    var source: DispatchSourceSignal?
    defer {
        if let source { source.cancel(); signal(SIGINT, SIG_DFL) }
    }
    let url = try SimulatorDiagnostics.recordVideo(udid: udid, path: path, seconds: seconds, codec: codec, display: display,
                                                   cancel: cancel, onStarted: {
        signal(SIGINT, SIG_IGN)
        let s = DispatchSource.makeSignalSource(signal: SIGINT, queue: .global())
        s.setEventHandler { cancel.cancel() }
        s.resume()
        source = s
        if !json { print("녹화 중… (Ctrl-C로 멈춤)"); fflush(stdout) }
    })
    if json {
        printJSON(["udid": udid, "path": url.path, "codec": codec, "display": display ?? NSNull()])
    } else {
        print("저장: \(url.path)")
    }
}

private func printReceipt(_ r: SensorReplayStagingReceipt, json: Bool) {
    if json { printJSON(GestureMCPServer.jsonObject(r)) }
    else { print("올렸습니다: \(r.path) (\(r.bytes)바이트, 이벤트 \(r.summary.eventCount)개, \(r.summary.durationMs)ms) · 준비 표시 \(r.readyMarker)") }
}

private func runWebInspectorCommand(json: Bool, app: String?) throws {
    let sub = args.isEmpty ? "list" : args.removeFirst()
    let query = WebInspectorQuery(device: takeOption("--device"), app: app, page: takeOption("--page"))
    let seconds = Double(takeOption("--seconds") ?? "") ?? 5
    let options = WebInspectorCaptureOptions(seconds: min(60, max(0.5, seconds)), reload: takeFlag("--reload-page"))
    let client = WebInspectorClient()
    switch sub {
    case "list":
        let listing = client.listTargets(device: query.device)
        if json { printJSON(GestureMCPServer.jsonObject(listing)); return }
        for d in listing.devices { print("● \(d.name) (\(d.kind.rawValue) \(d.osVersion))\(d.error.map { " - \($0)" } ?? "")") }
        for t in listing.targets { print("  \(t.ref)\t\(t.appName)\t\(t.title)\t\(t.url)") }
        if listing.targets.isEmpty { print("검사할 수 있는 웹 페이지가 없습니다") }
    case "eval":
        let awaitPromise = takeFlag("--await")
        print(try client.evaluateJS(args.joined(separator: " "), awaitPromise: awaitPromise, on: query))
    case "navigate":
        guard let url = args.first else { throw CLIError(description: "webinspector navigate <URL>") }
        print(try client.navigate(to: url, on: query))
    case "reload":
        print(try client.reload(on: query))
    case "screenshot":
        guard let path = args.first else { throw CLIError(description: "webinspector screenshot <파일>") }
        let shot = try client.captureScreenshot(on: query)
        try shot.imageData.write(to: URL(fileURLWithPath: path))
        print("저장: \(path) (\(shot.width)×\(shot.height) CSS px, \(shot.mimeType))")
    case "console":
        try client.readConsole(on: query, options: options).forEach { print($0) }
    case "network":
        let headers = takeFlag("--headers"), bodies = takeFlag("--bodies")
        try client.readNetwork(on: query, options: options, headers: headers, bodies: bodies).forEach { print($0) }
    case "cookies":
        let values = takeFlag("--values")
        try client.readCookies(on: query, name: takeOption("--cookie"), includeValues: values).forEach { print($0) }
    default:
        throw CLIError(description: "webinspector 하위 명령: list | eval | navigate | reload | screenshot | console | network | cookies")
    }
}

/// 실기기 명령. main 스레드 밖에서 부른다(CoreDevice가 main 큐에서 초기화를 마친다).
private func runPhysicalCommand(json: Bool) throws {
    let manager = PhysicalDeviceManager()
    let sub = args.isEmpty ? "list" : args.removeFirst()
    if sub == "list" {
        let devices = try manager.listDevices()
        if json { printJSON(devices.map(GestureMCPServer.jsonObject)); return }
        if devices.isEmpty { print("연결된 실기기가 없습니다") }
        for d in devices {
            print("\(d.identifier.uuidString)\t\(d.name)\t\(d.platform.rawValue)\t\(d.osVersion ?? "")\t\(d.transportName)\(d.connectionProblem.map { "  ⚠︎ \($0)" } ?? "")")
        }
        return
    }
    let secondsOption = takeOption("--seconds")
    guard let raw = args.first else { throw CLIError(description: "physical \(sub) <UUID> …") }
    let device = try manager.allow(deviceID: raw)
    defer { _ = try? manager.release(deviceID: raw) }
    let rest = Array(args.dropFirst())
    func number(_ i: Int, _ what: String) throws -> Double {
        guard i < rest.count, let v = Double(rest[i]) else { throw CLIError(description: "\(what) 숫자가 필요합니다") }
        return v
    }
    let report: PhysicalInputReport
    switch sub {
    case "screenshot":
        guard let path = rest.first else { throw CLIError(description: "physical screenshot <UUID> <파일>") }
        try manager.screenshot(deviceID: device.identifier).write(to: URL(fileURLWithPath: path))
        print("저장: \(path)")
        return
    case "tap":
        report = try manager.tap(deviceID: device.identifier, x: try number(0, "x"), y: try number(1, "y"))
    case "swipe":
        let seconds = Double(secondsOption ?? "") ?? 0.3
        report = try manager.swipe(deviceID: device.identifier, from: CGPoint(x: try number(0, "x1"), y: try number(1, "y1")),
                                   to: CGPoint(x: try number(2, "x2"), y: try number(3, "y2")), seconds: seconds)
    case "button":
        guard let button = rest.first.flatMap(PhysicalButton.init(rawValue:)) else {
            throw CLIError(description: "버튼: \(PhysicalButton.allCases.map(\.rawValue).joined(separator: ", "))")
        }
        report = try manager.press(button, deviceID: device.identifier)
    case "type":
        report = try manager.type(rest.joined(separator: " "), deviceID: device.identifier)
    default:
        throw CLIError(description: "physical 하위 명령: list | screenshot | tap | swipe | button | type")
    }
    print(json ? GestureMCPServer.compactJSON(["action": report.action, "acknowledged": report.acknowledged, "message": report.message]) : report.message)
}

/// 접근성 조건(--label 등)을 읽는다. 하나도 없으면 nil.
private func takeAXQuery() -> SimulatorAXQuery? {
    let q = SimulatorAXQuery(label: takeOption("--label"), identifier: takeOption("--identifier"), value: takeOption("--value"),
                             role: takeOption("--role"), index: takeOption("--index").flatMap { Int($0) },
                             text: takeOption("--text"), exact: takeFlag("--exact"))
    return q.isEmpty ? nil : q
}

/// 시뮬레이터 화면·앱에 기대는 진단 명령(ax, logs, console, caps, photos, sensor-replay). 처리했으면 true.
func runSimulatorExtraCommand(_ command: String, controller: DeviceController, runner: GestureRunner, owner: String,
                              json: Bool, leaseToken: String?) throws -> Bool {
    switch command {
    case "ax":
        let sub: String
        if let first = args.first, !first.hasPrefix("-") {
            sub = args.removeFirst()
        } else {
            sub = "describe"
        }
        let timeout = Double(takeOption("--timeout") ?? "") ?? 10
        let full = takeFlag("--full")
        let withOCR = takeFlag("--ocr")
        let query = takeAXQuery()
        switch sub {
        case "describe":
            if json {
                var payload: [String: Any] = ["ax": GestureMCPServer.jsonObject(try controller.axElements())]
                if withOCR {
                    let ocr = try SimulatorOCR.recognize(controller: controller)
                    payload["ocr"] = GestureMCPServer.jsonObject(ocr)
                }
                printJSON(payload["ocr"] == nil ? payload["ax"]! : payload)
            } else {
                var out = try controller.axDescribe(client: owner, full: full)
                if withOCR {
                    let ocr = try SimulatorOCR.recognize(controller: controller)
                    out += String(format: "\n--- Vision OCR (%d개 · %.1fms) ---\n", ocr.items.count, ocr.elapsedMs)
                    out += ocr.items.map { String(format: "  [%.3f, %.3f] %@", $0.centerX, $0.centerY, $0.text) }.joined(separator: "\n")
                }
                print(out)
            }
        case "audit":
            let snap = try controller.axElements()
            let report = SimulatorAXAuditor.audit(elements: snap.elements, screenSize: snap.screenSize)
            if json {
                printJSON([
                    "score": report.score,
                    "checked": report.checkedCount,
                    "passed": report.passed,
                    "issues": report.issues.map { [
                        "index": $0.elementIndex, "severity": $0.severity.rawValue,
                        "kind": $0.kind, "role": $0.role, "title": $0.title, "detail": $0.detail
                    ] }
                ])
            } else {
                print("접근성 감사 점수: \(report.score)/100 (검사 요소 \(report.checkedCount)개, 문제 \(report.issues.count)건)")
                for issue in report.issues {
                    let tag = issue.severity == .error ? "오류" : "주의"
                    print("  [\(tag)] @\(issue.elementIndex) \(issue.role) - \(issue.title): \(issue.detail)")
                }
            }
        case "wait", "tap", "action":
            guard let query else { throw CLIError(description: "ax \(sub)에는 --label·--identifier 같은 조건이 필요합니다") }
            let hit: SimulatorAXElement
            switch sub {
            case "wait": hit = try controller.axWait(query: query, timeout: timeout)
            case "tap": hit = try controller.axTap(query: query, runner: runner)
            default:
                let action = args.first.flatMap(SimulatorAXAction.init(rawValue:)) ?? .press
                hit = try controller.axPerform(query: query, action: action)
            }
            print("[\(hit.index)] \(hit.summaryLine)")
        default:
            throw CLIError(description: "ax 하위 명령: describe | wait | tap | action")
        }
        return true

    case "logs", "console":
        let filter = takeOption("--filter")
        let seconds = Double(takeOption("--seconds") ?? "") ?? (command == "logs" ? 3 : 10)
        let debug = takeFlag("--debug")
        guard let bundleID = args.first else { throw CLIError(description: "\(command) <번들 ID> [--seconds 초] [--filter 단어]") }
        let emit: (String) -> Void = { line in print(line); fflush(stdout) }
        if command == "logs" {
            try controller.streamAppLogs(bundleID: bundleID, filter: filter, seconds: seconds, includeDebug: debug, onLine: emit)
        } else {
            try controller.launchWithConsolePTY(bundleID: bundleID, seconds: seconds, filter: filter, onLine: emit)
        }
        return true

    case "caps":
        let caps = try controller.probeCapabilities()
        if json { printJSON(caps) } else { print(GestureMCPServer.compactJSON(caps)) }
        return true

    case "app":
        let sub = args.isEmpty ? "" : args.removeFirst()
        switch sub {
        case "launch":
            let scheme = takeOption("--scheme")
            let reinstall = takeFlag("--reinstall")
            var roots: [URL] = []
            while let root = takeOption("--build-root") { roots.append(URL(fileURLWithPath: root, isDirectory: true)) }
            guard let bundleID = args.first else {
                throw CLIError(description: "app launch <번들 ID> [--scheme S] [--build-root 폴더] [--reinstall]")
            }
            let result = try SimulatorDiagnostics.installIfNeededAndLaunch(
                udid: controller.udid, bundleID: bundleID, scheme: scheme,
                roots: roots.isEmpty ? nil : roots + SimulatorDiagnostics.defaultBuildRoots(), reinstall: reinstall)
            if json {
                printJSON(["udid": controller.udid, "bundleID": bundleID, "installed": result.installed?.path.path ?? NSNull(),
                           "launch": result.launch])
            } else {
                if let app = result.installed { print("설치: \(app.path.path)") }
                print("실행: \(result.launch)")
            }
        case "install":
            guard let path = args.first else { throw CLIError(description: "app install <앱.app>") }
            try Shell.run(Shell.simctl, ["install", controller.udid, path])
            print("설치: \(path)")
        default:
            throw CLIError(description: "app 하위 명령: launch | install")
        }
        return true

    case "photos":
        guard !args.isEmpty else { throw CLIError(description: "photos <파일...>") }
        print("넣었습니다: \(try controller.seedPhotos(imagePaths: args))개")
        return true

    case "sensor-replay":
        guard args.count >= 2 else { throw CLIError(description: "sensor-replay <번들 ID> <timeline.json>") }
        let data = try Data(contentsOf: URL(fileURLWithPath: args[1]))
        let receipt = try SensorReplayStager().stageSimulator(udid: controller.udid, bundleID: args[0], timeline: data,
                                                              requester: .init(owner: owner, leaseToken: leaseToken))
        printReceipt(receipt, json: json)
        return true

    default:
        return false
    }
}
