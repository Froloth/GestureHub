import ABClient
import ABCore
import ABPortal
import ABSystem
import AutomatedChromeCLI
import BrowserKit
import Foundation
import GestureKit
import HubCatalog
import HubCore
import HubIPC
import HubMCP
import HubRemote
import Synchronization

private struct BrowserDial: Sendable {
    let isolated: Bool
    var isPortal = false
    private let cure = "Browser control requires a login session. Quit and reopen GestureHub."

    /// What the client says, or nil outside a complete app.
    private func prepared(starts: Bool, tool: Bool) throws -> (AppHost, Hello)? {
        let binary = try ClientImage.executable()
        let app = binary.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        guard app.pathExtension == "app", let bundle = Bundle(url: app), let version = ClientImage.version(at: app),
              isolated || bundle.bundleIdentifier != "dev.gesturehub.GestureHub.dev" else { return nil }
        let identity = SessionIdentity.detect()
        var hello = Hello(versions: Versions(app: version), owner: "browserctl")
        hello.startedAs = "browserctl"
        hello.identity.agentName = identity.agent
        hello.identity.project = identity.project
        hello.identity.sessionID = identity.session
        var browser = Hello.Browser(starts: starts)
        let env = CurrentProcess.environment
        if let pin = env["BROWSERHUB_AUTOMATED_CHROME"], !pin.isEmpty {
            browser.pin = URL(fileURLWithPath: pin).path
        }
        if tool {
            let policy = try PolicyConfig.fromEnvironment(env)
            browser.allow = policy.allowDomains
            browser.deny = policy.denyDomains
            browser.noEval = !policy.allowEval
        }
        if isPortal { browser.portal = true }
        hello.browser = browser
        return (AppHost(bundle: bundle, browser: true), hello)
    }

    private var disabled: String {
        if isolated { return "GESTUREHUB_STATE_DIR disables automatic launch. " }
        return CurrentProcess.environment["GESTUREHUB_NO_AUTO_LAUNCH"] == "1"
            ? "GESTUREHUB_NO_AUTO_LAUNCH disables automatic launch. " : ""
    }

    func open(starts: Bool, tool: Bool) throws -> FrameChannel? {
        guard let (host, hello) = try prepared(starts: starts, tool: tool) else {
            if !starts { return nil }
            throw ABError(.daemonUnreachable, cure)
        }
        do {
            if starts {
                guard let link = try host.connect(hello, wait: true)?.0 else {
                    throw ABError(.daemonUnreachable, disabled + cure)
                }
                return link
            }
            return try host.existingHost(hello)?.0
        } catch let failure as HostFailure {
            let reason = failure.message
            if !starts, ["No BrowserHub daemon runs.", "GestureHub is not answering."].contains(reason) { return nil }
            if reason.hasPrefix("Browser home ") { throw ABError(.invalidArguments, reason) }
            throw ABError(.daemonUnreachable, disabled + reason + " " + cure)
        }
    }
}

private extension BrowserDial {
    enum Service: Sendable {
        case running(FrameChannel)
        /// What happens at the next call.
        case absent(LiveState)
    }

    /// Looks for a running service. It starts neither the app nor the service.
    func look() -> Service {
        func refused(_ reason: String) -> Service {
            let text = reason.hasSuffix(".") ? String(reason.dropLast()) : reason
            return .absent(.unavailable(reason: text, cure: "Quit and reopen GestureHub."))
        }
        do {
            guard let (host, hello) = try prepared(starts: false, tool: true) else {
                return refused("Browser control requires a login session")
            }
            if let link = try host.existingHost(hello)?.0 { return .running(link) }
            guard disabled.isEmpty else {
                return .absent(.unavailable(reason: "GestureHub does not run. " + disabled.dropLast(2),
                                            cure: "The person opens GestureHub."))
            }
            return .absent(.open("the call opens GestureHub"))
        } catch let failure as HostFailure where failure.message == "No BrowserHub daemon runs." {
            return .absent(.available)
        } catch { return refused((error as? ABError)?.message ?? error.localizedDescription) }
    }

    /// While a different daemon owns the lock, the original command has default signal handling.
    /// Once we start the service, forward signals only on its own waiting connection.
    func foregroundDaemon() throws {
        if let other = try open(starts: false, tool: false) {
            defer { other.close() }
            guard try wait(other, signals: []) else { return }
        }
        signal(SIGPIPE, SIG_IGN)
        guard let link = try open(starts: true, tool: false) else { throw ChannelError.ended }
        defer { link.close() }
        _ = try wait(link, signals: [SIGINT, SIGTERM])
    }

