import ABCore
import ABProtocol
import AutomatedChromeCLI
import BrowserKit
import Foundation
import HubCatalog
import HubCore
import HubDaemon
import HubIPC
import HubMCP
import HubRemote
import Synchronization

/// A single signed browserctl connection. The socket reader owns admission and notices EOF
/// even while an engine is waiting. Only the worker thread touches the non-Sendable session.
final class BrowserConnection: HubArea {
    let channel: FrameChannel
    let client: ClientConnection
    let hello: Hello
    let service: BrowserService
    let generation: BrowserService.Generation
    private let detached = Mutex(false)
    private struct Inbox {
        var pending: [(Data, Data)] = []
        var active: Data?
        /// Counts the frames that the worker took. A request ID can come twice, this number never.
        var call = 0
        var cancelled = false
        var closed = false
    }
    private let inbox = Mutex(Inbox())
    // Wakes the one dedicated thread that calls the synchronous, noasync BrowserSession.call.
    private let pending = DispatchSemaphore(value: 0)
    private let finished = DispatchGroup()
    private let help = DispatchQueue(label: "browser.help", qos: .userInitiated)
    private let asked = DispatchSemaphore(value: Hello.Browser.maxOutstanding)
    private let live: BrowserLive

    init(channel: FrameChannel, client: ClientConnection, hello: Hello, service: BrowserService,
         generation: BrowserService.Generation) {
        self.channel = channel
        self.client = client
        self.hello = hello
        self.service = service
        self.generation = generation
        live = BrowserLive(service: service, pin: hello.browser?.pin)
    }

    var cancelled: Bool { inbox.withLock { $0.closed || $0.cancelled } }

    func interrupt() {
        inbox.withLock { $0.closed = true; $0.pending.removeAll() }
        pending.signal()
        // Outside the lock of the inbox: the queue reads `cancelled` while it holds its own lock.
        generation.host.area.wakeWaiters()
        channel.close()
    }

    private func detach() {
        if detached.withLock({ value in defer { value = true }; return !value }) {
            generation.detach(client.id)
        }
    }

    func run(welcome: () throws -> Void) throws {
        try generation.attach(client.id) { [weak self] in self?.interrupt() }
        // A client can idle after Welcome. It must still be interrupted when this generation stops.
        var handedOff = false
        defer { if !handedOff { detach() } }
        try welcome()
        guard let first = try channel.read() else { return }
        let request = try? JSONSerialization.jsonObject(with: first) as? [String: Any]
        let method = request?["method"] as? String
        if method == "browserctl/control", let request, request.count == 4, request["jsonrpc"] as? String == "2.0",
           request["params"] as? [String: String] == ["word": "wait"], let id = request["id"] {
            detach()
            try waitForStop(id)
            return
        }
        if try servePortal(first) { return }
        finished.enter()
        handedOff = true
        if method == "hello" {
            try raw(first)
            return
        }
        Thread.detachNewThread { [self] in
            defer { detach(); finished.leave() }
            work()
        }
        defer { interrupt() }
        _ = try prepare(first)
        while let data = try channel.read() { try autoreleasepool { _ = try prepare(data) } }
    }

    private func raw(_ first: Data) throws {
        let (stream, source) = AsyncStream<Data>.makeStream(bufferingPolicy: .bufferingOldest(4))
        let worker = Task.detached { [self] in
            defer { detach(); finished.leave() }
            let stop: @Sendable () -> Bool = {
                self.detach()
                return self.service.stop(self.generation, until: .now() + 5)
            }
            await generation.host.serve(channel, frames: stream, client: client, pin: hello.browser?.pin,
                                        hooks: ({ self.cancelled }, stop))
        }
        defer { interrupt(); source.finish(); worker.cancel() }
        guard first.count <= WireLimits.maxFrameLength else { throw ChannelError.invalidFrame }
        source.yield(first)
        while let next = try channel.read(limit: WireLimits.maxFrameLength) {
            guard case .enqueued = source.yield(next) else { throw ChannelError.invalidFrame }
        }
    }

