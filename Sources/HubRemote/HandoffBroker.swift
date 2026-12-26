import ABRemote
import ABSystem
package import Foundation

/// The app derives the device and scope from its own registry. Only an unavailable
/// development identity uses the local panel. A broker refusal always ends the request.
package struct HandoffBroker: Sendable {
    package struct Lease: Sendable {
        package let id: String
        package let expiry: Date
        package let spend: @Sendable () async throws -> Void

        package init(id: String, expiry: Date, spend: @escaping @Sendable () async throws -> Void) {
            self.id = id
            self.expiry = expiry
            self.spend = spend
        }
    }

    let store: RemoteHostStore
    let remote: (any RemoteApprovalGate)?

    init(store: RemoteHostStore, remote: any RemoteApprovalGate) {
        self.store = store
        self.remote = remote
    }

    package init(home: URL, development: Bool) {
        store = RemoteHostStore(directory: home.path)
        let path = RemoteSudoApprovalClient.defaultSocketPath(userHome: CurrentProcess.userHomeDirectory)
        remote = development ? nil : RemoteSudoApprovalClient(options: .init(path: path))
    }

    private func paired(_ input: HandoffControl.Authorization) throws -> PairedMobileDevice {
        guard let device = try store.loadRegistry().device(id: input.deviceID),
              !device.revoked, device.signingKey == input.signingKey else { throw RemoteBridgeError.approvalDenied }
        return device
    }

    package func authorize(
        _ input: HandoffControl.Authorization, dialog: @Sendable (String) async throws -> Void
    ) async throws -> Lease {
        let device = try paired(input)
        let purpose = RemoteSudoApprovalClient.purpose
        let digest = RemoteSudoApprovalDigest(session: input.session, purpose: purpose, device: device,
                                              nonce: input.nonce, expiresAt: input.expiresAt).hexDigest
        try Task.checkCancellation()
        guard let remote else {
            try await dialog(RemoteSudoApprovalClient.summary(session: input.session, device: device))
            return Lease(id: UUID().uuidString, expiry: input.expiresAt) { _ = try paired(input) }
        }
        let lease = try await remote.authorizeHandoff(session: input.session, device: device, purpose: purpose,
                                                      nonce: input.nonce, expiresAt: input.expiresAt)
        guard digest == lease.parametersDigest else { throw RemoteBridgeError.approvalDenied }
        return Lease(id: lease.leaseID, expiry: min(input.expiresAt, lease.expiresAt)) {
            _ = try paired(input)
            try Task.checkCancellation()
            try await remote.consumeHandoff(leaseId: lease.leaseID, parametersDigest: digest)
        }
    }
}
