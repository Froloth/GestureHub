import Darwin
import Foundation
import GestureCore
import Testing
@testable import GestureAutomationServer
@testable import HubCatalog
import SimulatorCoordination
import SimulatorEngine
@testable import WebInspectorKit

struct ReviewRepairTests {
    let catalog = GestureMCPServer.catalog

    @Test("device-H15 result") func libraryCreationUsesTheBudgetOnlyOnTheNewList() throws {
        let store = connectionStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let budget = SimulatorBudgetInspector(directory: store.directory, environment: SimulatorBudgetEnvironment(
            memoryBytes: { 8 << 30 }, freeDiskBytes: { 200 << 30 }, processes: { [] },
            claimFiles: { [] }, isProcessAlive: { _ in true }, ownPID: 999_999))
        let other = try store.acquire(.init(udid: "A", owner: "other"))
        for list in [ToolList.legacy, .simulator, .new] {
            var checks = 0
            let server = GestureMCPServer(hub: nil, owner: "test", list: list, store: store, budget: budget, budgetDevices: {
                checks += 1
                return ["A", "B"].map { SimulatorBudgetDevice(udid: $0, name: $0, isBooted: false) }
            }, heartbeat: false)
            defer { server.closeConnection() }
            let flag = CancellationFlag()
            let call = SimulatorCall(server: server, cancel: flag)
            if list == .new {
                #expect(throws: LeaseError.self) {
                    try DeviceLibraryTools.create(boot: true, on: call, make: { Issue.record("over budget"); return "B" },
                                                  start: { _ in Issue.record("over budget") })
                }
                #expect(checks == 1)
                _ = try store.release(token: other.token)
            }
            let id = try DeviceLibraryTools.create(boot: true, on: call, make: { "B" }, start: { id in
                #expect(store.lease(for: id)?.kind == (list == .new ? .command : nil))
            })
            #expect(id == "B")
            #expect(store.lease(for: id) == nil)
            #expect(checks == (list == .new ? 3 : 0))
            flag.cancel()
            #expect(throws: CancellationError.self) {
                try DeviceLibraryTools.create(boot: false, on: call, make: { Issue.record("cancelled"); return "B" }, start: { _ in })
            }
        }
    }

    @Test func pairOwnershipAndReservations() throws {
        let store = connectionStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let unrelated = try store.acquire(.init(udid: "A", owner: "other"))
        let args = try catalog.command(["pair", "create", "watch", "PHONE"]).arguments
        func pairing(_ token: String? = nil) -> Pairing {
            var pair = Pairing(store: store, caller: .command, token: token, owner: "qa", environmentToken: unrelated.token)
            pair.devices = {
                [.init(udid: "W", name: "Watch", isBooted: false), .init(udid: "P", name: "Phone", isBooted: false)]
            }
            pair.create = { watch, phone in
                #expect(watch == "W" && phone == "P")
                #expect(store.lease(for: watch) != nil && store.lease(for: phone) != nil)
                return "PAIR"
            }
            return pair
        }
        _ = try pairing().run(args)
        #expect(store.leases().count == 1)
        #expect(throws: GestureHubError.self) { try pairing(unrelated.token).run(args) }
        let w = try store.acquire(.init(udid: "W", owner: "qa"))
        let p = try store.acquire(.init(udid: "P", owner: "qa"))
        _ = try pairing().run(args)
        _ = try pairing(w.token).run(args)
        _ = try store.release(token: p.token)
        _ = try store.acquire(.init(udid: "P", owner: "other"))
        #expect(throws: GestureHubError.self) { try pairing(w.token).run(args) }
        #expect(throws: GestureHubError.self) { try pairing().run(args) }
    }

    @Test func oldAliasesIgnoreCase() throws {
        let old = ServedList(catalog, on: .legacy), sim = ServedList(catalog, on: .simulator)
        for (word, expected) in [("Vision Pro", "vision"), ("AppleTV", "tv"), ("Phone", "iPhone"), ("Pad", "iPad")] {
            for arguments in [
                try ServedList(catalog).check("device", ["action": "list", "family": word]).arguments,
                try ServedList(catalog).check("library", ["action": "device_types", "family": word]).arguments,
                try old.check("list_device_types", ["family": word]).arguments,
                try sim.check("library", ["action": "device_types", "family": word]).arguments,
                try sim.check("device", ["action": "list", "family": word]).arguments,
                try WebRequest.read("pool_up", ["family": word]),
                try catalog.command(["devicetypes", "--family", word]).arguments,
                try catalog.command(["lease", "acquire", "--family", word]).arguments
            ] { #expect(try arguments.require("family", as: String.self) == expected) }
        }
        for arguments in [
            try ServedList(catalog).check("library", ["action": "install_runtime", "platform": "iPhone"]).arguments,
            try old.check("install_runtime", ["platform": "iPhone"]).arguments,
            try sim.check("library", ["action": "install_runtime", "platform": "iPhone"]).arguments,
            try catalog.command(["runtime", "install", "iPhone", "--dry-run"]).arguments
        ] { #expect(try arguments.require("platform", as: String.self) == SimPlatform.iOS.rawValue) }
    }

    @Test func pairingReturnsTheIDWhenCancellationRacesCreation() throws {
        let store = connectionStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let server = GestureMCPServer(hub: nil, owner: "test", store: store, heartbeat: false)
        defer { server.closeConnection() }
        server.makePairing = { [weak server] store, caller in
            var pair = Pairing(store: store, caller: caller)
            pair.devices = { ["W", "P"].map { .init(udid: $0, name: $0, isBooted: false) } }
            pair.create = { _, _ in
                _ = server?.handleRequest(["method": "notifications/cancelled", "params": ["requestId": 42]])
                return "PAIR"
            }
            return pair
        }
        let answer = connectionCall(server, ["action": "pair", "op": "create", "watch_udid": "W", "phone_udid": "P"],
                                    tool: "library", id: 42)
        let data = try #require(answer["structuredContent"] as? [String: Any])
        #expect(data["pair_udid"] as? String == "PAIR")
        #expect(store.leases().isEmpty)
    }

    @Test func previewsAndJobListsHaveNoEffect() throws {
        let store = connectionStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let server = GestureMCPServer(hub: nil, owner: "test", store: store, heartbeat: false)
        defer { server.closeConnection() }
        let preview = connectionCall(server, ["action": "install_runtime", "platform": SimPlatform.iOS.rawValue, "dry_run": true], tool: "library")
        let finished = DeviceLibraryTools.JobRecord(job: LibraryJob(command: ["preview"], dryRun: true), starter: server)
        finished.start()
        DeviceLibraryTools.register(finished)
        #expect(!server.mayYield)
        let cancel = connectionCall(server, ["action": "cancel_job", "job_id": finished.id], tool: "library")
        let text = try #require((cancel["content"] as? [[String: Any]])?.first?["text"] as? String)
        #expect(text.contains("Already finished") && text.hasSuffix("effect: none"))
        let jobs = connectionCall(server, ["action": "job_status"], tool: "library")
        let plan = try #require(preview["structuredContent"] as? [String: Any])
        #expect(plan["effect"] as? String == "none")
        server.makePairing = { store, caller in
            var pairing = Pairing(store: store, caller: caller)
            pairing.list = { [] }
            return pairing
        }
        let pairs = connectionCall(server, ["action": "pair", "op": "list"], tool: "library")
        for result in [jobs, pairs] {
            let data = try #require(result["structuredContent"] as? [String: Any])
            #expect(data["effect"] == nil)
        }
    }

    @Test func jobHistoryRetainsRunningJobs() {
        let records = (0..<23).map { _ in
            DeviceLibraryTools.JobRecord(job: LibraryJob(command: ["preview"], dryRun: true), starter: nil)
        }
        // Records 21 and 22 started first and are still running.
        for job in records.prefix(21).reversed() { job.start() }
        let retained = DeviceLibraryTools.retained(records)
        #expect(retained.map(\.id) == records.prefix(20).map(\.id) + [records[21].id, records[22].id])
        records[22].start()
        let after = DeviceLibraryTools.retained(retained)
        #expect(after.map(\.id) == records.prefix(19).map(\.id) + [records[21].id, records[22].id])
    }
}

extension ReviewRepairTests {
    /// A local socket is the Web Inspector service. No simulator, USB device or WebKit process is needed.
    @Test(.watchdog, arguments: ["listing", "navigation", "reload", "capture", "promise"])
    func inspectorCancellation(_ phase: String) throws {
        try exerciseInspector(phase)
    }

    @Test(.watchdog) func lockdownTimeoutStopsTLSRetriesButDoesNotLimitPageReads() throws {
        var pair: [Int32] = [-1, -1]
        let created = socketpair(AF_UNIX, SOCK_STREAM, 0, &pair)
        try #require(created == 0)
        let reader = FDStream(fd: pair[0]), writer = FDStream(fd: pair[1])
        defer { reader.close(); writer.close() }
        try reader.setTimeout(seconds: 1)
        let start = DispatchTime.now()
        let timeout = try #require(throws: WebInspectorError.self) {
            while DispatchTime.now() < start + .seconds(3) { try reader.waitForTLS(POLLIN, since: start) }
        }
        #expect(timeout.message.contains("timed out"))
        try reader.setTimeout(seconds: 0)
        try writer.write(Data([42]))
        try reader.waitForTLS(POLLIN, since: start)
        #expect(try reader.readExactly(1) == Data([42]))
    }

    @Test(.watchdog) func scriptFailureSurvivesAnotherSimulatorRefusal() throws {
        try exerciseInspector("script")
    }

    private func exerciseInspector(_ phase: String) throws {
        var pair: [Int32] = [-1, -1]
        let created = socketpair(AF_UNIX, SOCK_STREAM, 0, &pair)
        try #require(created == 0)
        let service = FDStream(fd: pair[0]), page = FDStream(fd: pair[1])
        defer { service.close(); page.close() }
        var timeout = timeval(tv_sec: 8, tv_usec: 0)
        setsockopt(service.fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        func send(_ selector: String, _ args: [String: Any]) throws {
            try service.write(WebInspectorRedactor.encodeWIRMessage(selector: selector, argument: args))
        }
        func read(_ selector: String) throws -> [String: Any] {
            let frame = try WebInspectorRedactor.decodeWIRPayload(service.readFrame())
            try #require(frame.selector == selector)
            return frame.argument
        }
        func command(_ method: String) throws -> Int {
            let args = try read("_rpc_forwardSocketData:")
            let data = try #require(args["WIRSocketDataKey"] as? Data)
            let msg = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            try #require(msg["method"] as? String == method)
            return try #require(msg["id"] as? Int)
        }
        let client = WebInspectorClient(includeUSBDevices: false)
        let store = connectionStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let lease = try store.acquire(.init(udid: "S", owner: "test"))
        client.simulatorServices = {
            var endpoints = [WebInspectorClient.Endpoint(id: "S", name: "iPhone", kind: .simulator, version: "27") { (page, nil, nil) }]
            if phase == "script" {
                endpoints.append(.init(id: "B", name: "iPhone Pro", kind: .simulator, version: "27") {
                    Issue.record("opened refused simulator")
                    throw CancellationError()
                })
            }
            return endpoints
        }
        let flag = CancellationFlag(), finished = DispatchSemaphore(value: 0)
        client.cancelled = { flag.isCancelled }
        let action: WebInspectorAction = switch phase {
        case "listing": .listTargets
        case "navigation": .navigate(url: "https://example.org")
        case "reload": .reload
        case "script": .evaluateJS(code: "missing()", awaitPromise: false)
        case "promise": .evaluateJS(code: "new Promise(() => {})", awaitPromise: true)
        default: .readConsole(.init(seconds: 45))
        }
        Thread.detachNewThread {
            defer { finished.signal() }
            if phase == "script" {
                var inspector = InspectorCommand(store: store, token: lease.token, simulator: nil)
                inspector.paused = { $0 == "B" }
                do {
                    _ = try inspector.perform(action, query: .init(device: "iPhone", page: "Home"), backend: client)
                    Issue.record("expected script error")
                } catch {
                    #expect(error.localizedDescription == "The JavaScript threw: missing is not defined")
                }
                return
            }
            do {
                _ = try client.perform(action)
                Issue.record("cancelled call returned a result")
            } catch is CancellationError {} catch { Issue.record(error) }
        }
        _ = try read("_rpc_reportIdentifier:")
        _ = try read("_rpc_getConnectedApplications:")
        if phase != "listing" {
            try send("_rpc_reportConnectedApplicationList:", ["WIRApplicationDictionaryKey": ["A": ["WIRApplicationIdentifierKey": "A"]]])
            _ = try read("_rpc_forwardGetListing:")
            try send("_rpc_applicationSentListing:", ["WIRApplicationIdentifierKey": "A",
                                                       "WIRListingKey": ["1": ["WIRPageIdentifierKey": 1, "WIRTitleKey": "Home"]]])
            _ = try read("_rpc_forwardSocketSetup:")
            if phase == "script" {
                let id = try command("Runtime.evaluate")
                let result: [String: Any] = ["wasThrown": true, "result": ["description": "missing is not defined"]]
                let data = try JSONSerialization.data(withJSONObject: ["id": id, "result": result])
                try send("_rpc_applicationSentData:", ["WIRApplicationIdentifierKey": "A", "WIRMessageDataKey": data])
            }
            if phase == "promise" || phase == "capture" {
                let id = try command(phase == "promise" ? "Runtime.evaluate" : "Console.enable")
                let result: [String: Any] = phase == "promise" ? ["result": ["className": "Promise", "objectId": "P"]] : [:]
                let data = try JSONSerialization.data(withJSONObject: ["id": id, "result": result])
                try send("_rpc_applicationSentData:", ["WIRApplicationIdentifierKey": "A", "WIRMessageDataKey": data])
                if phase == "promise" { _ = try command("Runtime.awaitPromise") }
                else { Thread.sleep(forTimeInterval: 0.15) }
            }
        }
        if phase != "script" { flag.cancel() }
        try #require(finished.wait(timeout: .now() + 1) == .success)
        if phase != "listing" { _ = try read("_rpc_forwardDidClose:") }
        var byte: UInt8 = 0
        let remaining = Darwin.read(service.fd, &byte, 1)
        #expect(remaining == 0)
    }
}
