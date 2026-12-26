import Foundation
import Testing
@testable import GestureAutomationServer

private extension HubFixture {
    func exec(_ command: String, _ target: Any? = nil, token: String = "fixture") async throws -> Int {
        var body: [String: Any] = ["cmd": command]
        body["udid"] = target
        return try await post("/api/v1/exec", JSONSerialization.data(withJSONObject: body), token: token).code
    }

    func action(_ op: String, _ target: Any, token: String = "fixture") async throws -> Int {
        let body: [String: Any] = ["op": op, "udid": target]
        return try await post("/api/action", JSONSerialization.data(withJSONObject: body), token: token).code
    }
}

@Test func deviceLinkAuthorizesOnlyItsTarget() async throws {
    let first = HubFixtureDevice(), second = HubFixtureDevice()
    second.id = "OTHER-UDID"
    second.label = "Other"
    let fixture = try HubFixture(first, second)
    for control in [false, true] {
        let link = try fixture.hub.createScopedLink(udid: first.label, allowControl: control).token
        for command in ["pool_status", "saved_list", "frozen", "fidelity", "pairs", "telemetry"] {
            #expect(try await fixture.exec(command, token: link) == 403)
        }
        for target in [second.id, second.label, "Unknown"] {
            #expect(try await fixture.exec("net_mock_list", target, token: link) == 403)
        }
        for target in [nil, first.id, first.label] {
            #expect(try await fixture.exec("net_mock_list", target, token: link) == 200)
        }
    }
    #expect(try await fixture.exec("net_mock_list", "Unknown") == 400)
}

/// Row device-R2: a change needs one simulator of that name, and a read prefers the booted one.
@Test func sharedNameSelectsTheBootedSimulator() async throws {
    let first = HubFixtureDevice(), second = HubFixtureDevice()
    second.id = "OTHER-UDID"
    let fixture = try HubFixture(first, second), hub = fixture.hub
    let wide = try hub.createScopedLink(allowControl: true), bound = try hub.createScopedLink(udid: first.id, allowControl: true)
    for (firstBooted, secondBooted) in [(false, true), (false, false), (true, true)] {
        (first.booted, second.booted) = (firstBooted, secondBooted)
        for token in ["fixture", wide.token] {
            #expect(try await fixture.exec("net_mock_list", first.label, token: token) == 200)
            #expect(try await fixture.exec("net_mock_clear", first.label, token: token) == 400)
            #expect(try await fixture.action("tap", first.label, token: token) == 400)
        }
        // A link has one simulator, so its own name is clear. The other one stays out of reach.
        #expect(try await fixture.exec("net_mock_list", first.label, token: bound.token) == 200)
        #expect(try await fixture.exec("net_mock_list", second.id, token: bound.token) == 403)
        #expect(throws: (any Error).self) { try hub.createScopedLink(udid: first.label) }
    }
}

@Test func omittedTargetMayBeNull() async throws {
    let device = HubFixtureDevice()
    let fixture = try HubFixture(device)
    let link = try fixture.hub.createScopedLink(udid: device.id).token
    let targets: [(Any, Int)] = [(NSNull(), 200), ("", 200), (42, 400), ([device.id], 400), (true, 400)]
    for (target, code) in targets {
        #expect(try await fixture.exec("net_mock_list", target, token: link) == code)
    }
    // Without a link the hub would take the booted simulator for a target that it cannot read.
    device.booted = true
    #expect(try await fixture.exec("net_mock_list", 42) == 400)
    #expect(try await fixture.action("none", 42) == 400)
}

@Test func actionsUseTheStoredIdentifier() async throws {
    let device = HubFixtureDevice()
    let fixture = try HubFixture(device)
    let link = try fixture.hub.createScopedLink(udid: device.id, allowControl: true).token
    try fixture.store.protect(udid: device.id, note: nil)
    for target in [device.id, device.id.lowercased()] {
        #expect(try await fixture.action("tap", target) == 403)
        #expect(try await fixture.action("tap", target, token: link) == 403)
    }
    // Only an operation without effect is safe to send here.
    for target in ["booted", "all", "SOME"] {
        #expect(try await fixture.action("none", target) == 400)
    }
}

@Test(arguments: ["boot", "shutdown", "restart", "freeze", "thaw"])
func shareLinksLeaveProtectedSimulatorsAlone(_ op: String) async throws {
    let device = HubFixtureDevice()
    let fixture = try HubFixture(device)
    // No simulator of this Mac has this identifier, so even an accepted command would change nothing.
    try fixture.store.protect(udid: device.id, note: nil)
    for target in [nil, device.id] {
        let link = try fixture.hub.createScopedLink(udid: target, allowControl: true).token
        #expect(try await fixture.action(op, device.id, token: link) == 403)
    }
}
