import Foundation
import Testing
@testable import GestureAutomationServer

@Test func repeatedHubQueryKeepsFirstValue() async throws {
    let store = connectionStore(), hub = GestureWebHub(store: store)
    hub.controllerFactory = connectionController
    let status = try hub.start(port: 0, token: "fixture")
    defer { hub.stopAndWait(); try? FileManager.default.removeItem(at: store.directory) }
    for (query, code) in [("x=1&x=2", 401), ("token=no&token=fixture", 401), ("token=fixture&token=no", 200)] {
        let url = try #require(URL(string: "http://127.0.0.1:\(status.port)/api/status?\(query)"))
        let (_, response) = try await URLSession.shared.data(from: url)
        #expect((response as? HTTPURLResponse)?.statusCode == code)
    }
}

@Test func hubValidatesRequestFraming() {
    let head = "POST / HTTP/1.1\r\n"
    for bad in ["-1", "4000001", "0\r\nContent-Length: 0", "1e20", "9999999999999999999999", ""] {
        #expect(GestureWebHub.parseContentLength(head + "Content-Length: " + bad) == nil)
    }
    for header in ["Transfer-Encoding: chunked", "transfer-encoding:", "Bad Header: x", "MissingColon", "x: y\nz"] {
        #expect(GestureWebHub.parseContentLength(head + header) == nil)
    }
    #expect(GestureWebHub.parseContentLength(head + "Host: localhost") == 0)
    #expect(GestureWebHub.parseContentLength(head + "content-length: 4000000") == 4_000_000)
}

/// A header without an end is refused before the token is read, and does not grow in memory.
@Test func hubBoundsAHeaderWithoutAnEnd() throws {
    let store = connectionStore(), hub = GestureWebHub(store: store)
    hub.controllerFactory = connectionController
    let status = try hub.start(port: 0, token: "fixture")
    defer { hub.stopAndWait(); try? FileManager.default.removeItem(at: store.directory) }
    let fd = try connectedSocket(port: status.port)
    defer { close(fd) }
    // One byte over the limit: the hub has read everything when it refuses, so the answer is not lost in a reset.
    let line = "GET / HTTP/1.1\r\nX: "
    let start = Data((line + String(repeating: "a", count: 65_540 - line.utf8.count)).utf8)
    let sent = start.withUnsafeBytes { send(fd, $0.baseAddress, $0.count, 0) }
    try #require(sent == start.count)
    var bytes = [UInt8](repeating: 0, count: 12)
    let count = recv(fd, &bytes, bytes.count, 0)
    #expect(String(decoding: bytes.prefix(max(0, count)), as: UTF8.self) == "HTTP/1.1 400")
}
