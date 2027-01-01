import Darwin
import Foundation
import GestureCore
import Testing
@testable import GestureAutomationServer
@testable import HubCatalog
import PhysicalDeviceKit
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
    /// A page on a real device behind a local socket. It cancels the call at a chosen point and answers or not.
    private final class PageService: @unchecked Sendable {
        let stream: FDStream
        /// What happens when the command `method` arrives.
        let react: (PageService, _ method: String, _ id: Int) throws -> Void
        private(set) var methods = [String]()
        private let ended = DispatchSemaphore(value: 0)

        init(_ stream: FDStream, react: @escaping (PageService, String, Int) throws -> Void) {
            (self.stream, self.react) = (stream, react)
            Thread.detachNewThread { [self] in
                while let frame = try? stream.readFrame(), let message = try? WebInspectorRedactor.decodeWIRPayload(frame) {
                    do { try handle(message.selector, message.argument) } catch { break }
                }
                ended.signal()
            }
        }

        func end() -> Bool { ended.wait(timeout: .now() + 5) == .success }

        private func send(_ selector: String, _ fields: [String: Any]) throws {
            try stream.write(WebInspectorRedactor.encodeWIRMessage(selector: selector,
                argument: fields.merging(["WIRApplicationIdentifierKey": "A"]) { $1 }))
        }

        private func page(_ message: [String: Any]) throws {
            try send("_rpc_applicationSentData:", ["WIRMessageDataKey": JSONSerialization.data(withJSONObject: message)])
        }

        func reply(_ id: Int, _ result: [String: Any] = [:]) throws {
            let inner = GestureMCPServer.compactJSON(["id": id, "result": result])
            try page(["method": "Target.dispatchMessageFromTarget", "params": ["targetId": "T", "message": inner]])
        }

        private func handle(_ selector: String, _ fields: [String: Any]) throws {
            switch selector {
            case "_rpc_getConnectedApplications:":
                try send("_rpc_reportConnectedApplicationList:", ["WIRApplicationDictionaryKey": ["A": ["WIRApplicationIdentifierKey": "A"]]])
            case "_rpc_forwardGetListing:":
                try send("_rpc_applicationSentListing:", ["WIRListingKey": ["1": ["WIRPageIdentifierKey": 1, "WIRTitleKey": "Home"]]])
            case "_rpc_forwardSocketSetup:":
                try react(self, "open", 0)
                try page(["method": "Target.targetCreated", "params": ["targetInfo": ["targetId": "T", "type": "page"]]])
            case "_rpc_forwardSocketData:":
                guard let data = fields["WIRSocketDataKey"] as? Data,
                      let outer = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let text = (outer["params"] as? [String: Any])?["message"] as? String,
                      let inner = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
                      let method = inner["method"] as? String, let id = inner["id"] as? Int else { return }
                methods.append(method)
                try react(self, method, id)
            default: break
            }
        }
    }

    /// A page on a real device that `body` can use through `webinspector`. The device is selected, and nothing is left open.
    private func withPage(_ react: @escaping (PageService, PhysicalFixture, GestureMCPServer, _ method: String, _ id: Int) throws -> Void,
                          _ body: (PageService, PhysicalFixture, GestureMCPServer) throws -> Void) throws {
        var pair: [Int32] = [-1, -1]
        try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0)
        let stream = FDStream(fd: pair[0]), page = FDStream(fd: pair[1])
        defer { stream.close(); page.close() }
        let device = UUID(), fixture = PhysicalFixture(device: device), client = WebInspectorClient(includeUSBDevices: true)
        client.simulatorServices = { [] }
        client.usbServices = { [.init(id: device.uuidString, name: "iPad", kind: .device, version: "27") { (page, nil, nil) }] }
        client.discoveryTimeout = 3
        let server = fixture.connect(inspector: client)
        let service = PageService(stream) { try react($0, fixture, server, $1, $2) }
        #expect(connectionCall(server, ["action": "allow", "device": device.uuidString], tool: "physical")["isError"] as? Bool == false)
        try body(service, fixture, server)
        page.close()
        stream.close()
        #expect(service.end())
    }

    /// The code of the error of a call, `nil` for an answer.
    private func code(_ server: GestureMCPServer, _ action: String, _ fields: [String: Any]) -> String? {
        let reply = connectionCall(server, fields.merging(["action": action]) { $1 }, tool: "webinspector")
        return ((reply["structuredContent"] as? [String: Any])?["error"] as? [String: Any])?["code"] as? String
    }

    private static let changes: [String: [String: Any]] = [
        "eval": ["code": "act()"], "navigate": ["url": "https://example.org"], "console": ["reload": true, "seconds": 1], "reload": [:]
    ]

    /// `cancelled` says that the page was not changed. A finished change keeps its answer, and one without an answer is unconfirmed.
    @Test(.watchdog, arguments: ["eval", "navigate", "reload", "console"], ["before", "answered", "unanswered", "closed", "threw"])
    func aLateCancellationDoesNotHideAPageChange(_ action: String, _ moment: String) throws {
        let change = action == "reload" || action == "console" ? "Page.reload" : "Runtime.evaluate"
        try withPage({ service, _, server, method, id in
            guard method == (moment == "before" ? "open" : change) else {
                if method != "open" { try service.reply(id) }
                return
            }
            _ = server.handleRequest(["method": "notifications/cancelled", "params": ["requestId": 1]])
            switch moment {
            case "answered": try service.reply(id, ["result": ["type": "number", "value": 7]])
            case "threw": try service.reply(id, ["wasThrown": true, "result": ["description": "no such function"]])
            case "closed": service.stream.close()
            default: break
            }
        }, { service, _, server in
            // The call can see the cancellation before the reply. Then it does not know the answer. It always knows that a change went out.
            let expected: Set<String?> = switch moment {
            case "before": ["cancelled"]
            // The reload is over and its log is not, so nobody has the answer that the call asked for.
            case "answered": action == "console" ? ["unconfirmed"] : [nil, "unconfirmed"]
            case "threw": ["failed", "unconfirmed"]
            default: ["unconfirmed"]
            }
            let answer = code(server, action, Self.changes[action] ?? [:])
            #expect(expected.contains(answer), "\(answer ?? "an answer")")
            #expect(service.methods.contains(change) == (moment != "before"))
        })
    }

    /// Without the race of the test above: the answer is there, and then somebody cancels.
    @Test func anAnswerIsKeptWhenTheCancellationComesAfterIt() throws {
        final class Backend: WebInspectorBackend {
            var cancel: () -> Void = {}
            func perform(_: WebInspectorAction, on _: WebInspectorQuery, authorize _: WebInspectorAuthorizer?) throws -> WebInspectorResult {
                cancel()
                return .text("7")
            }
        }
        let fixture = PhysicalFixture(), backend = Backend(), server = fixture.connect(inspector: backend)
        backend.cancel = { [unowned server] in _ = server.handleRequest(["method": "notifications/cancelled", "params": ["requestId": 1]]) }
        for (action, fields) in Self.changes { #expect(code(server, action, fields) == nil, "\(action)") }
        // A read changed nothing, so nobody misses its answer.
        #expect(code(server, "cookies", [:]) == "cancelled")
    }

    /// A revoke that was successful before a change goes out wins, also while the call waits for its turn.
    @Test(.watchdog, arguments: ["eval", "navigate", "reload", "console"], ["queued", "open"])
    func aRevokeStopsAPageChange(_ action: String, _ moment: String) throws {
        try withPage({ service, fixture, _, method, id in
            if method == "open" {
                if moment == "open" { _ = try fixture.host.revoke(fixture.device) }
            } else { try service.reply(id) }
        }, { service, fixture, server in
            if moment == "queued" {
                let end = try fixture.connect().beginDeviceWrite(fixture.device, action: "tap")
                server.queuedDevice = { _ in
                    _ = try? fixture.host.revoke(fixture.device)
                    end()
                }
            }
            #expect(code(server, action, Self.changes[action] ?? [:]) == "not_allowed")
            #expect(!service.methods.contains { ["Page.reload", "Runtime.evaluate"].contains($0) }, "\(service.methods)")
            #expect(moment == "open" || service.methods.isEmpty)
        })
    }

    /// The first change of a call went out before the revoke, so a refusal must not say that nothing happened.
    @Test(.watchdog) func aRevokeAfterTheFirstChangeIsUnconfirmed() throws {
        try withPage({ service, fixture, _, method, id in
            guard method != "open" else { return }
            if method == "Runtime.evaluate" { _ = try fixture.host.revoke(fixture.device) }
            try service.reply(id, ["result": ["type": "object", "className": "Promise", "objectId": "1"]])
        }, { service, _, server in
            #expect(code(server, "eval", ["code": "act()", "await": true]) == "unconfirmed")
            #expect(service.methods == ["Runtime.evaluate"])
        })
    }

    /// The end of the work time is like a revoke for a change that has not begun. One that has begun goes on.
    @Test(.watchdog, arguments: ["queued", "open", "begun"]) func theEndOfTheTimeStopsOnlyWhatHasNotBegun(_ moment: String) throws {
        try withPage({ service, fixture, _, method, id in
            if method == (moment == "begun" ? "Runtime.evaluate" : moment) { fixture.clock.pass(PhysicalWork.usualSeconds) }
            guard method != "open" else { return }
            let result: [String: Any] = method == "Runtime.evaluate"
                ? ["type": "object", "className": "Promise", "objectId": "1"] : ["type": "number", "value": 7]
            try service.reply(id, ["result": result])
        }, { service, fixture, server in
            if moment == "queued" {
                let end = try fixture.connect().beginDeviceWrite(fixture.device, action: "tap")
                server.queuedDevice = { _ in
                    fixture.clock.pass(PhysicalWork.usualSeconds)
                    end()
                }
            }
            #expect(code(server, "eval", ["code": "act()", "await": true]) == (moment == "begun" ? nil : "work_time_ended"))
            #expect(service.methods == (moment == "begun" ? ["Runtime.evaluate", "Runtime.awaitPromise"] : []))
        })
    }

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
        // An issue of the other thread has no test, so this one looks at the error.
        nonisolated(unsafe) var ending: (any Error)?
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
                } catch { ending = error }
                return
            }
            do { _ = try client.perform(action) } catch { ending = error }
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
        switch phase {
        case "script": #expect(ending?.localizedDescription == "The JavaScript threw: missing is not defined")
        // The script ran, so this call is not cancelled.
        case "promise": #expect((ending as? WebInspectorError)?.isUnconfirmed == true, "\(String(describing: ending))")
        default: #expect(ending is CancellationError, "\(String(describing: ending))")
        }
        if phase != "listing" { _ = try read("_rpc_forwardDidClose:") }
        var byte: UInt8 = 0
        let remaining = Darwin.read(service.fd, &byte, 1)
        #expect(remaining == 0)
    }
}
