import Foundation
import GestureKit
import HubIPC
import HubMCP
import MacControl

enum MacClient {
    static let cure = "Mac control requires the app. Install GestureHub, then quit and reopen GestureHub."
    static func run(_ words: [String]) -> Int32 {
        signal(SIGPIPE, SIG_IGN)
        let start = MacStart(words)
        switch start {
        case .checkScreenRecording: return MacConfiguration.probe(printReply: false)
        case .help(let text):
            print(text)
            return 0
        case .wrong(let text):
            try? FileHandle.standardError.write(contentsOf: Data((text + "\n").utf8))
            return 2
        case .serve, .native, .control: break
        }
        do {
            let helper = try ClientImage.executable()
            let original = try FileIdentity(helper)
            let app = helper.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            guard app.pathExtension == "app", let bundle = Bundle(url: app), let executable = ClientImage.program(of: app),
                  let identifier = bundle.bundleIdentifier, let version = ClientImage.version(at: app) else {
                throw HostFailure.unavailable(cure)
            }
            let engine = EngineEnvironment.shared
            let custom = engine.stateDirectoryOverride != nil ||
                ProcessInfo.processInfo.environment["GESTUREHUB_STATE_DIR"]?.isEmpty == false
            guard custom || identifier != "dev.gesturehub.GestureHub.dev" else { throw HostFailure.unavailable(cure) }
            let config = MacConfiguration(application: app, resources: bundle.resourceURL ?? app, executable: executable,
                                          helper: helper, identifier: identifier,
                                          support: custom ? engine.stateDirectory.appendingPathComponent("mac-cu") : nil)
            if case .native = start { try config.nativeHost() }
            try config.configureClient()
            var hello = Hello(versions: Versions(app: version), owner: "mac-cu")
            hello.startedAs = "mac-cu"
            hello.identity.agentName = MacConfiguration.agentLabel(hello.identity.agentName)
            let relay = MacRelay(host: AppHost(bundle: bundle), hello: hello)
            if case .control(let command) = start { return try relay.command(command) }
            return try relay.serve(binary: helper, original: original, words: words)
        } catch {
            failure(error)
            return 1
        }
    }

    @discardableResult
    static func failure(_ error: Error) -> String {
        let detail = advice(error)
        try? FileHandle.standardError.write(contentsOf: Data((detail + "\n").utf8))
        return detail
    }

    /// Only a missing app needs an installation. An app that refuses says itself what helps.
    static func advice(_ error: Error) -> String {
        switch error as? HostFailure {
        case .refused(let message): message
        case .unavailable(let message) where message.hasPrefix("GestureHub is "): message + " Quit and reopen GestureHub."
        case .unavailable(let message) where !message.isEmpty && message != cure: message + ". " + cure
        default: cure
        }
    }

    static func probe() -> Int32 { MacConfiguration.probe(printReply: true) }
}

private final class MacRelay {
    private let host: AppHost
    private let hello: Hello
    private let lock = NSLock()
    private let writing = NSLock()
    private var remote: FrameChannel?
    private var welcome: Welcome?
    private var advertised: String?
    private let readers = DispatchGroup()
    private var finished = false
    private var controls: [ObjectIdentifier: [String]] = [:]
    private var pending: [ObjectIdentifier: [Data: Any]] = [:]

    init(host: AppHost, hello: Hello) {
        self.host = host
        self.hello = hello
    }

    private func connect(wait: Bool) throws -> (FrameChannel, Welcome)? {
        let result = try host.connect(hello, wait: wait)
        if wait, result == nil { throw HostFailure.unavailable(MacClient.cure) }
        return result
    }

    func command(_ command: MacCommand) throws -> Int32 {
        let link: FrameChannel
        if let output = command.absentOutput {
            guard let existing = try host.existingHost(hello) else {
                if !output.isEmpty { print(output) }
                return 0
            }
            link = existing.0
        } else {
            guard let active = try connect(wait: true) else { throw ChannelError.ended }
            link = active.0
        }
        defer { link.close() }
        try link.write(JSONSerialization.data(withJSONObject: command.request), deadline: .now() + 10)
        let limit: TimeInterval = command.word == .approve ? 390 : 45
        guard let data = try link.read(deadline: .now() + limit) else { throw ChannelError.ended }
        let reply = try JSONDecoder().decode(HubReply.self, from: data)
        guard let message = try JSONSerialization.jsonObject(with: reply.response) as? [String: Any],
              let result = message["result"] as? [String: Any], let exit = result["exit"] as? Int32,
              let output = result["stdout"] as? String, let error = result["stderr"] as? String else {
            throw ChannelError.invalidFrame
        }
        if !output.isEmpty { print(output) }
        if !error.isEmpty { FileHandle.standardError.write(Data((error + "\n").utf8)) }
        return exit
    }

    private func send(_ data: Data) {
        writing.withLock {
            guard !lock.withLock({ finished }) else { return }
            do { try FileHandle.standardOutput.write(contentsOf: data + Data([10])) }
            catch { finish() }
        }
    }

    private func send(_ object: [String: Any]) {
        if let data = try? JSONSerialization.data(withJSONObject: object) { send(data) }
    }

