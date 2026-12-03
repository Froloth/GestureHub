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

// MARK: JSON

func runtimeJSON(_ r: SimRuntimeSummary) -> [String: Any] {
    ["identifier": r.identifier, "name": r.name, "version": r.version, "build": r.build,
     "platform": r.platform?.rawValue ?? NSNull(), "available": r.isAvailable, "deviceTypes": r.supportedDeviceTypes.count]
}

func downloadableJSON(_ r: DownloadableRuntime) -> [String: Any] {
    ["name": r.name, "platform": r.platform.rawValue, "version": r.version, "build": r.build, "size": r.fileSize,
     "beta": r.isBeta, "installed": r.isInstalled, "architectures": r.architectures,
     "installCommand": DeviceLibrary.installCommand(for: r).dropFirst().joined(separator: " ")]
}

func deviceTypeJSON(_ t: SimDeviceTypeSummary) -> [String: Any] {
    ["identifier": t.identifier, "name": t.name, "productFamily": t.productFamily, "model": t.modelIdentifier,
     "family": t.family.rawValue, "familyLabel": t.family.label, "features": t.features, "knownFamily": t.knownFamily,
     "minRuntime": t.minRuntimeVersion]
}

func profileJSON(_ p: ResolvedDeviceProfile, descriptor: DeviceDescriptor) -> [String: Any] {
    var buttons: [String: Any] = [:]
    for (key, usage) in p.buttons { buttons[key] = ["page": usage.page, "usage": usage.usage] }
    var crown: Any = NSNull()
    if let c = p.crown {
        crown = ["kind": c.kind.rawValue, "press": c.press.map { ["page": $0.page, "usage": $0.usage] as [String: Any] } ?? NSNull()]
    }
    return ["deviceType": descriptor.deviceTypeIdentifier, "name": descriptor.deviceTypeName, "family": p.family.rawValue,
            "familyLabel": p.familyLabel, "matchedFamilyRule": p.matchedFamilyRule, "profiles": p.profileIDs,
            "touch": p.touch, "multiTouch": p.multiTouch, "hardwareKeyboard": p.hardwareKeyboard, "remote": p.remote,
            "hinge": p.hinge.map { $0 as Any } ?? NSNull(), "crown": crown, "buttons": buttons,
            "displays": p.displayCount.map { $0 as Any } ?? NSNull(), "features": p.featureLabels]
}

// MARK: MCP 도구

/// 기기 라이브러리 MCP 도구. 기기를 조작하지 않으므로 임대(token)가 필요 없다.
enum DeviceLibraryTools {
    /// 뒤에서 도는 런타임 설치 작업.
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

    nonisolated(unsafe) static var jobs: [String: JobRecord] = [:]