    func accepts(tool: String, action _: String?) -> Bool { tool == "browser" }

    func prepare(_ frame: Data) throws -> (@Sendable () -> HubReply?)? {
        guard let request = try JSONSerialization.jsonObject(with: frame) as? [String: Any] else {
            throw ChannelError.invalidFrame
        }
        let params = request["params"] as? [String: Any]
        if request["method"] as? String == "notifications/cancelled" {
            if let id = params?["requestId"], let key = try? JSONSerialization.data(withJSONObject: [id]) {
                let isRunning = inbox.withLock { box in
                    box.pending.removeAll { $0.1 == key }
                    if box.active == key { box.cancelled = true }
                    return box.active == key
                }
                // As in `interrupt`, outside the lock of the inbox.
                if isRunning { generation.host.area.wakeWaiters() }
            }
            return nil
        }
        guard let id = request["id"] else { return nil }
        if mcpCalls("help", request), asked.wait(timeout: .now()) == .success {
            help.async { [self] in
                defer { asked.signal() }
                answerHelp(frame)
            }
            return nil
        }
        let key = try JSONSerialization.data(withJSONObject: [id])
        let admitted = inbox.withLock { box -> Bool in
            let bytes = box.pending.reduce(frame.count) { $0 + $1.0.count }
            guard !box.closed, box.pending.count < Hello.Browser.maxOutstanding,
                  bytes <= Framing().maxFrameLength else { return false }
            box.pending.append((frame, key))
            return true
        }
        if admitted {
            pending.signal()
        } else {
            let error = ["code": -32000, "message": "The browser queue is full. Wait for a reply."] as [String: Any]
            let reply = try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": id, "error": error])
            try channel.write(JSONEncoder().encode(HubReply(reply)), deadline: .now() + 30)
        }
        return nil
    }

    /// It waits for no call of this connection. A client that does not read ends the connection, as for a call.
    private func answerHelp(_ frame: Data) {
        autoreleasepool {
            guard let request = (try? JSONSerialization.jsonObject(with: frame)) as? [String: Any],
                  let reply = mcpReply(request, version: hello.versions.app,
                                       help: { BrowserHelp.answer($0, live.probe) }, call: { _ in [:] })
            else { return }
            do {
                let data = try JSONSerialization.data(withJSONObject: reply, options: [.withoutEscapingSlashes])
                try channel.write(JSONEncoder().encode(HubReply(data)), deadline: .now() + 30)
            } catch { interrupt() }
        }
    }

    private func take() -> Data? {
        while true {
            pending.wait()
            let item = inbox.withLock { box -> (Bool, Data?) in
                guard !box.closed, !box.pending.isEmpty else { return (box.closed, nil) }
                let (data, key) = box.pending.removeFirst()
                box.active = key
                box.call += 1
                box.cancelled = false
                return (false, data)
            }
            if item.0 || item.1 != nil { return item.1 }
        }
    }

    private func work() {
        let identity = SessionIdentity(agent: hello.identity.agentName, session: hello.identity.sessionID,
                                       project: hello.identity.project, pid: client.pid,
                                       processStart: processStartTime(client.pid))
        let policy = PolicyConfig(allowDomains: hello.browser?.allow ?? [], denyDomains: hello.browser?.deny ?? [],
                                  allowEval: hello.browser?.noEval != true)
        let desktop = BrowserDesktop(isolated: generation.host.settings.isolated, client: client)
        let context = BrowserContext(owner: client.id.string, list: .browserHub, policy: policy, enter: { turn, limit in
            let call = self.inbox.withLock { $0.call }
            return try desktop.enter(turn, call: call, seconds: limit) { self.cancelled }
        }, cancelled: { self.cancelled })
        let session = generation.host.area.makeSession(identity: identity, context: context)
        var handoff = BrowserHandoff(host: generation.host) { self.cancelled }
        do {
            while let frame = take() {
                try autoreleasepool {
                    guard !cancelled, let request = try JSONSerialization.jsonObject(with: frame) as? [String: Any],
                          let reply = respond(request, session: session, handoff: &handoff), !cancelled else { return }
                    let data = try JSONSerialization.data(withJSONObject: reply, options: [.withoutEscapingSlashes])
                    try channel.write(JSONEncoder().encode(HubReply(data)), deadline: .now() + 30)
                    if detached.withLock({ $0 }) { interrupt() }
                }
            }
        } catch { interrupt() }
    }

