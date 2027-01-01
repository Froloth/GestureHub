import Foundation
import GestureCore
import Testing
@testable import HubCatalog
@testable import WebInspectorKit
import SimulatorCoordination
@testable import SimulatorTurbo
@testable import PhysicalDeviceKit
@testable import GestureAutomationServer
@testable import SimulatorEngine

struct DeviceHandlerTests {
    /// Supply optional fields as well as examples. Only values present in a call count towards coverage.
    private func inputs(_ example: [String: Any], entry: Entry, on list: ToolList) -> [[String: Any]] {
        var input = example
        let values: [String: Any] = [
            "runtime": "iOS", "boot": false, "build": "23A", "dry_run": true, "job_id": "missing", "device_type": "Test",
            "device": UUID().uuidString, "revoke": true, "app": "Example", "await": true, "values": false, "headers": false, "bodies": true,
            "seconds": 1, "hold": 1, "reload": false, "navigate_url": "https://example.org", "max_size": 320,
            "languages": ["de"], "reuse_only": true, "approved_only": true, "undo_revoke": true, "structured": true,
            "hardware_udid": "00008000-000A"
        ]
        for field in entry.shape.fields where field.isTaken(on: list) {
            if let value = values[field.name] { input[field.label(on: list)] = value }
        }
        // These two exclude each other.
        if input["undo_revoke"] != nil, input["approved_only"] != nil {
            return ["undo_revoke", "approved_only"].map { left in input.filter { $0.key != left } }
        }
        guard input["identifier"] != nil else { return [input] }
        var label = input
        label["identifier"] = nil
        label["label"] = "Item"
        return [input, label]
    }

