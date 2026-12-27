import Foundation
import GestureCore
import SimulatorCoordination
import Testing
import WebInspectorKit
@testable import GestureAutomationServer
@testable import HubCatalog

extension AuditRow {
    static let devices: [AuditRow] = [
        .init("device-H1", "pair watch phone", "library pair", ["watch_udid", "phone_udid", "pair_udid", "no lease"]),
        .init("device-H2", "save snapshot", "device saved", ["snapshot", "overwrite", "shuts down", "boots again"]),
        .init("device-H3", "restore snapshot", "device saved", ["to_udid", "overwrite:true", "lease blocks restore"]),
        .init("device-H4", "pool down", "device pool", ["delete", "lease", "Without explicit deletion"]),
        .init("device-H5", "prewarm pool", "device pool", ["pool_size", "Total matching devices", "boot budget"]),
        .init("device-H7", "xctest start", "physical xctest_start", ["86400", "without restarting xcodebuild", "90", "240",
            "automatic keep-alive ping on USB: 20 s", "automatic keep-alive ping on Watch or network: 120 s"]),
        .init("device-H10", "Return my warm simulator", "gesturectl pool release", ["--force", "--udid"]),
        .init("device-H11", "xctest type", "physical xctest_type", ["xctest_activate", "secure", "identifier", "label"]),
        .init("device-H12", "physical tap", "physical tap", ["seconds", "0.02", "10"]),
        .init("device-H12", "physical button", "physical button", ["seconds", "0.02", "10"]),
        .init("device-H13", "reserve simulator lease", "device acquire", ["purpose", "Visible to other agents"]),
        .init("device-H14", "webinspector network", "webinspector network", ["navigate_url", "reload"]),
        .init("device-H16", "restart my leased simulator", "device restart", ["token", "boot"]),
        .init("device-H16", "device shutdown", "device shutdown", ["token", "apps end"]),
        .init("device-H16", "device boot", "device boot", ["token", "ready"]),
        .init("device-H17", "sensor timeline format", "sensor_timeline", ["version", "events", "offsetMs", "heartRateBPM"]),
        .init("device-H18", "handoff release", "device handoff_release", ["session ID", "agent name or label"]),
        .init("device-H20", "device caps", "device caps", ["token", "gesturectl caps"]),
        .init("device-H21", "handoff request", "device handoff_request", ["reason"], on: .simulator),
        .init("device-H21", "physical swipe", "physical swipe", ["x1", "y1"], on: .simulator),
        .init("device-H21", "physical sensor replay", "physical sensor_replay", ["path"], on: .simulator),
        .init("device-H22", "webinspector eval", "webinspector eval", ["--await"]),
        .init("device-H22", "webinspector cookies", "webinspector cookies", ["--cookie"]),
        .init("device-H23", "installation progress", "library job_status", ["job_id", "this server"]),
        .init("device-H24", "library device types", "library device_types", ["runtime", "identifier", "latest"]),
        .init("device-F08", "Control my real Apple TV box", "physical apple_tv", ["Apple TV simulator"]),
        .init("device-F08", "physical Vision Pro headset", "physical vision_pro", ["Vision Pro simulator"]),
        .init("device-F10", "handoff decline", "device handoff_decline", ["note", "Reason"]),
        .init("device-S19", "physical tap", "physical tap", ["--seconds"]),
        .init("device-S19", "physical button", "physical button", ["--seconds"])
    ]
}

struct DeviceAuditTests {
    private let catalog = GestureMCPServer.catalog

    private func page(_ name: String) -> String {
        let words = name.split(separator: " ").map(String.init)
        return catalog.help(tool: words[0], action: words.count > 1 ? words[1] : nil)
    }

    @Test("device-H19 text") func publishedForms() {
        for name in ["device freeze", "device thaw", "device telemetry", "device saved", "device pool", "library pair"] {
            #expect(page(name).contains("gesturectl"), "\(name)")
        }
        #expect(catalog.commandHelp(startingWith: "caps").contains("No lease required"))
    }

    @Test("device-F01 text") func inspector() {
        #expect(page("webinspector eval").contains("token"))
    }

    @Test("device-F02 text") func duplicateModel() {
        #expect(page("device acquire").contains("library create_device"))
    }

