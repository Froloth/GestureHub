import Foundation
import GestureCore
import HubCatalog
import SimulatorCoordination
import SimulatorEngine

extension LibraryAction: CatalogAction {
    static func completedChange(_ checked: CheckedCall?) throws -> Bool {
        guard let checked, checked.entry.tool == "library" else { return false }
        switch LibraryAction(rawValue: checked.entry.action) {
        case .create: return true
        case .pair: return try checked.arguments.require("op", as: String.self) != "list"
        case .install: return try !checked.arguments.require("dry_run", as: Bool.self)
        default: return false
        }
    }

    func run(_ args: Arguments, on call: SimulatorCall) throws -> GestureMCPServer.Output {
        let value = try result(args, on: call)
        let text = (value as? String) ?? GestureMCPServer.compactJSON(value)
        if call.list == .legacy { return .text(text) }
        var output: GestureMCPServer.Output
        switch value {
        case let data as [String: Any]: output = .object(data)
        case let rows as [Any]: output = .object([self == .status ? "jobs" : rawValue: rows])
        default: output = .text(text)
        }
        if call.list == .new {
            let effect: String
            switch self {
            case .runtimes, .deviceTypes, .catalog, .status: return output
            case .pair:
                guard try args.require("op", as: String.self) != "list" else { return output }
                effect = "sent"
            case .install: effect = try args.require("dry_run", as: Bool.self) ? "none" : "sent"
            case .cancel: effect = text.hasPrefix("Cancel requested") ? "sent" : "none"
            case .create, .update: effect = "verified"
            }
            if output.data != nil { output.data?["effect"] = effect }
            else { output.appendText("effect: " + effect) }
            if effect == "sent" {
                let unchecked = self == .pair ? "pair state after simctl" : "final installation state"
                output.appendText("not checked: " + unchecked)
                if output.data != nil { output.data?["not_checked"] = unchecked }
            }
        }
        return output
    }

    func result(_ args: Arguments, on call: SimulatorCall,
                models: () throws -> [SimDeviceTypeSummary] = { try DeviceLibrary.deviceTypes() },
                installedRuntimes: () throws -> [SimRuntimeSummary] = DeviceLibrary.runtimes) throws -> Any {
        let server = call.server
        switch self {
        case .pair:
            let pairing = server.makePairing(server.store, server.simulatorCaller)
            switch try pairing.run(args, cancel: call.cancel) {
            case .pairs(let pairs): return ["pairs": GestureMCPServer.plain(pairs)]
            case .created(let id, _, _): return ["pair_udid": id]
            case .unpaired(let id): return ["unpaired": id]
            case .activated(let id): return ["activated": id]
            }
        case .runtimes:
            let beta: Bool = try args.require("include_beta")
            let available: Bool = try args.require("available")
            let installed = try installedRuntimes()
            if available {
                return try DeviceLibrary.downloadableRuntimes(installedBuilds: Set(installed.map(\.build)))
                    .filter { beta || !$0.isBeta }.map(LibraryJSON.downloadable)
            }
            return installed.map(LibraryJSON.runtime)

        case .deviceTypes:
            let family = try args.value("family", as: String.self).map(DeviceLibrary.family)
            var types = try models()
            if let wanted = family {
                types = types.filter { $0.family == wanted }
            }
            if let runtime = try args.value("runtime", as: String.self) {
                guard let rt = DeviceLibrary.resolveRuntime(runtime, in: try installedRuntimes(), allowsSuffix: server.list != .new) else {
                    throw GestureHubError("Runtime not found: \(runtime)")
                }
                let supported = Set(rt.supportedDeviceTypes)
                types = types.filter { supported.contains($0.identifier) }
            }
            return types.map(LibraryJSON.deviceType)

        case .create:
            let model: String = try args.require("device_type")
            let runtime: String = try args.require("runtime")
            let deviceName: String = try args.require("name")
            let boot: Bool = try args.require("boot")
            let types = try models()
            let runtimes = try installedRuntimes()
            guard let type = DeviceLibrary.resolveDeviceType(model, in: types) else {
                let page = server.list == .legacy ? "list_device_types" : "library device_types"
                throw GestureHubError("Device type '\(model)' not found. See \(page).")
            }
            guard let rt = DeviceLibrary.resolveRuntime(runtime, in: runtimes, allowsSuffix: server.list != .new) else {
                let page = server.list == .legacy ? "list_runtimes" : "library runtimes"
                throw GestureHubError("Runtime '\(runtime)' not found. See \(page).")
            }
            let udid = try DeviceLibraryTools.create(boot: boot, on: call, make: {
                try DeviceLibrary.createDevice(name: deviceName, deviceType: type.identifier, runtime: rt.identifier, runtimes: runtimes)
            }, start: { try DevicePool.boot(udid: $0, cancel: call.cancel) })
            return ["udid": udid, "name": deviceName, "device_type": type.name, "runtime": rt.name, "booted": boot] as [String: Any]

        case .install:
            guard let platform = SimPlatform(name: try args.require("platform")) else { throw GestureHubError("platform: iOS, watchOS, tvOS, visionOS") }
            let command = DeviceLibrary.installCommand(platform: platform, build: try args.value("build"))
            let dryRun = try args.require("dry_run", as: Bool.self)
            let job = LibraryJob(command: command, dryRun: dryRun)
            if dryRun { return ["dry_run": true, "command": job.commandLine] as [String: Any] }
            let record = DeviceLibraryTools.JobRecord(job: job, starter: server)
            try call.cancel?.check()
            record.start()
            DeviceLibraryTools.register(record)
            return record.snapshot

        case .status:
            if let id = try args.value("job_id", as: String.self) {
                let record = try DeviceLibraryTools.record(id)
                return record.snapshot
            }
            return DeviceLibraryTools.snapshots()

        case .cancel:
            let id: String = try args.require("job_id")
            let record = try DeviceLibraryTools.record(id)
            return try record.cancel(by: server)

        case .catalog:
            let store = DeviceCatalogStore.shared
            if let query = try args.value("device_type", as: String.self) {
                let types = try models()
                let descriptor = try DeviceLibrary.descriptor(query, in: types)
                return LibraryJSON.profile(store.resolve(descriptor), descriptor: descriptor)
            }
            let status = store.status
            return ["source": status.source.rawValue, "revision": status.revision, "builtin_revision": status.builtinRevision,
                    "profiles": status.profileCount, "remote_url": status.remoteURL.absoluteString] as [String: Any]

        case .update:
            return try DeviceCatalogStore.shared.update().message

        }
    }
}
