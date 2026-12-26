import ABCDP
import ABCore
import Foundation
import HubIPC
import Synchronization

/// What the fake DevTools server does besides answering commands.
package struct FakeDevToolsBehavior: Sendable {
    package init(rejectUpgrade: Bool = false, pingAfterHandshake: [UInt8]? = nil,
                 fragmentReplies: Bool = false, closeOnVersion: Bool = false) {
        self.rejectUpgrade = rejectUpgrade
        self.pingAfterHandshake = pingAfterHandshake
        self.fragmentReplies = fragmentReplies
        self.closeOnVersion = closeOnVersion
    }

    /// Answer the upgrade request with 403.
    package var rejectUpgrade = false
    /// Send a ping with this payload right after the handshake.
    package var pingAfterHandshake: [UInt8]?
    /// Send every reply in two fragments with a ping between them.
    package var fragmentReplies = false
    /// Answer `Browser.getVersion` with a close frame instead.
    package var closeOnVersion = false
}

/// What the fake server saw.
package struct FakeDevToolsLog: Sendable {
    package var methods: [String] = []
    package var pongs: [[UInt8]] = []
    package var closeCodes: [UInt16?] = []
    package var versionRequests = 0
    package var upgrades = 0
    package var openConnections = 0
}

/// A loopback stand-in for a browser's DevTools server: `GET /json/version` and the browser WebSocket,
/// built on the codec under test in its server role.
package final class FakeDevToolsServer: Sendable {
    package var port: Int { listener.port }
    private let listener: FixtureTCP
    private let state: Log

    private init(listener: FixtureTCP, state: Log) {
        self.listener = listener
        self.state = state
    }

    package static func start(behavior: FakeDevToolsBehavior = .init()) async throws -> FakeDevToolsServer {
        let events = Log()
        let server = try await FixtureTCP.start { client, port in
            try Handler(client: client, behavior: behavior, state: events).serve(port: port)
        }
        return FakeDevToolsServer(listener: server, state: events)
    }

    package var log: FakeDevToolsLog {
        var snapshot = state.value.withLock { $0 }
        snapshot.openConnections = openConnections
        return snapshot
    }

    package var browserURL: String { "ws://127.0.0.1:\(port)/devtools/browser/fake" }
    package var methods: [String] { log.methods }
    package var openConnections: Int { listener.openConnections }
    package func dropConnections() { listener.dropConnections() }
    package func stop() async { await listener.stop() }
}

private final class Log: Sendable {
    let value = Mutex(FakeDevToolsLog())
}

private struct Handler {
    let client: FrameChannel
    let behavior: FakeDevToolsBehavior
    let state: Log

    func serve(port: Int) throws {
        var head: [UInt8] = []
        while let bytes = try client.readBytes() {
            head += bytes
            guard let length = try WebSocketHandshake.responseHeadLength(in: head) else { continue }
            guard let request = String(validating: head[..<length], as: UTF8.self) else { return }
            if request.hasPrefix("GET /json/version ") {
                state.value.withLock { $0.versionRequests += 1 }
                let url = "ws://localhost:\(port)/devtools/browser/fake"
                let body = #"{"Browser":"FakeChrome/1.0","webSocketDebuggerUrl":"\#(url)"}"#
                let status = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\n"
                    + "Content-Length: \(body.utf8.count)\r\n\r\n"
                try write(Array((status + body).utf8))
                return
            }
            try upgrade(request, rest: Array(head[length...]))
            return
        }
    }

    private func upgrade(_ request: String, rest: [UInt8]) throws {
        let keyLine = request.split(separator: "\r\n").first { $0.lowercased().hasPrefix("sec-websocket-key:") }
        guard !behavior.rejectUpgrade, let keyLine else {
            try write(Array("HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\n\r\n".utf8))
            return
        }
        let key = keyLine.dropFirst("sec-websocket-key:".count).trimmingCharacters(in: .whitespaces)
        state.value.withLock { $0.upgrades += 1 }
        let head = "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
            + "Sec-WebSocket-Accept: \(WebSocketHandshake.acceptValue(forKey: key))\r\n\r\n"
        let ping = behavior.pingAfterHandshake.map { WebSocketFrameEncoder.encode(.ping, payload: $0, mask: nil) }
        try write(Array(head.utf8) + (ping ?? []))
        var decoder = WebSocketFrameDecoder(role: .server)
        var next: [UInt8]? = rest
        while let bytes = next {
            for message in try decoder.append(bytes) {
                switch message {
                case .text(let payload): try answer(payload)
                case .pong(let payload): state.value.withLock { $0.pongs.append(payload) }
                case .close(let code, _):
                    state.value.withLock { $0.closeCodes.append(code) }
                    return
                case .binary, .ping: continue
                }
            }
            next = try client.readBytes()
        }
    }

    private func answer(_ payload: [UInt8]) throws {
        guard let command = try? JSONCoding.decode(JSONValue.self, from: payload),
            let id = command["id"], let method = command["method"]?.stringValue else { return }
        state.value.withLock { $0.methods.append(method) }
        if method == "Browser.getVersion", behavior.closeOnVersion {
            try write(WebSocketFrameEncoder.encode(.close, payload: [0x03, 0xE9], mask: nil))
            return
        }
        let result: JSONValue = switch method {
        case "Browser.getVersion":
            ["product": "FakeChrome/1.0", "protocolVersion": "1.3", "userAgent": "Mozilla/5.0 HeadlessChrome/1"]
        case "Target.createTarget": ["targetId": "page"]
        case "Target.attachToTarget": ["sessionId": "attached"]
        case "Page.getFrameTree": ["frameTree": ["frame": ["id": "frame", "loaderId": "loader"]]]
        case "Page.createIsolatedWorld": ["executionContextId": 1]
        case "Runtime.evaluate":
            ["result": ["type": "object", "value": [
                "url": "https://login.taobao.com/", "frames": ["https://login.taobao.com/"],
                "frameRects": [[15, 20, 80, 60]]
            ]]]
        default: [:]
        }
        let reply = try JSONCoding.encode(JSONValue.object(["id": id, "result": result]))
        guard behavior.fragmentReplies, reply.count > 2 else {
            try write(WebSocketFrameEncoder.encode(.text, payload: reply, mask: nil))
            return
        }
        let half = reply.count / 2
        try write(WebSocketFrameEncoder.encode(.text, payload: Array(reply[..<half]), fin: false, mask: nil))
        try write(WebSocketFrameEncoder.encode(.ping, payload: [7], mask: nil))
        try write(WebSocketFrameEncoder.encode(.continuation, payload: Array(reply[half...]), mask: nil))
    }

    private func write(_ bytes: [UInt8]) throws {
        try client.writeBytes(Data(bytes))
    }
}
