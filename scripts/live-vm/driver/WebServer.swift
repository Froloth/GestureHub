import Foundation

/// Serves the local test page on 127.0.0.1 and keeps the event log that the page posts.
final class WebServer {
    static let port: UInt16 = 8765
    private let folder: String, lock = NSLock()
    private var socketHandle: Int32 = -1, log: [JSON] = []
    var url: String { "http://127.0.0.1:\(WebServer.port)/index.html" }

    init(folder: String) throws {
        self.folder = folder
        socketHandle = socket(AF_INET, SOCK_STREAM, 0)
        var reuse: Int32 = 1
        setsockopt(socketHandle, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = WebServer.port.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(socketHandle, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard bound == 0, listen(socketHandle, 32) == 0 else { throw Failure("Port \(WebServer.port) is not free") }
        let server = socketHandle
        Thread.detachNewThread { [weak self] in
            while true {
                let peer = accept(server, nil, nil)
                if peer < 0 { break }
                Thread.detachNewThread { self?.serve(peer) }
            }
        }
    }

    func stop() { close(socketHandle) }

    private func serve(_ peer: Int32) {
        defer { close(peer) }
        var data = Data(), buffer = [UInt8](repeating: 0, count: 65536)
        var head = "", body = Data()
        while true {
            let size = recv(peer, &buffer, buffer.count, 0)
            if size <= 0 { return }
            data.append(contentsOf: buffer[0..<size])
            guard let split = data.range(of: Data("\r\n\r\n".utf8)) else { continue }
            head = String(decoding: data[data.startIndex..<split.lowerBound], as: UTF8.self)
            body = data[split.upperBound...]
            let length = head.lowercased().split(separator: "\r\n").first { $0.hasPrefix("content-length:") }
                .flatMap { Int($0.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)) } ?? 0
            if body.count >= length { break }
        }
        let request = head.split(separator: " ")
        guard request.count > 1 else { return }
        var content = Data(), status = "200 OK"
        if request[0] == "POST" {
            if let entry = decode(String(decoding: body, as: UTF8.self)) { lock.withLock { log.append(entry) } }
        } else {
            let name = String(request[1].split(separator: "?").first ?? "/").split(separator: "/").last.map(String.init) ?? "index.html"
            if let file = FileManager.default.contents(atPath: folder + "/" + name) { content = file } else { status = "404 Not Found" }
        }
        var reply = Data("HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(content.count)\r\nConnection: close\r\n\r\n".utf8)
        reply.append(content)
        reply.withUnsafeBytes { _ = send(peer, $0.baseAddress, $0.count, 0) }
    }

    /// Events of one page load, after its `loaded` entry.
    func events(_ nonce: String) -> [JSON] {
        lock.withLock { log.filter { $0["nonce"] as? String == nonce } }
            .sorted { $0["seq"] as? Int ?? 0 < $1["seq"] as? Int ?? 0 }
    }
    func loaded(_ nonce: String) -> Bool { events(nonce).contains { $0["type"] as? String == "loaded" } }
    func values(_ nonce: String) -> [String: String] { events(nonce).last?["values"] as? [String: String] ?? [:] }
    func count(_ nonce: String, _ type: String, _ target: String) -> Int {
        events(nonce).filter { $0["type"] as? String == type && $0["target"] as? String == target }.count
    }
}
