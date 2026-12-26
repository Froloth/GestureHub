import Darwin
import Foundation
import Testing
@testable import GestureAutomationServer

@Test(arguments: ["stop", "restart", "split"])
func hubConnectionsEndWithTheirListener(_ scenario: String) async throws {
    let fixture = try HubFixture(HubFixtureDevice()), hub = fixture.hub
    let port = hub.status.port
    let fd = try connectedSocket(port: port)
    defer { close(fd) }
    func writePart(_ text: String) throws {
        let sent = text.withCString { Darwin.send(fd, $0, text.utf8.count, 0) }
        try #require(sent == text.utf8.count)
    }
    let line = "GET /api/devices HTTP/1.1\r\n"
    if scenario == "split" { try writePart(line) }
    // An answer on a later connection shows that the listener has accepted this one.
    let url = try #require(URL(string: "http://127.0.0.1:\(port)/api/status"))
    let (_, response) = try await URLSession.shared.data(from: url)
    try #require((response as? HTTPURLResponse)?.statusCode == 401)
    hub.stop()
    if scenario == "restart" {
        let next = try hub.start(port: 0)
        let (_, fresh) = try await URLSession.shared.data(from: #require(URL(string: next.localURL + "api/status")))
        #expect((fresh as? HTTPURLResponse)?.statusCode == 200)
    }
    try writePart((scenario == "split" ? "" : line) + "Host: localhost\r\n\r\n")
    var bytes = [UInt8](repeating: 0, count: 16)
    let n = recv(fd, &bytes, bytes.count, 0)
    let reset = n < 0 && errno == ECONNRESET
    let reply = String(decoding: bytes.prefix(max(0, n)), as: UTF8.self)
    #expect(n == 0 || reset, "Expected a closed connection, got \(reply)")
}

@Test func linksEndWithTheListenerThatAuthorizedThem() async throws {
    let device = HubFixtureDevice()
    let fixture = try HubFixture(device), hub = fixture.hub
    // The name lookup runs between the authorization and the moment when the link is stored.
    hub.inventory = { [unowned hub] in
        hub.inventory = { [device] }
        _ = try? hub.start(port: 0, token: "second")
        return [device]
    }
    let link = try? hub.createScopedLink(udid: device.id)
    #expect(link == nil)
    #expect(try hub.createScopedLink(udid: device.id).udid == device.id)

    hub.inventory = { [unowned hub] in
        hub.stop()
        return [device]
    }
    let (code, data) = try await fixture.post("/api/link", Data(#"{"udid":"SOME-UDID"}"#.utf8), token: "second")
    #expect(code == 400)
    let issued = String(decoding: data, as: UTF8.self).contains("ghs_")
    #expect(!issued)
}
