import Foundation
import GestureKit
import HubCatalog
import SimBridge

func runLibraryCommand(_ call: CommandCall, hub: () throws -> SimulatorHub, cancel: CancellationFlag) throws -> Int32 {
    let input = call.arguments
    let json: Bool = try call.common.require("json")
    try cancel.check()
    switch call.words.first {
    case "pair":
        let pairing = try Pairing(store: .shared, caller: .command, token: call.common.value("lease"),
                                  owner: agentName(call.common.value("owner")),
                                  environmentToken: input.require("op", as: String.self) == "list" ? nil : environment("GESTUREHUB_LEASE"))
        switch try pairing.run(input, cancel: cancel) {
        case .pairs(let pairs):
            if json {
                printJSON(pairs.map { pair -> [String: Any] in
                    ["pairUDID": pair.pairUDID, "watchUDID": pair.watchUDID, "watchName": pair.watchName,
                     "phoneUDID": pair.phoneUDID, "phoneName": pair.phoneName, "active": pair.isActive]
                })
            } else if pairs.isEmpty {
                print("구성된 Watch-iPhone 페어링이 없습니다")
            } else {
                for p in pairs { print("\(p.isActive ? "●" : "○") \(p.pairUDID)  \(p.watchName) ↔ \(p.phoneName)") }
            }
        case .created(let id, let watch, let phone):
            if json { printJSON(["pairUDID": id, "watchUDID": watch, "phoneUDID": phone]) }
            else { print("페어링 생성: \(id)") }
        case .unpaired(let id):
            if json { printJSON(["pairUDID": id, "unpaired": true]) }
            else { print("페어링 해제: \(id)") }
        case .activated(let id):
            if json { printJSON(["pairUDID": id, "active": true]) }
            else { print("페어링 활성화: \(id)") }
        }
        return 0
    case "runtimes":
        let available: Bool = try input.require("available")
        let beta: Bool = try input.require("include_beta")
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
        return 0

    case "runtime":
        let dryRun: Bool = try input.require("dry_run")
        let jobCommand: [String]
        switch call.words.last {
        case "install":
            guard let platform = try input.option("platform", as: SimPlatform.self) else { throw CLIError(description: "platform") }
            jobCommand = try DeviceLibrary.installCommand(platform: platform, build: input.value("build"))
        case "add":
            let path: String = try input.require("image")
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
        if !result.succeeded { return result.cancelled ? 130 : 1 }
        return 0

    case "devicetypes":
        let filter = try input.value("family", as: String.self).map(DeviceLibrary.family)
        let runtime: String? = try input.value("runtime")
        var types = try DeviceLibrary.deviceTypes()
        if let wanted = filter {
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
        return 0

    case "create":
        let name: String = try input.require("name")
        let model: String = try input.require("device_type")
        let runtime: String = try input.require("runtime")
        let boot: Bool = try input.require("boot")
        let types = try DeviceLibrary.deviceTypes()
        let runtimes = try DeviceLibrary.runtimes()
        guard let type = DeviceLibrary.resolveDeviceType(model, in: types) else {
            throw CLIError(description: "기기 종류를 찾지 못했습니다: \(model) (gesturectl devicetypes로 확인)")
        }
        guard let rt = DeviceLibrary.resolveRuntime(runtime, in: runtimes) else {
            throw CLIError(description: "런타임을 찾지 못했습니다: \(runtime) (gesturectl runtimes로 확인)")
        }
        try cancel.check()
        let udid = try DeviceLibrary.createDevice(name: name, deviceType: type.identifier, runtime: rt.identifier, runtimes: runtimes)
        if boot {
            do { try DevicePool.boot(udid: udid) }
            catch { throw CLIError(description: "시뮬레이터 \(udid)를 만들었지만 부팅하지 못했습니다. \(error.localizedDescription)") }
        }
        if json {
            printJSON(["udid": udid, "name": name, "deviceType": type.identifier, "runtime": rt.identifier, "booted": boot])
        } else {
            print("만들었습니다: \(name) (\(type.name), \(rt.name)) \(udid)\(boot ? " - 부팅함" : "")")
        }
        return 0

    case "catalog":
        let sub = call.words.dropFirst().first ?? "show"
        let store = DeviceCatalogStore.shared
        switch sub {
        case "show":
            if call.words.count > 1, try input.require("builtin") {
                print(String(decoding: try DeviceCatalog.builtin.encoded(), as: UTF8.self))
                return 0
            }
            let status = store.status
            if json {
                printJSON(LibraryJSON.status(status, cache: store.cacheURL))
            } else {
                print("출처: \(status.source.label)  revision \(status.revision) (앱 기본값 \(status.builtinRevision))  \(status.updated ?? "")")
                print("프로필 \(status.profileCount)개, 기기군 규칙 \(store.catalog.families.count)개")
                print("원격: \(status.remoteURL.absoluteString)")
                print("캐시: \(store.cacheURL.path)")
                if let checked = status.lastChecked { print("마지막 확인: \(checked)") }
            }
        case "update":
            let url = try input.value("url", as: String.self).map(DeviceCatalogStore.url(from:))
            let result = try store.update(from: url)
            if json { printJSON(["result": result.message, "revision": store.status.revision]) } else { print(result.message) }
        case "resolve":
            let query: String = try input.require("device_type")
            let types = try DeviceLibrary.deviceTypes()
            let descriptor = try DeviceLibrary.descriptor(query, in: types)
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
            let path: String = try input.require("file")
            let catalog = try DeviceCatalog.decode(try Data(contentsOf: URL(fileURLWithPath: path)))
            print("올바른 카탈로그입니다: revision \(catalog.revision), 기기군 \(catalog.families.count)개, 프로필 \(catalog.profiles.count)개")
        default:
            throw CLIError(description: "catalog 하위 명령: show | update | resolve | clear | validate")
        }
        return 0

    default:
        throw CLIError(description: "Unknown library command")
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

func runInspectorCommand(_ call: CommandCall, hub: () throws -> SimulatorHub, cancel: CancellationFlag) throws -> Int32 {
    try cancel.check()
    let common = call.common
    let access = try InspectorCommand(call, environment: environment) { value, changing in
        try resolveSimulator(value, in: hub().devices(), changing: changing).udid
    }
    let path: String? = call.entry.action == "screenshot" ? try call.arguments.require("file") : nil
    try showInspector(access.run(call, cancel: cancel), action: call.entry.action, output: path, json: common.require("json"))
    return 0
}

private func showInspector(_ result: WebInspectorResult, action: String, output: String?, json: Bool) throws {
    switch result {
    case .listing(let listing):
        if json { printJSON(GestureMCPServer.jsonObject(listing)); return }
        for d in listing.devices { print("● \(d.name) (\(d.kind.rawValue) \(d.osVersion))\(d.error.map { " - \($0)" } ?? "")") }
        for t in listing.targets { print("  \(t.ref)\t\(t.appName)\t\(t.title)\t\(t.url)") }
        if listing.targets.isEmpty { print("검사할 수 있는 웹 페이지가 없습니다") }
    case .text(let text): print(text)
    case .screenshot(let shot):
        guard let path = output else { throw CLIError(description: "webinspector screenshot <파일>") }
        try shot.imageData.write(to: URL(fileURLWithPath: path))
        print("저장: \(path) (\(shot.width)×\(shot.height) CSS px, \(shot.mimeType))")
    case .lines(let lines):
        if lines.isEmpty {
            let message = action == "console" ? "No console messages" : action == "network" ? "No network events" : "No cookies"
            FileHandle.standardError.write(Data((message + "\n").utf8))
        } else { lines.forEach { print($0) } }
    }
}

/// 실기기 명령. main 스레드 밖에서 부른다(CoreDevice가 main 큐에서 초기화를 마친다).
func runPhysicalCommand(_ call: CommandCall, words: [String]) throws -> Int32 {
    let json: Bool = try call.common.require("json")
    let args = call.arguments
    if ["xctest_tap", "xctest_swipe"].contains(call.entry.action) {
        let result = try XCTestCommand.request(words, session: args.require("session"))
        if json { printJSON(["action": call.entry.action, "message": result]) } else { print(result) }
        return 0
    }
    let manager = PhysicalDeviceManager()
    if call.entry.action == "list" {
        let devices = try manager.listDevices()
        if json { printJSON(devices.map(GestureMCPServer.physicalListing)); return 0 }
        if devices.isEmpty { print("연결된 실기기가 없습니다") }
        for d in devices {
            print("\(d.identifier.uuidString)\t\(d.name)\t\(d.platform.rawValue)\t\(d.osVersion ?? "")\t\(d.transportName)\(d.connectionProblem.map { "  ⚠︎ \($0)" } ?? "")")
        }
        return 0
    }
    let raw: String = try args.require("device")
    func ready(_ id: String, _ transport: String) {
        if json { printJSON(["state": "ready", "session": id, "transport": transport]) }
        else { print(id) }
        fflush(stdout)
    }
    if call.entry.action == "xctest_start", try !call.common.require("no_app", as: Bool.self) {
        let target: String = try args.require("bundle_id")
        // This selection lives in this process only. It lets the check read the device and approves nothing in the app.
        let hosted = XCTestCommand.Hosted(device: raw, target: target, undoRevoke: try args.value("undo_revoke") ?? false) {
            try PhysicalXCTestSession.checkStart(device: manager.allow(deviceID: raw), manager: manager, target: target).udid
        }
        if try XCTestCommand.serveHosted(hosted, cancel: Interrupt.cancel, ready: ready) { return 0 }
    }
    let device = try manager.allow(deviceID: raw)
    defer { _ = try? manager.release(deviceID: raw) }
    if call.entry.action == "xctest_start" {
        try Interrupt.cancel.check()
        let session = try PhysicalXCTestSession.start(device: device, manager: manager, target: args.require("bundle_id", as: String.self))
        try XCTestCommand.serve(session, cancel: Interrupt.cancel) { id in
            ready(id, session.transportKind.rawValue)
        }
        return 0
    }
    if call.entry.action == "screenshot" {
        let path: String = try args.require("file")
        try manager.screenshot(deviceID: device.identifier).write(to: URL(fileURLWithPath: path))
        print("저장: \(path)")
        return 0
    }
    let report = try PhysicalInput(call.entry.action, args).send(to: device.identifier, using: manager)
    print(json ? GestureMCPServer.compactJSON(["action": report.action, "acknowledged": report.acknowledged, "message": report.message]) : report.message)
    return 0
}
