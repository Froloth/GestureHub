import Foundation
@testable import GestureAutomationServer
import GestureCore
import HubCatalog
@testable import SimulatorCoordination
@testable import SimulatorEngine
import SimBridge
@testable import SimulatorTurbo
import Testing

@Suite(.watchdog) struct DeviceRepairTests {
    @Test func confidentialLeases() throws {
        let store = connectionStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let first = connectionServer(store), second = connectionServer(store)
        defer { first.closeConnection(); second.closeConnection() }
        let token = try #require(connectionAcquire(first, "SIM-A"))
        let command = try store.acquire(.init(udid: "SIM-C", owner: "same"))
        for args in [["action": "lease_status", "udid": "SIM-A"], ["action": "sessions"], ["action": "notices"]] {
            let result = connectionCall(second, args)
            #expect(result["isError"] as? Bool != true)
            let text = GestureMCPServer.compactJSON(result)
            #expect(!text.contains(token) && !text.contains(command.token))
        }
        for foreign in [token, command.token] {
            for action in ["freeze", "thaw", "displays", "caps", "release"] {
                let result = connectionCall(second, ["action": action, "token": foreign])
                #expect(result["isError"] as? Bool == true)
                #expect(!GestureMCPServer.compactJSON(result).contains(foreign))
            }
        }
        #expect(store.leases().count == 2)
        #expect(!LeaseError.unknownToken(token).localizedDescription.contains(token))
        #expect(!LeaseError.wrongDevice(token: token, leased: "A", requested: "B").localizedDescription.contains(token))
    }

    @Test("device-R4 error") func defaultOwnerAndSharedNames() throws {
        func owner(_ pid: Int32, _ option: String? = nil, env: String? = nil) -> String {
            CommandIdentity.owner(option, environment: env, parent: "shell", pid: pid)
        }
        let store = connectionStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let first = try store.acquire(.init(udid: "A", owner: owner(1)))
        #expect(try store.acquire(.init(udid: "A", owner: owner(1))).token == first.token)
        #expect(throws: LeaseError.self) { try store.acquire(.init(udid: "A", owner: owner(2))) }
        let named = try store.acquire(.init(udid: "B", owner: owner(1, "shared")))
        #expect(try store.acquire(.init(udid: "B", owner: owner(2, env: "shared"))).token == named.token)
        #expect(throws: LeaseError.self) { try store.acquire(.init(udid: "B", owner: owner(2, "other", env: "shared"))) }
    }

