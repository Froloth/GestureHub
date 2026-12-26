import Foundation

public struct ConnectionID: Codable, Hashable, Sendable {
    private let value: UUID

    public init() {
        value = UUID()
    }

    public var string: String { value.uuidString }

    public init(from decoder: any Decoder) throws {
        value = try UUID(from: decoder)
    }

    public func encode(to encoder: any Encoder) throws {
        try value.encode(to: encoder)
    }
}

public struct ClientConnection: Sendable {
    public let id: ConnectionID
    public let pid: Int32
    public let identity: AgentIdentity

    public init(id: ConnectionID = ConnectionID(), pid: Int32, identity: AgentIdentity) {
        precondition(pid > 0)
        self.id = id
        self.pid = pid
        var client = identity
        if client.sessionID.isEmpty || client.sessionID == "pid-\(ProcessInfo.processInfo.processIdentifier)" {
            client.sessionID = "pid-\(pid)"
        }
        self.identity = client
    }
}
