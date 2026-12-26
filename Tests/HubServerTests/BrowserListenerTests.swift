import Darwin
import Foundation
import HubIPC
import HubMCP
import HubServer
import Testing

private let rawHello = """
{"jsonrpc":"2.0","id":1,"method":"hello","params":{"protocolVersion":1,"clientBuild":"other"}}
"""
private let stop = #"{"jsonrpc":"2.0","id":2,"method":"daemon.stop"}"#

private final class BrowserFixture {
    let folder = URL(fileURLWithPath: "/tmp/hb-" + UUID().uuidString.prefix(12))
    var path: String { folder.appendingPathComponent("hub.sock").path }
    var home: URL { folder.appendingPathComponent("BrowserHub") }
    let listener: HubListener

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        listener = try HubListener(path: folder.appendingPathComponent("hub.sock").path, versions: Versions(app: "5"),
                                   verify: { _ in getpid() }, factory: { _, _ in [] })
    }

    deinit {
        listener.shutdown()
        try? FileManager.default.removeItem(at: folder)
    }

    func configure(_ home: URL, mode: Int = 0o600) throws {
        let file = folder.appendingPathComponent("browser.json")
        try JSONEncoder().encode(["home": home.path]).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: file.path)
    }

    /// The limits only end a hang: at the start of a parallel run the listener can wait seconds for a thread.
    func open(_ starts: Bool, home: String? = nil, pin: String? = nil, name: String = "browserctl")
    throws -> (FrameChannel, String?) {
        let link = try FramedChannels.connect(unixDomainSocketPath: path)
        var hello = Hello(versions: Versions(app: "5"), owner: "fixture")
        hello.startedAs = name
        hello.browserHome = home
        hello.browser = Hello.Browser(starts: starts)
        hello.browser?.pin = pin
        try link.write(JSONEncoder().encode(hello), deadline: .now() + 30)
        let frame = try #require(try link.read(deadline: .now() + 30))
        let welcome = try JSONDecoder().decode(Welcome.self, from: frame)
        return (link, welcome.refusal)
    }

    func connected(_ starts: Bool = true) throws -> FrameChannel {
        let (link, refusal) = try open(starts)
        try #require(refusal == nil)
        return link
    }

    func raw(_ link: FrameChannel, _ line: String) throws -> String {
        try link.write(Data(line.utf8))
        let answer = try #require(try link.read(deadline: .now() + 30))
        return try #require(String(data: answer, encoding: .utf8))
    }

    func rpc(_ link: FrameChannel, _ line: String) throws -> String {
        try link.write(Data(line.utf8))
        let frame = try #require(try link.read(deadline: .now() + 30))
        let data = try JSONDecoder().decode(HubReply.self, from: frame).response
        return try #require(String(data: data, encoding: .utf8))
    }

    func lock(_ location: URL) throws -> Int32 {
        try FileManager.default.createDirectory(at: location, withIntermediateDirectories: true)
        let file = location.appendingPathComponent("daemon.lock")
        let descriptor = Darwin.open(file.path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        try #require(descriptor >= 0)
        return descriptor
    }
}

@Suite(.serialized) struct BrowserListenerTests {
    @Test("browser-host-start error") func existingOnlyDoesNotOpenAnArea() throws {
        let host = try BrowserFixture()
        try host.configure(host.home, mode: 0o644)
        #expect(try host.open(false).1 == "No BrowserHub daemon runs.")
        #expect(try host.open(true).1?.contains("owner-only") == true)
        #expect(!FileManager.default.fileExists(atPath: host.home.path))
        try host.configure(host.home)
        let link = try host.connected()
        defer { link.close() }
        let wrong = rawHello.replacingOccurrences(of: "Version\":1", with: "Version\":999")
        #expect(try host.raw(link, wrong).contains("quit and reopen GestureHub"))
    }

