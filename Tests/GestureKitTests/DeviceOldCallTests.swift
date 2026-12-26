import Foundation
import GestureCore
@testable import GestureAutomationServer
import HubCatalog
import PhysicalDeviceKit
import SimulatorCoordination
@testable import SimulatorEngine
import Testing
@testable import WebInspectorKit

/// The calls in 3c-old-calls run on the real dispatcher. Replace only the edges that leave this process.
private final class DeviceRecorder: WebInspectorBackend, @unchecked Sendable {
    static let phone = "11111111-2222-3333-4444-555555555555"
    let session: OldCallSession
    let store = connectionStore()
    let allowance = PhysicalDeviceAllowanceStore()
    let client = ClientConnection(pid: getpid(), identity: .init(agentName: "agent", provider: "local", sessionID: "one"))

    init() {
        session = OldCallSession(udid: "SIM-A", family: "iPhone", screens: 1, folder: store.directory)
    }

    func open(_ id: String) -> DeviceController {
        let controller = DeviceController(session: session, developerDir: "", sink: session)
        controller.gate.beforeStart = { [session] task in
            let words = task.arguments ?? []
            session.record(words.dropLast().joined(separator: " "))
            task.executableURL = URL(fileURLWithPath: "/usr/bin/true")
            task.arguments = []
            guard words.dropLast().last == "--json-output", let file = words.last else { return }
            let data = Data(#"{"result":{"capabilities":[],"displays":[]}}"#.utf8)
            do { try data.write(to: URL(fileURLWithPath: file)) } catch { Issue.record(error) }
        }
        return controller
    }

    func devicectl(_ words: [String], _ timeout: Int) throws -> [String: Any] {
        if words == ["list", "devices"] {
            session.record("list devices \(timeout)")
            let phone: [String: Any] = [
                "identifier": Self.phone, "deviceProperties": ["name": "Phone"],
                "connectionProperties": ["tunnelState": "connected", "pairingState": "paired", "transportType": "wired"],
                "hardwareProperties": ["deviceType": "iPhone", "reality": "physical"]
            ]
            return ["devices": [phone]]
        }
        try #require(words.dropLast().last == "--destination")
        session.record(words.dropLast().joined(separator: " ") + " \(timeout)")
        try Self.png.write(to: URL(fileURLWithPath: try #require(words.last)))
        return [:]
    }

    static let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=")!

    func perform(_ action: WebInspectorAction, on query: WebInspectorQuery,
                 authorize: WebInspectorAuthorizer?) throws -> WebInspectorResult {
        let usb = query.device == Self.phone
        let page = WebInspectorTarget(connectionID: usb ? Self.phone : "SIM-A", connectionKind: usb ? .device : .simulator,
                                      deviceName: "Phone", osVersion: "27", appID: "PID:42", appName: "Example",
                                      bundleID: "org.example", appActive: true, pageID: 1, title: "Home",
                                      url: "https://example.org", type: "WebPage", inspectorAttached: false)
        session.record([query.device, query.app, query.page].map { $0 ?? "-" }.joined(separator: " "))
        if case .listTargets = action { return .listing(.init(devices: [], targets: [page])) }
        try authorize?(WebInspectorClient.resolve([page], query: query))
        session.record("authorized \(authorize != nil) \(action)")
        switch action {
        case .readNetwork, .readCookies, .readConsole: return .lines(["first", "second"])
        case .captureScreenshot: return .screenshot(.init(imageData: Self.png, mimeType: "image/png", width: 1, height: 1))
        default: return .text("sent \(action.name)")
        }
    }

    func run(_ row: inout [String: Any]) throws {
        let tool = try #require(row["tool"] as? String)
        let old = row["list"] as? String == "legacy"
        var args = try #require(row["arguments"] as? [String: Any])
        let action = args["action"] as? String ?? tool
        let budget = SimulatorBudgetInspector(directory: store.directory, environment: SimulatorBudgetEnvironment(
            memoryBytes: { 16 << 30 }, freeDiskBytes: { 200 << 30 }, processes: { [] },
            claimFiles: { [] }, isProcessAlive: { _ in true }, ownPID: 999_999))
        let server = GestureMCPServer(hub: nil, owner: "agent", list: old ? .legacy : .simulator, store: store,
                                      budget: budget, budgetDevices: { [] }, webInspector: self, physicalAllowance: allowance,
                                      physicalDevicectl: devicectl, connection: client, heartbeat: false, controllerFactory: open)
        server.recordsPresence = false
        defer {
            server.closeConnection()
            try? FileManager.default.removeItem(at: store.directory)
        }
        let handoffs = HandoffStore(directory: store.directory, leases: store)
        let guest = AgentIdentity(agentName: "guest", provider: "local", sessionID: "two")
        var token: String?
        if args["token"] != nil || ["lease_status", "handoff_decline", "notices"].contains(action) {
            let acquire: [String: Any] = ["udid": "SIM-A", "boot": false, "wait_seconds": 0]
            if old { _ = connectionCall(server, acquire, tool: "acquire_device") }
            else { _ = connectionAcquire(server, "SIM-A") }
            token = try #require(store.lease(for: "SIM-A")?.token)
            if args["token"] != nil { args["token"] = token }
        }
        if action == "handoff_request" {
            token = try store.acquire(.init(udid: "SIM-A", owner: "guest", identity: guest)).token
        } else if ["handoff_decline", "handoff_release", "notices"].contains(action) {
            let request = try handoffs.requestHandoff(udid: "SIM-A", from: guest, reason: "test")
            if args["request_id"] != nil { args["request_id"] = request.id }
        }
        if args["device"] as? String == Self.phone && action != "allow" {
            _ = try allowance.allow(deviceID: Self.phone, in: [PhysicalDeviceInfo(
                identifier: try #require(UUID(uuidString: Self.phone)), name: "Phone", platform: .iPhone,
                transport: "wired", connectionState: "connected", pairingState: "paired", tunnelState: "connected")])
        }
        let root = EngineEnvironment.shared.stateDirectory
        let copy = root.appendingPathComponent("saved_states/Example")
        let deleting = action == "saved_delete" || args["op"] as? String == "delete"
        if deleting { try FileManager.default.createDirectory(at: copy, withIntermediateDirectories: true) }
        let reply = connectionCall(server, args, tool: tool)
        try #require(reply["isError"] as? Bool == false, "\(tool) \(action): \(reply)")
        let lease = store.lease(for: "SIM-A")
        var effects = session.effects
        if let lease {
            effects.append("lease \(lease.udid) \(lease.owner) \(lease.purpose ?? "-") \(Int((lease.expiresAt.timeIntervalSince(lease.renewedAt)).rounded()))")
        } else if token != nil { effects.append("released") }
        let requests = handoffs.requests()
        for request in requests { effects.append(OldCallRun.json(GestureMCPServer.jsonObject(request))) }
        if let allowed = allowance.allowedDevice { effects.append("allowed \(allowed.identifier)") }
        if deleting { effects.append("copy exists \(FileManager.default.fileExists(atPath: copy.path))") }
        if action.contains("update") {
            effects.append("checked \(DeviceCatalogStore.shared.status.lastChecked != nil)")
        }
        func normalize(_ string: String) -> String {
            var text = string.replacingOccurrences(of: root.path, with: "$ROOT")
            if text.contains("remote_url=file:") && !text.hasPrefix("{") {
                text = text.replacingOccurrences(of: #"remote_url=file:.*$"#, with: "remote_url=LOCAL", options: .regularExpression)
            }
            if let secret = lease?.token ?? token { text = text.replacingOccurrences(of: secret, with: "$TOKEN") }
            for item in requests { text = text.replacingOccurrences(of: item.id, with: "$REQUEST") }
            return text
                .replacingOccurrences(of: #"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ"#, with: "DATE", options: .regularExpression)
                .replacingOccurrences(of: #"(?i)[a-f0-9]{8}-[a-f0-9-]{27}"#, with: "UUID", options: .regularExpression)
                .replacingOccurrences(of: #"("(pid|expiresIn)":)\d+"#, with: "$1-1", options: .regularExpression)
                .replacingOccurrences(of: #"(pid|expiresIn)=\d+"#, with: "$1=N", options: .regularExpression)
        }
        row["effects"] = effects.map(normalize)
        var result = reply
        if let parts = reply["content"] as? [[String: Any]] {
            result["content"] = parts.map { part in
                var part = part
                if let text = part["text"] as? String { part["text"] = normalize(text) }
                return part
            }
        }
        row["result"] = normalize(OldCallRun.json(result))
    }
}

/// Run the process-wide state cases only in the disposable state tree prepared by the recording script.
enum DeviceFixture {
    static var ready: Bool {
        let env = ProcessInfo.processInfo.environment
        guard let root = env["GESTUREHUB_3C_FIXTURE"] else { return false }
        return root == env["GESTUREHUB_STATE_DIR"] && URL(fileURLWithPath: root).lastPathComponent.hasPrefix("fixture-3c-")
            && env["GESTUREHUB_CATALOG_URL"] == root + "/builtin.json"
    }
}

@Test(.watchdog, .enabled(if: ProcessInfo.processInfo.environment["GESTUREHUB_3C_FIXTURE"] != nil, "Run scripts/checks/3c-calls.sh with disposable state"))
func deviceOldCalls() throws {
    try #require(DeviceFixture.ready)
    let env = ProcessInfo.processInfo.environment
    let root = EngineEnvironment.shared.stateDirectory
    try #require(env["GESTUREHUB_3C_FIXTURE"] == root.path)
    let url = root.appendingPathComponent("builtin.json")
    try #require(DeviceCatalogStore.remoteURL == url)
    try DeviceCatalog.builtin.encoded().write(to: url)
    let file = OldCall.file.deletingLastPathComponent().appendingPathComponent("3c-old-calls.jsonl")
    var lines = [String]()
    for line in try String(contentsOf: file, encoding: .utf8).split(separator: "\n") {
        let saved = try #require(try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        var row = saved
        try DeviceRecorder().run(&row)
        if saved["tool"] as? String == "acquire_device" {
            var alternative = saved
            var args = try #require(saved["arguments"] as? [String: Any])
            args["note"] = args.removeValue(forKey: "purpose")
            alternative["arguments"] = args
            try DeviceRecorder().run(&alternative)
            #expect(alternative["effects"] as? [String] == row["effects"] as? [String])
            #expect(alternative["result"] as? String == row["result"] as? String)
        }
        lines.append(OldCallRun.json(row))
        if env["GESTUREHUB_RECORD_3C"] == nil {
            #expect(OldCallRun.json(row) == OldCallRun.json(saved))
        }
    }
    if env["GESTUREHUB_RECORD_3C"] == "1" {
        try (lines.joined(separator: "\n") + "\n").write(to: root.appendingPathComponent("calls.jsonl"), atomically: true, encoding: .utf8)
    }
}
