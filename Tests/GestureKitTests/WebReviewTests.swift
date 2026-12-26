import Foundation
import os
import SimBridge
import SimulatorCoordination
import Testing
@testable import GestureAutomationServer

final class WebFixtureDevice: GHSimDeviceInfo {
    var id = "SIM-A"
    override var udid: String { id }
    override var name: String { "Fixture" }
    override var isBooted: Bool { true }
    override var runtimeName: String { "iOS" }
    override var deviceTypeName: String { "iPhone" }
    override var productFamily: String { "iPhone" }
}

@Suite(.watchdog) struct WebReviewTests {
    final class Hub: @unchecked Sendable {
        let store = connectionStore()
        let server: GestureWebHub
        let address: String
        init(token: String? = "fixture") throws {
            server = GestureWebHub(store: store)
            server.inventory = { [WebFixtureDevice()] }
            server.paused = { _ in false }
            server.controllerFactory = connectionController
            let status = try server.start(port: 0, token: token)
            address = "http://127.0.0.1:\(status.port)/api/"
        }
        deinit { server.stopAndWait(); try? FileManager.default.removeItem(at: store.directory) }

        func call(_ path: String, _ body: String? = nil, token: String = "fixture", owner: String? = nil,
                  lease: String? = nil, inherited: Bool = false) async throws -> (Int, String) {
            var request = URLRequest(url: try #require(URL(string: address + path)).standardized, timeoutInterval: 6)
            if let body { request.httpMethod = "POST"; request.httpBody = Data(body.utf8) }
            if inherited { request.setValue("1", forHTTPHeaderField: "X-GestureHub-Lease-Default") }
            request.setValue(lease, forHTTPHeaderField: "X-GestureHub-Lease")
            request.setValue(token, forHTTPHeaderField: "X-GestureHub-Token")
            request.setValue(owner, forHTTPHeaderField: "X-GestureHub-Owner")
            let (data, response) = try await URLSession.shared.data(for: request)
            return (try #require(response as? HTTPURLResponse).statusCode, String(decoding: data, as: UTF8.self))
        }
    }

    @Test(arguments: [false, true]) func protectionDuringAcquire(renew: Bool) throws {
        let store = connectionStore()
        let server = connectionServer(store)
        defer { server.closeConnection(); try? FileManager.default.removeItem(at: store.directory) }
        let first = renew ? connectionAcquire(server, "A") : nil
        server.afterAcquire = { try store.protect(udid: $0, note: nil) }
        #expect(connectionAcquire(server, "A") == nil)
        #expect(store.lease(for: "A")?.token == first)
    }

    @Test func scopesCoverEveryRoute() async throws {
        let hub = try Hub()
        let other = WebFixtureDevice()
        other.id = "SIM-B"
        hub.server.inventory = { [WebFixtureDevice(), other] }
        hub.server.paused = { _ in true }
        hub.server.wake = { _ in Issue.record("A read-only link woke the device"); return false }
        let lease = try hub.store.acquire(.init(udid: "SIM-A", owner: "owner", purpose: "purpose"))
        for controls in [false, true] {
            let link = try hub.server.createScopedLink(udid: "SIM-A", allowControl: controls)
            let routes: [(String, String?, Int)] = [
                ("../", nil, 200), ("status", nil, 200), ("devices", nil, 200),
                ("frame?udid=SIM-B", nil, 403), ("screenshot?udid=SIM-B", nil, 403),
                ("action", #"{"op":"tap","udid":"SIM-B"}"#, 403),
                ("v1/exec", #"{"cmd":"fidelity","mode":"low"}"#, 403),
                ("v1/exec", #"{"cmd":"ax","udid":"SIM-B"}"#, 403),
                ("v1/exec", #"{"cmd":"pool_status"}"#, 403), ("link", "{}", 403), ("mcp", "{}", 403)
            ]
            for (path, body, expected) in routes {
                let (code, text) = try await hub.call(path, body, token: link.token)
                #expect(code == expected, "\(path) \(text)")
                #expect(!text.contains(lease.token))
                if path == "devices" {
                    #expect(text.contains("owner") && text.contains("purpose") && !text.contains("SIM-B"))
                }
            }
            let result = try await hub.call("frame?udid=SIM-A", token: link.token)
            #expect(!result.1.contains("is paused"))
            if !controls {
                let action = try await hub.call("action", #"{"op":"tap","udid":"SIM-A"}"#, token: link.token)
                #expect(action.0 == 403)
            }
        }
    }

    @Test func endedDefaultLeasePrefersFreeScreenshotAndExecTarget() async throws {
        let hub = try Hub()
        _ = try hub.store.acquire(.init(udid: "SIM-A", owner: "busy"))
        let other = WebFixtureDevice()
        other.id = "SIM-B"
        hub.server.inventory = { [WebFixtureDevice(), other] }
        hub.server.paused = { _ in true }
        hub.server.wake = { _ in false }
        let screenshot = try await hub.call("screenshot", owner: "guest", lease: "expired", inherited: true)
        let exec = try await hub.call("v1/exec", #"{"cmd":"ax","lease":{"default":"expired"}}"#, owner: "guest")
        for answer in [screenshot, exec] { #expect(answer.1.contains("SIM-B is paused"), "\(answer)") }
    }

    @Test func readFallsBackToTheBusyDeviceButCannotWakeIt() async throws {
        let hub = try Hub()
        _ = try hub.store.acquire(.init(udid: "SIM-A", owner: "me"))
        hub.server.paused = { _ in true }
        hub.server.wake = { _ in Issue.record("Woke a busy device"); return false }
        for body in [#"{"cmd":"ax"}"#, #"{"cmd":"ax","lease":{"default":"expired"}}"#] {
            let answer = try await hub.call("v1/exec", body, owner: "someone")
            #expect(answer.1.contains("SIM-A is paused"), "\(answer)")
        }
    }

    @Test func webETokenlessReadsCreateNoRegistry() async throws {
        let hub = try Hub(token: nil)
        let file = hub.store.directory.appendingPathComponent("registry.json")
        for path in ["status", "devices", "frame?udid=SIM-A", "screenshot?udid=SIM-A"] {
            _ = try await hub.call(path)
            #expect(!FileManager.default.fileExists(atPath: file.path))
        }
    }

    @Test func webBCDReadTargetsAndTokenlessGET() async throws {
        for secured in [false, true] {
            let hub = try Hub(token: secured ? "fixture" : nil)
            let lease = try hub.store.acquire(.init(udid: "SIM-A", owner: "reader"))
            hub.server.paused = { _ in true }
            var resumed: [String] = []
            hub.server.wake = { resumed.append($0); return true }
            _ = try await hub.call("frame?udid=SIM-A")
            #expect(resumed.isEmpty)
            _ = try await hub.call("screenshot?default_udid=Missing", owner: "reader", lease: lease.token)
            #expect(resumed == (secured ? ["SIM-A"] : []))
            let stale = try await hub.call("v1/exec", #"{"cmd":"ax","lease":{"default":"expired","udid":"Missing"}}"#, owner: "reader")
            #expect(stale.1.contains("Missing") && stale.1.contains("gesturectl-remote"))
        }
    }

    @Test func remoteLeaseAndOldRelease() async throws {
        let hub = try Hub()
        hub.server.takePoolMember = { [store = hub.store] _, owner, identity, ttl in
            try store.acquire(.init(udid: "SIM-A", owner: owner, purpose: "warm-pool", ttl: ttl, identity: identity))
        }
        let taken = try await hub.call("v1/exec", #"{"cmd":"pool_take","owner":"me"}"#, owner: "me")
        try #require(taken.0 == 200, "\(taken.1)")
        let lease = try #require(hub.store.lease(for: "SIM-A"))
        #expect(taken.1.contains(lease.token) && lease.identity?.sessionID == "me")
        let action = #"{"op":"tap","udid":"SIM-A"}"#
        let refused = try await hub.call("action", action, owner: "me")
        #expect(refused.1.contains("in use"))
        let tapped = try await hub.call("action", #"{"op":"tap","udid":"SIM-A","lease":"\#(lease.token)"}"#, owner: "me")
        #expect(tapped.0 == 200, "\(tapped.1)")
        for extra in [#","udid":"""#, ""] {
            let released = try await hub.call("v1/exec", #"{"cmd":"pool_release","token":"\#(lease.token)"\#(extra)}"#, owner: "me")
            #expect(released.0 == 200, "\(released.1)")
            #expect(hub.store.leases().isEmpty)
        }
    }

    @Test(arguments: [false, true]) func anotherOwnerCanCloseWhileWaiting(cancelWait: Bool) async throws {
        let hub = try Hub()
        let take = #"{"id":1,"method":"tools/call","params":{"name":"device","arguments":{"action":"acquire","udid":"SIM-A","boot":false,"wait_seconds":4}}}"#
        let close = #"{"method":"gesturehub/close"}"#
        _ = try await hub.call("mcp", take, owner: "A")
        try #require(hub.store.lease(for: "SIM-A") != nil)
        async let second = hub.call("mcp", take, owner: "C")
        for _ in 0..<100 where hub.store.waiting(for: "SIM-A") == 0 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(hub.store.waiting(for: "SIM-A") == 1)
        let start = Date()
        _ = try await hub.call("mcp", close, owner: cancelWait ? "C" : "A")
        let reply = try await second
        #expect(Date().timeIntervalSince(start) < 3)
        if !cancelWait { #expect(reply.1.contains("token")) }
        _ = try await hub.call("mcp", close, owner: cancelWait ? "A" : "C")
        #expect(hub.store.leases().isEmpty)
    }

    @Test(arguments: [false, true]) func queuedAcquireCannotSurviveClose(stop: Bool) async throws {
        let hub = try Hub()
        let count = OSAllocatedUnfairLock(initialState: 0)
        hub.server.didQueueMCP = { owner in if owner == "C" { count.withLock { $0 += 1 } } }
        let take = #"{"id":1,"method":"tools/call","params":{"name":"device","arguments":{"action":"acquire","udid":"SIM-A","boot":false,"wait_seconds":4}}}"#
        let close = #"{"method":"gesturehub/close"}"#
        _ = try await hub.call("mcp", take, owner: "A")
        try #require(hub.store.lease(for: "SIM-A") != nil)
        async let first = hub.call("mcp", take, owner: "C")
        for _ in 0..<100 where hub.store.waiting(for: "SIM-A") == 0 { try await Task.sleep(for: .milliseconds(10)) }
        try #require(hub.store.waiting(for: "SIM-A") == 1)
        async let second = hub.call("mcp", take.replacingOccurrences(of: "SIM-A", with: "SIM-B"), owner: "C")
        for _ in 0..<100 where count.withLock({ $0 }) < 2 { try await Task.sleep(for: .milliseconds(10)) }
        try #require(count.withLock { $0 } == 2)
        if stop {
            hub.server.stopAndWait()
        } else {
            _ = try await hub.call("mcp", close, owner: "C")
        }
        _ = try? await first
        let answer = try? await second
        if !stop {
            #expect(answer?.1.contains("Connection is closing") == true)
            _ = try await hub.call("mcp", close, owner: "A")
        }
        #expect(hub.store.leases().isEmpty)
    }

    @Test func linkTTLAcceptsNumbersAndDurationsButIgnoresBooleans() async throws {
        let hub = try Hub()
        for (raw, seconds) in [("60", 60.0), (#""10m""#, 600), ("true", 1800)] {
            let before = Date()
            let response = try await hub.call("link", #"{"ttl":\#(raw)}"#)
            let after = Date()
            try #require(response.0 == 200)
            let json = try #require(JSONSerialization.jsonObject(with: Data(response.1.utf8)) as? [String: Any])
            let text = try #require(json["expiresAt"] as? String)
            let expiry = try #require(ISO8601DateFormatter().date(from: text))
            #expect(expiry >= before.addingTimeInterval(seconds - 1))
            #expect(expiry <= after.addingTimeInterval(seconds))
        }
    }

    @Test func scopedLinkBindsTheResolvedIdentifier() async throws {
        let hub = try Hub()
        for body in ["", #"{"udid":null}"#] {
            let response = try await hub.call("link", body)
            #expect(response.0 == 200)
        }
        let link = try hub.server.createScopedLink(udid: "Fixture", allowControl: true)
        #expect(link.udid == "SIM-A")
        try hub.store.protect(udid: "SIM-A", note: nil)
        let answer = try await hub.call("action", #"{"udid":"SIM-A","op":"tap"}"#, token: link.token)
        #expect(answer.0 == 403 && answer.1.contains("protected"))
        #expect(hub.store.leases().isEmpty)
        hub.server.inventory = {
            let other = WebFixtureDevice()
            other.id = "SIM-B"
            return [WebFixtureDevice(), other]
        }
        for name in ["Fixture", "Unknown"] {
            let refused = try await hub.call("link", #"{"udid":"\#(name)"}"#)
            #expect(refused.0 == 400)
        }
    }
}
