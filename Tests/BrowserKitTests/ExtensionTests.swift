// The extension engine without Chrome: socket paths, message limits, per-profile sockets, the relay between a fake
// extension and BrowserHub clients, and the extension files. Socket-path case of mac-pilot 6965390
// tests/browser-safety-selfcheck.swift.
import CryptoKit
import Foundation
import JavaScriptCore
import Synchronization
import Testing
@testable import BrowserKit

private let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

/// A short folder under /tmp: socket paths must stay under 100 bytes.
private func shortFolder() -> URL {
    let url = URL(fileURLWithPath: "/tmp/bht-" + UUID().uuidString.prefix(8))
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func refused(_ text: String, _ body: () throws -> Void) {
    do { try body(); Issue.record("expected a refusal containing \(text)") }
    catch { #expect("\(error)".contains(text), "\(error)") }
}

/// Chrome's side of a native host: it says hello for `profile`, then answers each request with `answer`.
private final class FakeExtension {
    private let toHost = Pipe(), fromHost = Pipe(), finished = DispatchSemaphore(value: 0)
    let relay: NativeHostRelay
    var received: [[String: Any]] = []
    private let lock = NSLock()
    private var stopped = false

    init(folder: URL, profile: String, allowedClient: String? = executablePath(of: getpid()),
         answer: @escaping ([String: Any]) -> [String: Any] = { ["result": ["method": $0["method"] ?? ""]] }) {
        relay = NativeHostRelay(input: toHost.fileHandleForReading.fileDescriptor, output: fromHost.fileHandleForWriting.fileDescriptor,
                                folder: folder, allowedClient: allowedClient)
        let relay = relay, finished = finished
        Thread { relay.run(); finished.signal() }.start()
        send(["hello": ["profile": profile]])
        let input = fromHost.fileHandleForReading.fileDescriptor
        Thread { [weak self] in
            while let header = readExactly(input, 4), let length = try? NativeMessaging.length(header), let body = readExactly(input, length),
                  let request = parseJSONDict(body) {
                guard let self else { return }
                self.lock.withLock { self.received.append(request) }
                var reply = answer(request); reply["id"] = request["id"]
                self.send(reply)
            }
        }.start()
        for _ in 0..<100 where relay.socketPath.map({ FileManager.default.fileExists(atPath: $0.path) }) != true { usleep(10_000) }
    }
    func send(_ message: [String: Any]) {
        let body = encodeJSON(message)!
        var length = UInt32(body.count).littleEndian
        // An answer that comes after `stop` has no pipe any more.
        lock.withLock {
            guard !stopped else { return }
            _ = writeAll(toHost.fileHandleForWriting.fileDescriptor, Data(bytes: &length, count: 4) + body)
        }
    }
    /// Closes Chrome's side, as when the extension disconnects, and waits for the relay to end.
    func stop() {
        lock.withLock {
            stopped = true
            try? toHost.fileHandleForWriting.close()
        }
        _ = finished.wait(timeout: .now() + 5)
        try? fromHost.fileHandleForWriting.close()
    }
}

@Suite struct ExtensionLimits {
    @Test func socketPathsMustBeUnder100Bytes() throws {
        try validateChromeSocketPath(URL(fileURLWithPath: "/" + String(repeating: "a", count: 98)))
        refused("100 bytes") { try validateChromeSocketPath(URL(fileURLWithPath: "/" + String(repeating: "가", count: 33))) }
        // The standard socket of a profile fits for a home folder name of up to 16 bytes.
        let folder = URL(fileURLWithPath: "/Users/" + String(repeating: "u", count: 16) + "/Library/Application Support/BrowserHub/chrome-sockets")
        _ = try profileSocket(folder, profile: "0123456789abcdef")
    }

    @Test func messagesToChromeStopAt1MiBAndFromChromeAt64MiB() throws {
        #expect(try NativeMessaging.frame(Data(count: NativeMessaging.maxToChrome)).count == NativeMessaging.maxToChrome + 4)
        refused("at most 1048576 bytes") { _ = try NativeMessaging.frame(Data(count: NativeMessaging.maxToChrome + 1)) }
        func header(_ n: Int) -> Data { var v = UInt32(n).littleEndian; return Data(bytes: &v, count: 4) }
        #expect(try NativeMessaging.length(header(NativeMessaging.maxFromChrome)) == NativeMessaging.maxFromChrome)
        refused("over the 67108864-byte limit") { _ = try NativeMessaging.length(header(NativeMessaging.maxFromChrome + 1)) }
        refused("over the") { _ = try NativeMessaging.length(Data([0xff, 0xff, 0xff, 0xff])) }
    }

    @Test func profileSocketsAreNamedAfterAValidProfileID() throws {
        let folder = URL(fileURLWithPath: "/tmp/s")
        #expect(try profileSocket(folder, profile: "0123456789abcdef").path == "/tmp/s/0123456789abcdef.sock")
        for bad in ["0123456789ABCDEF", "0123456789abcde", "../../../../tmp/x", "0123456789abcdeg", ""] {
            refused("16 lowercase hex digits") { _ = try profileSocket(folder, profile: bad) }
        }
    }

    @Test func chromeStartsTheHostWithTheExtensionOrigin() {
        #expect(NativeMessaging.isHostLaunch(["browserctl", "chrome-extension://mkdhchfcbldgnifojkannikdicnnakmd/", "--parent-window=0"]))
        #expect(NativeMessaging.isHostLaunch(["browserctl", "--native-host"]))
        #expect(!NativeMessaging.isHostLaunch(["browserctl", "mcp"]))
        #expect(NativeMessaging.origin == "chrome-extension://mkdhchfcbldgnifojkannikdicnnakmd/")
    }
}

@Suite(.serialized) struct ExtensionRelay {
    @Test func aClientReachesTheExtensionAndOversizedRequestsAreRefused() throws {
        let folder = shortFolder(); defer { try? FileManager.default.removeItem(at: folder) }
        let fake = FakeExtension(folder: folder, profile: "aaaaaaaaaaaaaaaa")
        defer { fake.stop() }
        let tab = ExtensionTab(socket: try profileSocket(folder, profile: "aaaaaaaaaaaaaaaa"))
        #expect((try tab.call("tabs") as? [String: Any])?["method"] as? String == "tabs")
        refused("Chrome takes at most") { _ = try tab.call("cdp", ["text": String(repeating: "x", count: NativeMessaging.maxToChrome)]) }
        #expect(fake.received.count == 1)
    }

    /// The caller leaves while Chrome works on the answer, and its next command is not sent at all.
    @Test("browser-R21 result: extension") func theExtensionHearsNothingOfACallerThatLeft() throws {
        let folder = shortFolder(); defer { try? FileManager.default.removeItem(at: folder) }
        let left = Mutex(false), release = DispatchSemaphore(value: 0)
        let fake = FakeExtension(folder: folder, profile: "dddddddddddddddd") { _ in
            left.withLock { $0 = true }
            release.wait()
            return ["result": [String: Any]()]
        }
        defer { release.signal(); fake.stop() }
        let tab = ExtensionTab(socket: try profileSocket(folder, profile: "dddddddddddddddd"))
        let context = BrowserContext(owner: "connection-1", list: .browserHub, policy: .permissive,
                                     enter: BrowserContext.standalone.enter, cancelled: { left.withLock { $0 } })
        BrowserContext.$current.withValue(context) {
            let during = #expect(throws: BrowserError.self) { _ = try tab.call("open", timeout: 20) }
            #expect(during?.code == "interrupted")
            #expect(during?.commandDispatched == true)
            let after = #expect(throws: BrowserError.self) { _ = try tab.call("open", timeout: 20) }
            #expect(after?.code == "interrupted")
            #expect(after?.commandDispatched == false)
        }
        #expect(fake.received.count == 1)
    }

    /// The socket can take the final newline, but the caller left while the writer waited for that result.
    @Test func theCallerLeavesDuringTheLastWritePoll() throws {
        let folder = shortFolder(); defer { try? FileManager.default.removeItem(at: folder) }
        let fake = FakeExtension(folder: folder, profile: "eeeeeeeeeeeeeeee")
        defer { fake.stop() }
        let tab = ExtensionTab(socket: try profileSocket(folder, profile: "eeeeeeeeeeeeeeee"))
        let left = Mutex(false)
        let context = BrowserContext(owner: "connection-1", list: .browserHub, policy: .permissive,
                                     enter: BrowserContext.standalone.enter, cancelled: { left.withLock { $0 } })
        BrowserContext.$current.withValue(context) {
            let failure = #expect(throws: BrowserError.self) {
                _ = try tab.call("open", timeout: 1) { descriptor in
                    let result = Darwin.poll(&descriptor, 1, 25)
                    if result > 0, descriptor.revents & Int16(POLLOUT) != 0 { left.withLock { $0 = true } }
                    return result
                }
            }
            #expect(failure?.code == "interrupted")
            #expect(failure?.commandDispatched == false)
        }
        #expect(fake.received.isEmpty)
    }

    /// The host stands still before it read the request, which is larger than the buffer of the socket.
    @Test(arguments: [true, false]) func aHostThatDoesNotReadHoldsNoCall(leaves: Bool) throws {
        let folder = shortFolder(); defer { try? FileManager.default.removeItem(at: folder) }
        let listener = try ProfileListener(folder: folder, profile: "eeeeeeeeeeeeeeee")
        defer { listener.close() }
        let path = listener.path, left = Mutex(false), failure = Mutex<BrowserError?>(nil), done = DispatchSemaphore(value: 0)
        let context = BrowserContext(owner: "connection-1", list: .browserHub, policy: .permissive,
                                     enter: BrowserContext.standalone.enter, cancelled: { left.withLock { $0 } })
        Thread.detachNewThread {
            BrowserContext.$current.withValue(context) {
                do { _ = try ExtensionTab(socket: path).call("open", ["text": String(repeating: "x", count: 900_000)], timeout: leaves ? 60 : 1) }
                catch { failure.withLock { $0 = error as? BrowserError } }
            }
            done.signal()
        }
        let host = accept(listener.fd, nil, nil)
        defer { close(host) }
        // The first bytes are here, so the request is on its way.
        var arrived = pollfd(fd: host, events: Int16(POLLIN), revents: 0)
        #expect(poll(&arrived, 1, 10_000) == 1)
        if leaves { left.withLock { $0 = true } }
        #expect(done.wait(timeout: .now() + 10) == .success, "the call and its locks wait for the host")
        // The host goes on. It gets no whole line, so nothing reaches Chrome.
        #expect(BoundedLineReader(host).nextLine() == nil)
        let error = failure.withLock { $0 }
        #expect(error?.commandDispatched == false)
        #expect(error?.code == (leaves ? "interrupted" : nil))
    }

    @Test func tabCommandsPassTheInstalledBackgroundChecks() throws {
        let source = try String(contentsOf: repo.appendingPathComponent("chrome-extension/background.js"), encoding: .utf8)
        let start = try #require(source.range(of: "function checkCommand"))
        let end = try #require(source.range(of: "let port ="))
        let context = try #require(JSContext())
        context.evaluateScript("""
        \(source[..<end.lowerBound])
        class Refusal extends Error {}
        const tab = {id: 1}, chrome = {tabs: {query: () => [tab], create: async () => tab, update: () => tab,
          remove() {}, goBack() {}, goForward() {}, reload() {}}, debugger: {sendCommand() {}}};
        const currentTab = async () => tab, refuseCanceled = id => id, debuggedTab = () => 1;
        const logs = new Map([[1, {requests: new Map()}]]);
        let current;
        \(source[start.lowerBound...])
        function check(request) {
          globalThis.outcome = 'pending';
          run(request.method, request.params).then(() => outcome = 'ok', e => outcome = String(e));
        }
        """)
        try #require(context.exception == nil)
        let folder = shortFolder(); defer { try? FileManager.default.removeItem(at: folder) }
        let fake = FakeExtension(folder: folder, profile: "aaaaaaaaaaaaaaaa")
        defer { fake.stop() }
        let tab = ExtensionTab(socket: try profileSocket(folder, profile: "aaaaaaaaaaaaaaaa"))
        for action in ["open", "navigate", "select_tab", "close_tab", "back", "forward", "reload"] {
            try tab.nav(action, "1")
        }
        _ = try tab.tabs()
        _ = try tab.requests()
        for method in ["Page.getFrameTree", "Page.createIsolatedWorld", "Runtime.evaluate", "Page.captureScreenshot",
                       "Network.getResponseBody", "Network.getCookies", "Input.dispatchMouseEvent", "Input.dispatchKeyEvent", "Input.insertText"] {
            _ = try tab.cdp(method, ["contextId": 1])
        }
        let check = try #require(context.objectForKeyedSubscript("check"))
        for request in fake.received {
            _ = check.call(withArguments: [request])
            #expect(context.evaluateScript("outcome")?.toString() == "ok", "\(request)")
        }
        #expect(fake.received.compactMap { $0.str("method") }.prefix(7) == ["open", "navigate", "select", "close", "back", "forward", "reload"])
        context.evaluateScript("check({method:'cdp', params:{method:'Page.getNavigationHistory'}})")
        #expect(context.evaluateScript("outcome")?.toString() != "ok")
    }

    @Test func extensionErrorsKeepTheirKind() throws {
        let folder = shortFolder(); defer { try? FileManager.default.removeItem(at: folder) }
        let fake = FakeExtension(folder: folder, profile: "bbbbbbbbbbbbbbbb") { _ in ["error": "The user stopped BrowserHub in this tab (Cancel on the debugging bar).", "kind": "refused"] }
        defer { fake.stop() }
        let tab = ExtensionTab(socket: try profileSocket(folder, profile: "bbbbbbbbbbbbbbbb"))
        do { _ = try tab.cdp("Input.dispatchMouseEvent", [:]); Issue.record("expected refusal") }
        catch let error as BrowserError { #expect(error.kind == .refused && error.message.hasPrefix("The user stopped")) }
    }

    @Test func onlyBrowserHubsOwnExecutableMayUseTheHost() throws {
        let folder = shortFolder(); defer { try? FileManager.default.removeItem(at: folder) }
        let fake = FakeExtension(folder: folder, profile: "cccccccccccccccc", allowedClient: "/Applications/Other.app/Contents/MacOS/Other")
        defer { fake.stop() }
        let tab = ExtensionTab(socket: try profileSocket(folder, profile: "cccccccccccccccc"))
        refused("refused") { _ = try tab.call("tabs") }
        #expect(fake.received.isEmpty)
    }

    @Test("browser-false-profile-arg text") func aProfileRemovesOnlyItsOwnSocket() throws {
        let home = BrowserHome(folder: shortFolder()); defer { try? FileManager.default.removeItem(at: home.folder) }
        let folder = home.chromeSockets
        let a = FakeExtension(folder: folder, profile: "aaaaaaaaaaaaaaaa"), b = FakeExtension(folder: folder, profile: "bbbbbbbbbbbbbbbb")
        let engines = ExtensionEngines(home: home)
        #expect(engines.liveProfiles() == ["aaaaaaaaaaaaaaaa", "bbbbbbbbbbbbbbbb"])
        #expect(engines.profileConnections().map(\.compatible) == [true, true])
        refused("set extension_profile to that ID") { _ = try engines.engine(action: "page", profile: nil, profileKey: "extension_profile") }
        refused("Name one with browserctl --profile <id>. On the MCP browser tool set profile to that ID.") { _ = try engines.engine(action: "page", profile: nil) }
        a.stop()
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("aaaaaaaaaaaaaaaa.sock").path))
        #expect(engines.liveProfiles() == ["bbbbbbbbbbbbbbbb"])
        refused("No BrowserHub extension of profile aaaaaaaaaaaaaaaa") { _ = try engines.engine(action: "page", profile: "aaaaaaaaaaaaaaaa") }
        // A later host of the same profile replaces the socket; the earlier one leaves the new socket alone when it ends.
        let b2 = FakeExtension(folder: folder, profile: "bbbbbbbbbbbbbbbb")
        b.stop()
        #expect(engines.liveProfiles() == ["bbbbbbbbbbbbbbbb"])
        let engine = try engines.engine(action: "tabs", profile: nil)
        #expect(try engine.tabs() == "No open tabs.")
        #expect(b2.received.count == 1 && b.received.isEmpty)
        refused("does not close the user's browser") { _ = try engines.engine(action: "quit", profile: nil) }
        b2.stop()
        #expect(engines.liveProfiles().isEmpty)
    }
}