    @Test func reservationAndRelease() throws {
        let store = connectionStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let own = try store.acquire(.init(udid: "B", owner: "owner"))
        let registry = store.directory.appendingPathComponent("registry.json")
        let before = try Data(contentsOf: registry)
        #expect(throws: GestureHubError.self) {
            try store.withAccess(.command, devices: ["A", "B"]) { _ in Issue.record("Changed a busy device") }
        }
        #expect(throws: GestureHubError.self) { try WarmPoolManager.release(token: nil, udid: "B", store: store) }
        #expect(throws: LeaseError.self) { try WarmPoolManager.release(token: own.token, udid: "A", force: true, store: store) }
        #expect(try Data(contentsOf: registry) == before)
        try store.withAccess(.command, devices: ["A", "B"], token: own.token) { held in
            #expect(held.map(\.udid) == ["B"])
            #expect(store.lease(for: "A")?.kind == .command)
        }
        #expect(store.leases().map(\.token) == [own.token])
        #expect(try WarmPoolManager.release(token: nil, udid: "B", force: true, store: store) == "B")
        #expect(store.leases().isEmpty)
    }

    private final class Model: GHSimDeviceInfo {
        var id = "SIM-A"
        override var udid: String { id }
        override var name: String { "Sample" }
        override var deviceTypeName: String { "Sample" }
        override var productFamily: String { "iPhone" }
        override var runtimeName: String { "iOS 27" }
        override var deviceTypeIdentifier: String { "phone" }
        var runtime = "ios"
        override var runtimeIdentifier: String { runtime }
        var booted = false
        var booting = false
        override var stateName: String { booting ? "Booting" : (booted ? "Booted" : "Shutdown") }
        override var isBooted: Bool { booted }
    }

    @Test("device-H3 error") func humanRestoreNeedsTheClaimedLease() throws {
        let store = connectionStore(), fm = FileManager.default
        defer { try? fm.removeItem(at: store.directory) }
        let human = try store.acquire(.init(udid: "SIM-A", owner: "human", kind: .human))
        let source = store.directory.appendingPathComponent("source")
        let dest = store.directory.appendingPathComponent("data")
        try fm.createDirectory(at: source, withIntermediateDirectories: true)
        try fm.createDirectory(at: dest, withIntermediateDirectories: true)
        try Data("good".utf8).write(to: source.appendingPathComponent("payload"))
        let device = Model()
        _ = try SimulatorSavedStates.save(device, named: "copy", in: store.directory, replace: false, source: source,
                                           store: store, token: human.token, devices: { [device] },
                                           cancel: nil, checkBoot: {}, shutdown: { _ in }, boot: { _ in })
        var stopped: [String] = []
        func restore(_ token: String?, name: String? = "SIM-A", change: Bool = false) throws -> String {
            var reads = 0
            return try SimulatorSavedStates.restoreChecked(name: "copy", destination: name, replace: true, bootAfter: false,
                baseDirectory: store.directory, store: store, caller: .command, token: token,
                devices: {
                    reads += 1
                    let live = Model()
                    live.booted = reads == 2
                    if change && reads > 1 { live.runtime = "changed" }
                    return [live]
                }, create: { _, _ in "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA" }, data: { _ in dest },
                shutdown: { stopped.append($0) }, boot: { _ in Issue.record("Unexpected boot") })
        }
        #expect(throws: GestureHubError.self) { try restore(nil) }
        #expect(throws: GestureHubError.self) { try restore(human.token, change: true) }
        #expect(stopped.isEmpty)
        #expect(try restore(human.token) == "SIM-A")
        #expect(stopped == ["SIM-A"])
        #expect(try Data(contentsOf: dest.appendingPathComponent("payload")) == Data("good".utf8))
        #expect(store.lease(for: "SIM-A")?.token == human.token)
        let failure = try #require(throws: GestureHubError.self) { try restore(nil, name: nil) }
        #expect(failure.localizedDescription.contains("Created simulator AAAAAAAA-"))
    }

    @Test(arguments: ["boot", "protect", "lost", "force"], [false, true])
    func save12LeaseHRecheckBeforeRename(_ change: String, restore: Bool) throws {
        let store = connectionStore(), fm = FileManager.default, device = Model()
        defer { try? fm.removeItem(at: store.directory) }
        let lease = try store.acquire(.init(udid: device.udid, owner: "fixture"))
        let src = store.directory.appendingPathComponent("source"), data = store.directory.appendingPathComponent("data")
        for dir in [src, data] { try fm.createDirectory(at: dir, withIntermediateDirectories: true) }
        try Data("original".utf8).write(to: src.appendingPathComponent("value"))
        try Data("original".utf8).write(to: data.appendingPathComponent("value"))
        func changeState() throws {
            switch change {
            case "boot": device.booted = true
            case "protect": try store.protect(udid: device.udid, note: nil)
            case "lost": _ = try store.release(token: lease.token)
            default: _ = try store.acquire(.init(udid: device.udid, owner: "new", force: true))
            }
        }
        func save(_ replace: Bool) throws {
            _ = try SimulatorSavedStates.save(device, named: "copy", in: store.directory, replace: replace, source: src,
                store: store, token: lease.token, devices: { [device] }, afterCopy: { if replace { try changeState() } },
                cancel: nil, checkBoot: {}, shutdown: { _ in device.booting = false }, boot: { _ in Issue.record("boot") })
        }
        try save(false)
        let saved = store.directory.appendingPathComponent("copy/data/value")
        try Data("new".utf8).write(to: restore ? saved : src.appendingPathComponent("value"))
        device.booting = true
        let failure = try #require(throws: GestureHubError.self) {
            if restore {
                _ = try SimulatorSavedStates.restoreChecked(name: "copy", destination: device.udid, replace: true, bootAfter: false,
                    baseDirectory: store.directory, store: store, caller: .command, token: lease.token, afterCopy: changeState,
                    devices: { [device] }, create: { _, _ in "" }, data: { _ in data },
                    shutdown: { _ in device.booting = false }, boot: { _ in Issue.record("boot") })
            } else { try save(true) }
        }
        #expect(!device.booting)
        #expect(failure.localizedDescription.contains("old data are unchanged"))
        #expect(failure.localizedDescription.contains(change == "boot" ? "Booted" : "is off"))
        #expect(try Data(contentsOf: restore ? data.appendingPathComponent("value") : saved) == Data("original".utf8))
    }

    @Test func save6FailureAfterPublishReportsNewData() throws {
        let store = connectionStore(), device = Model(), fm = FileManager.default
        defer { try? fm.removeItem(at: store.directory) }
        let lease = try store.acquire(.init(udid: device.udid, owner: "agent"))
        let source = store.directory.appendingPathComponent("source")
        try fm.createDirectory(at: source, withIntermediateDirectories: true)
        device.booted = true
        let failure = try #require(throws: PartialChange.self) {
            try SimulatorSavedStates.save(device, named: "copy", in: store.directory, replace: false, source: source,
                store: store, token: lease.token, devices: { [device] }, cancel: nil, checkBoot: {},
                shutdown: { _ in device.booted = false }, boot: { _ in throw CancellationError() })
        }
        #expect(failure.localizedDescription.contains("saved copy copy written") && failure.localizedDescription.contains("is off"))
        #expect(SimulatorSavedStates.list(baseDirectory: store.directory).count == 1)
    }

    @Test(arguments: [false, true]) func cancelSnapshotWaitBeforeAnotherInventoryRead(shutdown: Bool) {
        let cancel = CancellationFlag()
        var reads = 0
        #expect(throws: CancellationError.self) {
            try SnapshotCommit.waitForDevice("SIM-A", shutdown: shutdown, cancel: cancel) {
                reads += 1
                cancel.cancel()
                return []
            }
        }
        #expect(reads == 1)
    }

    @Test func save38WaitForCreationAndRefuseLinkedData() throws {
        let store = connectionStore(), fm = FileManager.default, device = Model()
        defer { try? fm.removeItem(at: store.directory) }
        var reads = 0
        let found = try SnapshotCommit.waitForDevice(device.udid, shutdown: false, cancel: nil) {
            reads += 1
            return reads == 1 ? [] : [device]
        }
        #expect(found.udid == device.udid && reads == 2)
        let link = store.directory.appendingPathComponent("linked")
        try fm.createDirectory(at: store.directory, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: link, withDestinationURL: store.directory)
        device.booted = true
        #expect(throws: GestureHubError.self) {
            try SimulatorSavedStates.save(device, named: "copy", in: store.directory, replace: true, source: link,
                store: store, token: "T", devices: { [device] }, cancel: nil, checkBoot: { Issue.record("budget") },
                shutdown: { _ in Issue.record("shutdown") }, boot: { _ in Issue.record("boot") })
        }
    }

    @Test func ctrl1RebootClosesController() throws {
        let store = connectionStore()
        var opened = 0
        let server = GestureMCPServer(hub: nil, owner: "test", store: store, controllerFactory: {
            let device = connectionController($0)
            opened += 1
            device.gate.beforeStart = { task in
                task.executableURL = URL(fileURLWithPath: "/usr/bin/true")
                task.arguments = []
            }
            return device
        })
        defer { server.closeConnection(); try? FileManager.default.removeItem(at: store.directory) }
        let token = try #require(connectionAcquire(server, "SIM-A"))
        let first = try server.device(token: token)
        let result = connectionCall(server, ["action": "env", "token": token, "reboot": true], tool: "app")
        #expect(result["isError"] as? Bool == false, "\(result)")
        #expect(first.isInputClosed)
        _ = try server.device(token: token)
        #expect(opened == 2)
    }

    @Test("device-S14 error") func invalidHandoffPreservesControllerAndSnapshotDiscardsIt() throws {
        let store = connectionStore()
        var opened = 0
        let server = GestureMCPServer(hub: nil, owner: "test", store: store, controllerFactory: {
            opened += 1
            return connectionController($0)
        })
        defer { server.closeConnection(); try? FileManager.default.removeItem(at: store.directory) }
        let token = try #require(connectionAcquire(server, "SIM-A"))
        let first = try server.device(token: token)
        let result = connectionCall(server, ["action": "handoff_release", "to": "missing", "token": token])
        #expect(result["isError"] as? Bool == true)
        #expect(!first.isInputClosed)
        #expect(store.lease(for: "SIM-A")?.token == token)
        server.discardSnapshotController("SIM-A")
        #expect(first.isInputClosed)
        _ = try server.device(token: token)
        #expect(opened == 2)
    }

    /// Parse each published spelling before exercising the shared engine with a disposable destination.
    private func storage(_ op: String, on list: ToolList, replace: Bool = false) throws -> Arguments {
        let tool = op == "down" ? "pool" : "saved"
        let catalog = GestureMCPServer.catalog
        if list == .command {
            var words = [tool, op]
            if tool == "saved" { words.append("copy") }
            if replace { words += ["SIM-A", "--replace"] }
            return try catalog.command(words).arguments
        }
        var input: [String: Any] = [:]
        if tool == "saved" { input[list == .new ? "snapshot" : "name"] = "copy" }
        if list == .web {
            if replace { input["target"] = "SIM-A"; input["replace"] = true }
            return try WebRequest.read(tool + "_" + op, input)
        }
        if op == "save" { input["token"] = "T" }
        if replace {
            input[list == .new ? "to_udid" : "to"] = "SIM-A"
            input["overwrite"] = true
        }
        input["action"] = tool
        input["op"] = op
        return try ServedList(catalog, on: list).check("device", input).arguments
    }

    private static let storageLists: [ToolList] = [.new, .simulator, .command, .web]

    @Test("device-R5 error, device-R7 error result") func snapshotNamesAndDestinations() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let sibling = base.appendingPathComponent("a_b")
        try FileManager.default.createDirectory(at: sibling, withIntermediateDirectories: true)
        for name in ["", " ", ".", "..", " .. "] {
            #expect(throws: GestureHubError.self) { try SimulatorSavedStates.delete(name: name, baseDirectory: base) }
            #expect(FileManager.default.fileExists(atPath: sibling.path))
        }
        for name in ["a b", "a/b"] {
            #expect(try SimulatorSavedStates.checkedName(name) == "a_b")
            #expect(throws: GestureHubError.self) { try SimulatorSavedStates.checkedName(name, strict: true) }
        }
        try FileManager.default.createSymbolicLink(at: base.appendingPathComponent("link"), withDestinationURL: sibling)
        #expect(throws: GestureHubError.self) { try SimulatorSavedStates.delete(name: "link", baseDirectory: base) }
        var meta = SimulatorSavedState(name: "Sample", sourceUDID: "A", sourceDeviceName: "A", deviceTypeIdentifier: "phone",
                                       runtimeIdentifier: "ios", createdAt: Date())
        func target(_ name: String?, replace: Bool = true, strict: Bool = false) throws -> GHSimDeviceInfo? {
            try SimulatorSavedStates.destinationDevice(name, in: [Model()], meta: meta, replace: replace, strict: strict)
        }
        #expect(try target(nil) == nil)
        #expect(try target("New") == nil)
        #expect(try target("Sample")?.udid == "SIM-A")
        #expect(throws: GestureHubError.self) { try target("Sample", strict: true) }
        #expect(throws: GestureHubError.self) { try target("SIM-A", replace: false) }
        for list in Self.storageLists {
            let fresh = try storage("restore", on: list)
            #expect(try fresh.value("to_udid", as: String.self) == nil)
            let overwrite: Bool = try fresh.require("overwrite")
            #expect(throws: GestureHubError.self) { try target("SIM-A", replace: overwrite) }
            let change = try storage("restore", on: list, replace: true)
            let id: String = try change.require("to_udid")
            #expect(try change.require("overwrite", as: Bool.self))
            meta.runtimeIdentifier = "older"
            #expect(throws: GestureHubError.self) { try target(id, strict: list == .new) }
            meta.runtimeIdentifier = "ios"
        }
        meta.runtimeIdentifier = "older"
        #expect(throws: GestureHubError.self) { try target("SIM-A") }
        meta.runtimeIdentifier = "ios"
        meta.deviceTypeIdentifier = "tablet"
        #expect(throws: GestureHubError.self) { try target("SIM-A") }
    }

    @Test("device-H2 error") func snapshotRefusalAndInterruptedSave() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let dest = base.appendingPathComponent("copy")
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        let source = base.appendingPathComponent("source")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let old = dest.appendingPathComponent("old")
        let bytes = Data("old contents".utf8)
        try bytes.write(to: old)
        let flag = CancellationFlag(), device = Model()
        device.booted = true
        let store = LeaseStore(directory: base)
        let lease = try store.acquire(.init(udid: device.udid, owner: "fixture"))
        var stopped = false
        func save(replace: Bool) throws {
            _ = try SimulatorSavedStates.save(device, named: "copy", in: base, replace: replace, source: source,
                                               store: store, token: lease.token, devices: { [device] },
                                               beforeShutdown: { _ in stopped = true }, cancel: flag, checkBoot: {},
                                               shutdown: { _ in device.booted = false; flag.cancel() },
                                               boot: { _ in Issue.record("boot") })
        }
        for list in Self.storageLists {
            let replace: Bool = try storage("save", on: list).require("overwrite")
            #expect(throws: GestureHubError.self) { try save(replace: replace) }
            #expect(!stopped)
            #expect(try Data(contentsOf: old) == bytes)
        }
        let error = try #require(throws: GestureHubError.self) { try save(replace: true) }
        #expect(stopped && error.localizedDescription.contains("is off"))
        #expect(try Data(contentsOf: old) == bytes)
    }

    @Test func missingPoolMembersAndInterruptedDelete() throws {
        let store = connectionStore(), device = Model()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        device.booted = true
        for id in ["MISSING", device.udid] {
            try store.registerPool(.init(udid: id, name: device.name, createdAt: Date(), createdBy: "holder"))
        }
        var stopped: [String] = []
        func down(_ devices: [GHSimDeviceInfo], delete: Bool, fail: Bool = false) throws -> Int {
            try WarmPoolManager.down(devices: devices, deleteDevices: delete, store: store, caller: .command,
                                     shutdown: { stopped.append($0) }, delete: { _ in
                                         if fail { throw CancellationError() }
                                     }, released: { _ in })
        }
        #expect(throws: GestureHubError.self) { try down([], delete: true) }
        let vanished = try store.acquire(.init(udid: "MISSING", owner: "caller"))
        #expect(try WarmPoolManager.down(devices: [device], store: store, caller: .command, token: vanished.token,
                                         inherited: true, shutdown: { _ in }, delete: { _ in }, released: { _ in }) == 1)
        _ = try store.release(token: vanished.token)
        #expect(try down([device], delete: false) == 1)
        #expect(store.poolDevices().count == 2)
        let failure = try #require(throws: PartialChange.self) { try down([device], delete: true, fail: true) }
        #expect(failure.applied == ["stopped SIM-A"])
        #expect(try down([device], delete: true) == 1)
        #expect(store.poolDevices().isEmpty && store.leases().isEmpty)
        #expect(stopped == ["SIM-A", "SIM-A", "SIM-A"])
    }

    @Test func leaseBFailBeforeChoosingOrCreating() throws {
        let store = connectionStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
        try Data("bad".utf8).write(to: store.directory.appendingPathComponent("registry.json"))
        #expect(throws: LeaseError.self) {
            try DevicePool.acquire(listDevices: { Issue.record("inventory"); return [] }, bootDevice: { _ in Issue.record("boot") },
                                   store: store, query: .init(), template: .init(udid: "", owner: "test"),
                                   options: .init(create: true))
        }
    }

    @Test(arguments: [false, true]) func authorityM1RecheckEachPoolMember(prune: Bool) throws {
        let store = connectionStore(), a = WebFixtureDevice(), b = WebFixtureDevice()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        b.id = "SIM-B"
        for id in [a.udid, b.udid] {
            try store.registerPool(.init(udid: id, name: id, createdAt: Date(), createdBy: "creator"))
        }
        var stopped = [String]()
        func stop(_ id: String) throws {
            stopped.append(id)
            for device in [a, b] { try store.protect(udid: device.udid, note: nil) }
        }
        if prune {
            _ = try DevicePool.prune(devices: [a, b], store: store, shutdown: stop, delete: { _ in Issue.record("delete") })
        } else {
            _ = try WarmPoolManager.down(devices: [a, b], deleteDevices: true, store: store, caller: .command,
                                         shutdown: stop, delete: { _ in Issue.record("delete") }, released: { _ in })
        }
        #expect(stopped.count == 1 && store.poolDevices().count == 2)
    }

    @Test func storageM3PruneReportsAndContinues() throws {
        let store = connectionStore(), a = WebFixtureDevice(), b = WebFixtureDevice()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        b.id = "SIM-B"
        for id in [a.udid, b.udid] {
            try store.registerPool(.init(udid: id, name: id, createdAt: Date(), createdBy: "creator"))
        }
        var attempts = [String]()
        let error = try #require(throws: PartialChange.self) {
            try DevicePool.prune(devices: [a, b], store: store, shutdown: { _ in }, delete: {
                attempts.append($0)
                if attempts.count == 1 { throw GestureHubError("failed") }
            })
        }
        #expect(attempts.count == 2 && store.poolDevices().count == 1)
        #expect(error.applied.contains("deleted \(attempts.last ?? "")"))
    }

    @Test func filteredAcquirePreservesBootFailure() throws {
        let store = connectionStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        var attempts = 0
        let problem = try #require(throws: GestureHubError.self) {
            try DevicePool.acquire(listDevices: { [Model()] }, bootDevice: { _ in
                attempts += 1
                throw GestureHubError("boot failure")
            }, store: store, query: .init(), template: .init(udid: "", owner: "test", wait: 0.1),
               options: .init(enforceBudget: false))
        }
        #expect(problem.localizedDescription.contains("boot failure"))
        #expect(attempts == 1 && store.leases().isEmpty)
    }

    @Test func freezeRecordsPrecedeSignalsAndSurviveAnotherWriter() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let first = SimulatorFreezeManager(directory: base), second = SimulatorFreezeManager(directory: base)
        let file = base.appendingPathComponent("frozen.json")
        func record(_ id: String) -> FrozenSimulatorRecord {
            .init(udid: id, frozenAt: Date(), rootPID: 42, processes: [.init(pid: 42, startSec: 0)])
        }
        func keys() throws -> Set<String> {
            Set(try JSONDecoder().decode([String: FrozenSimulatorRecord].self, from: Data(contentsOf: file)).keys)
        }
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        try Data("broken".utf8).write(to: file)
        let bad = try #require(throws: GestureHubError.self) { try first.stop(record("A")) { _ in false } }
        #expect(bad.localizedDescription.contains(file.path) && bad.localizedDescription.contains("Thaw this simulator once"))
        let resumed = try first.resumeLive(udid: "A", pids: [42], start: 0, signal: { _, _ in true }, stopped: { [] })
        #expect(!resumed.frozen && resumed.affectedProcesses == 1)
        _ = try first.stop(record("A")) { _ in
            #expect((try? keys()) == ["A"])
            return true
        }
        #expect(throws: GestureHubError.self) { try second.stop(record("B")) { _ in false } }
        #expect(try keys() == ["A"])
        second.remember(record("C"))
        first.remember(record("D"))
        #expect(try keys() == ["A", "C", "D"])
    }

    @Test func cancellationDuringShutdownReportsUncertainty() throws {
        let flag = CancellationFlag()
        var tools = DeviceTools(cancel: flag)
        tools.wake = { _ in }
        tools.run = { _, _ in flag.cancel(); throw CancellationError() }
        let failure = try #require(throws: PartialChange.self) { try SimulatorLifecycle.restart(udid: "U", tools: tools) }
        #expect(failure.applied == ["shutdown of U requested. Check the simulator state."])
    }

    @Test("device-H4 error") func poolDownChecksOwnersBeforeShutdownAndDeletion() throws {
        let store = connectionStore(), device = Model()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        device.booted = true
        try store.registerPool(.init(udid: device.udid, name: device.name, createdAt: Date(), createdBy: "holder"))
        let own = try store.acquire(.init(udid: device.udid, owner: "holder"))
        let registry = store.directory.appendingPathComponent("registry.json")
        let before = try Data(contentsOf: registry)
        var calls: [String] = []
        func down(_ caller: SimulatorCaller, delete: Bool = false) throws {
            _ = try WarmPoolManager.down(devices: [device], deleteDevices: delete, store: store, caller: caller,
                                         shutdown: { calls.append("stop " + $0) }, delete: { calls.append("delete " + $0) },
                                         released: { calls.append("release " + $0.udid) })
        }
        for list in Self.storageLists {
            let caller: SimulatorCaller = list == .web ? .web : (list == .command ? .command : .mcp(legacy: false, owns: { _ in false }))
            let delete: Bool = try storage("down", on: list).require("delete")
            #expect(!delete)
            #expect(throws: GestureHubError.self) { try down(caller, delete: delete) }
            #expect(throws: GestureHubError.self) { try down(caller, delete: true) }
        }
        #expect(throws: GestureHubError.self) { try down(.remote, delete: true) }
        #expect(calls.isEmpty)
        #expect(try Data(contentsOf: registry) == before)
        try down(.mcp(legacy: false, owns: { $0.token == own.token }))
        #expect(calls == ["stop SIM-A", "release SIM-A"])
        #expect(store.leases().isEmpty && store.poolDevices().count == 1)
        calls.removeAll()
        try down(.command, delete: true)
        #expect(calls == ["stop SIM-A", "delete SIM-A"])
        #expect(store.poolDevices().isEmpty)
    }

    @Test func thawKeepsLiveProcessesAndRestartReportsOff() throws {
        let candidates = SimulatorFreezeManager.thawCandidates(live: [21, 22], saved: [.init(pid: 21, startSec: 99)])
        #expect(Set(candidates.keys) == [21, 22])
        #expect(candidates[21] == 99)
        let flag = CancellationFlag()
        var tools = DeviceTools(cancel: flag), calls: [String] = []
        tools.wake = { _ in }
        tools.run = { _, args in calls.append(args[1]); flag.cancel(); return "" }
        let error = try #require(throws: PartialChange.self) { try SimulatorLifecycle.restart(udid: "A", tools: tools) }
        #expect(error.localizedDescription.contains("is off"))
        #expect(calls == ["shutdown"])
        tools = DeviceTools()
        tools.wake = { _ in }
        tools.run = { _, args in
            if args[1] != "bootstatus" { throw GestureHubError("failed") }
            return ""
        }
        #expect(throws: GestureHubError.self) { try SimulatorLifecycle.restart(udid: "A", tools: tools) }
    }

    @Test("device-R8 error, device-R9 error") func directBootFailureAndMissingModel() throws {
        let store = connectionStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let request = LeaseStore.Request(udid: "SIM-A", owner: "caller", wait: 60)
        #expect(throws: GestureHubError.self) {
            try DevicePool.acquireDirect(request, store: store, cancel: nil) { _ in throw GestureHubError("boot failed") }
        }
        #expect(store.leases().isEmpty)
        var reads = 0
        let error = try #require(throws: GestureHubError.self) {
            try DevicePool.acquire(listDevices: { reads += 1; return [Model()] }, bootDevice: { _ in Issue.record("Unexpected boot") },
                                   store: store, query: .init(name: "Sampel"), template: request, options: .init(create: true))
        }
        #expect(reads == 1 && error.localizedDescription.contains("Sample"))
        #expect(store.leases().isEmpty && store.poolDevices().isEmpty)
        #expect(throws: LeaseError.self) {
            try DevicePool.acquire(listDevices: { [Model()] }, bootDevice: { _ in Issue.record("Unexpected boot") },
                                   store: store, query: .init(), template: .init(udid: "", owner: "one"),
                                   options: .init(budgetCheck: { _, _ in throw LeaseError.noMatchingDevice("budget") }))
        }
        #expect(store.leases().isEmpty)
        let direct = try DevicePool.acquireDirect(request, store: store, cancel: nil) { _ in }
        #expect(store.lease(for: request.udid)?.token == direct.token)
    }

    @Test("device-F09 result") func cpuNeedsTwoUsableSamples() throws {
        var metric = SimulatorDeviceMetrics(udid: "A")
        func reading(_ old: Bool) -> [String: Any] {
            GestureMCPServer.telemetry(.init(byUDID: ["A": metric]), devices: [("A", "Sim")], on: old ? .simulator : .new)
        }
        #expect((reading(false)["devices"] as? [[String: Any]])?.first?["cpu_percent"] is NSNull)
        #expect(reading(true)["note"] != nil)
        metric.measuredCPU = true
        #expect((reading(false)["devices"] as? [[String: Any]])?.first?["cpu_percent"] as? Double == 0)
    }

    @Test(arguments: [ToolList.new, .simulator])
    func handoffNoticeAppearsOnce(_ list: ToolList) throws {
        let store = connectionStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let holder = GestureMCPServer(hub: nil, owner: "holder", list: list, store: store,
                                      heartbeat: false, controllerFactory: connectionController)
        let guest = connectionServer(store)
        defer { holder.closeConnection(); guest.closeConnection() }
        _ = try #require(connectionAcquire(holder, "SIM-A"))
        let request = connectionCall(guest, ["action": "handoff_request", "udid": "SIM-A"])
        try #require(request["isError"] as? Bool == false)
        for action in ["sessions", "notices", "lease_status"] {
            var input = ["action": action]
            if action == "lease_status" { input["udid"] = "SIM-A" }
            let reply = connectionCall(holder, input)
            let body = try #require(reply["structuredContent"] as? [String: Any])
            let message = GestureMCPServer.compactJSON(reply["content"] ?? [])
            if action == "lease_status" {
                #expect(message.components(separatedBy: "Handoff:").count == (list == .new ? 2 : 1))
            } else {
                #expect(body["notices"] != nil && !message.contains("Handoff:"))
            }
        }
    }

    @Test("device-S13 error") func missingOrStoppedSimulator() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let manager = SimulatorFreezeManager(directory: dir)
        var calls = [Int32]()
        #expect(throws: GestureHubError.self) {
            try manager.resumeLive(udid: "ABSENT", pids: [], start: 0, signal: { pid, _ in
                calls.append(pid)
                return true
            }, stopped: { [] })
        }
        #expect(calls.isEmpty)
    }
}
