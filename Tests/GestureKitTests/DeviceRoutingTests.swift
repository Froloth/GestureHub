import Foundation
import GestureCore
import HubCatalog
import SimulatorCoordination
import Testing
@testable import GestureAutomationServer

@Suite(.watchdog) struct DeviceRoutingTests {
    @Test("device-S03 error, device-S04 error same, device-S08 result", arguments: [ToolList.new, .simulator, .legacy]) func callsUseTheInstalledDeviceEntry(_ list: ToolList) throws {
        let store = connectionStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let server = GestureMCPServer(hub: nil, owner: "agent", list: list, store: store,
                                      controllerFactory: connectionController)
        server.fixtureDeviceExists = { $0 == "SIM-A" }
        defer { server.closeConnection() }
        func invoke(_ action: String, _ arguments: [String: Any]) -> [String: Any] {
            if list == .legacy { return connectionCall(server, arguments, tool: action + "_device") }
            return connectionCall(server, arguments.merging(["action": action]) { $1 })
        }
        func acquire(_ id: String, filters: Bool = false) -> [String: Any] {
            var input: [String: Any] = ["udid": id, "boot": false, "wait_seconds": 0, "ttl_seconds": 60]
            if filters { input["name"] = "unrelated" }
            return invoke("acquire", input)
        }
        #expect(acquire("absent")["isError"] as? Bool == true)
        func status(_ id: String) -> [String: Any] {
            if list == .legacy { return connectionCall(server, ["udid": id], tool: "lease_status") }
            return connectionCall(server, ["action": "lease_status", "udid": id])
        }
        #expect(status("absent")["isError"] as? Bool == true)
        #expect(status("sim-a")["isError"] as? Bool == false)
        #expect(store.leases().isEmpty)
        if list == .new {
            #expect(acquire("SIM-A", filters: true)["isError"] as? Bool == true)
            #expect(store.leases().isEmpty)
        }
        let answer = acquire("sim-a", filters: list != .new)
        try #require(answer["isError"] as? Bool == false)
        if list == .new { #expect(GestureMCPServer.compactJSON(answer).contains("Renewed while this session lives")) }
        #expect(store.leases().map(\.udid) == ["SIM-A"])
        let lease = try #require(store.lease(for: "SIM-A"))
        #expect(GestureMCPServer.compactJSON(answer).contains(lease.token))
        try store.withAccess(.command, devices: ["SIM-A"], token: lease.token) { _ in }
        #expect(try #require(store.lease(for: "SIM-A")).remaining > LeaseStore.commandReserve - 2)
        try store.protect(udid: "SIM-A", note: "after acquire")
        let registry = store.directory.appendingPathComponent("registry.json")
        let previous = try Data(contentsOf: registry)
        if list != .legacy {
            for action in ["shutdown", "boot", "restart", "freeze", "thaw", "caps", "displays"] {
                let error = invoke(action, ["token": lease.token])
                #expect(error["isError"] as? Bool == true)
                #expect(!GestureMCPServer.compactJSON(error).contains(lease.token))
            }
        } else {
            #expect(connectionCall(server, ["token": lease.token], tool: "list_displays")["isError"] as? Bool == true)
        }
        #expect(try Data(contentsOf: registry) == previous)
        #expect(invoke("release", ["token": lease.token])["isError"] as? Bool == false)
        #expect(store.leases().isEmpty)
    }

    @Test("device-R6 result", arguments: [ToolList.new, .simulator, .legacy])
    func pausedControllerOnEachList(_ list: ToolList) throws {
        let store = connectionStore()
        let server = GestureMCPServer(hub: nil, owner: "holder", list: list, store: store,
                                      controllerFactory: connectionController)
        defer { server.closeConnection(); try? FileManager.default.removeItem(at: store.directory) }
        if list == .legacy {
            _ = connectionCall(server, ["udid": "SIM-A", "boot": false], tool: "acquire_device")
        } else {
            _ = connectionAcquire(server, "SIM-A")
        }
        let lease = try #require(store.lease(for: "SIM-A"))
        var wakes: [String] = []
        server.isPaused = { _ in true }
        server.resumeSimulator = { wakes.append($0); return true }
        _ = try server.device(token: lease.token)
        try store.protect(udid: lease.udid, note: nil)
        #expect(throws: GestureHubError.self) { try server.device(token: lease.token) }
        _ = try server.device(token: lease.token, finishing: true)
        #expect(wakes == [lease.udid])
    }

    @Test(arguments: [ToolList.new, .simulator, .legacy]) func everyDeviceParameterIsRead(_ list: ToolList) throws {
        let store = connectionStore()
        let server = GestureMCPServer(hub: nil, owner: "test", list: list, store: store, controllerFactory: connectionController)
        defer { server.closeConnection(); try? FileManager.default.removeItem(at: store.directory) }
        server.openHub = { throw GestureHubError("No simulator in fixture") }
        server.installedRuntimes = { [] }
        var coverage: [String: Coverage] = [:]
        server.observe = { entry, arguments in
            do { try coverage[entry.name, default: Coverage(entry, on: list)].add(arguments) }
            catch { Issue.record(error) }
        }
        if list == .legacy {
            _ = connectionCall(server, ["udid": "SIM-A", "boot": false], tool: "acquire_device")
        } else {
            _ = connectionAcquire(server, "SIM-A")
        }
        let token = try #require(store.lease(for: "SIM-A")?.token)
        let filters: [String: Any] = ["name": "fixture", "runtime": "iOS", "family": "iPhone"]
        func call(_ action: String, _ args: [String: Any]) {
            if list == .legacy {
                let legacy = ["list": "list_devices", "acquire": "acquire_device", "release": "release_device",
                              "displays": "list_displays", "lease_status": "lease_status"]
                if let tool = legacy[action] { _ = connectionCall(server, args, tool: tool) }
            } else {
                _ = connectionCall(server, args.merging(["action": action]) { $1 })
            }
        }
        call("list", filters)
        call("acquire", filters.merging(["boot": false, "create": false, "ttl_seconds": 300, "wait_seconds": 0, "purpose": "testing"]) { $1 })
        call("lease_status", ["udid": "SIM-A"])
        call("handoff_request", ["udid": "B", "note": "test"])
        call("handoff_decline", ["request_id": "missing", "note": "test"])
        call("handoff_release", ["to": "missing", "token": token])
        for action in ["displays", "caps", "freeze", "thaw", "boot", "shutdown", "restart", "release"] {
            call(action, ["token": "foreign"])
        }
        if list == .simulator {
            call("saved_save", ["token": "foreign", "name": "test", "create": false])
            call("saved_restore", ["name": "test", "udid": "SIM-A", "overwrite": true, "boot": true])
            call("saved_delete", ["name": ".."])
            call("pool_up", filters.merging(["count": 2]) { $1 })
            call("pool_down", ["create": false])
        } else if list == .new {
            call("saved", ["op": "save", "token": "foreign", "snapshot": "test", "overwrite": false])
            call("saved", ["op": "restore", "snapshot": "test", "to_udid": "SIM-A", "overwrite": true, "boot": true])
            call("saved", ["op": "delete", "snapshot": ".."])
            call("pool", filters.merging(["op": "up", "pool_size": 2]) { $1 })
            call("pool", ["op": "up", "pool_size": 2])
            call("pool", ["op": "down", "delete": false])
        }
        for entry in SimulatorCatalog.deviceEntries where entry.kind == .action && entry.lists.contains(list) {
            let unread = (coverage[entry.name] ?? Coverage(entry, on: list)).unread
            #expect(unread.isEmpty, "\(entry.name) \(unread)")
        }
        guard list == .new else { return }
        let planted = DeviceAction.list.entry.with { $0.shape.fields.append(Parameter("forgotten", .string, "Unused")) }
        var check = Coverage(planted)
        let parsed = try ServedList(GestureMCPServer.catalog, on: .new).check("device", filters.merging(["action": "list"]) { $1 })
        _ = try? server.run(parsed, cancel: nil)
        try check.add(parsed.arguments)
        #expect(check.unread == ["forgotten"])
    }

    @Test func matchingCommandNameAndPIDDoNotGrantAccess() throws {
        let store = connectionStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let lease = try store.acquire(.init(udid: "SIM-A", owner: "same", pid: getpid()))
        let server = connectionServer(store)
        defer { server.closeConnection() }
        for action in ["release", "displays", "freeze"] {
            let result = connectionCall(server, ["action": action, "token": lease.token])
            #expect(result["isError"] as? Bool == true)
        }
        #expect(store.lease(for: "SIM-A")?.token == lease.token)
    }

    @Test func onlyExplicitReplacement() throws {
        let web = try WebRequest.read("saved_save", ["name": "copy", "udid": "SIM-A"])
        #expect(try !web.require("overwrite", as: Bool.self))
        let commands = GestureMCPServer.catalog
        for name in ["save", "restore"] {
            let call = try commands.command(["saved", name, "copy"])
            #expect(try !call.arguments.require("overwrite", as: Bool.self))
            let explicit = try commands.command(["saved", name, "copy", "--replace"])
            #expect(try explicit.arguments.require("overwrite", as: Bool.self))
        }
        let list = ServedList(commands, on: .simulator)
        let saved = try list.check("device", ["action": "saved_save", "token": "T", "name": "copy"])
        #expect(try !saved.arguments.require("overwrite", as: Bool.self))
        #expect(throws: InputError.self) { try list.check("device", ["action": "pool_down", "create": true]) }
    }
}