@Suite struct ExtensionFiles {
    private func manifest() throws -> [String: Any] {
        let data = try Data(contentsOf: repo.appendingPathComponent("chrome-extension/manifest.json"))
        return try #require(parseJSONDict(data))
    }

    @Test func manifestHasTheBrowserHubKeyNameAndOnlyTheNeededPermissions() throws {
        let m = try manifest()
        #expect(m["name"] as? String == "BrowserHub")
        #expect(m["manifest_version"] as? Int == 3)
        let encoded = try #require(m["key"] as? String)
        let key = try #require(Data(base64Encoded: encoded))
        let id = String(SHA256.hash(data: key).prefix(16).flatMap { [$0 >> 4, $0 & 15] }.map { Character(UnicodeScalar(97 + $0)) })
        #expect(id == NativeMessaging.extensionID)
        #expect(id != "ifkhldnpkcfdbegecenabmnkjonmddng", "the mac-cu extension id")
        #expect(Set(m["permissions"] as? [String] ?? []) == ["debugger", "tabs", "nativeMessaging", "alarms", "storage"])
        for absent in ["host_permissions", "content_scripts", "web_accessible_resources", "externally_connectable", "optional_permissions"] {
            #expect(m[absent] == nil, "\(absent)")
        }
        #expect((m["background"] as? [String: Any])?["service_worker"] as? String == "background.js")
    }

