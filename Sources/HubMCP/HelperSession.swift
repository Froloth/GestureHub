public import HubCore

public struct HelperSession: Codable, Sendable {
    public let hello: Hello
    public let pid: Int32
    public let token: String
    public let connection: ConnectionID

    public init(hello: Hello, client: ClientConnection, token: String) {
        self.hello = hello
        pid = client.pid
        connection = client.id
        self.token = token
    }
}