    @Test("device-F03 text") func connectionProblem() {
        #expect(page("physical list").contains("connection_problem"))
    }

    @Test("device-F04 text") func ready() {
        let status = page("physical xctest_status")
        #expect(status.contains("Only status moves"))
        #expect(status.contains("automatically sends keep-alive pings"))
        #expect(status.contains("Polling xctest_status does not postpone them"))
        #expect(status.contains("86400 s"))
        #expect(page("physical xctest_ping").contains("Does not advance startup"))
    }

    @Test("device-F05 text") func preparation() {
        #expect(page("physical xctest_start").contains("Contents/Resources/PhysicalRunner/prepare.py"))
    }

    @Test("device-F06 text") func timeline() {
        #expect(page("sensor_timeline").contains("offsetMs"))
        #expect(page("physical sensor_replay").contains("sensor_timeline"))
    }

    @Test("device-F07 text") func temporaryLease() {
        for word in ["boot", "shutdown", "restart", "freeze", "thaw", "saved"] {
            #expect(catalog.commandHelp(startingWith: word).contains("short lease"), "\(word)")
        }
    }

    @Test("device-F08 text") func unsupportedPlatforms() {
        for name in ["physical apple_tv", "physical vision_pro"] {
            #expect(catalog.entries.contains { $0.name == name && $0.kind == .unsupported })
        }
    }

    @Test("device-R4 text") func leaseIdentity() {
        #expect(catalog.commandHelp(startingWith: "lease").contains("Callers with the same name share a lease"))
    }

    @Test("device-R15 text") func installationOwner() {
        #expect(page("library cancel_job").contains("Only the session that started"))
    }

    @Test("device-R16 text") func budgetExceptions() {
        for word in ["lease", "boot", "restart", "pool", "create", "saved"] {
            #expect(catalog.commandHelp(startingWith: word).contains("budget --would-boot"), "\(word)")
        }
    }

    /// Stop at the reader. Track calls that could have reached a handler, including those in variants.
    private func refused(_ tool: String, _ input: [String: Any], on list: ToolList = .new,
                         at place: SourceLocation = #_sourceLocation) {
        var dispatched = [String]()
        do {
            let call = try ServedList(catalog, on: list).check(tool, input, files: .examples)
            dispatched.append(call.entry.name)
        } catch {
            #expect(!error.localizedDescription.isEmpty, sourceLocation: place)
        }
        #expect(dispatched.isEmpty, "\(tool) \(input)", sourceLocation: place)
    }

    @Test("device-S01 error") func unknownKey() {
        for tool in ["device", "physical", "webinspector", "library"] {
            refused(tool, ["action": tool == "library" ? "runtimes" : "list", "typo": true])
        }
        refused("device", ["action": "handoff_decline", "request_id": "R", "reason": "busy"])
    }

    @Test("device-S02 error") func acquireTypo() {
        for key in ["device", "udi", "nam", "famly", "runtim"] {
            refused("device", ["action": "acquire", key: "U"])
        }
    }

    @Test("device-S05 error") func saveTypo() {
        for list in [ToolList.new, .simulator] {
            let name = list == .new ? "snapshot" : "name"
            refused("device", ["action": "saved", "op": "save", name: "copy", "token": "T", "replace": false], on: list)
        }
    }

    @Test("device-S06 error") func restoreToken() {
        for list in [ToolList.new, .simulator] {
            let name = list == .new ? "snapshot" : "name"
            refused("device", ["action": "saved", "op": "restore", name: "copy", "token": "T"], on: list)
        }
    }

    @Test("device-S07 error") func noPoolTemplate() throws {
        let store = connectionStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        try store.registerPool(.init(udid: "SIM-A", name: "Phone", createdAt: Date(), createdBy: "test"))
        let before = store.poolDevices().map(\.udid)
        #expect(throws: (any Error).self) { try DeviceQuery(family: "watch").matching([WebFixtureDevice()]) }
        #expect(store.poolDevices().map(\.udid) == before)
    }

    @Test("device-S09 error") func bounds() {
        for key in ["ttl_seconds", "wait_seconds"] {
            refused("device", ["action": "acquire", key: 86401])
        }
        refused("device", ["action": "pool", "op": "up", "pool_size": 9])
        refused("physical", ["action": "tap", "x": 1, "y": 2, "seconds": 11])
        refused("physical", ["action": "screenshot", "max_size": 1.5])
    }

