import Testing
import Foundation
import CoreGraphics
@testable import GestureKit

// MARK: Helpers

private func tempStore() -> LeaseStore {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gesturehub-mcp-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return LeaseStore(directory: dir)
}

private func server(legacy: Bool = false) -> GestureMCPServer {
    GestureMCPServer(hub: nil, owner: "mcp-test", legacyTools: legacy, store: tempStore(),
                     identity: AgentIdentity(agentName: "test", provider: "local", sessionID: "mcp-test-session"))
}

private func request(_ method: String, id: Any? = 1, params: [String: Any]? = nil) -> [String: Any] {
    var m: [String: Any] = ["jsonrpc": "2.0", "method": method]
    if let id { m["id"] = id }
    if let params { m["params"] = params }
    return m
}

private func call(_ s: GestureMCPServer, _ name: String, _ args: [String: Any]) -> [String: Any] {
    let reply = s.handleRequest(request("tools/call", params: ["name": name, "arguments": args]))
    return reply?["result"] as? [String: Any] ?? [:]
}

private func toolsListBytes(legacy: Bool) -> Int {
    GestureMCPServer.encode(["tools": GestureMCPServer.tools(legacy: legacy)]).count
}

private func firstText(_ result: [String: Any]) -> String {
    ((result["content"] as? [[String: Any]])?.first?["text"] as? String) ?? ""
}

// MARK: Tool sets

@Test func v2HasEightDomainToolsAndLegacyKeepsFortyOne() {
    let v2 = GestureMCPServer.tools(legacy: false).compactMap { $0["name"] as? String }
    #expect(v2 == ["device", "gesture", "input", "inspect", "app", "library", "webinspector", "physical"])
    let legacy = GestureMCPServer.tools(legacy: true).compactMap { $0["name"] as? String }
    #expect(legacy.count == 41)
    #expect(Set(legacy).count == 41)
    #expect(legacy.first == "list_devices")
    #expect(legacy.last == "update_device_catalog")
    for tool in GestureMCPServer.tools(legacy: false) {
        let schema = tool["inputSchema"] as? [String: Any]
        let action = (schema?["properties"] as? [String: Any])?["action"] as? [String: Any]
        #expect((action?["enum"] as? [String])?.isEmpty == false, "\(tool["name"] ?? "?") must enumerate actions")
        #expect((schema?["required"] as? [String])?.contains("action") == true)
    }
}

@Test func v2ToolsListIsAtLeast45PercentSmallerThanLegacy() {
    let legacy = toolsListBytes(legacy: true)
    let v2 = toolsListBytes(legacy: false)
    let reduction = 100 * (1 - Double(v2) / Double(legacy))
    print("tools/list compact bytes: legacy=\(legacy) v2=\(v2) reduction=\(String(format: "%.1f", reduction))%")
    #expect(Double(v2) <= Double(legacy) * 0.55)
}

@Test func v2ToolsKeepEnumsAndCoordinateRule() {
    let tools = Dictionary(uniqueKeysWithValues: GestureMCPServer.tools(legacy: false).map { ($0["name"] as! String, $0) })
    let gesture = tools["gesture"]!
    #expect((gesture["description"] as? String)?.contains("0-1") == true)
    let props = (gesture["inputSchema"] as? [String: Any])?["properties"] as? [String: Any]
    #expect(((props?["direction"] as? [String: Any])?["enum"] as? [String]) == ["up", "down", "left", "right"])
    let input = ((tools["input"]!["inputSchema"] as? [String: Any])?["properties"] as? [String: Any])
    #expect(((input?["orientation"] as? [String: Any])?["enum"] as? [String]) == DeviceOrientation.allCases.map(\.rawValue))
}

// MARK: Protocol

@Test func initializeAndPing() {
    let s = server()
    let initialize = s.handleRequest(request("initialize", params: ["protocolVersion": "2025-06-18"]))
    let result = initialize?["result"] as? [String: Any]
    #expect(result?["protocolVersion"] as? String == "2025-06-18")
    #expect((result?["serverInfo"] as? [String: Any])?["name"] as? String == "gesturehub")
    #expect(((result?["capabilities"] as? [String: Any])?["tools"]) != nil)
    let ping = s.handleRequest(request("ping", id: 7))
    #expect(ping?["id"] as? Int == 7)
    #expect((ping?["result"] as? [String: Any])?.isEmpty == true)
}

@Test func notificationsGetNoReply() {
    let s = server()
    #expect(s.handleRequest(request("notifications/initialized", id: nil)) == nil)
    #expect(s.handleRequest(request("notifications/cancelled", id: nil, params: ["requestId": 3, "reason": "user"])) == nil)
    // Even a stray id on a notification method gets no reply.
    #expect(s.handleRequest(request("notifications/cancelled", id: 9)) == nil)
}