    @Test(arguments: [ToolList.new, .simulator, .legacy, .command])
    func everyHandlerReadsItsParameters(_ list: ToolList) throws {
        let catalog = GestureMCPServer.catalog
        let store = connectionStore()
        if list == .command {
            try commandHandlers(store)
            return
        }
        let server = GestureMCPServer(hub: nil, owner: "test", list: list, store: store, webInspector: FakeWebInspector(),
                                     physicalDevicectl: { _, _ in throw CancellationError() }, heartbeat: false)
        server.recordsPresence = false
        defer {
            server.closeConnection()
            try? FileManager.default.removeItem(at: store.directory)
        }
        let call = SimulatorCall(server: server, cancel: nil)
        let served = ServedList(catalog, on: list)
        for (entry, name) in catalog.served(on: list) where ["library", "webinspector", "physical"].contains(entry.tool) {
            var coverage = Coverage(entry, on: list)
            if coverage.unread.isEmpty { continue }
            for example in catalog.examples(of: entry, as: name, on: list) {
                for input in inputs(try #require(example.call.input), entry: entry, on: list) {
                    let checked = try served.check(name.tool, input, files: .examples)
                    let args = checked.arguments
                    do {
                        switch entry.tool {
                        case "physical": _ = try PhysicalAction.run(checked, on: call)
                        case "webinspector": _ = try InspectorAction.run(checked, on: call)
                        default:
                            let action = try #require(LibraryAction(rawValue: entry.action))
                            if action == .pair {
                                var pairing = Pairing(store: store, caller: .command)
                                pairing.devices = { ["W", "P"].map { .init(udid: $0, name: $0, isBooted: false) } }
                                pairing.list = { [] }
                                pairing.create = { _, _ in "A" }
                                _ = try pairing.run(args)
                            } else {
                                if action == .install { try #require(input["dry_run"] as? Bool == true) }
                                try #require(action != .update)
                                _ = try action.result(args, on: call, models: { [] }, installedRuntimes: { throw CancellationError() })
                            }
                        }
                    } catch is CancellationError where ["library runtimes", "library device_types", "library create_device",
                                                      "physical allow", "physical list"].contains(entry.name) {
                        // The injected host calls stop here.
                    } catch PhysicalDeviceError.notAllowed where entry.tool == "physical" {
                        // This connection never allows a real device.
                    } catch let error as WebInspectorError where entry.tool == "webinspector" && error.message.hasPrefix("No page matches.") {
                    } catch let error as GestureHubError {
                        let reasons = ["library pair": "Unknown pair ID.", "library job_status": "No such job:",
                                       "library cancel_job": "No such job:", "library catalog": "Unknown device_type",
                                       "webinspector": "Unknown lease."]
                        guard let reason = reasons[entry.name] ?? reasons[entry.tool], error.message.hasPrefix(reason) else { throw error }
                    }
                    try coverage.add(args)
                }
            }
            #expect(coverage.unread.isEmpty, "\(entry.name) \(coverage.unread)")
        }
    }

    /// The executable owns the output path and physical device selection. All other reads run here.
    private func commandHandlers(_ store: LeaseStore) throws {
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let catalog = GestureMCPServer.catalog
        let physical = ["tap", "button", "swipe", "type"]
        for entry in catalog.entries where entry.tool == "webinspector" || entry.name == "library pair"
            || (entry.tool == "physical" && physical.contains(entry.action)) {
            var coverage = Coverage(entry, on: .command)
            for use in entry.commands {
                var words = use.words + use.example
                if entry.tool == "webinspector", use.words.count > 1 {
                    words += ["--device", "USB"]
                    if entry.action != "list" { words += ["--app", "Example"] }
                    switch entry.action {
                    case "eval": words.append("--await")
                    case "network": words += ["--headers", "--bodies"]
                    case "cookies": words.append("--values")
                    default: break
                    }
                }
                if entry.tool == "physical", entry.action != "type", !words.contains("--seconds") { words += ["--seconds", "1"] }
                let command = try catalog.command(words)
                switch entry.tool {
                case "physical": _ = try PhysicalInput(entry.action, command.arguments)
                case "webinspector":
                    let inspector = try InspectorCommand(command, store: store, environment: { _ in nil }, resolve: { id, _ in id })
                    do { _ = try inspector.run(command, backend: FakeWebInspector(targets: [])) }
                    catch let error as WebInspectorError where error.message.hasPrefix("No page matches.") {}
                default:
                    var pair = Pairing(store: store, caller: .command)
                    pair.devices = { ["W", "P"].map { .init(udid: $0, name: $0, isBooted: false) } }
                    pair.list = { [] }
                    pair.create = { _, _ in "A" }
                    do { _ = try pair.run(command.arguments) }
                    catch let error as GestureHubError where error.message.hasPrefix("Unknown pair ID.") {}
                }
                try coverage.add(command.arguments)
            }
            let executable = entry.tool == "physical" ? ["device"] : entry.action == "screenshot" ? ["file"] : []
            #expect(coverage.unread == executable, "\(entry.name) \(coverage.unread)")
        }
    }

    @Test("device-F03 result") func physicalMetadataUsesCachedDisplayOnly() throws {
        let id = UUID()
        let device = PhysicalDeviceInfo(identifier: id, name: "Test", platform: .iPhone, pairingState: "unpaired")
        #expect(GestureMCPServer.physicalListing(device)["connection_problem"] as? String == device.connectionProblem)
        var count = 0
        let manager = PhysicalDeviceManager { _, _ in
            count += 1
            var primary: [String: Any] = ["primary": true, "nativeSize": [100, 200], "pointScale": 2]
            if count == 1 { primary["currentOrientation"] = "rot0" }
            return ["displays": [primary]]
        }
        #expect(manager.knownPortraitSize(id) == nil)
        _ = try manager.displayState(id)
        #expect(manager.knownPortraitSize(id) == CGSize(width: 50, height: 100))
        #expect(count == 1)
        _ = try manager.displayState(id)
        #expect(manager.knownPortraitSize(id) == nil)
        #expect(count == 2)
    }

    @Test func simulatorFilterSkipsUSB() throws {
        let client = WebInspectorClient()
        client.simulatorInventory = { [:] }
        var contacts = 0
        client.simulatorServices = {
            [.init(id: "SIM-A", name: "Sim Phone", kind: .simulator, version: "27") { throw WebInspectorError("fake") }]
        }
        client.usbServices = {
            contacts += 1
            return [.init(id: "USB", name: "Phone", kind: .device, version: "27") { throw WebInspectorError("fake") }]
        }
        for filter in ["sim-a", "SIM Phone", "sim"] {
            #expect(client.listTargets(device: filter).devices.map(\.id) == ["SIM-A"])
        }
        #expect(throws: WebInspectorError.self) { try client.perform(.reload, on: .init(device: "SIM-A")) }
        #expect(contacts == 0)
        #expect(client.listTargets(device: "missing").devices.isEmpty)
        #expect(contacts == 1)
        #expect(client.listTargets(device: "USB").devices.map(\.id) == ["USB"])
        #expect(contacts == 2)
        #expect(client.listTargets().devices.count == 2)
        #expect(contacts == 3)
    }

    @Test("device-R14 result error") func dispatchAndDiscovery() throws {
        let client = WebInspectorClient()
        #expect(client.listingWait(.simulator) == 12)
        #expect(client.listingWait(.device) == 3)
        #expect(client.commandTimeout == 15)
        try WebInspectorClient.checkDispatch(["wasThrown": false])
        let failure = try #require(throws: WebInspectorError.self) {
            try WebInspectorClient.checkDispatch(["wasThrown": true, "result": ["description": "blocked"]])
        }
        #expect(failure.message.contains("blocked"))
    }

