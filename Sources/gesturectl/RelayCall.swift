import Foundation
import GestureKit
import HubIPC
import HubMCP

struct RelayCall {
    let message: [String: Any]
    let id: Any
    let key: Data
    let flag: CancellationFlag

    var method: String? { message["method"] as? String }
    var metadata: Bool { method == "initialize" || method == "tools/list" }
    var tool: String? { (message["params"] as? [String: Any])?["name"] as? String }
    var isSimulator: Bool {
        method == "tools/call" && !["help", "get_app_state", "act", "tutor", "browser"].contains(tool ?? "")
    }

    func invalidBrowserOptions(_ error: String?) -> Data? {
        guard method == "tools/call", tool == "browser", let error else { return nil }
        let result: [String: Any] = ["isError": true, "content": [["type": "text", "text": error]],
                                     "structuredContent": ["kind": "invalidArguments"]]
        return GestureMCPServer.encode(["jsonrpc": "2.0", "id": id, "result": result])
    }

    var cancellation: [String: Any] {
        ["method": "notifications/cancelled", "params": ["requestId": id]]
    }
}

struct RelayAnswer: Sendable {
    let key: Data
    let reply: HubReply

    private init(_ channel: FrameChannel) throws {
        guard let data = try channel.read() else { throw ChannelError.ended }
        reply = try JSONDecoder().decode(HubReply.self, from: data)
        guard let object = try JSONSerialization.jsonObject(with: reply.response) as? [String: Any],
              let id = object["id"], !(id is NSNull) else { throw ChannelError.invalidFrame }
        key = GestureMCPServer.encode(id)
    }

    // A blocking frame read needs its own thread. Stop at the last answer so the idle
    // descriptor can cross exec, and let stdout apply backpressure one reply at a time.
    static func read(_ channel: FrameChannel, on queue: DispatchQueue, workers: DispatchGroup,
                     receive: @escaping (Result<Self, Error>) -> Bool) {
        workers.enter()
        Thread.detachNewThread {
            defer { workers.leave() }
            while autoreleasepool(invoking: {
                let answer = Result { try Self(channel) }
                return queue.sync { receive(answer) }
            }) {}
        }
    }
}

enum RelayInput {
    static func run(connected: () -> Bool, check: (Bool) -> Void, submit: ([UInt8]) -> Void) {
        var input = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
        var buffer = [UInt8](repeating: 0, count: 16384), line = [UInt8]()
        var nextCheck = DispatchTime.now()
        while connected() {
            let ready = poll(&input, 1, 1000)
            if ready < 0 && errno != EINTR { return }
            if DispatchTime.now() >= nextCheck {
                nextCheck = .now() + 1
                check(line.isEmpty)
            }
            if ready <= 0 { continue }
            let count = buffer.withUnsafeMutableBytes { read(STDIN_FILENO, $0.baseAddress, $0.count) }
            if count < 0 && errno == EINTR { continue }
            guard count >= 0 else { return }
            if count == 0 { break }
            split(buffer.prefix(count), line: &line, submit: submit)
        }
        if !line.isEmpty { submit(line) }
    }

    private static func split(_ bytes: ArraySlice<UInt8>, line: inout [UInt8], submit: ([UInt8]) -> Void) {
        for byte in bytes {
            if byte == 10 {
                submit(line)
                line.removeAll(keepingCapacity: true)
            } else { line.append(byte) }
        }
    }
}