    func wait(_ link: FrameChannel, signals: [Int32]) throws -> Bool {
        let request: [String: Any] = ["jsonrpc": "2.0", "id": 1, "method": "browserctl/control",
                                      "params": ["word": "wait"]]
        try link.write(JSONSerialization.data(withJSONObject: request), deadline: .now() + 10)
        let cancel = Data(#"{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":1}}"#.utf8)
        let sources = signals.map { number in
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
            source.setEventHandler { try? link.write(cancel, deadline: .now() + 1) }
            source.resume()
            return source
        }
        defer { for source in sources { source.cancel() } }
        // During app quit the listener can close all sessions before the service finishes its drain.
        guard let frame = try link.read() else { return false }
        let reply = try JSONDecoder().decode(HubReply.self, from: frame)
        guard let object = try JSONSerialization.jsonObject(with: reply.response) as? [String: Any],
              let result = object["result"] as? [String: Bool], let stopped = result["stopped"] else {
            throw ChannelError.invalidFrame
        }
        return stopped
    }
}

enum BrowserClient {
    @MainActor
    static func run(_ words: [String]) async -> Never {
        let engine = EngineEnvironment.shared
        let env = CurrentProcess.environment
        let isolated = engine.stateDirectoryOverride != nil || HostEnvironment.customState
        // Resolve a local home only where it is used. Metadata never reads the settings file.
        // AB validates its own command line first, so a settings error retains its JSON envelope.
        let state = engine.stateDirectory
        let settings: @Sendable () throws(ABError) -> BrowserSettings = { () throws(ABError) in
            do { return try BrowserSettings(state: state, isolated: isolated, override: env["BROWSERHUB_HOME"]) }
            catch let error as ABError { throw error }
            catch { throw ABError(.invalidArguments, String(describing: error)) }
        }
        let dial = BrowserDial(isolated: isolated)
        let relay = BrowserRelay(dial: dial, settings: settings)
        let route = DaemonRoute.hosted(home: { () throws(ABError) in try settings().home.folder.path },
                                       dial: { try dial.open(starts: $0, tool: false) })
        await DaemonRoute.$current.withValue(route) {
            await browserMain(
                words, retiredError: { retiredEnvironmentError(env) },
                help: { BrowserHelp.page($0) },
                native: {
                    do { runNativeHost(arguments: ["browserctl"] + words, home: try settings().home) }
                    catch { fail(error, status: 2) }
                },
                remote: { arguments in
                    await RemoteCLI.run(arguments) { try await BrowserHandoffLink.open(dial) }
                },
                portal: { words in
                    let window = BrowserDial(isolated: isolated, isPortal: true)
                    return PortalApp.run(arguments: words, ask: PortalAsk { try window.open(starts: false, tool: false) })
                },
                daemon: {
                    if let retired = retiredEnvironmentError(env) { fail(ABError(.invalidArguments, retired), status: 2) }
                    do {
                        try dial.foregroundDaemon()
                        exit(0)
                    } catch { fail(error, status: 10) }
                },
                status: {
                    do { return try relay.control("status", starts: false) }
                    catch { fail(error, status: 10) }
                },
                mcp: { relay.serve() },
                automated: { await AutomatedChromeCLI.run($0) },
                call: relay.terminal)
        }
    }

    static func fail(_ error: any Error, status: Int32) -> Never {
        let message = (error as? ABError)?.message ?? String(describing: error)
        FileHandle.standardError.write(Data(("error: " + message + "\n").utf8))
        exit((error as? ABError)?.code == .invalidArguments ? 2 : status)
    }
}

/// Only the terminal or one stdio worker issues calls. The stdin reader may cancel one or close the connection.
private final class BrowserRelay: Sendable {
    private let dial: BrowserDial
    private let channel = Mutex<FrameChannel?>(nil)
    private let settings: Settings
    typealias Settings = @Sendable () throws(ABError) -> BrowserSettings

    init(dial: BrowserDial, settings: @escaping Settings) {
        self.dial = dial
        self.settings = settings
    }

    func control(_ word: String, starts: Bool, arguments: [String: Any]? = nil) throws -> [String: Any]? {
        var params: [String: Any] = ["word": word]
        params["arguments"] = arguments
        return try request(["jsonrpc": "2.0", "id": 1, "method": "browserctl/control", "params": params],
                           starts: starts, tool: word == "terminal")
    }

    func terminal(_ arguments: [String: Any]) -> [String: Any] {
        do {
            if let result = try control("terminal", starts: true, arguments: arguments) {
                if !CommandLine.arguments.contains("--batch"),
                   (result["structuredContent"] as? [String: Any])?["kind"] as? String == "invalidArguments",
                   let message = (result["content"] as? [[String: Any]])?.first?["text"] as? String {
                    BrowserClient.fail(ABError(.invalidArguments, message), status: 2)
                }
                return result
            }
        } catch let error as ABError where error.code == .invalidArguments {
            if !CommandLine.arguments.contains("--batch") { BrowserClient.fail(error, status: 2) }
            return failure(error)
        } catch { return failure(error) }
        return failure(ChannelError.ended)
    }