    @Test("browser-host-stop result") func stopReleasesBothLocksBeforeReplyAndRestarts() throws {
        let host = try BrowserFixture()
        let other = host.folder.appendingPathComponent("other")
        try host.configure(other)
        #expect(try host.open(false).1 == "No BrowserHub daemon runs.")
        #expect(!FileManager.default.fileExists(atPath: other.path))
        let link = try host.connected()
        defer { link.close() }
        let idle = try host.connected(false)
        defer { idle.close() }
        let first = try host.lock(host.home)
        let second = try host.lock(other)
        defer { close(first); close(second) }
        #expect(flock(first, LOCK_EX | LOCK_NB) != 0)
        #expect(flock(second, LOCK_EX | LOCK_NB) != 0)
        #expect(try host.raw(link, rawHello).contains("daemonBuild"))
        #expect(try host.raw(link, stop).contains("result"))
        #expect(try idle.read(deadline: .now() + 1) == nil)
        #expect(flock(first, LOCK_EX | LOCK_NB) == 0)
        #expect(flock(second, LOCK_EX | LOCK_NB) == 0)
        #expect(try host.open(false).1 == "No BrowserHub daemon runs.")
        #expect(try host.open(true).1?.contains("daemon.lock") == true)
        flock(second, LOCK_UN)
        #expect(try host.open(true).1?.contains("daemon.lock") == true)
        flock(first, LOCK_UN)
        let next = try host.connected()
        defer { next.close() }
        #expect(try host.raw(next, rawHello).contains("daemonBuild"))
    }

    @Test("browser-host-settings error") func settingsAndAliases() throws {
        let host = try BrowserFixture()
        try host.configure(host.home, mode: 0o644)
        #expect(try host.open(true).1?.contains("owner-only") == true)
        let outside = host.folder.deletingLastPathComponent()
        try host.configure(outside)
        #expect(try host.open(true).1?.contains("inside") == true)
        try host.configure(host.home)
        let link = try host.connected()
        defer { link.close() }
        let alias = host.folder.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: host.home)
        #expect(try host.open(false, home: alias.path).1 == nil)
        #expect(try host.open(false, home: outside.path).1?.contains(host.home.lastPathComponent) == true)
        #expect(try host.open(false, pin: "/no/browser").1 == nil)
    }

    @Test func closedPrivateMethods() throws {
        let host = try BrowserFixture()
        let link = try host.connected()
        defer { link.close() }
        let method = #"{"jsonrpc":"2.0","id":3,"method":"browserctl/control","params":"#
        let status = method + #"{"word":"status"}}"#
        #expect(try host.rpc(link, status).contains("holders"))
        #expect(try host.rpc(link, method + #"{"word":"status","extra":1}}"#).contains("-32602"))
        #expect(try host.rpc(link, method + #"{"word":"batch"}}"#).contains("-32602"))
        #expect(try host.rpc(link, #"{"id":4,"method":"mac-cu/control"}"#).contains("-32601"))
        let (other, _) = try host.open(false, name: "gesturectl")
        defer { other.close() }
        #expect(try host.rpc(other, status).contains("-32601"))
    }

    @Test func rawLimitSurvivesReadAhead() throws {
        let host = try BrowserFixture()
        let link = try host.connected()
        defer { link.close() }
        try link.writeBytes(Data((rawHello + "\n" + stop + "\n").utf8))
        let first = try #require(try link.read(deadline: .now() + 5))
        let second = try #require(try link.read(deadline: .now() + 7))
        #expect(String(data: first, encoding: .utf8)?.contains("daemonBuild") == true)
        #expect(String(data: second, encoding: .utf8)?.contains("result") == true)
        let next = try host.connected()
        defer { next.close() }
        _ = try host.raw(next, rawHello)
        try? next.write(Data(repeating: 65, count: 16 * 1024 * 1024 + 1), deadline: .now() + 10)
        do {
            let answer = try next.read(deadline: .now() + 5)
            #expect(answer == nil)
        } catch ChannelError.system { }
    }
}