    @Test("device-H23 error, device-R15 error, device-S12 result") func runtimeJobLifetime() throws {
        let store = LeaseStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let first = GestureMCPServer(hub: nil, owner: "test", store: store, heartbeat: false)
        let other = GestureMCPServer(hub: nil, owner: "test", store: store, heartbeat: false)
        defer { other.closeConnection() }
        let job = LibraryJob(command: ["/bin/sleep", "15"])
        let record = DeviceLibraryTools.JobRecord(job: job, starter: first)
        record.start()
        defer { job.cancel() }
        #expect(throws: (any Error).self) { try record.cancel(by: other) }
        first.closeConnection()
        #expect(job.isRunning)
        #expect(try record.cancel(by: other).contains("Cancel requested"))
        let end = Date().addingTimeInterval(6)
        while record.snapshot["finished"] as? Bool == false && Date() < end { Thread.sleep(forTimeInterval: 0.02) }
        #expect(record.snapshot["finished"] as? Bool == true)
        #expect(record.snapshot["succeeded"] as? Bool == false)
        #expect(record.snapshot["message"] as? String == String(localized: "취소했습니다"))
        #expect(try record.cancel(by: other).contains("nothing cancelled"))
        #expect(throws: (any Error).self) { try DeviceLibraryTools.record("unknown") }
    }

