import Foundation
import GestureKit
import HubCatalog
import SimBridge

// gesturectl - GestureHub 제스처 엔진의 명령줄 도구.

struct CLIError: LocalizedError, CustomStringConvertible {
    var description: String
    var errorDescription: String? { description }
}

var args = Array(CommandLine.arguments.dropFirst())

func environment(_ name: String) -> String? {
    ProcessInfo.processInfo.environment[name].flatMap { $0.isEmpty ? nil : $0 }
}

/// Ctrl-C stops the work, which then lifts its fingers and gives its lease back. The second one ends the program at once.
/// A handler is not inherited by the tools that this program starts. An ignored signal would be.
enum Interrupt {
    static let cancel = CancellationFlag()
    private static let source = DispatchSource.makeSignalSource(signal: SIGINT, queue: .global())

    private static let termination = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .global())

    static func installXCTest() {
        install()
        signal(SIGTERM) { _ in }
        termination.setEventHandler { cancel.cancel() }
        termination.resume()
    }

    static func install(onCancel: (@Sendable () -> Void)? = nil) {
        signal(SIGINT) { _ in }
        source.setEventHandler {
            if cancel.isCancelled { _exit(130) }
            cancel.cancel()
            if let onCancel { DispatchQueue.global().async(execute: onCancel) }
            FileHandle.standardError.write(Data("\n멈추는 중… 한 번 더 누르면 바로 끝냅니다\n".utf8))
            // simctl may take 30 seconds to finish a movie.
            DispatchQueue.global().asyncAfter(deadline: .now() + 40) { _exit(130) }
        }
        source.resume()
    }
}

/// A command that has an entry in the catalog. The catalog reads all of its words, also `--udid` and `--lease`.
func runSimulatorCommand(_ word: String) throws -> Int32 {
    var storage: SimulatorHub?
    func loadHub() throws -> SimulatorHub {
        if let storage { return storage }
        let created = try SimulatorHub()
        storage = created
        return created
    }
    if word == "physical" {
        let words = args
        let call = try GestureMCPServer.catalog.command(words)
        if call.entry.action == "xctest_start" { Interrupt.installXCTest() }
        return try GestureMCPServer.offMain { try runPhysicalCommand(call, words: words) }
    }
    if word == "webinspector" {
        Interrupt.install()
        return try runInspectorCommand(GestureMCPServer.catalog.command(args), hub: loadHub, cancel: Interrupt.cancel)
    }
    if ["runtimes", "runtime", "devicetypes", "create", "catalog", "pair"].contains(word) {
        return try runLibraryCommand(GestureMCPServer.catalog.command(args), hub: loadHub, cancel: Interrupt.cancel)
    }
    var options = SimulatorCommandLine.Options(owner: agentName(nil))
    options.inheritedToken = environment("GESTUREHUB_LEASE")
    options.udid = environment("GESTUREHUB_UDID")
    let host = SimulatorCommandLine.Host(devices: {
        try loadHub().devices().map { .init($0) }
    }, open: { try loadHub().controller(udid: $0) })
    // Wrong words are refused before the app starts or a device is touched.
    let line = try SimulatorCommandLine(args, options: options, host: host, cancel: Interrupt.cancel)
    SimulatorFreezeManager.installEngineHooks()
    if line.startsApp, !["ps", "app-cache"].contains(word), try line.needsDevice() {
        EngineEnvironment.shared.companionAppAutoLauncher?()
    }
    Interrupt.install()
    return try line.run()
}

/// The exit status.
func run() throws -> Int32 {
    let original = args
    if original == ["--as", "gesturectl", "--check-screen-recording"] { return MacClient.probe() }
    let program = URL(fileURLWithPath: CommandLine.arguments[0]).lastPathComponent
    let own: ProgramWords
    do { own = try SimulatorCommandLine.programWords(args) } catch where program == "mac-cu" {
        // --as without a name. mac-cu answers with its own usage.
        return MacClient.run(original)
    }
    args = own.words
    let invoked = own.name ?? program
    if invoked == "mac-cu" {
        var words = original
        if own.name != nil, let index = words.firstIndex(of: "--as") { words.removeSubrange(index...index + 1) }
        return MacClient.run(words)
    }
    if invoked == "browserctl" { throw GestureHubError("Use --as browserctl before the command.") }
    if args.isEmpty || own.asksForHelp {
        if args.isEmpty {
            print(GestureMCPServer.catalog.commandOverview())
        } else if args == ["--all"] {
            print(SimulatorCommandLine.help())
        } else {
            print(SimulatorCommandLine.help(for: try? SimulatorCommandLine.route(args)))
        }
        return 0
    }
    if args == ["helper"] { try Helper.run(); return 0 }
    // Replacement appends the private descriptor last. Never interpret text in another command as a descriptor.
    var resume: Int32?
    if args.count >= 3, args[args.count - 2] == "--resume-fd",
       (try? SimulatorCommandLine.route(Array(args.dropLast(2)))) == "mcp" {
        guard let descriptor = Int32(args.last ?? ""), descriptor > STDERR_FILENO else {
            throw CLIError(description: "Invalid resume descriptor")
        }
        resume = descriptor
        args.removeLast(2)
    }
    let word = try SimulatorCommandLine.route(args)
    if SimulatorCatalog.deviceEntries.contains(where: { $0.commands.contains { $0.words.first == word } }) {
        return try runDeviceCommand(GestureMCPServer.catalog.command(args), resume: resume)
    }
    return try runSimulatorCommand(word)
}