@Test func unknownMethodIsJSONRPCError() {
    let reply = server().handleRequest(request("resources/list"))
    #expect((reply?["error"] as? [String: Any])?["code"] as? Int == -32601)
}

@Test func toolsListMatchesMode() {
    let v2 = server().handleRequest(request("tools/list"))
    #expect(((v2?["result"] as? [String: Any])?["tools"] as? [[String: Any]])?.count == 8)
    let legacy = server(legacy: true).handleRequest(request("tools/list"))
    #expect(((legacy?["result"] as? [String: Any])?["tools"] as? [[String: Any]])?.count == 41)
}

// MARK: Results

/// Summary text next to structuredContent: one short line, never the JSON again.
private func expectSummary(_ text: String, sourceLocation: SourceLocation = #_sourceLocation) {
    #expect(!text.isEmpty, sourceLocation: sourceLocation)
    #expect(!text.contains("\n"), "summary must be one line", sourceLocation: sourceLocation)
    #expect(!text.hasPrefix("{") && !text.hasPrefix("["), "summary must not be raw JSON", sourceLocation: sourceLocation)
    #expect(text.count <= GestureMCPServer.summaryLimit, "summary is \(text.count) chars", sourceLocation: sourceLocation)
}

@Test func deviceBudgetReturnsStructuredContentAndSummaryText() {
    let result = call(server(), "device", ["action": "budget"])
    #expect(result["isError"] as? Bool == false)
    let structured = result["structuredContent"] as? [String: Any]
    let limits = structured?["limits"] as? [String: Any]
    for key in ["ceiling", "max_booted", "memory_gib", "free_disk_gib", "automatic"] { #expect(limits?[key] != nil, "limits.\(key)") }
    #expect(structured?["booted"] is [Any])
    #expect(structured?["previews"] is [Any])
    #expect(structured?["can_boot"] is Bool)
    #expect(structured?["total_booted"] is Int)
    #expect(structured?["unreadable_claims"] is Int)
    #expect(structured?["process_scan_failed"] is Bool)
    let text = firstText(result)
    print("device budget summary: \(text)")
    expectSummary(text)
    #expect(text.contains("can_boot="))
    #expect(text.contains("total_booted="))
}

@Test func libraryCatalogReturnsStructuredContentAndSummaryText() {
    let result = call(server(), "library", ["action": "catalog"])
    #expect(result["isError"] as? Bool == false)
    let structured = result["structuredContent"] as? [String: Any]
    #expect(structured?["revision"] != nil)
    #expect(structured?["builtin_revision"] != nil)
    #expect(structured?["source"] is String)
    #expect(structured?["profiles"] is Int)
    #expect(structured?["remote_url"] is String)
    let text = firstText(result)
    print("library catalog summary: \(text)")
    expectSummary(text)
    #expect(text.hasPrefix("source="))
    #expect(text.contains("revision="))
}

@Test func summarizeCountsArraysAndClipsLongOutput() {
    let short = GestureMCPServer.summarize(["devices": [1, 2, 3], "can_boot": true, "total_booted": 0, "limits": ["a": 1], "gone": NSNull()])
    #expect(short == "can_boot=true, devices=3, total_booted=0")
    var wide: [String: Any] = ["token": "T1"]
    for i in 0..<40 { wide["field_\(i)"] = String(repeating: "x", count: 30) }
    let clipped = GestureMCPServer.summarize(wide)
    expectSummary(clipped)
    #expect(clipped.hasPrefix("token=T1, "))
    #expect(clipped.hasSuffix("…"))
    #expect(GestureMCPServer.summarize([:]) == "ok: see structuredContent")
}

@Test func unknownActionIsToolErrorNamingValidActions() {
    let result = call(server(), "device", ["action": "explode"])
    #expect(result["isError"] as? Bool == true)
    #expect(firstText(result).contains("lease_status"))
}

@Test func simulatorToolsNeedToken() {
    let result = call(server(), "gesture", ["action": "tap", "x": 0.5, "y": 0.5])
    #expect(result["isError"] as? Bool == true)
    #expect(firstText(result).contains("token"))
}

@Test func legacyDeviceCatalogDispatches() {
    let result = call(server(legacy: true), "device_catalog", [:])
    #expect(result["isError"] as? Bool == false)
    #expect(result["structuredContent"] == nil)
    let text = firstText(result)
    #expect(!text.contains("\n"))
    #expect(text.hasPrefix("{"), "legacy keeps compact JSON text")
    let decoded = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
    #expect(decoded?["builtin_revision"] != nil)
    // v2 tool names are not exposed in legacy mode and vice versa.
    #expect(call(server(legacy: true), "library", ["action": "catalog"])["isError"] as? Bool == true)
    #expect(call(server(), "device_catalog", [:])["isError"] as? Bool == true)
}

@Test func compactEncodingKeepsSlashesAndSortsKeys() {
    let text = GestureMCPServer.compactJSON(["b": "a/b", "a": 1])
    #expect(text == #"{"a":1,"b":"a/b"}"#)
}

@Test func offMainRunsBodyOffTheMainThread() throws {
    let onMain = try GestureMCPServer.offMain { Thread.isMainThread }
    #expect(onMain == false)
}

// MARK: Review regression tests

@Test func v2SchemasIncludeArrayItemsAndDocumentedParams() {
    let tools = Dictionary(uniqueKeysWithValues: GestureMCPServer.tools(legacy: false).map { ($0["name"] as! String, $0) })
    func props(_ name: String) -> [String: Any] {
        (tools[name]?["inputSchema"] as? [String: Any])?["properties"] as? [String: Any] ?? [:]
    }
    let points = props("gesture")["points"] as? [String: Any]
    #expect(points?["items"] != nil)
    let paths = props("app")["paths"] as? [String: Any]
    #expect(paths?["items"] != nil)
    #expect(props("inspect")["describe"] != nil)
    #expect(props("inspect")["debug"] != nil)
    #expect(props("inspect")["quality"] != nil)
    #expect(props("app")["describe"] != nil)
    #expect(props("physical")["max_size"] != nil)
}

@Test func doubleHelperRejectsNonFiniteAndBooleans() {
    #expect(GestureMCPServer.double(["x": Double.nan], "x") == nil)
    #expect(GestureMCPServer.double(["x": Double.infinity], "x") == nil)
    #expect(GestureMCPServer.double(["x": "nan"], "x") == nil)
    #expect(GestureMCPServer.double(["x": true], "x") == nil)
    #expect(GestureMCPServer.double(["x": 1.5], "x") == 1.5)
    #expect(GestureMCPServer.int(["x": 1e30], "x", min: 1, max: 10) == nil)
    #expect(GestureMCPServer.int(["x": 99], "x", min: 1, max: 10) == 10)
}

@Test func otherSessionTokenCannotBeReleased() throws {
    let store = tempStore()
    let otherLease = try store.acquire(.init(udid: "SIM-OTHER", owner: "other", ttl: 60, pid: 1))
    let s = GestureMCPServer(hub: nil, owner: "mcp-test", legacyTools: false, store: store,
                             identity: AgentIdentity(agentName: "test", provider: "local", sessionID: "sess-a"))
    let rel = call(s, "device", ["action": "release", "token": otherLease.token])
    #expect(rel["isError"] as? Bool == true)
    #expect(store.lease(for: "SIM-OTHER") != nil)
    let handoffRel = call(s, "device", ["action": "handoff_release", "token": otherLease.token, "to": "me"])
    #expect(handoffRel["isError"] as? Bool == true)
    #expect(store.lease(for: "SIM-OTHER") != nil)
}

@Test func simulatorXPCDictionaryHandlesEmptyData() {
    _ = SimulatorXPC.dictionary(["empty": Data(), "text": "ok"])
}

@Test func axSummaryLineAndGuideRendererSurviveExtremeValues() throws {
    let huge = SimulatorAXElement(index: Int.min, role: "Button", label: "Huge",
                                  frame: CGRect(x: 1e20, y: 0, width: 1e20, height: 10),
                                  screenSize: CGSize(width: 400, height: 800))
    #expect(huge.summaryLine.contains("Button"))

    let ctx = try #require(CGContext(data: nil, width: 40, height: 80, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    let img = try #require(ctx.makeImage())
    let out = try SimulatorAXGuideRenderer.drawGuides(on: img, elements: [], gridStep: 1e-16)
    #expect(out.width == 40 && out.height == 80)
}

@Test func physicalConnectionStateHandlesParenthesesAndSpringBoardIsBlocked() {
    #expect(PhysicalHIDBridge.parseConnectionState(from: "iPhone (2) (Connected, iOS 26.0)") == "Connected")
    #expect(PhysicalHIDBridge.parseConnectionState(from: "My Phone (Work) (Unavailable)") == "Unavailable")
    #expect(throws: PhysicalXCTestError.self) {
        try PhysicalXCTestPolicy.checkTarget("com.apple.springboard")
    }
    #expect(throws: PhysicalXCTestError.self) {
        try PhysicalXCTestPolicy.checkTarget("com.apple.Carousel")
    }
}

