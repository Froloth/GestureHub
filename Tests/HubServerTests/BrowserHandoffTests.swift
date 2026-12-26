import Foundation
import HubRemote
@testable import HubServer
import Synchronization
import Testing

struct BrowserHandoffTests {
    private func request(_ expiry: Int = 30) throws -> HandoffControl {
        try #require(HandoffControl([
            "word": "handoff authorize", "purpose": "remote_handoff", "session": "fixture",
            "deviceID": UUID().uuidString, "signingKey": Data(repeating: 1, count: 65).base64EncodedString(),
            "nonce": Data(repeating: 2, count: 32).base64EncodedString(),
            "expiresAt": String(Int(Date().timeIntervalSince1970) + expiry)
        ]))
    }

    @Test func singleUseEvenAfterAnUncertainSpend() throws {
        let count = Mutex(0)
        let current = Mutex<Int32?>(21)
        func link() -> BrowserHandoff {
            BrowserHandoff(session: { _ in current.withLock { $0 } }, cancelled: { false }, authorize: { input in
                HandoffBroker.Lease(id: "issued", expiry: input.expiresAt) {
                    count.withLock { $0 += 1 }
                    throw BrowserHandoff.Refusal.denied
                }
            })
        }
        let authorization = try request()
        var first = link(), other = link()
        let spend = HandoffControl.consume(leaseID: "issued")
        _ = try first.answer(authorization)
        #expect(throws: (any Error).self) { try other.answer(spend) }
        #expect(throws: (any Error).self) { try first.answer(spend) }
        #expect(throws: (any Error).self) { try first.answer(spend) }
        #expect(throws: (any Error).self) { try first.answer(authorization) }
        var changed = link()
        _ = try changed.answer(authorization)
        current.withLock { $0 = 22 }
        #expect(throws: (any Error).self) { try changed.answer(spend) }
        #expect(count.withLock { $0 } == 1)
    }

    @Test func onlyAnExistingSessionAndALiveLinkCanSpend() throws {
        let cancelled = Mutex(false)
        let count = Mutex(0)
        func link() -> BrowserHandoff {
            BrowserHandoff(session: { _ in 11 }, cancelled: { cancelled.withLock { $0 } }, authorize: { input in
                HandoffBroker.Lease(id: "issued", expiry: input.expiresAt) { count.withLock { $0 += 1 } }
            })
        }
        let authorization = try request()
        var forged = authorization.parameters
        forged["digest"] = "forged"
        #expect(HandoffControl(forged) == nil)
        let spend = HandoffControl.consume(leaseID: "issued")
        var valid = link()
        _ = try valid.answer(authorization)
        #expect(try valid.answer(spend) == .consumed(leaseID: "issued"))
        #expect(throws: (any Error).self) { try valid.answer(spend) }
        var expired = link()
        #expect(throws: (any Error).self) { try expired.answer(try request(-1)) }
        var disconnected = link()
        _ = try disconnected.answer(authorization)
        cancelled.withLock { $0 = true }
        #expect(throws: (any Error).self) { try disconnected.answer(spend) }
        #expect(count.withLock { $0 } == 1)
    }

    @Test func disconnectDuringApprovalVoidsTheRequest() throws {
        let gone = Mutex(false)
        let interrupted = DispatchSemaphore(value: 0)
        let ask: BrowserHandoff.Authorize = { _ in
            gone.withLock { $0 = true }
            defer { interrupted.signal() }
            // Longer than the wait below: only the cancellation can end it in time.
            try await Task.sleep(for: .seconds(120))
            throw BrowserHandoff.Refusal.denied
        }
        var link = BrowserHandoff(session: { _ in 18 }, cancelled: { gone.withLock { $0 } }, authorize: ask)
        let input = try request()
        #expect(throws: BrowserHandoff.Refusal.self) { try link.answer(input) }
        #expect(interrupted.wait(timeout: .now() + 30) == .success)
        #expect(throws: BrowserHandoff.Refusal.self) { try link.answer(.consume(leaseID: "late")) }
    }
}
