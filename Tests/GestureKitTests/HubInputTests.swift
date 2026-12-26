import Foundation
import Testing
@testable import GestureAutomationServer

@Test func hubValidatesInputRangesBeforeLeaseLookup() async throws {
    let fixture = try HubFixture(HubFixtureDevice())
    let point: [String: Any] = ["token": "T", "x": 0.5, "y": 0.5]
    let cases: [(String, [String: Any])] = [
        ("gesture", ["action": "tap", "seconds": 1e11]),
        ("gesture", ["action": "drag", "x2": 0.6, "y2": 0.6, "seconds": 1e18]),
        ("gesture", ["action": "vision_zoom", "scale": 2, "seconds": "3600.1"]),
        ("input", ["action": "control", "control": "crown", "value": 1e19]),
        ("input", ["action": "control", "control": "crown", "value": 0]),
        ("input", ["action": "button", "button": "home", "hold": -1]),
        ("input", ["action": "button", "button": "home", "hold": 3601]),
        ("inspect", ["action": "screenshot", "dual": true, "path": "/tmp/unused.png", "seconds": 1e18])
    ]
    for (tool, args) in cases {
        let all = tool == "gesture" ? args.merging(point) { own, _ in own } : args.merging(["token": "T"]) { own, _ in own }
        let params: [String: Any] = ["name": tool, "arguments": all]
        let message: [String: Any] = ["jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": params]
        let (code, data) = try await fixture.post("/api/mcp", JSONSerialization.data(withJSONObject: message))
        #expect(code == 200)
        let obj = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let result = try #require(obj["result"] as? [String: Any])
        #expect(result["isError"] as? Bool == true)
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("out of range"), "\(text)")
    }
}