@Test func handoffDeclineRequiresHolderAndAllowsTwoSessionsOfSameAgent() throws {
    let store = tempStore()
    let handoffs = HandoffStore(directory: store.directory, leases: store)
    let sessA = AgentIdentity(agentName: "Claude Code", provider: "Anthropic", project: "GestureHub", sessionID: "sess-a")
    let sessB = AgentIdentity(agentName: "Claude Code", provider: "Anthropic", project: "GestureHub", sessionID: "sess-b")
    _ = try store.acquire(.init(udid: "SIM-1", owner: sessA.label, ttl: 60, identity: sessA))
    // Same tool name & label, different sessionID → handoff request must succeed.
    let req = try handoffs.requestHandoff(udid: "SIM-1", from: sessB, reason: "need tests")
    // Requester (non-holder) cannot decline their own or another holder's request.
    #expect(throws: HandoffError.self) {
        try handoffs.declineHandoff(requestID: req.id, by: sessB, note: "nope")
    }
    // Actual holder can decline.
    let declined = try handoffs.declineHandoff(requestID: req.id, by: sessA, note: "still running")
    #expect(declined.status == .declined)
}

@Test func sensorReplayStagingBlocksBootedAndLowercaseProtectedUDID() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("gesturehub-reg-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = LeaseStore(directory: root.appendingPathComponent("leases"))
    try store.protect(udid: "SIM-PROTECTED", note: "personal")
    let stager = try SensorReplayStager(store: store, backend: .init(appDataContainer: { _, _ in root }, devicectl: { _ in }))
    let sample = Data(#"{"version":1,"events":[{"offsetMs":0,"motion":{"steps":1}}]}"#.utf8)
    let req = SensorReplayStager.Requester(owner: "agent")
    #expect(throws: SensorReplayStagingError.self) {
        try stager.stageSimulator(udid: "booted", bundleID: "com.example.app", timeline: sample, requester: req)
    }
    #expect(throws: LeaseError.self) {
        try stager.stageSimulator(udid: "sim-protected", bundleID: "com.example.app", timeline: sample, requester: req)
    }
}