    private func request(_ request: [String: Any], starts: Bool, tool: Bool) throws -> [String: Any]? {
        let link: FrameChannel
        if let current = channel.withLock({ $0 }), !current.disconnected { link = current }
        else {
            guard let opened = try dial.open(starts: starts, tool: tool) else { return nil }
            link = opened
            channel.withLock { $0 = link }
        }
        do {
            try link.write(JSONSerialization.data(withJSONObject: request), deadline: .now() + 10)
            guard let data = try link.read() else { throw ChannelError.ended }
            let reply = try JSONDecoder().decode(HubReply.self, from: data)
            guard let object = try JSONSerialization.jsonObject(with: reply.response) as? [String: Any],
                  let result = object["result"] as? [String: Any] else { throw ChannelError.invalidFrame }
            return result
        } catch {
            link.close()
            throw error
        }
    }

    // MARK: help

    private let helps = DispatchQueue(label: "browserctl.help", qos: .userInitiated)
    private let patience = Patience()

    /// The running service answers. Without one this client says what it sees itself, and what a call would do.
    private func help(_ arguments: [String: Any]) -> [String: Any] {
        let found = patience.ask("service") { [dial] in dial.look() }
        guard case .running(let link)? = found else {
            guard case .absent(let state)? = found else { return local(arguments, nil, .open("GestureHub did not answer yet")) }
            return local(arguments, [], state)
        }
        defer { link.close() }
        let request: [String: Any] = ["jsonrpc": "2.0", "id": 1, "method": "tools/call",
                                      "params": ["name": "help", "arguments": arguments]]
        guard let data = try? JSONSerialization.data(withJSONObject: request),
              (try? link.write(data, deadline: .now() + 1)) != nil, let frame = try? link.read(deadline: .now() + 5),
              let reply = try? JSONDecoder().decode(HubReply.self, from: frame),
              let object = try? JSONSerialization.jsonObject(with: reply.response) as? [String: Any],
              let result = object["result"] as? [String: Any] else {
            return local(arguments, nil, .open("the browser service did not answer yet"))
        }
        return result
    }

    private func local(_ arguments: [String: Any], _ sessions: [BackendSessionRow]?, _ state: LiveState) -> [String: Any] {
        var probe = BrowserProbe()
        do {
            let settings = try settings()
            let pin = CurrentProcess.environment["BROWSERHUB_AUTOMATED_CHROME"]
            let app = try? ClientImage.executable().deletingLastPathComponent().appendingPathComponent("GestureHub")
            probe = BrowserHelp.local(environment: HostEnvironment.browser.merging(settings.environment) { $1 },
                                      home: settings.home, pin: pin, executable: app?.path, patience)
            probe.service = { state }
        } catch {
            probe.service = { .unavailable(reason: error.message, cure: "Correct BROWSERHUB_HOME or the settings of GestureHub.") }
        }
        probe.sessions = { sessions }
        return BrowserHelp.answer(arguments, probe)
    }

    private func answer(_ request: [String: Any]) {
        if let reply = mcpReply(request, version: BuildIdentity.version, environment: CurrentProcess.environment,
                                help: help, call: { _ in [:] }) { emit(reply) }
    }

    private func failure(_ error: any Error) -> [String: Any] {
        let message = (error as? ABError)?.message ??
            "The BrowserHub daemon stopped during this call; it may or may not have run. Read the page before you retry."
        let effect = error is ABError ? "refused" : "unverifiable"
        return ["content": [["type": "text", "text": message]], "isError": true, "structuredContent": ["effect": effect]]
    }

    private let output = Mutex(())
    private let waiting = Mutex<[ObjectIdentifier: Set<Data>]>([:])

    // The stdin and stdout threads are synchronous. A slot stays occupied until stdout has the whole reply.
    private let slots = DispatchSemaphore(value: Hello.Browser.maxOutstanding)
    private let outstanding = DispatchGroup()

    private var hasReader: Bool {
        var item = pollfd(fd: STDOUT_FILENO, events: Int16(POLLOUT), revents: 0)
        return poll(&item, 1, 0) <= 0 || item.revents & Int16(POLLHUP | POLLERR | POLLNVAL) == 0
    }

    private func finish() {
        slots.signal()
        outstanding.leave()
    }

    private func remove(_ link: FrameChannel, id: Any?) -> Bool {
        guard let id, let key = try? JSONSerialization.data(withJSONObject: [id]) else { return false }
        return waiting.withLock { $0[ObjectIdentifier(link)]?.remove(key) != nil }
    }

