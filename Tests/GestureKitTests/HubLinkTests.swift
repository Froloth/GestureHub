import Foundation
import SimBridge
import SimulatorCoordination
import Testing
@testable import GestureAutomationServer

/// A hub with its own lease folder that never looks at the simulators of this Mac.
final class HubFixture {
    let store = connectionStore()
    let hub: GestureWebHub

    init(_ devices: HubFixtureDevice...) throws {
        hub = GestureWebHub(store: store)
        hub.controllerFactory = connectionController
        hub.inventory = { devices }
        try hub.start(port: 0, token: "fixture")
    }

    deinit {
        hub.stopAndWait()
        try? FileManager.default.removeItem(at: store.directory)
    }

    func post(_ path: String, _ body: Data, token: String = "fixture") async throws -> (code: Int, data: Data) {
        var request = URLRequest(url: try #require(URL(string: "http://127.0.0.1:\(hub.status.port)\(path)")))
        request.httpMethod = "POST"
        request.setValue(token, forHTTPHeaderField: "X-GestureHub-Token")
        request.httpBody = body
        let (data, response) = try await URLSession.shared.data(for: request)
        return (try #require(response as? HTTPURLResponse).statusCode, data)
    }
}

final class HubFixtureDevice: GHSimDeviceInfo {
    var id = "SOME-UDID"
    var label = "Fixture"
    var booted = false
    var runtime = "iOS"
    override var udid: String { id }
    override var name: String { label }
    override var isBooted: Bool { booted }
    override var runtimeName: String { runtime }
}

extension SimulatorCommandLine.Device {
    /// Most tests need a simulator that can start.
    init(udid: String, name: String, isBooted: Bool) {
        self.init(udid: udid, name: name, isBooted: isBooted, runtimeName: "iOS")
    }
}

@Test func shareLinkRequiresKnownDevice() async throws {
    let fixture = try HubFixture(HubFixtureDevice())
    for body in [#"{"udid":"unknown"}"#, #"{"udid":42}"#, #"{"udid":{}"#, "[]", #"{"control":1}"#, #"{"control":"true"}"#] {
        let (code, data) = try await fixture.post("/api/link", Data(body.utf8))
        #expect(code == 400, "\(body)")
        let issued = String(decoding: data, as: UTF8.self).contains("ghs_")
        #expect(!issued)
    }
}

@Test func linkAllowsOmittedDevice() async throws {
    let fixture = try HubFixture(HubFixtureDevice())
    for body in ["", "{}", #"{"udid":null,"control":null}"#, #"{"udid":"","control":false}"#] {
        let (code, data) = try await fixture.post("/api/link", Data(body.utf8))
        #expect(code == 200)
        let obj = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(obj["udid"] is NSNull)
        #expect(obj["allowControl"] as? Bool == false)
    }
    let (_, data) = try await fixture.post("/api/link", Data(#"{"control":true}"#.utf8))
    let obj = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(obj["allowControl"] as? Bool == true)
}

@Test func scopedLinkBindsTheResolvedIdentifier() throws {
    let first = HubFixtureDevice(), second = HubFixtureDevice()
    second.id = "OTHER-UDID"
    let fixture = try HubFixture(first), hub = fixture.hub
    let link = try hub.createScopedLink(udid: "fixture", allowControl: true)
    #expect(link.udid == first.id)
    #expect(link.localURL.hasSuffix("&udid=SOME-UDID"))
    hub.inventory = { [first, second] }
    #expect(throws: (any Error).self) { try hub.createScopedLink(udid: "Fixture") }
    first.label = "Renamed"
    #expect(link.udid == first.id)
    let next = try hub.createScopedLink(udid: "Fixture")
    #expect(next.udid == second.id)
    second.label = first.id
    let exact = try hub.createScopedLink(udid: first.id.lowercased())
    #expect(exact.udid == first.id)
}

@Test func linkLifetimeReadsNumberAndUnit() {
    for (text, seconds) in [("30m", 1_800), ("1 h", 3_600), (" 2 d ", 172_800), ("90", 90), ("45s", 45), ("5s", 30),
                            ("expired", 1_800), ("m", 1_800), ("later", 1_800), ("", 1_800), ("inf", 1_800),
                            ("nan", 1_800), ("-inf", 1_800), ("inf d", 1_800), ("nan h", 1_800), ("1e308 d", 1_800)] as [(String, Double)] {
        #expect(GestureWebHub.parseTTL(text) == seconds)
    }
    #expect(GestureWebHub.parseTTL(nil) == 1_800)
}

@Test func linkCommandReadsLifetimeUnits() throws {
    let times = [("30", 30), ("600", 600), ("45s", 45), ("30m", 1_800), ("30 m", 1_800), ("12h", 43_200), ("7d", 604_800)]
    for (text, seconds) in times {
        #expect(GestureWebHub.linkSeconds(text) == seconds)
        let call = try GestureMCPServer.catalog.command(["serve", "link", "--ttl", text]).arguments
        #expect(try call.require("ttl") == text)
    }
    for text in ["29", "8d", "604801", "1.5h", "-30", "inf", "nan", "m", "30w", "later", "99999999999999999999d", "9223372036854775807d"] {
        #expect(GestureWebHub.linkSeconds(text) == nil, "\(text)")
        #expect {
            try GestureMCPServer.catalog.command(["serve", "link", "--ttl=\(text)"])
        } throws: { $0.localizedDescription.contains("--ttl") }
    }
    let omitted = try GestureMCPServer.catalog.command(["serve", "link"]).arguments
    #expect(try omitted.require("ttl") == "30m")
}

@Test(arguments: [Double.infinity, -.infinity, .nan])
func linkLifetimeIsFinite(_ seconds: Double) throws {
    let fixture = try HubFixture(HubFixtureDevice())
    let left = try fixture.hub.createScopedLink(ttlSeconds: seconds).expiresAt.timeIntervalSinceNow
    #expect(left > 1_790 && left <= 1_800)
}

/// Row device-R2 decides about a shared name: a link changes the hub, so it needs one simulator that can start.
@Test func namesSkipSimulatorsWithoutARuntime() async throws {
    let first = HubFixtureDevice(), second = HubFixtureDevice()
    second.id = "OTHER-UDID"
    second.runtime = ""
    let fixture = try HubFixture(first, second), hub = fixture.hub
    #expect(try hub.createScopedLink(udid: "fixture").udid == first.id)
    #expect(try hub.createScopedLink(udid: "other-udid").udid == second.id)
    second.booted = true
    #expect(throws: (any Error).self) { try hub.createScopedLink(udid: "fixture") }
    (second.booted, first.runtime) = (false, "")
    #expect(throws: (any Error).self) { try hub.createScopedLink(udid: "fixture") }
    let body = Data(#"{"cmd":"net_mock_list","udid":"fixture"}"#.utf8)
    #expect(try await fixture.post("/api/v1/exec", body).code == 400)
}