// MARK: Sanitization gate

/// Scans shipped sources for organization or personal strings. Patterns are assembled from pieces so this file
/// itself never contains them.
@Test func shippedFilesContainNoOrganizationOrPersonalStrings() throws {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    func join(_ parts: [String]) -> String { parts.joined() }
    let words = [
        join(["ka", "kao"]), join(["ka", "-", "tgt"]), join(["ka", "_", "tgt"]), join(["_", "ka", "wlt"]),
        join(["kc", "secret", "mac"]),
    ]
    let caseSensitive = [join(["Ta", "lk", "-"])]
    let email = try NSRegularExpression(pattern: join(["[A-Za-z0-9._%+-]+", "@", "([A-Za-z0-9-]+\\.)+[A-Za-z]{2,}"]))
    let allowedEmailDomains = ["example.com", "example.org", "example.net", "anthropic.com"]
    let team = try NSRegularExpression(pattern: join(["DEVELOPMENT", "_TEAM\\s*[=:]\\s*\"?[A-Z0-9]{10}\\b"]))

    let extensions: Set<String> = ["swift", "m", "h", "c", "md", "json", "py", "sh", "plist", "txt", "yml", "yaml", "xcconfig", "pbxproj", "entitlements", "strings", "xcstrings"]
    var scanned = 0
    var hits: [String] = []
    for folder in ["Sources", "Packages", "PhysicalRunner", "skills"] {
        let base = root.appendingPathComponent(folder)
        guard let walker = FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil) else { continue }
        for case let url as URL in walker {
            if url.pathComponents.contains(".build") || url.pathComponents.contains(".git") { walker.skipDescendants(); continue }
            guard extensions.contains(url.pathExtension.lowercased()),
                  let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            scanned += 1
            let lower = text.lowercased()
            let relative = url.path.replacingOccurrences(of: root.path + "/", with: "")
            for w in words where lower.contains(w) { hits.append("\(relative): word #\(words.firstIndex(of: w)!)") }
            for w in caseSensitive where text.contains(w) { hits.append("\(relative): case-sensitive word") }
            let range = NSRange(text.startIndex..., in: text)
            for m in email.matches(in: text, range: range) {
                let found = (text as NSString).substring(with: m.range)
                let domain = found.split(separator: "@").last.map(String.init)?.lowercased() ?? ""
                if !allowedEmailDomains.contains(where: { domain == $0 || domain.hasSuffix("." + $0) }) {
                    hits.append("\(relative): email-like address")
                }
            }
            if team.firstMatch(in: text, range: range) != nil { hits.append("\(relative): hard-coded team ID") }
        }
    }
    #expect(scanned > 50, "scanner found too few files (\(scanned)); root may be wrong: \(root.path)")
    #expect(hits.isEmpty, "\(hits)")
}