    private func submit(_ data: Data, key: Data) throws {
        while slots.wait(timeout: .now() + .milliseconds(50)) == .timedOut {
            if !hasReader { channel.withLock { $0 }?.close(); exit(0) }
        }
        var handedOff = false
        defer { if !handedOff { slots.signal() } }
        let link = try mcpLink()
        let accepted = waiting.withLock { pending -> Bool in
            guard pending[ObjectIdentifier(link), default: []].insert(key).inserted else { return false }
            outstanding.enter()
            return true
        }
        guard accepted else { throw ABError(.invalidArguments, "A browser call with that ID is pending.") }
        handedOff = true
        do { try link.write(data, deadline: .now() + 10) }
        catch { lost(link) }
    }

    private func lost(_ link: FrameChannel) {
        link.close()
        let ids = waiting.withLock { $0.removeValue(forKey: ObjectIdentifier(link)) ?? [] }
        for data in ids {
            defer { finish() }
            guard let list = try? JSONSerialization.jsonObject(with: data) as? [Any], let id = list.first else { continue }
            emit(["jsonrpc": "2.0", "id": id, "result": failure(ChannelError.ended)])
        }
    }

    private func emit(_ object: [String: Any]) {
        guard let bytes = try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes]) else { return }
        output.withLock { _ in FileHandle.standardOutput.write(bytes + Data([10])) }
    }

    /// The app serializes browser calls. Stdin stays free to forward cancellation and close the socket on EOF.
    private func mcpLink() throws -> FrameChannel {
        if let link = channel.withLock({ $0 }), !link.disconnected { return link }
        guard let link = try dial.open(starts: true, tool: true) else { throw ChannelError.ended }
        channel.withLock { $0 = link }
        Thread.detachNewThread { [self] in
            defer { lost(link) }
            do {
                while let data = try link.read() {
                    try autoreleasepool {
                        let reply = try JSONDecoder().decode(HubReply.self, from: data)
                        if let object = try JSONSerialization.jsonObject(with: reply.response) as? [String: Any] {
                            if remove(link, id: object["id"]) {
                                emit(object)
                                finish()
                            }
                        }
                    }
                }
            } catch { }
        }
        return link
    }

    func serve() -> Never {
        let environment = CurrentProcess.environment
        while let line = readLine() {
            autoreleasepool {
                let data = Data(line.utf8)
                guard let request = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    emit(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "Parse error"]])
                    return
                }
                if request["method"] as? String == "notifications/cancelled" {
                    if let link = channel.withLock({ $0 }) {
                        let params = request["params"] as? [String: Any]
                        if remove(link, id: params?["requestId"]) { finish() }
                        try? link.write(data, deadline: .now() + 1)
                    }
                    return
                }
                let params = request["params"] as? [String: Any]
                if request["method"] as? String == "tools/call", params?["name"] as? String == "browser",
                   let id = request["id"] {
                    do {
                        let args = (params?["arguments"] as? [String: Any] ?? [:]).filter { !$0.key.hasPrefix("_") }
                        let routed = try applyingDefaultBackend(args, environment: environment)
                        var call = request
                        call["params"] = ["name": "browser", "arguments": routed]
                        let encoded = try JSONSerialization.data(withJSONObject: call)
                        let key = try JSONSerialization.data(withJSONObject: [id])
                        try submit(encoded, key: key)
                    } catch is BrowserError {
                        answer(request)
                    } catch { emit(["jsonrpc": "2.0", "id": id, "result": failure(error)]) }
                } else if mcpCalls("help", request) {
                    // The reader stays free for a cancellation while the service answers.
                    helps.async { [self] in autoreleasepool { answer(request) } }
                } else { answer(request) }
            }
        }
        helps.sync {}
        while hasReader && outstanding.wait(timeout: .now() + .milliseconds(50)) == .timedOut {}
        channel.withLock { $0 }?.close()
        exit(0)
    }
}

private struct BrowserHandoffLink: HandoffLink {
    let channel: FrameChannel

    static func open(_ dial: BrowserDial) async throws -> Self {
        try await blocking {
            guard let link = try dial.open(starts: false, tool: false) else { throw ChannelError.ended }
            return Self(channel: link)
        }
    }

    func exchange(_ request: Data, until deadline: Date) async throws -> Data {
        try await Self.blocking {
            let end = DispatchTime.now() + max(0, deadline.timeIntervalSinceNow)
            try channel.write(request, deadline: end)
            guard let data = try channel.read(deadline: end) else { throw ChannelError.ended }
            return try JSONDecoder().decode(HubReply.self, from: data).response
        }
    }

    func close() { channel.close() }

    // The socket may wait for the person for a full minute. Keep synchronous I/O off the cooperative pool.
    private static func blocking<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            Thread.detachNewThread { continuation.resume(with: Result(catching: body)) }
        }
    }
}