func runDeviceCommand(_ call: CommandCall, resume: Int32?) throws -> Int32 {
    guard let route = DeviceRoute(rawValue: call.words.joined(separator: " ")) else {
        throw CLIError(description: "No handler for this command.")
    }
    let command = call.words[0], sub = call.words.dropFirst().first
    let common = call.common, fields = call.arguments
    let owner = agentName(try common.value("owner"))
    let json: Bool = try common.require("json"), noApp: Bool = try common.require("no_app")
    let wait: Double? = try common.isSent("wait") ? common.value("wait") : nil
    let explicitToken: String? = try common.value("lease")
    var udidOption: String? = try common.value("udid")
    if command == "pool", let sub, ["down", "prune"].contains(sub), udidOption != nil {
        throw CLIError(description: "pool \(sub) acts on the whole pool and takes no --udid.")
    }
    var storage: SimulatorHub?
    func loadHub() throws -> SimulatorHub {
        if let storage { return storage }
        let created = try SimulatorHub()
        storage = created
        return created
    }
    let release = ["lease", "pool"].contains(command) && sub == "release"
    let restoring = command == "saved" && sub == "restore"
    let canForce = release || GestureWebHub.lifecycle.contains(command) ||
        (command == "pool" && sub == "down") || (command == "saved" && ["save", "restore"].contains(sub ?? ""))
    let force = try canForce && fields.require("force", as: Bool.self)
    let positional: String?
    switch (command, sub) {
    case ("protect", _), ("unprotect", _), ("pool", "release"), ("serve", "link"):
        positional = try fields.value("device")
    case ("saved", "restore"): positional = try fields.value("to_udid")
    default: positional = nil
    }
    if positional != nil, udidOption != nil { throw CLIError(description: "Give only one simulator target.") }
    udidOption = udidOption ?? positional
    var named = udidOption != nil
    if restoring, let target = udidOption, explicitToken == nil, environment("GESTUREHUB_LEASE") != nil {
        if recordingInventory {
            named = ["SIM-A", "FIXTURE"].contains(target.uppercased())
        } else {
            named = try loadHub().devices().contains {
                $0.udid.caseInsensitiveCompare(target) == .orderedSame || $0.name.caseInsensitiveCompare(target) == .orderedSame
            }
        }
    }
    let use = CommandLease.use(call.words, named: named, force: force)
    if let id = udidOption, !restoring {
        let change = !["queue", "budget", "displays", "caps", "list", "devices"].contains(command)
            && !(command == "lease" && sub == "status")
        if command == "budget", let uuid = UUID(uuidString: id) {
            udidOption = uuid.uuidString
        } else {
            udidOption = try commandUDID(id, changing: change, hub: loadHub)
        }
    }
    let leaseToken = try CommandLease.select(use, explicit: explicitToken, inherited: environment("GESTUREHUB_LEASE"),
                                            target: restoring ? nil : udidOption, store: .shared, release: release)
    if command == "pool", sub == "take" { udidOption = nil }
    if route.handler == .mcp {
        let legacy: Bool = try fields.require("legacy_tools")
        let areas: String? = try fields.value("areas")
        try MCPServer.run(owner: owner, legacyTools: legacy, noApp: noApp, areas: legacy ? nil : areas, resume: resume)
        return 0
    }
    if route.handler == .helper { throw CLIError(description: "Private command.") }
    SimulatorFreezeManager.installEngineHooks()
    if command != "serve" { Interrupt.install() }
    if !noApp, !["sessions", "queue", "list", "devices", "telemetry", "frozen", "serve", "saved"].contains(command) {
        EngineEnvironment.shared.companionAppAutoLauncher?()
    }
    if route.handler == .service, try runTurboServiceCommand(call, hub: loadHub, udidOption: udidOption, leaseToken: leaseToken, owner: owner,
                                  json: json, force: force, wait: wait ?? 30) { return 0 }
    if route.handler == .coordination, try runCoordinationCommand(call, hub: loadHub, udidOption: udidOption, owner: owner, json: json,
                                  wait: wait, token: leaseToken, force: force) { return 0 }
    let target = udidOption ?? (leaseToken == nil ? environment("GESTUREHUB_UDID") : nil)
    if route.handler == .list {
        try LeaseStore.shared.checkReadable()
        let hub = try loadHub()
        let store = LeaseStore.shared
        let leases = Dictionary(uniqueKeysWithValues: store.leases().map { ($0.udid, $0) })
        let protected = Set(store.protections().map(\.udid))
        if json {
            printJSON(hub.devices().map { d -> [String: Any] in
                var item: [String: Any] = ["udid": d.udid, "name": d.name, "runtime": d.runtimeName, "state": d.stateName,
                                           "booted": d.isBooted, "family": DeviceFamily(device: d).label,
                                           "deviceType": d.deviceTypeName, "protected": protected.contains(d.udid)]
                if let lease = leases[d.udid] { item["lease"] = GestureMCPServer.leaseJSON(lease, includeToken: lease.token == leaseToken) }
                return item
            })
            return 0
        }
        for d in hub.devices() {
            var status = ""
            if protected.contains(d.udid) { status += "  [보호]" }
            if let lease = leases[d.udid] { status += "  [사용 중: \(lease.owner)]" }
            print("\(d.isBooted ? "●" : "○") \(d.name)\t\(d.runtimeName)\t\(d.udid)\t\(d.stateName)\(status)")
        }
        return 0
    }

    guard route.handler == .query else {
        throw CLIError(description: "알 수 없는 명령입니다. gesturectl --help로 확인하세요")
    }
    let id = try readableDevice(target, token: leaseToken, hub: loadHub())
    try LeaseStore.shared.wakeForRead(.command, udid: id, token: leaseToken, paused: SimulatorFreezeManager.shared.isFrozen,
                                      wake: { try !SimulatorFreezeManager.shared.thaw(udid: $0).frozen })
    let controller = try loadHub().controller(udid: id)
    defer { controller.closeInput() }
    // 접는 기기는 지금 켜진 화면을 미러링·입력 대상으로 삼는다.
    if controller.isFoldable { controller.followLitDisplay() }
    if command == "caps" {
        printJSON(try controller.probeCapabilities())
        return 0
    }
    for d in controller.displays {
        print("\(d.isCurrent ? "▸" : " ") screen \(d.screenID)  \(d.name)  \(Int(d.pixelSize.width))×\(Int(d.pixelSize.height))  \(d.uniqueID)")
    }
    if try fields.require("brightness") {
        for b in controller.displayBrightness() { print(String(format: "  screen %u 밝기 %.3f", b.screenID, b.brightness)) }
    }
    if try fields.require("debug") {
        print("  마스크 \(controller.session.framebufferMaskURL?.lastPathComponent ?? "없음") · 기본 회전 \(controller.session.currentNativeRotation)° · 터치 대상 0x\(String(controller.session.touchTarget(), radix: 16))")
        for line in controller.session.debugDisplays() { print(line) }
    }
    return 0
}

