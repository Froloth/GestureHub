import Foundation
import GestureCore
import SimulatorCoordination
import SimulatorEngine
import Testing
@testable import GestureAutomationServer
@testable import HubCatalog

/// The requests of the page and of `gesturectl-remote`: their own names, the values that the entries take, and an error for
/// everything else before a device is opened.
@Suite(.watchdog) struct WebRequestTests {
    private static func read(_ name: String, _ json: String) throws -> Arguments {
        let input = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]
        return try WebRequest.read(name, #require(input).merging(["udid": "A", "op": name]) { $1 })
    }

    @Test("device-R11 error") func deviceScopeAndLifecycle() throws {
        let store = connectionStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let hub = GestureWebHub(store: store)
        let scope = GestureWebHub.AuthScope.scoped(udid: "A", allowControl: true)
        for command in ["fidelity", "telemetry", "frozen", "pairs", "saved_list", "saved_save", "saved_restore", "saved_delete",
                        "pool_status", "pool_up", "pool_down", "pool_take", "pool_release"] {
            #expect(GestureWebHub.scopeError(command: command, scope: scope) != nil)
            #expect(GestureWebHub.scopeError(command: command, scope: .full) == nil)
        }
        #expect(hub.checkDeviceAllowed("B", scope: scope, needsControl: true) != nil)
        #expect(hub.checkDeviceAllowed("A", scope: .scoped(udid: "A", allowControl: false), needsControl: true) != nil)
        let lease = try store.acquire(.init(udid: "A", owner: "someone"))
        let registry = store.directory.appendingPathComponent("registry.json")
        let before = try Data(contentsOf: registry)
        for action in ["boot", "shutdown", "restart", "freeze", "thaw"] {
            for caller in [SimulatorCaller.web, .remote] {
                #expect(throws: GestureHubError.self) {
                    try hub.lifecycle(action, udid: "A", caller: caller, force: false, cancel: CancellationFlag())
                }
            }
        }
        #expect(try Data(contentsOf: registry) == before)
        #expect(throws: GestureHubError.self) { try GestureWebHub.force(["force": 1], remote: false, scope: .full) }
        #expect(throws: GestureHubError.self) { try GestureWebHub.force(["force": true], remote: true, scope: .full) }
        #expect(throws: GestureHubError.self) { try GestureWebHub.force(["force": true], remote: false, scope: scope) }
        let force = try GestureWebHub.force(["force": true], remote: false, scope: .full)
        try store.withAccess(.web, devices: ["A"], force: force) { _ in
            #expect(store.lease(token: lease.token) == nil)
        }
        #expect(store.leases().isEmpty)
    }

    @Test func theDefaultsOfThePage() throws {
        let tap = try Self.read("tap", "{}")
        #expect(try tap.point() == .center && tap.require("fingers", as: Int.self) == 1)
        let drag = try GestureAction.drag.spec(Self.read("drag", #"{"x1":0.1,"y1":0.2,"x2":0.3,"y2":0.4}"#))
        #expect(drag?.center == NPoint(0.1, 0.2) && drag?.end == NPoint(0.3, 0.4) && drag?.duration == 0.28)
        #expect(try Self.read("biometric", "{}").require("event", as: String.self) == "match")
        #expect(try Self.read("ax", "{}").require("full", as: Bool.self))
        #expect(try Self.read("hinge", #"{"angle":90}"#).require("angle_degrees", as: Double.self) == 90)
    }

    /// The client sends every option, and those that the person did not give are null or empty.
    @Test func emptyOptionsAreAbsent() throws {
        let environment = try Self.read("env", #"{"appearance":"","language":"ko-KR","locale":null,"timezone":"","resetKeychain":null}"#)
        #expect(try environment.value("appearance", as: String.self) == nil)
        #expect(try environment.require("language", as: String.self) == "ko-KR")
        #expect(try !environment.require("reset_keychain", as: Bool.self))
        #expect(try Self.read("fidelity", #"{"mode":""}"#).value("graphics", as: String.self) == nil)
        #expect(try Self.read("benchmark", #"{"samples":null}"#).require("samples", as: Int.self) == SimulatorLimits.benchmarkCommandDefault)
    }

    /// An error names the key as the caller wrote it.
    @Test(arguments: [
        ("tap", #"{"x":200}"#, "x"), ("tap", #"{"finger":2}"#, "finger"), ("drag", #"{"x1":2}"#, "x1"), ("pinch", #"{"scale":0}"#, "scale"),
        ("button", #"{"button":"power"}"#, "button"), ("rotate", #"{"direction":"up"}"#, "direction"), ("hinge", #"{"angle":200}"#, "angle"),
        ("type", "{}", "text"), ("biometric", #"{"action":"no-match"}"#, "action"), ("ps", #"{"sort":"memory"}"#, "sort"),
        ("profile", #"{"seconds":100}"#, "seconds"), ("net_capture", "{}", "bundleID"), ("net_mock_add", #"{"status":200}"#, "url"),
        ("env", #"{"resetKeychains":true}"#, "resetKeychains"), ("fidelity", #"{"mode":"best"}"#, "mode"), ("ocr_tap", "{}", "text")
    ])
    func wrongValues(_ name: String, _ json: String, _ key: String) throws {
        let error = try #require(throws: InputError.self) { try Self.read(name, json) }
        #expect(error.key == key, "\(error.localizedDescription)")
    }

    /// The names of the page and of the remote client, and no more. An agent finds none of them.
    @Test func deviceNamesAndTargets() throws {
        for cmd in ["pool_status", "pool_up", "pool_down", "pool_take", "frozen", "telemetry", "pairs", "saved_list"] {
            _ = try WebRequest.read(cmd, ["cmd": cmd])
            #expect(throws: InputError.self) { try WebRequest.read(cmd, ["cmd": cmd, "udid": "A"]) }
        }
        for extra: [String: Any] in [[:], ["udid": ""], ["udid": NSNull()]] {
            let input = try WebRequest.read("pool_release", extra.merging(["cmd": "pool_release", "token": "T"]) { $1 })
            #expect(try input.value("udid", as: String.self) == nil)
            #expect(try input.require("token", as: String.self) == "T")
        }
        for pair in [("PHONE", "iPhone"), ("Apple Watch", "watch"), ("aPpLeTV", "tv"), ("비전", "vision")] {
            let input = try WebRequest.read("pool_take", ["family": pair.0])
            #expect(try input.require("family", as: String.self) == pair.1)
        }
        for platform in ["watchOS", "tvOS", "visionOS"] {
            #expect(throws: InputError.self) { try WebRequest.read("pool_up", ["family": platform]) }
        }
        _ = try WebRequest.read("tap", ["lease": "T"])
        #expect(throws: GestureHubError.self) { try WebRequest.read("tap", ["lease": 1]) }
        _ = try WebRequest.read("pool_release", ["token": "T"])
        _ = try WebRequest.read("pool_release", ["udid": "A", "force": true])
        for request: [String: Any] in [[:], ["udid": "A"], ["token": "T", "udid": "A", "force": true]] {
            #expect(throws: InputError.self) { try WebRequest.read("pool_release", request) }
        }
        for cmd in ["saved_save", "saved_restore", "saved_delete"] {
            let args = try WebRequest.read(cmd, ["cmd": cmd, "name": "copy"])
            #expect(try args.require("snapshot", as: String.self) == "copy")
        }
        for cmd in GestureWebHub.lifecycle {
            _ = try WebRequest.read(cmd, ["op": cmd, "udid": "A", "force": true])
            #expect(throws: InputError.self) { try WebRequest.read(cmd, ["op": cmd, "replace": true]) }
        }
    }

    @Test func theNamesOfTheHub() {
        let names = WebRequest.actions.union(WebRequest.commands)
        #expect(names.symmetricDifference([
            "tap", "drag", "pinch", "button", "rotate", "hinge", "type", "biometric", "ax", "ax_audit", "ocr", "ocr_tap", "ps",
            "profile", "benchmark", "net_capture", "net_log", "net_mock_add", "net_mock_list", "net_mock_clear", "env", "fidelity",
            "boot", "shutdown", "restart", "freeze", "thaw", "telemetry", "frozen", "pairs", "saved_list", "saved_save", "saved_restore",
            "saved_delete", "pool_status", "pool_up", "pool_down", "pool_take", "pool_release"
        ]).isEmpty)
        #expect(WebRequest.worksWhenOff.isSubset(of: names))
        for list in [ToolList.new, .simulator, .legacy] {
            #expect(!GestureMCPServer.catalog.help(tool: "ocr_tap", on: list).contains("web hub"))
        }
        #expect(!GestureMCPServer.catalog.reference.contains("ocr_tap"))
    }

    /// The page gets 400 with the reason, and no device is opened.
    @Test(arguments: [
        ("api/action", #"{"udid":"SIM-A","op":"tap","x":"left"}"#, "x"),
        ("api/action", #"{"udid":"SIM-A","op":"wipe"}"#, "wipe")
    ])
    func aWrongRequestOpensNoDevice(_ path: String, _ body: String, _ part: String) async throws {
        let store = connectionStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let hub = GestureWebHub(store: store)
        hub.controllerFactory = { udid in
            Issue.record("A device was opened")
            return connectionController(udid)
        }
        let status = try hub.start(port: 0, token: "fixture")
        defer { hub.stopAndWait() }
        var request = URLRequest(url: try #require(URL(string: "http://127.0.0.1:\(status.port)/\(path)")))
        request.httpMethod = "POST"
        request.setValue("fixture", forHTTPHeaderField: "X-GestureHub-Token")
        request.httpBody = Data(body.utf8)
        let (data, response) = try await URLSession.shared.data(for: request)
        #expect((response as? HTTPURLResponse)?.statusCode == 400)
        let answer = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        #expect((answer?["error"] as? String)?.contains(part) == true, "\(String(decoding: data, as: UTF8.self))")
    }
}
