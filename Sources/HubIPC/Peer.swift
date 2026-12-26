import Darwin
public import Foundation
import Security

private struct PeerError: LocalizedError {
    let stage: String
    var errorDescription: String? { "Hub peer verification failed: " + stage }
}

extension FrameChannel {
    /// Peer identity comes from the kernel. No PID or credential in the hello is trusted.
    public func verifiedPeer(executable: URL, identifier: String) throws -> Int32 {
        try Self.verifiedPeer(of: input, allowing: [executable], identifier: identifier)
    }

    /// The caller supplies trusted executable URLs from its own bundle, never a path from the peer.
    public static func verifiedPeer(
        of input: Int32, allowing executables: [URL], identifier: String? = nil
    ) throws -> Int32 {
        var credentials = xucred()
        var length = socklen_t(MemoryLayout<xucred>.size)
        guard getsockopt(input, SOL_LOCAL, LOCAL_PEERCRED, &credentials, &length) == 0,
              credentials.cr_uid == geteuid() else { throw PeerError(stage: "user") }
        var token = audit_token_t()
        length = socklen_t(MemoryLayout<audit_token_t>.size)
        guard getsockopt(input, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &length) == 0,
              length == MemoryLayout<audit_token_t>.size else { throw PeerError(stage: "audit token") }
        let attributes = [kSecGuestAttributeAudit as String: withUnsafeBytes(of: token) { Data($0) }]
        var guest: SecCode?
        var peer: SecStaticCode?
        let status = SecCodeCopyGuestWithAttributes(nil, attributes as CFDictionary, [], &guest)
        guard status == errSecSuccess, let guest else { throw PeerError(stage: "guest \(status)") }
        let validity = SecCodeCheckValidity(guest, [], nil)
        guard validity == errSecSuccess else { throw PeerError(stage: "signature \(validity)") }
        guard SecCodeCopyStaticCode(guest, [], &peer) == errSecSuccess, let peer else {
            throw PeerError(stage: "static code")
        }
        let accepted = executables.contains { executable in
            var own: SecStaticCode?
            guard SecStaticCodeCreateWithPath(executable as CFURL, [], &own) == errSecSuccess, let own else {
                return false
            }
            return matches(guest, peer: peer, expected: own, identifier: identifier)
        }
        guard accepted else {
            throw PeerError(stage: "expected signed \(identifier ?? "executable") from this bundle or team")
        }
        let pid = Int32(bitPattern: token.val.5)
        guard pid > 0 else { throw ChannelError.refused }
        return pid
    }

    private static func matches(_ guest: SecCode, peer: SecStaticCode,
                                expected: SecStaticCode, identifier: String?) -> Bool {
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation)
        var guestInfo: CFDictionary?
        var ownInfo: CFDictionary?
        guard SecCodeCopySigningInformation(peer, flags, &guestInfo) == errSecSuccess,
              SecCodeCopySigningInformation(expected, flags, &ownInfo) == errSecSuccess,
              let actual = guestInfo as? [String: Any], let reference = ownInfo as? [String: Any] else {
            return false
        }
        return matchesSigningInfo(actual, reference: reference, identifier: identifier) {
            var requirement: SecRequirement?
            guard SecRequirementCreateWithString("anchor apple generic" as CFString, [], &requirement) == errSecSuccess,
                  let requirement else { return false }
            return SecCodeCheckValidity(guest, [], requirement) == errSecSuccess
        }
    }

    static func matchesSigningInfo(
        _ actual: [String: Any], reference: [String: Any], identifier: String?, appleAnchor: () -> Bool
    ) -> Bool {
        guard let name = reference[kSecCodeInfoIdentifier as String] as? String,
              identifier == nil || identifier == name,
              actual[kSecCodeInfoIdentifier as String] as? String == name else { return false }
        if let hash = reference[kSecCodeInfoUnique as String] as? Data,
           actual[kSecCodeInfoUnique as String] as? Data == hash { return true }
        guard let team = reference[kSecCodeInfoTeamIdentifier as String] as? String, !team.isEmpty,
              actual[kSecCodeInfoTeamIdentifier as String] as? String == team else { return false }
        return appleAnchor()
    }
}