/// A simulator for a command that only reads.
func readableDevice(_ udid: String?, token: String?, hub: SimulatorHub) throws -> String {
    if let udid { return try resolveSimulator(udid, in: hub.devices(), changing: false).udid }
    let store = LeaseStore.shared
    if let token {
        guard let lease = store.lease(token: token) else { throw LeaseError.unknownToken(token) }
        return lease.udid
    }
    let booted = hub.bootedDevices()
    let free = booted.first { !store.isProtected($0.udid) && store.lease(for: $0.udid) == nil }
    guard let device = free ?? booted.first else { throw CLIError(description: "부팅된 시뮬레이터가 없습니다") }
    return device.udid
}

/// A token is a secret, so an error about one does not repeat it.
func text(of error: Error) -> String {
    switch error {
    case LeaseError.unknownToken: "임대를 찾지 못했습니다(이미 풀렸거나 만료됨). --lease 또는 GESTUREHUB_LEASE를 확인하세요"
    case let LeaseError.wrongDevice(_, leased, requested):
        "이 임대는 \(leased) 기기용인데 \(requested) 기기에 쓰려고 했습니다"
    default: error.localizedDescription
    }
}

if args.starts(with: ["--as", "browserctl"]) {
    await BrowserClient.run(Array(args.dropFirst(2)))
}
if URL(fileURLWithPath: CommandLine.arguments[0]).lastPathComponent == "browserctl" {
    await BrowserClient.run(args)
}

do {
    exit(try run())
} catch {
    FileHandle.standardError.write(Data("오류: \(text(of: error))\n".utf8))
    exit(Interrupt.cancel.isCancelled ? 130 : 1)
}
