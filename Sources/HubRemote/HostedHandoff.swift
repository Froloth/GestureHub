import ABRemote
package import Foundation

/// A fresh, existing-only connection for one takeover. Closing it must interrupt a blocked exchange.
package protocol HandoffLink: Sendable {
    func exchange(_ request: Data, until deadline: Date) async throws -> Data
    func close()
}

extension RemoteCLI {
    package static func run(_ arguments: [String],
                            openHandoff: @escaping @Sendable () async throws -> any HandoffLink) async -> Int32 {
        await run(arguments, hosted: HostedHandoff.factory(openHandoff))
    }
}

actor HostedHandoff: RemoteApprovalGate {
    private let link: any HandoffLink
    private var pending: RemoteHandoffLease?

    private init(_ link: any HandoffLink) { self.link = link }

    static func factory(_ open: @escaping @Sendable () async throws -> any HandoffLink) -> RemoteApprovalFactory {
        {
            let connection = try await open()
            return TakeoverApproval(gate: HostedHandoff(connection)) { connection.close() }
        }
    }

    func authorizeHandoff(
        session: String, device: PairedMobileDevice, purpose: String, nonce: Data, expiresAt: Date
    ) async throws -> RemoteHandoffLease {
        guard !device.revoked, purpose == RemoteSudoApprovalClient.purpose else {
            throw RemoteBridgeError.approvalDenied
        }
        let request = HandoffControl.authorize(.init(
            session: session, deviceID: device.id, signingKey: device.signingKey, nonce: nonce, expiresAt: expiresAt))
        guard case let .authorized(id, expiry) = try await exchange(request, until: expiresAt) else {
            throw RemoteBridgeError.approvalDenied
        }
        let digest = RemoteSudoApprovalDigest(session: session, purpose: purpose, device: device,
                                              nonce: nonce, expiresAt: expiresAt)
        let lease = RemoteHandoffLease(leaseID: id, authMethod: "hosted", parametersDigest: digest.hexDigest,
                                       expiresAt: min(expiry, expiresAt))
        pending = lease
        return lease
    }

    func consumeHandoff(leaseId: String, parametersDigest: String) async throws {
        guard let lease = pending, lease.leaseID == leaseId, lease.parametersDigest == parametersDigest else {
            throw RemoteBridgeError.approvalDenied
        }
        pending = nil
        _ = try await exchange(.consume(leaseID: leaseId), until: lease.expiresAt)
    }

    private func exchange(_ control: HandoffControl, until deadline: Date) async throws -> HandoffControl.Answer {
        guard deadline > Date() else { throw RemoteSudoError.timedOut }
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            let reply = try await link.exchange(control.request(), until: deadline)
            try Task.checkCancellation()
            return try control.answer(reply)
        } onCancel: { [link] in link.close() }
    }
}