    private func call(_ args: [String: Any], session: BrowserSession) -> [String: Any] {
        let engine = (try? resolvedEngineName(args))?.lowercased()
        if engine == "backend:chromium" || engine == "automated_chrome",
           let error = generation.host.pinError(hello.browser?.pin) {
            return ["isError": true, "content": [["type": "text", "text": error.message]],
                    "structuredContent": ["kind": "invalidArguments", "effect": "refused"]]
        }
        return session.call(args)
    }

    private func respond(_ request: [String: Any], session: BrowserSession,
                         handoff: inout BrowserHandoff) -> [String: Any]? {
        guard request["method"] as? String == "browserctl/control" else {
            return mcpReply(request, version: hello.versions.app, help: { BrowserHelp.answer($0, live.probe) },
                            call: { call($0, session: session) })
        }
        guard let id = request["id"] else { return nil }
        let invalid: [String: Any] = ["jsonrpc": "2.0", "id": id,
                                      "error": ["code": -32602, "message": "Invalid params"]]
        guard Set(request.keys) == ["jsonrpc", "method", "id", "params"], request["jsonrpc"] as? String == "2.0",
              let params = request["params"] as? [String: Any],
              let word = params["word"] as? String else { return invalid }
        let result: [String: Any]
        switch word {
        case "terminal":
            guard params.count == 2, let raw = params["arguments"] as? [String: Any] else { return invalid }
            var args = raw.filter { !$0.key.hasPrefix("_") }
            args["_interface"] = "terminal"
            result = call(args, session: session)
        case "status" where params.count == 1: result = generation.host.area.status()
        case "settings" where params.count == 1: result = generation.host.settings.environment
        default:
            guard let control = HandoffControl(params) else { return invalid }
            do {
                result = try handoff.answer(control).result
            } catch {
                let refusal: [String: Any] = ["code": -32001, "message": BrowserHandoff.Refusal.text(error)]
                return ["jsonrpc": "2.0", "id": id, "error": refusal]
            }
        }
        return ["jsonrpc": "2.0", "id": id, "result": result]
    }

    /// A foreground daemon waits on one dedicated socket. Only a cancellation from the process
    /// that opened this generation may stop it. A second invocation waits for the old lock.
    private func waitForStop(_ id: Any) throws {
        let owner = hello.browser?.starts == true && generation.starter == client.pid
        let limit: DispatchTime = owner ? .distantFuture : .now() + 10
        let key = try JSONSerialization.data(withJSONObject: [id])
        while generation.ended.wait(timeout: .now()) == .timedOut, DispatchTime.now() < limit {
            do {
                guard let frame = try channel.read(deadline: .now() + 0.1) else { return }
                guard owner, let note = try JSONSerialization.jsonObject(with: frame) as? [String: Any],
                      note["method"] as? String == "notifications/cancelled",
                      let params = note["params"] as? [String: Any], let target = params["requestId"],
                      try JSONSerialization.data(withJSONObject: [target]) == key else { continue }
                _ = service.stop(generation, until: .now() + 5)
                break
            } catch ChannelError.timeout { continue }
        }
        let stopped = generation.ended.wait(timeout: .now()) == .success
        let reply = try JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0", "id": id, "result": ["stopped": stopped]
        ])
        try channel.write(JSONEncoder().encode(HubReply(reply)), deadline: .now() + 1)
    }

    func close() { shutdown(until: .now() + 5) }

    func shutdown(until deadline: DispatchTime) {
        interrupt()
        _ = finished.wait(timeout: deadline)
    }
}
