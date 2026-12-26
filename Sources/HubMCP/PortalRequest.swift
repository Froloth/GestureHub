package import Foundation

/// `browserctl portal` asks the running app to open the window of a session. The app answers once, when the window is
/// done. The command has checked its words before it sends them.
package struct PortalRequest: Codable, Equatable, Sendable {
    private struct Params: Codable, Equatable, Sendable {
        var word = "portal"
        let words: [String]
        let isFromPerson: Bool
    }

    private var jsonrpc = "2.0"
    private var id = 1
    private var method = "browserctl/control"
    private let params: Params

    package var words: [String] { params.words }
    /// False when an agent started the command, or when the command cannot tell.
    package var isFromPerson: Bool { params.isFromPerson }

    package init(words: [String], isFromPerson: Bool) {
        params = Params(words: words, isFromPerson: isFromPerson)
    }

    /// Nil for every other message.
    package init?(_ frame: Data) {
        guard let read = try? JSONDecoder().decode(Self.self, from: frame),
              read == Self(words: read.words, isFromPerson: read.isFromPerson) else { return nil }
        self = read
    }

    package func frame() throws -> Data { try JSONEncoder().encode(self) }
}

/// How the window ended: the exit status of the command, and its line for stderr.
package struct PortalAnswer: Codable, Equatable, Sendable {
    private struct Reply: Codable {
        var jsonrpc = "2.0"
        var id = 1
        let result: PortalAnswer
    }

    package let status: Int32
    package let message: String?

    package init(status: Int32, message: String?) {
        self.status = status
        self.message = message
    }

    /// Nil when the app does not know the request or has no windows: then nothing has happened.
    package init?(_ frame: Data) throws {
        let response = try JSONDecoder().decode(HubReply.self, from: frame).response
        guard let reply = try? JSONDecoder().decode(Reply.self, from: response) else { return nil }
        self = reply.result
    }

    package func frame() throws -> Data {
        try JSONEncoder().encode(HubReply(JSONEncoder().encode(Reply(result: self))))
    }
}
