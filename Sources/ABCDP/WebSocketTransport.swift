public import ABCore
internal import HubIPC

/// CDP over a WebSocket to a browser started elsewhere with `--remote-debugging-port`.
///
/// `connect` opens the TCP connection and completes the opening handshake, so a refused upgrade fails
/// there. `run` then carries one CDP message per text frame, answers pings, and stops on a close frame.
public struct WebSocketTransport: CDPTransport {
    private let channel: FrameChannel
    private let trailing: [UInt8]
    public let url: WebSocketURL
    private let maxMessageLength: Int

    /// Connects to `url` and completes the WebSocket handshake.
    public static func connect(
        to url: WebSocketURL,
        maxMessageLength: Int = WebSocketFrameDecoder.defaultMaxMessageLength
    ) async throws(ABError) -> Self {
        let key = WebSocketHandshake.makeKey()
        let request = WebSocketHandshake.request(for: url, key: key)
        let connected: FrameChannel
        do {
            connected = try await FramedChannels.loopback(host: url.host, port: url.port)
        } catch {
            throw ABError(
                .engineError, "cannot connect to the DevTools WebSocket at \(url.authority): \(error)",
                hint: "check that the browser still runs with --remote-debugging-port=\(url.port)", retryable: true)
        }
        do {
            try await connected.sendBytes(request)
            var head: [UInt8] = []
            while let bytes = try await connected.nextBytes() {
                head.append(contentsOf: bytes)
                guard let length = try WebSocketHandshake.responseHeadLength(in: head) else { continue }
                try WebSocketHandshake.verify(responseHead: Array(head[..<length]), key: key)
                return Self(channel: connected, trailing: Array(head[length...]), url: url,
                            maxMessageLength: maxMessageLength)
            }
            throw ABError(.engineError, "the DevTools endpoint closed the connection during the WebSocket handshake")
        } catch {
            connected.close()
            throw error as? ABError
                ?? ABError(.engineError, "the WebSocket handshake with \(url.authority) failed: \(error)")
        }
    }

    public func run(
        outbound: AsyncStream<[UInt8]>,
        onFrame: @escaping @Sendable ([UInt8]) async -> Void
    ) async throws {
        defer { channel.close() }
        // Both producers await the same serialized writer. At most one frame from each can be outstanding.
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                for await message in outbound {
                    try await channel.sendBytes(Self.clientFrame(.text, message))
                }
                try await sendClose(WebSocketFrameEncoder.normalClosure)
            }
            group.addTask { try await read(onFrame: onFrame) }
            defer { group.cancelAll() }
            try await group.next()
        }
    }

    private func sendClose(_ code: UInt16) async throws {
        try await channel.sendBytes(Self.clientFrame(.close, WebSocketFrameEncoder.closePayload(code: code)))
    }

    private func read(onFrame: @Sendable ([UInt8]) async -> Void) async throws {
        var decoder = WebSocketFrameDecoder(role: .client, maxMessageLength: maxMessageLength)
        var chunk: [UInt8]? = trailing
        while let bytes = chunk {
            for message in try decoder.append(bytes) {
                switch message {
                case .text(let payload), .binary(let payload):
                    await onFrame(payload)
                case .ping(let payload):
                    try await channel.sendBytes(Self.clientFrame(.pong, payload))
                case .pong:
                    continue
                case .close(let code, _):
                    try await sendClose(code ?? WebSocketFrameEncoder.normalClosure)
                    return
                }
            }
            chunk = try await channel.nextBytes()
        }
    }

    static func clientFrame(_ opcode: WebSocketOpcode, _ payload: [UInt8]) -> [UInt8] {
        WebSocketFrameEncoder.encode(opcode, payload: payload, mask: WebSocketFrameEncoder.randomMask())
    }
}