    @Test func budgetAndRuntime() throws {
        let data = Data(#"{"runtimes":[{"identifier":"runtime.iOS-17","name":"iOS 17","version":"17","platform":"iOS"}]}"#.utf8)
        let runtimes = try DeviceLibrary.parseRuntimes(data)
        #expect(DeviceLibrary.resolveRuntime("iOS-17", in: runtimes) != nil)
        #expect(DeviceLibrary.resolveRuntime("iOS-17", in: runtimes, allowsSuffix: false) == nil)
        #expect(DeviceLibrary.resolveRuntime("iOS", in: runtimes, allowsSuffix: false)?.name == "iOS 17")
        #expect(throws: (any Error).self) { try DeviceLibrary.family("iphon") }
    }

    @Test func runnerPathAndBundle() throws {
        let root = FileManager.default.temporaryDirectory
        let app = root.appendingPathComponent("Test Hub.app")
        let expected = app.appendingPathComponent("Contents/Resources/PhysicalRunner/prepare.py").path
        #expect(PhysicalRunnerRegistration.preparationPath(bundle: app) == expected)
        let cli = app.appendingPathComponent("Contents/MacOS/gesturectl")
        #expect(PhysicalRunnerRegistration.preparationPath(bundle: root, executable: cli) == expected)
        #expect(throws: PhysicalXCTestError.self) { try PhysicalXCTestPolicy.checkTarget("invalid") }
    }

    @Test func pairingChecksEachMemberBeforeChange() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LeaseStore(directory: root)
        let lease = try store.acquire(.init(udid: "P", owner: "other", pid: 1))
        for list in [ToolList.new, .simulator, .command] {
            let args: Arguments
            if list == .command {
                args = try GestureMCPServer.catalog.command(["pair", "create", "W", "P"]).arguments
            } else {
                let names = list == .new ? ["watch_udid": "W", "phone_udid": "P"] : ["udid": "W", "name": "P"]
                args = try ServedList(GestureMCPServer.catalog, on: list)
                    .check("library", names.merging(["action": "pair", "op": "create"]) { $1 }).arguments
            }
            var pairing = Pairing(store: store, caller: list == .command ? .command : .mcp(legacy: false, owns: { _ in false }))
            var made = false
            pairing.devices = { ["W", "P"].map { .init(udid: $0, name: $0, isBooted: false) } }
            pairing.create = { _, _ in made = true; return "A" }
            #expect(throws: (any Error).self) { try pairing.run(args) }
            #expect(!made)
            #expect(store.lease(for: "P")?.token == lease.token)
        }
        _ = try store.release(token: lease.token)
        try store.protect(udid: "W", note: "private")
        let args = try GestureMCPServer.catalog.command(["pair", "create", "W", "P"]).arguments
        var pairing = Pairing(store: store, caller: .command)
        pairing.devices = { ["W", "P"].map { .init(udid: $0, name: $0, isBooted: false) } }
        pairing.create = { _, _ in Issue.record("protected watch"); return "A" }
        #expect(throws: (any Error).self) { try pairing.run(args) }
    }

    @Test func pairingResolvesMembersBeforeMutation() throws {
        let store = connectionStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let catalog = GestureMCPServer.catalog
        var pairing = Pairing(store: store, caller: .command)
        pairing.devices = { ["W", "P"].map { .init(udid: $0, name: $0, isBooted: false) } }
        let pair = SimDevicePairInfo(pairUDID: "A", watchUDID: "W", watchName: "Watch", watchState: "Shutdown",
                                     phoneUDID: "P", phoneName: "Phone", phoneState: "Shutdown", isActive: false)
        pairing.list = { [pair] }
        var changes: [String] = []
        pairing.create = { changes.append($0 + $1); return "A" }
        pairing.activate = { changes.append("activate " + $0) }
        pairing.unpair = { changes.append("unpair " + $0) }
        let alias = try catalog.command(["pair", "create", "Watch", "P"]).arguments
        #expect(throws: (any Error).self) { try pairing.run(alias) }
        for legacy in [false, true] {
            var connection = Pairing(store: store, caller: .mcp(legacy: legacy, owns: { _ in false }))
            connection.devices = pairing.devices
            connection.create = pairing.create
            for words in [["Watch", "P"], ["W", "Phone"]] {
                do {
                    _ = try connection.run(catalog.command(["pair", "create"] + words).arguments)
                    Issue.record("accepted an unknown member")
                } catch {
                    #expect(error.localizedDescription.contains(legacy ? "list_devices" : "device list"))
                    #expect(!error.localizedDescription.contains("gesturectl"))
                }
            }
        }
        try store.protect(udid: "P", note: "private")
        for op in ["activate", "unpair"] {
            let args = try catalog.command(["pair", op, "a"]).arguments
            #expect(throws: (any Error).self) { try pairing.run(args) }
        }
        #expect(changes.isEmpty)
        #expect(store.leases().isEmpty)
        try store.unprotect(udid: "P")
        _ = try pairing.run(catalog.command(["pair", "create", "w", "p"]).arguments)
        _ = try pairing.run(catalog.command(["pair", "activate", "a"]).arguments)
        _ = try pairing.run(catalog.command(["pair", "unpair", "a"]).arguments)
        #expect(changes == ["WP", "activate A", "unpair A"])
    }

