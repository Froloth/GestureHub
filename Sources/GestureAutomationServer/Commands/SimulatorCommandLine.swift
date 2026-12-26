import Darwin
import Foundation
import GestureCore
import HubCatalog
import SimBridge
import SimulatorCoordination
import SimulatorEngine
import SimulatorTurbo

/// A command of `gesturectl` for the tools gesture, input, inspect and app. Its words are checked before anything else
/// happens: then come the choice of the device, the lease, and the work.
package final class SimulatorCommandLine {
    package struct Options {
        /// A UDID or a name. Like the token and the owner, it is what the environment says until the words say more.
        package var udid: String?
        package var token: String?
        package var inheritedToken: String?
        package var owner: String
        /// The longest wait for a device that another agent uses.
        package var wait = SimulatorLimits.leaseWait
        package var json = false
        package var usesAppleEncoder = false
        package var showsLastMessage = false
        /// GestureHub.app keeps the devices ready for the next command.
        package var startsApp = true

        package init(owner: String) { self.owner = owner }

        fileprivate mutating func read(_ words: Arguments) throws {
            if let given: String = try words.value("lease") {
                token = given
                // The device of a lease comes before the one of the environment.
                udid = nil
            }
            udid = try words.value("udid") ?? udid
            owner = try words.value("owner") ?? owner
            if try words.isSent("wait") { wait = try words.require("wait") }
            if try words.require("json") { json = true }
            if try words.require("apple_encoder") { usesAppleEncoder = true }
            if try words.require("dump") { showsLastMessage = true }
            if try words.require("no_app") { startsApp = false }
        }
    }

    package struct Device: SimulatorIdentity {
        package let udid: String
        package let name: String
        package let isBooted: Bool
        package let runtimeName: String

        package init(udid: String, name: String, isBooted: Bool, runtimeName: String) {
            self.udid = udid
            self.name = name
            self.isBooted = isBooted
            self.runtimeName = runtimeName
        }

        package init(_ info: GHSimDeviceInfo) {
            self.init(udid: info.udid, name: info.name, isBooted: info.isBooted, runtimeName: info.runtimeName)
        }
    }

    /// The simulators of this Mac, the leases, and the place where the text goes.
    package struct Host {
        let devices: () throws -> [Device]
        let open: (String) throws -> DeviceController
        let store: LeaseStore
        let write: (String) -> Void
        var paused: (String) -> Bool = { SimulatorFreezeManager.shared.isFrozen(udid: $0) }
        var wake: (String) throws -> Bool = { try !SimulatorFreezeManager.shared.thaw(udid: $0).frozen }
        var clearCache: (String?) -> Int = { MachOAppCache.clear(udid: $0) }
        var lab: (String, CancellationFlag) throws -> GestureLabLog = {
            try GestureLabLog(udid: $0, simctl: BoundedSimctl(cancel: $1))
        }

        package init(devices: @escaping () throws -> [Device], open: @escaping (String) throws -> DeviceController,
                     store: LeaseStore = .shared, write: @escaping (String) -> Void = { print($0) }) {
            self.devices = devices
            self.open = open
            self.store = store
            self.write = write
        }
    }

    /// How a command uses a simulator.
    private enum Use {
        /// Works on files only.
        case none
        /// Changes nothing on the device, so it needs no lease.
        case reads
        case operates
    }

    private let word: String
    let entry: Entry
    let arguments: Arguments
    let common: Arguments
    private(set) var options: Options
    let host: Host
    let cancel: CancellationFlag

    /// Refuses unknown options, wrong values and words that are left over. `options` is what the environment says.
    package init(_ words: [String], options: Options, host: Host, cancel: CancellationFlag = CancellationFlag()) throws {
        let call = try GestureMCPServer.catalog.command(words)
        (entry, arguments, common) = (call.entry, call.arguments, call.common)
        word = call.words.first ?? call.entry.name
        var all = options
        try all.read(call.common)
        self.options = all
        self.host = host
        self.cancel = cancel
    }

    /// `--as`, `--help` and `-h`, and the words without them.
    package static func programWords(_ words: [String]) throws -> ProgramWords {
        try GestureMCPServer.catalog.programWords(words)
    }

    package static func route(_ words: [String]) throws -> String {
        try GestureMCPServer.catalog.route(words)
    }

    /// The help of all commands, or of those that start with this word.
    package static func help(for word: String? = nil) -> String { GestureMCPServer.catalog.commandHelp(startingWith: word) }

    package var startsApp: Bool { options.startsApp }

    /// Whether it touches a simulator at all.
    package func needsDevice() throws -> Bool { try use() != .none }

    /// Whether it waits for a device that another agent uses.
    package func needsLease() throws -> Bool { try use() == .operates }

    // MARK: Running

    /// The exit status: 0, or 1 when a check of the command did not pass.
    package func run() throws -> Int32 {
        if entry.name == SimulatorCommand.selftest.entry.name { _ = try Self.labCases(arguments) }
        let use = try use()
        let explicitTarget: String? = try common.value("udid")
        let everywhere = try entry.name == AppAction.scenario.entry.name && arguments.require("all_devices", as: Bool.self)
        let source: CommandLease.Use = use == .none || everywhere ? .ignore : (use == .operates ? .operate : .read)
        // Cache clear accepts the UDID of a simulator that no longer exists. It checks the lease and
        // resolves a name itself, so a UUID never needs an inventory lookup.
        let cache = try use == .none && entry.name == AppAction.appCache.entry.name && arguments.value("op", as: String.self) == "clear"
        let named = cache || (use == .none && options.token == nil) ? nil : try explicitTarget.map {
            try resolveSimulator($0, in: host.devices(), changing: use == .operates).udid
        }
        options.token = try CommandLease.select(source, explicit: options.token, inherited: options.inheritedToken,
                                                target: named, store: host.store)
        if let named { options.udid = named }
        else if options.token != nil && options.inheritedToken != nil { options.udid = nil }
        if use == .none { return try runOnFiles() }
        if everywhere { return try runEverywhere() }
        let finishing = try ["ended", "cancelled", "up"].contains(heldAction() ?? "")
        let chosen = try choose(for: use, finishing: finishing)
        let lease = use == .operates ? try takeLease(chosen.udid, finishing: finishing) : nil
        defer { if let lease { _ = try? host.store.release(token: lease.token) } }
        if entry.name == SimulatorCommand.record.entry.name {
            try SimulatorDiagnostics.requireBootedForRecording(udid: chosen.udid, isBooted: chosen.isBooted)
        }
        if use == .operates, !finishing, host.paused(chosen.udid), try !host.wake(chosen.udid) {
            throw GestureHubError("Simulator \(chosen.udid) is still paused.")
        }
        if use == .reads, chosen.isBooted {
            try host.store.wakeForRead(.command, udid: chosen.udid, token: options.token, paused: host.paused, wake: host.wake)
        }
        let device = try opens(chosen) ? host.open(chosen.udid) : nil
        guard let device else { return try run(SimulatorTarget(udid: chosen.udid, device: nil), lease) }
        var input = OneShotInput()
        defer { input.finish(device) }
        device.session.useCustomTouchEncoder = !options.usesAppleEncoder
        // A foldable shows and takes touches on the screen that is lit now.
        if device.isFoldable { device.followLitDisplay() }
        let status = try run(SimulatorTarget(device), lease)
        // A finger that this command put down stays for the next one.
        if let held = try heldAction() { input.succeeded(word, action: held) }
        if options.showsLastMessage { showLastMessage(device) }
        return status
    }

    private func run(_ target: SimulatorTarget, _ lease: DeviceLease?) throws -> Int32 {
        if let action = GestureAction.allCases.first(where: { $0.entry.name == entry.name }) {
            if action == .touch {
                try device(target).withCommandTouch(cancel) { try run(action, target) }
            } else {
                try run(action, target)
            }
        } else if let action = InputAction.allCases.first(where: { $0.entry.name == entry.name }) {
            try run(action, target)
        } else if let action = InspectAction.allCases.first(where: { $0.entry.name == entry.name }) {
            return try run(action, target)
        } else if let action = AppAction.allCases.first(where: { $0.entry.name == entry.name }) {
            return try run(action, target, token: options.token ?? lease?.token)
        } else if let command = SimulatorCommand.allCases.first(where: { $0.entry.name == entry.name }) {
            return try run(command, target, token: options.token ?? lease?.token)
        } else {
            throw GestureHubError("\(entry.name) has no command")
        }
        return 0
    }

    private func heldAction() throws -> String? {
        switch entry.name {
        case GestureAction.touch.entry.name: try arguments.require("phase")
        case InputAction.pointer.entry.name: try arguments.require("mode")
        default: nil
        }
    }

    // MARK: The device

    private func use() throws -> Use {
        switch entry.kind {
        case .command where entry.name == SimulatorCommand.example.entry.name
            || entry.name == SimulatorCommand.exportTest.entry.name
            || entry.name == SimulatorCommand.keyboardCatalog.entry.name: return .none
        case .command: return entry.needs.contains(.lease) ? .operates : .reads
        default: break
        }
        if let action = InspectAction.allCases.first(where: { $0.entry.name == entry.name }) {
            switch action {
            case .axAction: return .operates
            case .screenshot: return try arguments.require("dual") ? .operates : .reads
            case .logs: return try arguments.require("console") ? .operates : .reads
            case .benchmark: return .operates
            case .describe, .wait, .ocr, .audit, .ps, .profile, .compare: return .reads
            }
        }
        switch AppAction.allCases.first(where: { $0.entry.name == entry.name }) {
        case .fidelity: return try arguments.value("graphics", as: String.self) == nil ? .reads : .operates
        case .net: return try ["log", "mock_list"].contains(arguments.require("op", as: String.self)) ? .reads : .operates
        case .appCache:
            let operation: String = try arguments.require("op")
            return operation == "install" ? .operates : operation == "diff" ? .reads : .none
        case .sensorReplay: return try arguments.value("device", as: String.self) == nil ? .operates : .none
        default: return .operates
        }
    }

    /// Whether the work goes through a controller. Some settings can also be written while the simulator is off.
    private func opens(_ chosen: Device) throws -> Bool {
        if entry.name == InspectAction.ps.entry.name || entry.name == InspectAction.profile.entry.name { return false }
        switch AppAction.allCases.first(where: { $0.entry.name == entry.name }) {
        case .env, .fidelity: return chosen.isBooted
        case .net: return try chosen.isBooted && arguments.require("op") == "capture"
        case .appCache: return try arguments.require("op") == "install"
        default: break
        }
        return entry.name != InputAction.trackpad.entry.name || chosen.isBooted
    }

    /// `--udid`, the device of the lease, or a booted one that nobody uses. Only a command that reads may look at a
    /// device of another agent when no other is there.
    private func choose(for use: Use, finishing: Bool) throws -> Device {
        let all = try host.devices()
        var wanted = options.udid
        if wanted == nil, let token = options.token {
            guard let lease = host.store.lease(token: token) else { throw LeaseError.unknownToken(token) }
            wanted = lease.udid
        }
        if let wanted {
            let device = try resolveSimulator(wanted, in: all, changing: use == .operates)
            if let token = options.token { try host.store.validate(token: token, udid: device.udid) }
            return device
        }
        let booted = all.filter(\.isBooted)
        if finishing, booted.count == 1, let only = booted.first { return only }
        let open = booted.filter { !host.store.isProtected($0.udid) }
        if let free = open.first(where: { host.store.lease(for: $0.udid) == nil }) { return free }
        if use == .reads, let other = open.first ?? booted.first { return other }
        throw GestureHubError(booted.isEmpty ? "부팅된 시뮬레이터가 없습니다"
            : "비어 있는 부팅된 시뮬레이터가 없습니다(모두 보호 기기이거나 다른 에이전트가 사용 중). gesturectl list로 확인하세요")
    }

    private func commandTime() throws -> Double {
        if let action = GestureAction.allCases.first(where: { $0.entry.name == entry.name }) {
            if action == .tap, try arguments.target() != nil { return try arguments.value("timeout") ?? 0 }
            if let spec = try action.spec(arguments) { return SimulatorLimits.declaredTime(.gesture(spec)) }
            switch action {
            case .visionTap, .visionDrag, .visionZoom:
                return try arguments.require("seconds", as: Double.self) + SimulatorLimits.visionDwell
            default: return 0
            }
        }
        switch entry.name {
        case InputAction.type.entry.name:
            return try SimulatorLimits.declaredTime(.text(arguments.require("text")), mode: arguments.choice("method"))
        case InputAction.control.entry.name:
            return try SimulatorLimits.declaredTime(.control(InputAction.deviceControl(arguments)))
        case SimulatorCommand.hid.entry.name, InputAction.button.entry.name: return try arguments.require("hold")
        case InspectAction.logs.entry.name:
            let seconds: Double = try arguments.require("seconds")
            return seconds == 0 ? SimulatorLimits.open : seconds
        case InspectAction.screenshot.entry.name: return try arguments.require("settle_seconds", as: Double.self) * 2
        default: return 0
        }
    }

    /// The one gate of all commands that operate a device. With a token of the caller there is nothing to give back.
    private func takeLease(_ udid: String, finishing: Bool) throws -> DeviceLease? {
        let ttl = try SimulatorLimits.leaseDuration(commandTime())
        if let token = options.token {
            try host.store.authorize(.command, udid: udid, intent: finishing ? .finish : .operate, token: token)
            try host.store.validate(token: token, udid: udid, extend: ttl)
            return nil
        }
        return try host.store.acquire(.init(udid: udid, owner: options.owner, purpose: word, kind: .command, ttl: max(3600, ttl),
                                            pid: getpid(), wait: options.wait, ignoreProtection: finishing), cancel: cancel)
    }

    // MARK: Output

    /// The result of something that Ctrl-C stops.
    func done(_ text: String) throws {
        try cancel.check()
        host.write(text)
    }

    func done(_ data: Any, _ text: @autoclosure () -> String) throws {
        try done(options.json ? GestureMCPServer.compactJSON(data) : text())
    }

    /// The device of a command that cannot run without one.
    func device(_ target: SimulatorTarget) throws -> DeviceController {
        guard let device = target.device else { throw GestureHubError("시뮬레이터가 꺼져 있습니다: \(target.udid)") }
        return device
    }

    private func showLastMessage(_ device: DeviceController) {
        let isVision = entry.name.hasPrefix("gesture vision_")
        guard let data = isVision ? device.session.lastVisionMessage : device.session.lastTouchMessage else { return }
        host.write("마지막 \(isVision ? "Vision" : "터치") 메시지 \(data.count)바이트")
        let bytes = [UInt8](data)
        for start in stride(from: 0, to: bytes.count, by: 16) {
            let line = bytes[start..<min(start + 16, bytes.count)].map { String(format: "%02x", $0) }.joined(separator: " ")
            host.write(String(format: "  %04x  %@", start, line))
        }
    }

    // MARK: Several devices

    private func runEverywhere() throws -> Int32 {
        let file = try arguments.file("path")
        let scenario = try arguments.scenario("path")
        return try reporting { reports in
            for chosen in try host.devices() where chosen.isBooted && !host.store.isProtected(chosen.udid) {
                host.write("▸ \(chosen.name)")
                let lease = try host.store.acquire(.init(udid: chosen.udid, owner: options.owner, purpose: "시나리오 \(scenario.name)",
                                                         kind: .command, ttl: 3600, pid: getpid(), wait: options.wait), cancel: cancel)
                defer { _ = try? host.store.release(token: lease.token) }
                if host.paused(chosen.udid), try !host.wake(chosen.udid) {
                    throw GestureHubError("Simulator \(chosen.udid) is still paused.")
                }
                let device = try host.open(chosen.udid)
                defer { device.closeInput() }
                // The screens have different sizes, so each device has its own baselines.
                let context = try scenarioContext(file, folder: XCUITestExporter.identifier(chosen.name))
                _ = try GestureRunner(controller: device).leasedTest(scenario, context: context, store: host.store,
                                                                    token: lease.token, cancel: cancel, onResult: show,
                                                                    onReport: { reports.append($0) })
            }
        }
    }
}
