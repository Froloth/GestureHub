import Foundation

/// One persistent MCP client process: one JSON line out for each request, replies matched by id.
final class Client {
    /// Every answer of the step, and those that say that the end of an act put an app back.
    final class Answers: @unchecked Sendable {
        private let lock = NSLock()
        private var all = 0, again = 0, not = 0
        func count(_ line: String) {
            lock.withLock {
                all += 1
                if line.contains("is in front again") { again += 1 }
                if line.contains("did not come back to the front") { not += 1 }
            }
        }
        var line: String { lock.withLock { "@answers all \(all), in front again \(again), did not come back \(not)" } }
    }
    static let answers = Answers()
    struct Reply {
        let body: JSON
        var result: JSON { body["result"] as? JSON ?? [:] }
        var structured: JSON { result["structuredContent"] as? JSON ?? [:] }
        var effect: String { structured["effect"] as? String ?? "" }
        var isError: Bool { body["error"] != nil || result["isError"] as? Bool == true }
        var content: [JSON] { result["content"] as? [JSON] ?? [] }
        var text: String {
            if let error = body["error"] as? JSON { return error["message"] as? String ?? "rpc error" }
            return content.compactMap { $0["text"] as? String }.joined(separator: "\n")
        }
        /// The number of the element whose line holds `marker`, for example `id="count"`.
        func element(_ marker: String) throws -> Int {
            for line in text.split(separator: "\n") where line.contains(marker) {
                let words = line.trimmingCharacters(in: .whitespaces).split(separator: " ")
                if let first = words.first, let number = Int(first) { return number }
            }
            throw Failure("No element with \(marker) in: \(short(text))")
        }
    }

    struct Pending {
        let client: Client, id: Int
        var reply: Reply? { client.take(id) }
        func wait(_ timeout: Double = 60) throws -> Reply {
            var found: Reply?
            waitUntil(timeout) {
                found = client.take(id)
                return found != nil || client.ended
            }
            if let found = found ?? client.take(id) { return found }
            throw Failure("\(client.name): no reply to request \(id) within \(timeout) s")
        }
    }

    let name: String
    private let process = Process(), input = Pipe(), output = Pipe(), lock = NSLock()
    private var replies: [Int: Reply] = [:], nextID = 0, closed = false
    var pid: pid_t { process.processIdentifier }
    var ended: Bool { lock.withLock { closed } }

    init(_ name: String, _ executable: String, _ arguments: [String] = []) throws {
        self.name = name
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.currentDirectoryURL = URL(fileURLWithPath: NSHomeDirectory())
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.standardError
        try process.run()
        let reader = output.fileHandleForReading
        Thread.detachNewThread { [weak self] in
            var buffer = Data()
            while true {
                let chunk = reader.availableData
                if chunk.isEmpty { break }
                buffer.append(chunk)
                while let end = buffer.firstIndex(of: 0x0a) {
                    let line = String(decoding: buffer[buffer.startIndex..<end], as: UTF8.self)
                    buffer.removeSubrange(buffer.startIndex...end)
                    if let body = decode(line), let id = body["id"] as? Int {
                        Client.answers.count(line)
                        self?.lock.withLock { self?.replies[id] = Reply(body: body) }
                    }
                }
            }
            self?.lock.withLock { self?.closed = true }
        }
        let start = request("initialize", ["protocolVersion": "2025-06-18", "capabilities": JSON(),
                                           "clientInfo": ["name": "live-kit-" + name, "version": "1"]])
        _ = try start.wait(15)
    }

    private func take(_ id: Int) -> Reply? { lock.withLock { replies[id] } }

    private func request(_ method: String, _ parameters: JSON) -> Pending {
        nextID += 1
        let line = encode(["jsonrpc": "2.0", "id": nextID, "method": method, "params": parameters]) + "\n"
        try? input.fileHandleForWriting.write(contentsOf: Data(line.utf8))
        return Pending(client: self, id: nextID)
    }

    func send(_ tool: String, _ arguments: JSON) -> Pending {
        request("tools/call", ["name": tool, "arguments": arguments])
    }

    func call(_ tool: String, _ arguments: JSON, timeout: Double = 40) throws -> Reply {
        try send(tool, arguments).wait(timeout)
    }

    /// A call that must succeed, so that a later check does not read a refusal as evidence.
    @discardableResult
    func ok(_ tool: String, _ arguments: JSON, timeout: Double = 40) throws -> Reply {
        let reply = try call(tool, arguments, timeout: timeout)
        if reply.isError { throw Failure("\(name) \(tool) failed: \(short(reply.text))") }
        return reply
    }

    func killNow() { kill(pid, SIGKILL) }

    func close() {
        try? input.fileHandleForWriting.close()
        if !waitUntil(3, { !process.isRunning }) { kill(pid, SIGKILL) }
    }
}