    @Test("device-S19 same") func physicalForwardingAndInput() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("Documents")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("timeline.json")
        let text = #"{"version":1,"events":[{"offsetMs":0,"motion":{"steps":4}}]}"#
        try Data(text.utf8).write(to: file)
        let input = ["action": "sensor_replay", "timeline": file.path, "bundle_id": "org.example"]
        let forwarded = try GestureMCPServer.physicalFileArguments(input, on: .new)
        #expect(forwarded["timeline"] is [String: Any])
        let old = try GestureMCPServer.physicalFileArguments(["action": "sensor_replay", "path": file.path,
                                                              "bundle_id": "org.example"], on: .simulator)
        #expect(old["timeline"] as? String == text)
        #expect(old["path"] == nil)
        try FileManager.default.removeItem(at: file)
        let catalog = GestureMCPServer.catalog
        _ = try ServedList(catalog).check("physical", forwarded)
        let legacy = ServedList(catalog, on: .simulator)
        _ = try legacy.check("physical", old)
        #expect(throws: InputError.self) {
            try legacy.check("physical", ["action": "swipe", "x1": 1, "y": 1, "x2": 2, "y2": 2])
        }
        let id = UUID().uuidString
        let tap = try catalog.command(["physical", "tap", id, "4", "5", "--seconds", "2"])
        guard case .tap(4, 5, 2) = try PhysicalInput("tap", tap.arguments) else { Issue.record("tap hold"); return }
        let button = try catalog.command(["physical", "button", id, "home", "--seconds", "2"])
        guard case .button(.home, 2) = try PhysicalInput("button", button.arguments) else { Issue.record("button hold"); return }
    }

    @Test func commonHelp() throws {
        let catalog = DeviceEntryAuditTests.catalog
        let page = try catalog.help(["tool": "physical", "action": "sensor_replay"], on: .new)
        #expect(page.contains("Command: gesturectl sensor-replay"))
        #expect(!page.contains("MCP only"))
        #expect(catalog.commandHelp(startingWith: "mcp").contains("--owner"))
        #expect(catalog.commandHelp(startingWith: "pair").contains("--owner"))
        for word in ["list", "sessions", "saved", "serve", "lease"] {
            let page = catalog.commandHelp(startingWith: word)
            #expect(!page.contains("--apple-encoder") && !page.contains("--dump"))
        }
        for word in ["webinspector", "pair", "devicetypes", "catalog", "create", "runtime", "runtimes"] {
            #expect(!catalog.commandHelp(startingWith: word).contains("--no-app"))
        }
        let physical = catalog.commandHelp(startingWith: "physical")
        for flag in ["--udid", "--lease", "--wait", "--apple-encoder", "--dump"] { #expect(!physical.contains("\n  " + flag)) }
        _ = try catalog.command(["physical", "list", "--udid", "unused"])
        let help = try catalog.help(["tool": "library", "action": "install_runtime"], on: .new)
        #expect(!help.contains("iOS for iOS"))
    }

    @Test("device-R13 error") func lateReadyMarker() throws {
        #expect(SensorReplayStager.Backend.wallClock == 40)
        let store = connectionStore()
        let queue = DispatchQueue(label: "test.device")
        defer {
            queue.sync {}
            try? FileManager.default.removeItem(at: store.directory)
        }
        let gate = PhysicalCallGate(queue: queue, limit: 0.2)
        let finish = DispatchSemaphore(value: 0)
        let ready = DispatchSemaphore(value: 0)
        let timeline = Data(#"{"version":1,"events":[{"offsetMs":0,"motion":{"steps":4}}]}"#.utf8)
        let backend = SensorReplayStager.Backend(appDataContainer: { _, _ in throw CancellationError() }, devicectl: { args in
            let destination = args[14]
            if args[2] == "from" { try timeline.write(to: URL(fileURLWithPath: destination)) }
            if destination.hasSuffix(".ready") {
                _ = finish.wait(timeout: .now() + 5)
                ready.signal()
            }
        })
        let stager = try SensorReplayStager(store: store, backend: backend)
        #expect(throws: CancellationError.self) {
            try stager.stageDevice(identifier: "phone", bundleID: "org.example", timeline: timeline,
                                   requester: .init(owner: "test", pid: getpid())) { if $0 { throw CancellationError() } }
        }
        #expect(ready.wait(timeout: .now()) == .timedOut)
        do {
            _ = try gate.run("sensor_replay") {
                try stager.stageDevice(identifier: "phone", bundleID: "org.example", timeline: timeline,
                                       requester: .init(owner: "test", pid: getpid()))
            }
            Issue.record("did not time out")
        } catch { #expect(error.localizedDescription.contains("still become ready")) }
        for action in ["release", "xctest_stop"] {
            #expect(throws: PhysicalDeviceError.self) { try gate.run(action) { Issue.record("called after timeout") } }
        }
        finish.signal()
        #expect(ready.wait(timeout: .now() + 2) == .success)
        queue.sync {}
        #expect(try gate.run("release") { true })
        #expect(!SensorReplayStagingError.readbackMismatch(path: "remote").localizedDescription.contains("removed"))
    }

    @Test("device-R10 result") func catalogStatusAndFragments() throws {
        let store = DeviceCatalogStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        var status = store.status
        status.updated = nil
        for checked in [nil, Date(timeIntervalSince1970: 0)] {
            status.lastChecked = checked
            let bytes = GestureMCPServer.encode(LibraryJSON.status(status, cache: store.cacheURL))
            let fields = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
            #expect(fields.count == 8)
            #expect(fields["updated"] is NSNull)
            if checked == nil { #expect(fields["lastChecked"] is NSNull) }
            else { #expect(fields["lastChecked"] as? String == "1970-01-01T00:00:00Z") }
        }
        #expect(GestureMCPServer.compactJSON(1) == "1")
        #expect(GestureMCPServer.compactJSON("x") == #""x""#)
        #expect(GestureMCPServer.compactJSON(["bad": Date()]) == "null")
    }

    @Test("device-S11 error") func noGuessedProfile() throws {
        let data = Data(#"{"devicetypes":[{"identifier":"model.iPhone-16","name":"iPhone 16","productFamily":"iPhone"}]}"#.utf8)
        let types = try DeviceLibrary.parseDeviceTypes(data)
        #expect(try DeviceLibrary.descriptor("iPhone 16", in: types).deviceTypeName == "iPhone 16")
        for list in [ToolList.new, .simulator, .legacy] {
            let store = connectionStore()
            let server = GestureMCPServer(hub: nil, owner: "test", list: list, store: store, heartbeat: false)
            defer {
                server.closeConnection()
                try? FileManager.default.removeItem(at: store.directory)
            }
            var input = ["device_type": "iPhon 16"]
            if list != .legacy { input["action"] = "catalog" }
            let served = ServedList(GestureMCPServer.catalog, on: list)
            let args = try served.check(list == .legacy ? "device_catalog" : "library", input).arguments
            let call = SimulatorCall(server: server, cancel: nil)
            do {
                _ = try LibraryAction.catalog.result(args, on: call, models: { types })
                Issue.record("guessed a profile on \(list.name)")
            } catch { #expect(error.localizedDescription.contains("iPhone 16")) }
        }
        do {
            _ = try DeviceLibrary.descriptor("iPhon 16", in: types)
            Issue.record("guessed a profile")
        } catch { #expect(String(describing: error).contains("iPhone 16")) }
    }
}
