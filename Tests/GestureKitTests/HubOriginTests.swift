import Foundation
import Testing
@testable import GestureAutomationServer

@Test func hubChecksOriginWithAndWithoutAToken() async throws {
    for secured in [false, true] {
        let store = connectionStore(), hub = GestureWebHub(store: store)
        hub.controllerFactory = connectionController
        let status = try hub.start(port: 0, token: secured ? "fixture" : nil)
        defer { hub.stopAndWait(); try? FileManager.default.removeItem(at: store.directory) }
        let address = "http://127.0.0.1:\(status.port)"
        for origin in ["https://another.example", "null", address, ""] {
            var request = URLRequest(url: try #require(URL(string: address + "/api/link")))
            request.httpMethod = "POST"
            request.httpBody = Data("{}".utf8)
            if !origin.isEmpty { request.setValue(origin, forHTTPHeaderField: "Origin") }
            if secured { request.setValue("fixture", forHTTPHeaderField: "X-GestureHub-Token") }
            let (_, response) = try await URLSession.shared.data(for: request)
            #expect((response as? HTTPURLResponse)?.statusCode == (secured || origin.isEmpty || origin == address ? 200 : 403))
        }
        #expect(GestureWebHub.acceptsHost(nil, origin: nil, requiresToken: secured))
        #expect(GestureWebHub.acceptsHost(nil, origin: address, requiresToken: secured) == secured)
        for host in ["localhost", "127.0.0.1:42", "[::1]:8080"] {
            #expect(GestureWebHub.acceptsHost(host, origin: nil, requiresToken: secured))
        }
        #expect(GestureWebHub.acceptsHost("internal.example", origin: nil, requiresToken: secured) == secured)
    }
}

@Test func localHubAcceptsLoopbackHosts() {
    func accepts(_ host: String?, _ origin: String?) -> Bool {
        GestureWebHub.acceptsHost(host, origin: origin, requiresToken: false)
    }
    for host in ["localhost", "127.0.0.1:42", "[::1]:8080", "LOCALHOST:80"] {
        #expect(accepts(host, "http://" + host) && accepts(host, "https://" + host) && accepts(host, nil))
        #expect(!accepts(host, "null") && !accepts(host, "http://another.example"))
    }
    #expect(!accepts("localhost:80", "http://127.0.0.1:80"))
    for host in ["localhost.example", "localhost.", "127.0.0.1:65536", "localhost:", "localhost:80,example", ""] {
        #expect(!accepts(host, nil))
    }
    #expect(accepts(nil, nil))
    #expect(!accepts(nil, "null"))
}

/// The whole way over HTTP: `Host` and `Origin` of the request, and a header that comes twice.
@Test(arguments: [
    ("GET", "Host: localhost", 200), ("GET", "Host: internal.example", 403), ("GET", "Host: localhost\r\nOrigin: null", 200),
    ("GET", "Origin: null", 403), ("GET", "Host: localhost\r\nHost: internal.example", 400),
    ("POST", "Host: localhost\r\nOrigin: http://localhost", 404), ("POST", "Host: localhost\r\nOrigin: null", 403),
    ("POST", "Host: localhost\r\nOrigin: http://internal.example", 403), ("POST", "Host: internal.example", 403)
]) func hubWithoutATokenChecksTheRequest(_ method: String, _ headers: String, _ code: Int) throws {
    let store = connectionStore(), hub = GestureWebHub(store: store)
    hub.controllerFactory = connectionController
    defer { hub.stopAndWait(); try? FileManager.default.removeItem(at: store.directory) }
    let fd = try connectedSocket(port: hub.start(port: 0).port)
    defer { close(fd) }
    // A POST to a path that only GET has changes nothing.
    let request = Data("\(method) /api/status HTTP/1.1\r\n\(headers)\r\n\r\n".utf8)
    let sent = request.withUnsafeBytes { send(fd, $0.baseAddress, $0.count, 0) }
    try #require(sent == request.count)
    var bytes = [UInt8](repeating: 0, count: 12)
    let count = recv(fd, &bytes, bytes.count, 0)
    #expect(String(decoding: bytes.prefix(max(0, count)), as: UTF8.self) == "HTTP/1.1 \(code)")
}

/// A connection to a hub of this Mac. The caller closes it.
func connectedSocket(port: UInt16) throws -> Int32 {
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    try #require(fd >= 0)
    var enabled: Int32 = 1, timeout = timeval(tv_sec: 5, tv_usec: 0)
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size))
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    var address = sockaddr_in()
    address.sin_family = sa_family_t(AF_INET)
    address.sin_port = port.bigEndian
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    let result = withUnsafePointer(to: &address) { pointer in
        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
    }
    if result != 0 { close(fd) }
    try #require(result == 0)
    return fd
}

/// The listener has already accepted the stream, but the request arrives after stop.
@Test(arguments: [false, true]) func stoppedHubRejectsAcceptedStream(restart: Bool) throws {
    let store = connectionStore(), hub = GestureWebHub(store: store)
    defer { hub.stopAndWait(); try? FileManager.default.removeItem(at: store.directory) }
    let accepted = DispatchSemaphore(value: 0)
    hub.controllerFactory = connectionController
    hub.didAcceptConnection = { accepted.signal() }
    let status = try hub.start(port: 0, token: "private")
    let fd = try connectedSocket(port: status.port)
    defer { close(fd) }
    try #require(accepted.wait(timeout: .now() + 5) == .success)
    hub.stop()
    if restart { _ = try hub.start(port: 0) }
    let request = Data("GET /api/status HTTP/1.1\r\nHost: localhost\r\n\r\n".utf8)
    let sent = request.withUnsafeBytes { send(fd, $0.baseAddress, $0.count, 0) }
    try #require(sent == request.count)
    var byte: UInt8 = 0
    let received = recv(fd, &byte, 1, 0)
    #expect(received == 0 || (received == -1 && errno == ECONNRESET))
}

@Test func hubFramePolicyAndLinkLifetime() async throws {
    for raw in ["expired", "garbageh", "NaN", "inf", "1e308d"] {
        #expect(GestureWebHub.parseTTL(raw) == 1800)
    }
    #expect(GestureWebHub.parseTTL("1 h") == 3600)
    #expect(GestureWebHub.parseTTL("30m") == 1800)
    let hub = try WebReviewTests.Hub()
    for suffix in ["/", "/?token=fixture"] {
        let url = try #require(URL(string: "http://127.0.0.1:\(hub.server.status.port)" + suffix))
        let (_, response) = try await URLSession.shared.data(from: url)
        #expect((response as? HTTPURLResponse)?.value(forHTTPHeaderField: "X-Frame-Options") == "DENY")
    }
    try hub.store.protect(udid: "SIM-A", note: nil)
    let reply = try await hub.call("action", #"{"op":"tap","udid":"sim-a","x":0.4,"y":0.5}"#)
    #expect(reply.0 == 403 && reply.1.contains("protected"))
    #expect(try hub.server.controller(for: "sim-a") === hub.server.controller(for: "SIM-A"))
}
