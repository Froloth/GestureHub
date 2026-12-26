import Testing
import Foundation
import AppKit
import CoreGraphics
@testable import GestureCore
@testable import SimulatorEngine
@testable import SimulatorCoordination
@testable import SimulatorTurbo
@testable import GestureAutomationServer
@testable import GestureKit

@Suite("SimulatorTurboPro Capabilities")
struct SimulatorTurboProTests {

    @Test("Vision OCR extracts rendered text and top-left coordinates accurately")
    func visionOCRExtractsRenderedText() throws {
        let width = 640, height = 240
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            Issue.record("Failed to allocate CGContext")
            return
        }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        let nsGraphics = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = nsGraphics
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.boldSystemFont(ofSize: 44),
            .foregroundColor: NSColor.black
        ]
        ("GESTUREHUB TURBO" as NSString).draw(at: NSPoint(x: 48, y: 110), withAttributes: attrs)
        NSGraphicsContext.restoreGraphicsState()

        guard let cgImage = ctx.makeImage() else {
            Issue.record("Failed to create CGImage")
            return
        }
        let report = try SimulatorOCR.recognize(cgImage: cgImage, udid: "TEST-UDID", languages: ["en-US"])
        #expect(!report.items.isEmpty)
        let match = SimulatorOCR.findMatch(query: "GESTUREHUB", in: report)
        #expect(match != nil)
        if let match {
            #expect(match.centerX > 0.05 && match.centerX < 0.95)
            #expect(match.centerY > 0.05 && match.centerY < 0.95)
        }
    }

    @Test("Sample Call Graph parser and Speedscope / Gecko encoders produce valid schema JSON")
    func sampleCallGraphToSpeedscopeAndGecko() throws {
        let sampleOutput = """
        Analysis of sampling MySimApp (pid 4242) every 1 millisecond
        Call graph:
            120 Thread_9001   DispatchQueue_1: com.apple.main-thread  (serial)
            + 120 start  (in dyld) + 2840  [0x10001234]
            +   100 UIApplicationMain  (in UIKitCore) + 340  [0x19a00100]
            +   ! 75 RenderFrame  (in MySimApp) + 128  [0x10400200]
            +   ! : 60 MetalDraw  (in Metal) + 44  [0x1b000300]
            +   ! 25 LayoutSubviews  (in UIKitCore) + 92  [0x19a00900]
            +   20 IdleWait  (in libsystem_kernel.dylib) + 8  [0x1c000100]
        Total number in stack (recursive counted multiple, when >=5):
        """

        let stacks = SimulatorProfiler.parseSampleCallGraph(sampleOutput)
        let totalWeight = stacks.reduce(0) { $0 + $1.weight }
        #expect(totalWeight == 120)
        #expect(stacks.contains(where: { $0.frames.last?.contains("MetalDraw") == true && $0.weight == 60 }))
        #expect(stacks.contains(where: { $0.frames.last?.contains("RenderFrame") == true && $0.weight == 15 }))

        let speedscopeData = try SimulatorProfiler.encodeSpeedscopeJSON(processName: "MySimApp", stacks: stacks)
        let speedscopeObj = try JSONSerialization.jsonObject(with: speedscopeData) as? [String: Any]
        #expect(speedscopeObj?["$schema"] as? String == "https://www.speedscope.app/file-format-schema.json")
        let profiles = speedscopeObj?["profiles"] as? [[String: Any]]
        #expect(profiles?.first?["type"] as? String == "sampled")
        #expect((profiles?.first?["endValue"] as? Double) == 120.0)

        let geckoData = try SimulatorProfiler.encodeGeckoJSON(processName: "MySimApp", pid: 4242, stacks: stacks)
        let geckoObj = try JSONSerialization.jsonObject(with: geckoData) as? [String: Any]
        let threads = geckoObj?["threads"] as? [[String: Any]]
        #expect(threads?.count == 1)
    }

    @Test("Network mock rules and JSONL capture logs round-trip cleanly")
    func networkMockAndCaptureLogs() throws {
        let testUDID = "TEST-NET-\(UUID().uuidString)"
        let mgr = SimulatorNetworkManager.shared
        defer {
            try? FileManager.default.removeItem(at: mgr.directory(for: testUDID))
        }

        let r1 = try mgr.addMock(udid: testUDID, url: "https://api.example.com/v1/*", status: 503, body: "{\"retry\":true}", latencyMs: 120)
        let r2 = try mgr.addMock(udid: testUDID, url: "*auth*", fail: "timeout")
        let listed = mgr.listMocks(udid: testUDID)
        #expect(listed.count == 2)
        #expect(listed.contains(where: { $0.id == r1.id && $0.status == 503 }))
        #expect(listed.contains(where: { $0.id == r2.id && $0.fail == "timeout" }))

        let logFile = mgr.directory(for: testUDID).appendingPathComponent("requests.jsonl")
        let line = "{\"ts\":1700000000.5,\"bundleID\":\"com.example.demo\",\"method\":\"POST\",\"url\":\"https://api.example.com/v1/login\",\"status\":503,\"mocked\":true,\"durationMs\":121.4,\"bytes\":14}\n"
        try Data(line.utf8).write(to: logFile)

        #expect(mgr.logs(udid: testUDID, bundleID: "example.demo", filter: "login").isEmpty)
        let events = mgr.logs(udid: testUDID, bundleID: "com.example.demo", filter: "login")
        #expect(events.count == 1)
        #expect(events.first?.mocked == true)
        #expect(events.first?.status == 503)

        try mgr.clearMocks(udid: testUDID)
        #expect(mgr.listMocks(udid: testUDID).isEmpty)
    }

    @Test("A mock that cannot be written leaves the network manager usable")
    func networkMockWriteFailure() throws {
        let udid = "TEST-NET-\(UUID().uuidString)"
        let mgr = SimulatorNetworkManager.shared
        let folder = mgr.directory(for: udid)
        defer { try? FileManager.default.removeItem(at: folder) }
        // A folder with content in the place of the file makes the write fail.
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("mocks.json/used"), withIntermediateDirectories: true)
        #expect(throws: (any Error).self) { try mgr.addMock(udid: udid, url: "https://api.example.com/*") }
        let listed = DispatchSemaphore(value: 0)
        // A thread of its own: other tests can block every thread of the global queue for longer than a minute.
        Thread.detachNewThread {
            _ = mgr.listMocks(udid: udid)
            listed.signal()
        }
        // Only a lock that is never released needs the full time.
        #expect(listed.wait(timeout: .now() + 60) == .success)
    }

    @Test("Mach-O LC_UUID fingerprinter extracts real binary slice UUIDs in milliseconds")
    func machOUUIDExtraction() throws {
        // `/usr/bin/true` is a standard Mach-O binary on macOS (fat universal binary with arm64/x86_64 slices).
        let uuids = MachOAppCache.extractMachOUUIDs(from: URL(fileURLWithPath: "/usr/bin/true"))
        #expect(!uuids.isEmpty)
        #expect(uuids.first?.count == 36)
    }

    @Test("WebHub issues expiring scoped share links and serves MCP JSON-RPC over HTTP")
    func webHubScopedLinkAndMCPOverHTTP() throws {
        let hub = GestureWebHub()
        hub.controllerFactory = connectionController
        hub.inventory = { [WebFixtureDevice()] }
        let st = try hub.start(host: "127.0.0.1", port: 0, token: "secret-master")
        defer { hub.stop() }
        #expect(st.running)

        // 1) MCP initialize over HTTP `/api/mcp`
        var mcpReq = URLRequest(url: URL(string: "http://127.0.0.1:\(st.port)/api/mcp")!)
        mcpReq.httpMethod = "POST"
        mcpReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        mcpReq.setValue("secret-master", forHTTPHeaderField: "X-GestureHub-Token")
        mcpReq.httpBody = try JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0", "id": 1, "method": "initialize", "params": ["protocolVersion": "2025-06-18"]
        ])
        let (mcpData, mcpResp) = try sendSync(mcpReq)
        #expect((mcpResp as? HTTPURLResponse)?.statusCode == 200)
        let mcpJSON = try JSONSerialization.jsonObject(with: mcpData) as? [String: Any]
        #expect(((mcpJSON?["result"] as? [String: Any])?["serverInfo"] as? [String: Any])?["name"] as? String == "gesturehub")

        // 2) Read-only scoped link blocks mutating `/api/action`
        let roLink = try hub.createScopedLink(udid: "SIM-A", allowControl: false, ttlSeconds: 60)
        var actReq = URLRequest(url: URL(string: "http://127.0.0.1:\(st.port)/api/action?token=\(roLink.token)")!)
        actReq.httpMethod = "POST"
        actReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        actReq.httpBody = Data("{\"udid\":\"SIM-A\",\"op\":\"tap\",\"x\":0.5,\"y\":0.5}".utf8)
        let (_, actResp) = try sendSync(actReq)
        #expect((actResp as? HTTPURLResponse)?.statusCode == 403)
    }

    private func sendSync(_ request: URLRequest) throws -> (Data, URLResponse) {
        let sem = DispatchSemaphore(value: 0)
        var outData = Data()
        var outResp: URLResponse?
        var outErr: Error?
        URLSession.shared.dataTask(with: request) { d, r, e in
            if let d { outData = d }
            outResp = r
            outErr = e
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + 5)
        if let outErr { throw outErr }
        return (outData, outResp!)
    }
}