    @Test func backgroundTalksOnlyToBrowserHubsHostAndNeverEnablesRuntime() throws {
        let js = try String(contentsOf: repo.appendingPathComponent("chrome-extension/background.js"), encoding: .utf8)
        #expect(js.contains("const HOST = '\(NativeMessaging.hostName)'"))
        #expect(!js.contains("com.kakao.mac_cu"))
        let code = js.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: "\n")
        #expect(!code.contains("Runtime.enable") && !code.contains("'Runtime'") && !code.contains("executeScript"))
        // Every protocol command CDPEngine sends is allowed, and nothing else.
        let allowed = try #require(code.range(of: #"const CDP_METHODS = new Set\(\[([^\]]*)\]\)"#, options: .regularExpression)).lowerBound
        let list = code[allowed...].prefix { $0 != ")" }
        let methods = Set(list.matches(of: try Regex(#"'([A-Za-z]+\.[A-Za-z]+)'"#)).compactMap { $0.output[1].substring.map(String.init) })
        let engine = try String(contentsOf: repo.appendingPathComponent("Sources/BrowserKit/CDPEngine.swift"), encoding: .utf8)
        let sent = Set(engine.matches(of: try Regex(#"(?:cdp|input|pair)\("([A-Za-z]+\.[A-Za-z]+)""#)).compactMap { $0.output[1].substring.map(String.init) })
        #expect(methods == sent)
    }
}
