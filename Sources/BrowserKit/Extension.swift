// The extension engine: the user's own Chrome through the BrowserHub extension and its native messaging host.
// Moved from mac-pilot 6965390 mac-cu-src/Browser.swift `ChromeExtension` (see THIRD_PARTY_NOTICES.md). Page actions
// are CDPEngine's: scripts in BrowserHub's isolated world, input through Input.*, no Runtime.enable.
import Darwin
import Foundation

/// One Chrome profile's tab, reached through the socket of that profile's native host.
final class ExtensionTab: CDPTransport {
    let appName = "Google Chrome"
    var pid: pid_t? { nil }
    let socket: URL
    var world: IsolatedWorld?
    private var fd: Int32 = -1
    private var reader: BoundedLineReader?
    init(socket: URL) { self.socket = socket }
    deinit { disconnect() }

    private func disconnect() {
        if fd >= 0 { close(fd) }
        (fd, reader) = (-1, nil)
    }
    /// The open connection to the profile's host, made again when the host closed it between calls.
    private func connection() throws -> (Int32, BoundedLineReader) {
        if fd >= 0 {
            var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            if poll(&p, 1, 0) != 0 { disconnect() }
        }
        if fd < 0 {
            try validateChromeSocketPath(socket)
            let s = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
            guard s >= 0 else { throw BrowserError(.browser, "Could not make a socket.") }
            var on: Int32 = 1; setsockopt(s, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
            guard socketAddress(socket, { connect(s, $0, $1) }) == 0 else {
                close(s)
                throw BrowserError(.browser, "The Chrome profile of the BrowserHub extension disconnected. Check that Chrome is open with that profile.")
            }
            if let peer = refusal(of: s, host: executablePath(of: getpid())) {
                close(s)
                throw BrowserError(.refused, "The Chrome extension host is not from this bundle: \(peer).")
            }
            // A host that does not read must not hold this thread, its locks and the end of the app.
            _ = fcntl(s, F_SETFL, fcntl(s, F_GETFL) | O_NONBLOCK)
            (fd, reader) = (s, BoundedLineReader(s, limit: NativeMessaging.maxFromChrome))
        }
        return (fd, reader!)
    }

    /// One request to the extension and its answer.
    func call(_ method: String, _ params: [String: Any] = [:], timeout: Int = 30,
              poll: (inout pollfd) -> Int32 = { Darwin.poll(&$0, 1, 25) }) throws -> Any? {
        let (fd, reader) = try connection()
        let id = UUID().uuidString
        guard let request = encodeJSON(["id": id, "method": method, "params": params]) else { throw BrowserError(.invalidRequest, "\(method): the request is not JSON.") }
        guard request.count <= NativeMessaging.maxToChrome else {
            throw BrowserError(.invalidRequest, "\(method): the request is \(request.count) bytes; Chrome takes at most \(NativeMessaging.maxToChrome) bytes.")
        }
        let caller = BrowserContext.current
        var left = false
        /// Waits in short steps, so the end of the caller is seen while Chrome works.
        func ready(_ event: Int32, until limit: Date) -> Bool {
            while !left, Date() < limit {
                var p = pollfd(fd: fd, events: Int16(event), revents: 0)
                if poll(&p) > 0 { return true }
                left = caller.cancelled()
            }
            return false
        }
        /// The host acts only on a whole line. A request that stops half way ends with the connection.
        func write(_ line: Data) -> Bool {
            let limit = Date(timeIntervalSinceNow: Double(timeout))
            var rest = line[...]
            while !rest.isEmpty {
                left = left || caller.cancelled()
                guard ready(POLLOUT, until: limit) else { return false }
                if caller.cancelled() { left = true; return false }
                let count = rest.withUnsafeBytes { Darwin.write(fd, $0.baseAddress!, $0.count) }
                if count < 0, errno == EINTR || errno == EAGAIN { continue }
                guard count > 0 else { return false }
                rest = rest.dropFirst(count)
            }
            return true
        }
        try caller.checkConnected()
        guard write(request + Data([0x0a])) else {
            disconnect()
            throw left ? BrowserError.connectionEnded : BrowserError(.browser, "Could not send \(method) to the BrowserHub extension.")
        }
        while let reply = reader.next(readable: { ready(POLLIN, until: Date(timeIntervalSinceNow: Double(timeout))) }) {
            guard reply.str("id") == id else { continue }
            if let error = reply.str("error") {
                let kind = reply.str("kind").flatMap(BrowserError.Kind.init(rawValue:)) ?? .browser
                var failure = BrowserError(kind, kind == .browser ? "\(method): \(error)" : error)
                if method == "cdp", params.str("method") == "Runtime.evaluate" {
                    // chrome.debugger reports the protocol error as a serialized object in Error.message.
                    let remote = (try? JSONSerialization.jsonObject(with: Data(error.utf8))) as? [String: Any]
                    failure.debuggerFailure("Runtime.evaluate", number: remote?.int("code"),
                                            reason: remote?.str("message") ?? error)
                }
                throw failure
            }
            return reply["result"]
        }
        disconnect()
        var error = left ? BrowserError.connectionEnded
            : BrowserError(.browser, "\(method): no answer from the BrowserHub extension in \(timeout) seconds.")
        error.commandDispatched = true
        throw error
    }

    func cdp(_ method: String, _ params: [String: Any]) throws -> [String: Any] {
        try call("cdp", ["method": method, "params": params]) as? [String: Any] ?? [:]
    }
    func requests() throws -> [[String: Any]] { (try call("log") as? [String: Any])?.dicts("requests") ?? [] }
    func tabs() throws -> String {
        let tabs = try call("tabs") as? [[String: Any]] ?? []
        guard !tabs.isEmpty else { return "No open tabs." }
        return "Tabs (id, * = the tab BrowserHub works on):\n" + tabs.map { "\($0["id"] ?? "")\($0.bool("current") == true ? " *" : "") \($0["title"] ?? "") — \($0["url"] ?? "")" }.joined(separator: "\n")
    }
    static func checkTab(_ id: String) throws {
        if Int(id) == nil { throw BrowserError(.invalidRequest, "tab is a tab id from the tabs action.") }
    }
    func nav(_ action: String, _ argument: String) throws {
        let (method, key) = ["open": ("open", "url"), "navigate": ("navigate", "url"), "select_tab": ("select", "tab"), "close_tab": ("close", "tab")][action] ?? (action, nil)
        if key == "tab" { try Self.checkTab(argument) }
        _ = try call(method, key.map { [$0: argument] } ?? [:])
    }
    func quit() throws { throw BrowserError(.unsupported, "BrowserHub does not close the user's browser. Use close_tab for one tab.") }
}

/// Gives the `browser` tool its extension engine: the socket of the one Chrome profile whose extension is connected,
/// or of the profile that `profile` names.
public final class ExtensionEngines {
    let section = NSRecursiveLock()
    private let folder: URL
    private var tabs: [String: ExtensionTab] = [:]
    /// Live profiles found for the socket names in `probedNames`; reused while the names stay the same.
    private var probedNames: [String]?, probedLive: [String] = []
    public init(home: BrowserHome) { folder = home.chromeSockets }