    private func error(_ id: Any, _ text: String, code: Int = -32000) {
        send(["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": text]])
    }

    private func key(_ id: Any) -> Data {
        (try? JSONSerialization.data(withJSONObject: [id], options: [.sortedKeys])) ?? Data()
    }

    private func finish() {
        let link = lock.withLock {
            finished = true
            return remote
        }
        link?.close()
    }

    // Responses can arrive out of order, especially when a tutor wait is outstanding.
    private func read(_ link: FrameChannel) {
        let token = ObjectIdentifier(link)
        defer {
            link.close()
            let lost = lock.withLock { () -> ([Data: Any], [String]) in
                if remote === link { remote = nil; welcome = nil }
                return (pending.removeValue(forKey: token) ?? [:], controls.removeValue(forKey: token) ?? [])
            }
            let text = "The mac-cu daemon stopped before answering; the action may already have been delivered. Check the target state before retrying."
            for id in lost.0.values { error(id, text) }
            for word in lost.1 { send(["mac-cu": word, "error": text]) }
            readers.leave()
        }
        do {
            while let frame = try link.read() {
                try autoreleasepool {
                    let reply = try JSONDecoder().decode(HubReply.self, from: frame)
                    if let msg = try JSONSerialization.jsonObject(with: reply.response) as? [String: Any] {
                        if let id = msg["id"], JSONSerialization.isValidJSONObject([id]) {
                            lock.withLock { pending[token]?[key(id)] = nil }
                        } else if let word = msg["mac-cu"] as? String {
                            lock.withLock {
                                if let index = controls[token]?.firstIndex(of: word) {
                                    controls[token]?.remove(at: index)
                                }
                            }
                        }
                    }
                    send(reply.response)
                }
            }
        } catch { return }
    }

    private func channel(metadata: Bool) throws -> (FrameChannel, Welcome)? {
        if let current = lock.withLock({ () -> (FrameChannel, Welcome)? in
            if let remote, let welcome, !remote.disconnected { return (remote, welcome) }
            return nil
        }) { return current }
        guard let (link, peer) = try connect(wait: !metadata) else { return nil }
        lock.withLock { remote = link; welcome = peer }
        readers.enter()
        Thread.detachNewThread { self.read(link) }
        return (link, peer)
    }

    private func submit(_ msg: [String: Any]) throws {
        guard JSONSerialization.isValidJSONObject(msg) else {
            let id = msg["id"] ?? NSNull()
            error(JSONSerialization.isValidJSONObject([id]) ? id : NSNull(), "Invalid Request", code: -32600)
            return
        }
        let method = msg["method"] as? String
        if let method, method == MacCommand.method || method == "browserctl/control" {
            if let id = msg["id"] { error(id, "Method not found: " + method, code: -32601) }
            return
        }
        let metadata = method == "initialize" || method == "tools/list"
        if method == "notifications/initialized" { return }
        let connection = try channel(metadata: metadata)
        let catalog = connection?.1.versions.catalog ?? hello.versions.catalog
        if let advertised, advertised != catalog {
            send(["jsonrpc": "2.0", "method": "notifications/tools/list_changed"])
            self.advertised = nil
        }
        if method == "tools/list" { advertised = catalog }
        if metadata, catalog == hello.versions.catalog {
            if let reply = MacConfiguration.metadata(msg) { send(reply) }
            return
        }
        guard let (link, _) = connection else { throw ChannelError.ended }
        // Send the parsed object. A second spelling or duplicate JSON key cannot
        // change the method between the stdio check and the host.
        let frame = try JSONSerialization.data(withJSONObject: msg)
        try lock.withLock {
            guard remote === link else { throw ChannelError.ended }
            let token = ObjectIdentifier(link)
            if let word = msg["mac-cu"] as? String, ["hello", "permissions", "status"].contains(word) {
                controls[token, default: []].append(word)
            } else if let id = msg["id"] {
                pending[token, default: [:]][key(id)] = id
            }
        }
        do { try link.write(frame, deadline: .now() + 10) }
        catch { link.close() } // The reader owns the single failure reply. Never replay a possible effect.
    }

    private func submitLine(_ line: Data) {
        autoreleasepool {
            guard let msg = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return }
            do { try submit(msg) }
            catch {
                let reason = MacClient.failure(error)
                if let id = msg["id"] { self.error(id, reason) }
                else if let command = msg["mac-cu"] { send(["mac-cu": command, "error": reason]) }
            }
        }
    }

    func serve(binary: URL, original: FileIdentity, words: [String]) throws -> Int32 {
        if let index = words.lastIndex(of: "--resume-fd"), let descriptor = words.dropFirst(index + 1).first.flatMap(Int32.init) {
            advertised = try Replacement.read(descriptor).advertised
        }
        defer { finish() }
        var input = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
        var buffer = [UInt8](repeating: 0, count: 16384)
        var line = Data()
        while !lock.withLock({ finished }) {
            let ready = poll(&input, 1, 500)
            if ready < 0 && errno != EINTR { break }
            // A reader remains registered through its last pending error. At this
            // boundary there are no buffered lines to lose and no replies to replay.
            if line.isEmpty, readers.wait(timeout: .now()) == .success,
               let current = try? FileIdentity(binary), current != original {
                try? Replacement.replace(binary, nil, nil, [], advertised)
            }
            if ready <= 0 { continue }
            let count = buffer.withUnsafeMutableBytes { Darwin.read(STDIN_FILENO, $0.baseAddress, $0.count) }
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else {
                if count == 0, !line.isEmpty { submitLine(line) }
                break
            }
            for byte in buffer.prefix(count) {
                if byte == 10 {
                    submitLine(line)
                    if lock.withLock({ finished }) { return 0 }
                    line.removeAll(keepingCapacity: true)
                } else { line.append(byte) }
            }
        }
        return 0
    }
}
