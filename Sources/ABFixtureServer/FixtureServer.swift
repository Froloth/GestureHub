import Foundation
import HubIPC

public struct FixtureRequest: Sendable, Equatable {
    public var method: String
    public var uri: String
    public var path: String
    public var query: String
    public var headers: [(String, String)]
    public var body: String
    public var port: Int

    public init(
        method: String,
        uri: String,
        path: String,
        query: String = "",
        headers: [(String, String)] = [],
        body: String = "",
        port: Int
    ) {
        self.method = method
        self.uri = uri
        self.path = path
        self.query = query
        self.headers = headers
        self.body = body
        self.port = port
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.method == rhs.method && lhs.uri == rhs.uri && lhs.path == rhs.path && lhs.query == rhs.query
            && lhs.body == rhs.body && lhs.port == rhs.port
            && lhs.headers.map(\.0) == rhs.headers.map(\.0) && lhs.headers.map(\.1) == rhs.headers.map(\.1)
    }

    public func header(_ name: String) -> String? {
        let needle = name.lowercased()
        return headers.first { $0.0.lowercased() == needle }?.1
    }

    public func cookie(_ name: String) -> String? {
        guard let header = header("cookie") else { return nil }
        for part in header.split(separator: ";") {
            var trimmed = part.drop(while: \.isWhitespace)
            while trimmed.last?.isWhitespace == true {
                trimmed = trimmed.dropLast()
            }
            guard let eq = trimmed.firstIndex(of: "=") else { continue }
            if trimmed[..<eq] == name {
                return String(trimmed[trimmed.index(after: eq)...])
            }
        }
        return nil
    }
}

/// A canned HTTP response.
public struct FixtureResponse: Sendable, Equatable {
    public var status: Int
    public var contentType: String
    public var headers: [(String, String)]
    public var body: String

    public init(
        status: Int = 200,
        contentType: String = "text/html; charset=utf-8",
        headers: [(String, String)] = [],
        body: String
    ) {
        self.status = status
        self.contentType = contentType
        self.headers = headers
        self.body = body
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.status == rhs.status && lhs.contentType == rhs.contentType && lhs.body == rhs.body
            && lhs.headers.map(\.0) == rhs.headers.map(\.0) && lhs.headers.map(\.1) == rhs.headers.map(\.1)
    }
}

/// A local HTTP server for deterministic integration tests.
///
/// It listens on `127.0.0.1` with a system-chosen port. The same server answers for `localhost`,
/// which browsers treat as a different site, so pages can embed cross-site frames.
public final class FixtureServer: Sendable {
    /// Maps a request path to a response. The port is passed so pages can build absolute URLs.
    public typealias Routes = @Sendable (_ path: String, _ port: Int) -> FixtureResponse?
    public typealias RequestRoutes = @Sendable (FixtureRequest) -> FixtureResponse?

    public typealias BinaryRoutes = @Sendable (String, Int) -> (status: Int, body: [UInt8])

    public var port: Int { listener.port }
    private let listener: FixtureTCP

    private init(_ listener: FixtureTCP) {
        self.listener = listener
    }

    public static func start(handler: @escaping RequestRoutes = FixtureGatePages.handle) async throws -> FixtureServer {
        let server = try await FixtureTCP.start { client, port in
            let request = try readRequest(client, port: port)
            let response = handler(request)
                ?? FixtureResponse(status: 404, contentType: "text/plain; charset=utf-8",
                                   body: "not found: \(request.path)")
            let headers = [("Content-Type", response.contentType)] + response.headers
            try send(client, status: response.status, headers: headers, body: Array(response.body.utf8))
        }
        return FixtureServer(server)
    }

    public static func start(routes: @escaping Routes) async throws -> FixtureServer {
        try await start { request in routes(request.path, request.port) }
    }

    public static func binary(_ routes: @escaping BinaryRoutes) async throws -> FixtureServer {
        let server = try await FixtureTCP.start { client, port in
            let request = try readRequest(client, port: port)
            let response = routes(request.uri, port)
            try send(client, status: response.status, headers: [], body: response.body)
        }
        return FixtureServer(server)
    }

    public func stop() async {
        await listener.stop()
    }

    public func url(_ path: String, host: String = "127.0.0.1") -> String {
        "http://\(host):\(port)\(path)"
    }

    private static func readRequest(_ client: FrameChannel, port: Int) throws -> FixtureRequest {
        var bytes = Data()
        let marker = Data("\r\n\r\n".utf8)
        while bytes.firstRange(of: marker) == nil {
            guard bytes.count < 65536, let more = try client.readBytes() else { throw ChannelError.invalidFrame }
            bytes.append(contentsOf: more)
        }
        guard let split = bytes.range(of: marker) else { throw ChannelError.invalidFrame }
        guard let head = String(bytes: bytes[..<split.lowerBound], encoding: .utf8) else {
            throw ChannelError.invalidFrame
        }
        let lines = head.components(separatedBy: "\r\n")
        let fields = lines[0].split(separator: " ")
        guard fields.count == 3 else { throw ChannelError.invalidFrame }
        let headers = lines.dropFirst().compactMap { line -> (String, String)? in
            guard let colon = line.firstIndex(of: ":") else { return nil }
            return (String(line[..<colon]), line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces))
        }
        let length = headers.first { $0.0.lowercased() == "content-length" }?.1 ?? "0"
        guard let size = Int(length), (0...16_777_216).contains(size) else { throw ChannelError.invalidFrame }
        let end = split.upperBound + size
        while bytes.count < end {
            guard let more = try client.readBytes() else { throw ChannelError.ended }
            bytes.append(contentsOf: more)
        }
        let uri = String(fields[1])
        let parts = uri.prefix { $0 != "#" }.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        let body = String(validating: bytes[split.upperBound..<end], as: UTF8.self) ?? ""
        return FixtureRequest(method: String(fields[0]), uri: uri, path: String(parts[0]),
                              query: parts.count == 2 ? String(parts[1]) : "", headers: headers, body: body, port: port)
    }

    private static func send(_ client: FrameChannel, status: Int, headers: [(String, String)], body: [UInt8]) throws {
        var head = "HTTP/1.1 \(status) Fixture\r\nContent-Length: \(body.count)\r\n"
        for (name, value) in headers { head += "\(name): \(value)\r\n" }
        head += "Cache-Control: no-store\r\nConnection: close\r\n\r\n"
        try client.writeBytes(Data(head.utf8) + Data(body))
    }
}

public enum FixtureServerError: Error, Sendable {
    case noPort
}
