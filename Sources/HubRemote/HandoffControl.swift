import ABCore
import ABRemote
package import Foundation

/// The two private browserctl/control requests. Only the app looks up the paired device
/// and derives the approval digest. The client cannot supply a prompt, a digest or a scope.
package enum HandoffControl: Sendable, Equatable {
    package enum Word: String, Sendable {
        case authorize = "handoff authorize"
        case consume = "handoff consume"
    }

    package struct Authorization: Sendable, Equatable {
        package let session: String
        package let deviceID: UUID
        package let signingKey: Data
        package let nonce: Data
        package let expiresAt: Date
    }

    case authorize(Authorization)
    case consume(leaseID: String)

    package var word: Word {
        switch self {
        case .authorize: .authorize
        case .consume: .consume
        }
    }

    /// All fields are strings, with decimal Unix seconds for the expiry, as in the approval digest.
    package var parameters: [String: String] {
        switch self {
        case .authorize(let value):
            ["word": word.rawValue, "session": value.session, "deviceID": value.deviceID.uuidString,
             "signingKey": value.signingKey.base64EncodedString(), "nonce": value.nonce.base64EncodedString(),
             "purpose": RemoteSudoApprovalClient.purpose,
             "expiresAt": String(Int64(value.expiresAt.timeIntervalSince1970))]
        case .consume(let leaseID):
            ["word": word.rawValue, "leaseID": leaseID]
        }
    }

    package init?(_ params: [String: Any]) {
        guard let fields = params as? [String: String], let name = fields["word"], let operation = Word(rawValue: name)
        else { return nil }
        switch operation {
        case .authorize:
            guard let session = fields["session"], (try? SessionID(session)) != nil,
                  let id = fields["deviceID"].flatMap(UUID.init(uuidString:)),
                  let key = fields["signingKey"].flatMap({ Data(base64Encoded: $0) }), key.count == 65,
                  let nonce = fields["nonce"].flatMap({ Data(base64Encoded: $0) }),
                  nonce.count == RemoteCrypto.nonceLength,
                  let expiry = Self.expiry(fields["expiresAt"]) else { return nil }
            self = .authorize(.init(session: session, deviceID: id, signingKey: key, nonce: nonce, expiresAt: expiry))
        case .consume:
            guard let lease = fields["leaseID"], !lease.isEmpty else { return nil }
            self = .consume(leaseID: lease)
        }
        guard parameters == fields else { return nil }
    }

    private static func expiry(_ text: String?) -> Date? {
        guard let text, let seconds = Int64(text), (1...253_402_300_799).contains(seconds) else { return nil }
        return Date(timeIntervalSince1970: Double(seconds))
    }

    package enum Answer: Sendable, Equatable {
        case authorized(leaseID: String, expiresAt: Date)
        case consumed(leaseID: String)

        package var result: [String: String] {
            switch self {
            case let .authorized(id, expiry): ["leaseID": id, "expiresAt": String(Int64(expiry.timeIntervalSince1970))]
            case .consumed(let id): ["consumed": id]
            }
        }
    }

    func request() throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0", "method": "browserctl/control", "id": word.rawValue, "params": parameters
        ])
    }

    func answer(_ data: Data) throws -> Answer {
        let invalid = RemoteSudoError.malformedResponse("GestureHub did not confirm the handoff")
        guard let reply = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              reply.count == 3, reply["jsonrpc"] as? String == "2.0", reply["id"] as? String == word.rawValue,
              let result = reply["result"] as? [String: String] else { throw invalid }
        let answer: Answer
        switch self {
        case .authorize:
            guard let id = result["leaseID"], !id.isEmpty, let expiry = Self.expiry(result["expiresAt"]) else {
                throw invalid
            }
            answer = .authorized(leaseID: id, expiresAt: expiry)
        case .consume(let id): answer = .consumed(leaseID: id)
        }
        guard result == answer.result else { throw invalid }
        return answer
    }
}