    @Test("device-S10 error") func family() {
        refused("device", ["action": "list", "family": "iphon"])
        refused("library", ["action": "device_types", "family": "watchOS"])
    }

    @Test("device-S15 error") func pageFilters() {
        for key in ["app", "page"] { refused("webinspector", ["action": "list", key: "Home"]) }
    }

    @Test("device-S16 error") func targetApp() { refused("physical", ["action": "xctest_start"]) }

    @Test("device-S17 error") func ambiguousSelector() {
        for action in ["xctest_tap", "xctest_wait", "xctest_type"] {
            var input = ["action": action, "label": "A", "identifier": "A"]
            if action == "xctest_type" { input["text"] = "sample" }
            refused("physical", input)
        }
    }

    @Test("device-H14 error") func twoNavigations() {
        for action in ["console", "network"] {
            refused("webinspector", ["action": action, "navigate_url": "https://example.org", "reload": true])
        }
    }

    @Test("device-H21 error") func aliasesOnNewList() {
        refused("device", ["action": "handoff_request", "udid": "A", "reason": "test"])
        refused("physical", ["action": "sensor_replay", "bundle_id": "com.example", "path": "test.json"])
        refused("physical", ["action": "swipe", "x1": 1, "y1": 1, "x2": 2, "y2": 2])
    }

    @Test("device-S18 error") func cookieName() throws {
        let error = try #require(throws: InputError.self) { try catalog.command(["webinspector", "cookies", "--name", "foo"]) }
        #expect(error.message.contains("--cookie"))
    }

    @Test("device-S20 error") func extraOption() {
        for words in [["lease", "acquire", "--famly", "iPad", "--boot"], ["webinspector", "network", "--url", "X"]] {
            #expect(throws: InputError.self) { try catalog.command(words) }
        }
    }

    @Test("device-H9 error") func inspectorDoesNotOpenForeignPage() throws {
        let backend = FakeWebInspector()
        let id = try #require(backend.targets.first).connectionID
        let store = connectionStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let lease = try store.acquire(.init(udid: id, owner: "holder"))
        let inspector = InspectorCommand(store: store, token: nil, simulator: id)
        #expect(throws: (any Error).self) {
            try inspector.perform(.evaluateJS(code: "1", awaitPromise: false), query: .init(page: "Home"), backend: backend)
        }
        #expect(backend.ran.isEmpty && store.lease(for: id)?.token == lease.token)
    }

    @Test("device-H6 error, device-F07 error") func busyDevice() async throws {
        let hub = try WebReviewTests.Hub()
        let store = hub.store
        let held = try store.acquire(.init(udid: "SIM-A", owner: "holder"))
        let file = store.directory.appendingPathComponent("registry.json")
        let before = try Data(contentsOf: file)
        for list in [ToolList.new, .simulator] {
            let server = GestureMCPServer(hub: nil, owner: "guest", list: list, store: store, controllerFactory: connectionController)
            server.openHub = { Issue.record("Opened hub"); throw CancellationError() }
            defer { server.closeConnection() }
            let snapshot = list == .new ? "snapshot" : "name"
            for input in [["action": "freeze"], ["action": "thaw"], ["action": "saved", "op": "save", snapshot: "Copy"]] {
                for target in [["udid": held.udid], ["token": held.token]] {
                    let reply = connectionCall(server, input.merging(target) { $1 })
                    #expect(reply["isError"] as? Bool == true)
                }
            }
        }
        let body = #"{"cmd":"saved_save","name":"Copy","udid":"SIM-A"}"#
        let response = try await hub.call("v1/exec", body)
        #expect(response.0 >= 400 && response.1.contains("in use"))
        for op in ["boot", "shutdown", "restart", "freeze", "thaw", "saved save", "saved restore"] {
            #expect(throws: GestureHubError.self) {
                try store.withAccess(.command, devices: [held.udid], intent: .operate, purpose: op) { _ in
                    Issue.record("Started \(op)")
                }
            }
        }
        #expect(try Data(contentsOf: file) == before)
    }
}
