import ABRemote
import Foundation
@testable import HubRemote
import Synchronization
import Testing

struct HandoffBrokerTests {
    @Test func theAppRechecksTheDeviceAndNeverFallsBackOnDenial() async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let phone = TestPhone()
        let local = HandoffBroker(home: home, development: true)
        let input = HandoffControl.Authorization(
            session: "handoff", deviceID: phone.deviceID, signingKey: phone.device.signingKey,
            nonce: Data(repeating: 3, count: RemoteCrypto.nonceLength), expiresAt: Date(timeIntervalSinceNow: 30))
        let shown = Mutex<[String]>([])
        let panel: @Sendable (String) -> Void = { summary in shown.withLock { $0.append(summary) } }
        await #expect(throws: (any Error).self) { try await local.authorize(input, dialog: panel) }
        try local.store.updateRegistry { $0.upsert(phone.device) }
        let lease = try await local.authorize(input, dialog: panel)
        try await lease.spend()
        let remote = HandoffBroker(store: local.store, remote: Denial())
        await #expect(throws: (any Error).self) { try await remote.authorize(input, dialog: panel) }
        try local.store.updateRegistry { $0.revoke(id: phone.deviceID) }
        await #expect(throws: (any Error).self) { try await lease.spend() }
        #expect(shown.withLock { $0 } == ["Hand off BrowserHub session handoff to Test iPhone"])
    }

    private struct Denial: RemoteApprovalGate {
        func authorizeHandoff(
            session _: String, device _: PairedMobileDevice, purpose _: String, nonce _: Data, expiresAt _: Date
        ) throws -> RemoteHandoffLease {
            throw RemoteBridgeError.approvalDenied
        }

        func consumeHandoff(leaseId _: String, parametersDigest _: String) {
            Issue.record("Spent a denied lease")
        }
    }
}