    /// Profile ids whose host answers a connection. Sockets of other profiles are only probed, never removed.
    public func liveProfiles() -> [String] { profileConnections().map(\.id) }

    /// The host serves only its own executable. A listener from an earlier installation is not usable here.
    /// A client that looks in place of its service names the executable of that service.
    public func profileConnections(service: String? = nil) -> [(id: String, compatible: Bool)] {
        let executable = service ?? executablePath(of: getpid())
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { $0.hasSuffix(".sock") }.map { String($0.dropLast(5)) }.sorted().compactMap { profile in
            guard let path = try? profileSocket(folder, profile: profile) else { return nil }
            var info = stat()
            guard lstat(path.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFSOCK else { return nil }
            let fd = socket(AF_UNIX, SOCK_STREAM, 0)
            defer { close(fd) }
            guard fd >= 0, socketAddress(path, { connect(fd, $0, $1) }) == 0 else { return nil }
            return (profile, refusal(of: fd, host: executable) == nil)
        }
    }

    func reset() {
        section.withLock {
            tabs.removeAll()
            probedNames = nil
            probedLive = []
        }
    }

    public func engine(action: String, profile: String?) throws -> CDPEngine {
        try engine(action: action, profile: profile, profileKey: "profile")
    }

    func engine(action: String, profile: String?, profileKey: String) throws -> CDPEngine {
        section.lock()
        defer { section.unlock() }
        if action == "quit" { throw BrowserError(.unsupported, "BrowserHub does not close the user's browser. Use close_tab for one tab.") }
        try validateChromeSocketPath(folder.appendingPathComponent("0123456789abcdef.sock"))
        // Probing connects to every socket, so it runs only when the socket names changed since the last probe.
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasSuffix(".sock") }.sorted()
        var live = names == probedNames ? probedLive : []
        if live.isEmpty {
            for attempt in 0..<8 {
                live = liveProfiles()
                if !live.isEmpty { break }
                if attempt < 7 { usleep(250_000) }
            }
            probedNames = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasSuffix(".sock") }.sorted()
            probedLive = live
        }
        let chosen: String
        if let profile {
            guard live.contains(profile) else {
                throw BrowserError(.invalidRequest, "No BrowserHub extension of profile \(profile) is connected. Connected profiles: \(live.isEmpty ? "none" : live.joined(separator: ", ")).")
            }
            chosen = profile
        } else if live.count == 1 {
            chosen = live[0]
        } else if live.isEmpty {
            throw BrowserError(.unsupported, "The BrowserHub Chrome extension does not answer. The user installs it once: run scripts/install-extension.sh, then chrome://extensions > Developer mode on > Load unpacked > the folder it prints. Ask the user before you change browser settings. If it is installed, it must be on, and Chrome must be open with that profile. Or use \"engine\": \"devtools\".")
        } else {
            throw BrowserError(.invalidRequest, "More than one Chrome profile has the BrowserHub extension connected: \(live.joined(separator: ", ")). Name one with browserctl --profile <id>. On the MCP browser tool set \(profileKey) to that ID.")
        }
        let socket = try profileSocket(folder, profile: chosen)
        let tab = tabs[chosen] ?? ExtensionTab(socket: socket)
        tabs[chosen] = tab
        return CDPEngine(ProbeOnFailure(tab) { [weak self] in self?.section.withLock { self?.probedNames = nil } })
    }
}

/// Forgets the probe result when a call to the host fails, so the next call looks at the sockets again.
private final class ProbeOnFailure: CDPTransport {
    let tab: ExtensionTab, forget: () -> Void
    init(_ tab: ExtensionTab, forget: @escaping () -> Void) { (self.tab, self.forget) = (tab, forget) }
    var world: IsolatedWorld? { get { tab.world } set { tab.world = newValue } }
    var appName: String { tab.appName }
    var pid: pid_t? { tab.pid }
    private func run<T>(_ body: () throws -> T) throws -> T {
        do { return try body() } catch let error as BrowserError where error.kind == .browser { forget(); throw error }
    }
    func cdp(_ method: String, _ params: [String: Any]) throws -> [String: Any] { try run { try tab.cdp(method, params) } }
    func requests() throws -> [[String: Any]] { try run { try tab.requests() } }
    func tabs() throws -> String { try run { try tab.tabs() } }
    func nav(_ action: String, _ argument: String) throws { try run { try tab.nav(action, argument) } }
    func quit() throws { try tab.quit() }
}