    static var definitions: [[String: Any]] {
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

    /// 처리한 도구면 결과, 아니면 nil.
    static func call(_ name: String, _ args: [String: Any]) throws -> [[String: Any]]? {
        func text(_ object: Any) -> [[String: Any]] {
            let string: String
            if let s = object as? String {
                string = s
            } else {
                let data = (try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])) ?? Data()
                string = String(decoding: data, as: UTF8.self)
            }
            return [["type": "text", "text": string]]
        }
        func string(_ key: String) throws -> String {
            guard let v = args[key] as? String, !v.isEmpty else { throw GestureHubError("\(key) 값이 필요합니다") }
            return v
        }
        switch name {
        case "list_runtimes":
            let installed = try DeviceLibrary.runtimes()
            if (args["available"] as? Bool) == true {
                let beta = (args["include_beta"] as? Bool) ?? false
                let list = try DeviceLibrary.downloadableRuntimes(installedBuilds: Set(installed.map(\.build))).filter { beta || !$0.isBeta }
                return text(list.map(downloadableJSON))
            }
            return text(installed.map(runtimeJSON))

        case "list_device_types":
            var types = try DeviceLibrary.deviceTypes()
            if let family = args["family"] as? String, !family.isEmpty {
                let wanted = DeviceFamily(name: family)
                types = types.filter { $0.family == wanted }
            }
            if let runtime = args["runtime"] as? String, !runtime.isEmpty {
                guard let rt = DeviceLibrary.resolveRuntime(runtime, in: try DeviceLibrary.runtimes()) else {
                    throw GestureHubError("런타임을 찾지 못했습니다: \(runtime)")
                }
                let supported = Set(rt.supportedDeviceTypes)
                types = types.filter { supported.contains($0.identifier) }
            }
            return text(types.map(deviceTypeJSON))

        case "create_device":
            let types = try DeviceLibrary.deviceTypes()
            let runtimes = try DeviceLibrary.runtimes()
            guard let type = DeviceLibrary.resolveDeviceType(try string("device_type"), in: types) else {
                throw GestureHubError("기기 종류를 찾지 못했습니다. list_device_types로 확인하세요")
            }
            guard let rt = DeviceLibrary.resolveRuntime(try string("runtime"), in: runtimes) else {
                throw GestureHubError("런타임을 찾지 못했습니다. list_runtimes로 확인하세요")
            }
            let deviceName = try string("name")
            let udid = try DeviceLibrary.createDevice(name: deviceName, deviceType: type.identifier, runtime: rt.identifier, runtimes: runtimes)
            let boot = (args["boot"] as? Bool) ?? false
            if boot { try DevicePool.boot(udid: udid) }
            return text(["udid": udid, "name": deviceName, "device_type": type.name, "runtime": rt.name, "booted": boot])

        case "install_runtime":
            guard let platform = SimPlatform(name: try string("platform")) else { throw GestureHubError("platform은 iOS, watchOS, tvOS, visionOS") }
            let command = DeviceLibrary.installCommand(platform: platform, build: args["build"] as? String)
            let dryRun = (args["dry_run"] as? Bool) ?? false
            let job = LibraryJob(command: command, dryRun: dryRun)
            if dryRun { return text(["dry_run": true, "command": job.commandLine]) }
            let record = JobRecord(id: String(UUID().uuidString.prefix(8)).lowercased(), job: job)
            jobs[record.id] = record
            job.start { update in
                record.lock.lock()
                record.last = update
                record.lock.unlock()
            }
            return text(record.snapshot)

        case "runtime_job_status":
            if let id = args["job_id"] as? String, !id.isEmpty {
                guard let record = jobs[id] else { throw GestureHubError("작업을 찾지 못했습니다: \(id)") }
                return text(record.snapshot)
            }
            return text(jobs.values.map(\.snapshot))

        case "cancel_runtime_job":
            let id = try string("job_id")
            guard let record = jobs[id] else { throw GestureHubError("작업을 찾지 못했습니다: \(id)") }
            record.job.cancel()
            return text("취소를 요청했습니다: \(id)")

        case "device_catalog":
            let store = DeviceCatalogStore.shared
            if let query = args["device_type"] as? String, !query.isEmpty {
                let types = try DeviceLibrary.deviceTypes()
                let descriptor = DeviceLibrary.resolveDeviceType(query, in: types).map {
                    DeviceDescriptor(productFamily: $0.productFamily, deviceTypeIdentifier: $0.identifier,
                                     deviceTypeName: $0.name, modelIdentifier: $0.modelIdentifier)
                } ?? DeviceDescriptor(productFamily: query, deviceTypeName: query)
                return text(profileJSON(store.resolve(descriptor), descriptor: descriptor))
            }
            let status = store.status
            return text(["source": status.source.rawValue, "revision": status.revision, "builtin_revision": status.builtinRevision,
                         "profiles": status.profileCount, "remote_url": status.remoteURL.absoluteString])

        case "update_device_catalog":
            return text(try DeviceCatalogStore.shared.update().message)

        default:
            return nil
        }
    }
}
