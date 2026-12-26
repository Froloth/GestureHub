import Foundation
import HubCore
import HubIPC
import HubMCP
import HubServer
import Testing

@Test func catalogDisagreement() throws {
    let path = "/tmp/\(UUID().uuidString).sock"
    defer { unlink(path + ".lock") }
    let server = Versions(app: "3.10")
    var client = Versions(app: "3.9")
    client.catalog = "old"
    #expect(client.older(than: server))
    let listener = try HubListener(path: path, versions: server, verify: { _ in getpid() }, factory: { _, _ in
        [VersionArea()]
    })
    defer { listener.close() }
    let channel = try FramedChannels.connect(unixDomainSocketPath: path)
    defer { channel.close() }
    let hello = Hello(versions: client, owner: "test")
    try channel.write(JSONEncoder().encode(hello), deadline: .now() + 10)
    let frame = try #require(try channel.read(deadline: .now() + 10))
    let welcome = try JSONDecoder().decode(Welcome.self, from: frame)
    #expect(welcome.versions == server)
    #expect(welcome.refusal == nil)
    let list = try exchange(channel, #"{"method":"tools/list","id":1}"#)
    #expect(list.contains("app-list"))
    let error = try exchange(channel, #"{"method":"tools/call","id":2,"params":{"name":"missing"}}"#)
    #expect(error.contains(client.description))
    #expect(error.contains(server.description))
    let action = #"{"method":"tools/call","id":3,"params":{"name":"known","arguments":{"action":"new"}}}"#
    let refusal = try exchange(channel, action)
    #expect(refusal.contains("known.new"))
    #expect(refusal.contains(client.description))
    #expect(refusal.contains(server.description))
    client.wire = 0
    let old = try FramedChannels.connect(unixDomainSocketPath: path)
    defer { old.close() }
    try old.write(JSONEncoder().encode(Hello(versions: client, owner: "old")), deadline: .now() + 10)
    let refused = try #require(try old.read(deadline: .now() + 10))
    #expect(try JSONDecoder().decode(Welcome.self, from: refused).refusal != nil)
}

private func exchange(_ channel: FrameChannel, _ request: String) throws -> String {
    try channel.write(Data(request.utf8), deadline: .now() + 10)
    let frame = try #require(try channel.read(deadline: .now() + 10))
    let reply = try JSONDecoder().decode(HubReply.self, from: frame)
    return try #require(String(data: reply.response, encoding: .utf8))
}

private struct VersionArea: HubArea {
    func accepts(tool: String, action: String?) -> Bool { tool == "known" && action == "supported" }
    func prepare(_: Data) -> (@Sendable () -> HubReply?)? {
        { HubReply(Data("app-list".utf8)) }
    }
    func close() {}
    func shutdown(until _: DispatchTime) {}
}

@Test func oldWindowIsPreserved() {
    let client = Versions(app: "3")
    for old in [nil, Versions(app: "2.3.0")] {
        #expect(HostUpdate.decide(client: client, host: old, hasWindow: false) == .replace)
        #expect(HostUpdate.decide(client: client, host: old, hasWindow: true) == .serveLocally)
    }
    #expect(HostUpdate.decide(client: client, host: Versions(app: "4"), hasWindow: true) == .connect)
}
