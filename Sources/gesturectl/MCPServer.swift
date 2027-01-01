import Foundation
import GestureKit
import HubCatalog
import HubCore
import HubIPC
import HubMCP

enum MCPServer {
    static func run(owner: String, legacyTools: Bool, noApp: Bool, areas: String?, resume: Int32?) throws {
        signal(SIGPIPE, SIG_IGN)
        let binary = try ClientImage.executable()
        let app = binary.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        // Even a local stdio client is a connection. An unbound CLI lease with the same owner and PID is not its lease.
        let client = ClientConnection(pid: getpid(), identity: .detectedFromEnvironment())
        let list = Hello.list(areas: areas, legacy: legacyTools)
        let server = GestureMCPServer(hub: nil, owner: owner, list: list, connection: client)
        let resuming = resume != nil
        if resuming {
            let deadline = DispatchTime.now() + 15
            while !ClientImage.complete(binary) || Bundle(url: app)?.bundleIdentifier == nil {
                guard DispatchTime.now() < deadline else { throw ChannelError.timeout }
                Thread.sleep(forTimeInterval: 0.1)
            }
        }
        guard !noApp, app.pathExtension == "app", let bundle = Bundle(url: app),
              let version = ClientImage.version(at: app) else {
            guard !resuming else { throw ChannelError.refused }
            try server.run(autoLaunchApp: false)
            return
        }
        var hello = Hello(versions: Versions(app: version), owner: owner, legacy: legacyTools)
        hello.areas = areas
        let relay = try Relay(local: server, host: AppHost(bundle: bundle), hello: hello,
                              binary: binary, resume: resume)
        Thread.detachNewThread {
            relay.run()
            exit(0)
        }
        dispatchMain()
    }
}

/// The serial worker owns connection changes, writes and stdout. Neither stdin nor the
/// socket reader waits for an app call on that worker. Only stdin cancellation and
/// shutdown need the lock to reach a local synchronous call while the worker is busy.
private final class Relay {
    private let local: GestureMCPServer
    private let host: AppHost
    private let binary: URL
    private let original: FileIdentity
    private let queue = DispatchQueue(label: "gesturectl.relay", qos: .userInitiated)
    private let workers = DispatchGroup()
    private let lock = NSLock()
    private var pending: [Data: CancellationFlag] = [:]
    private var active: FrameChannel?
    private var sent: [Data: RelayCall] = [:]
    private var simulator: [RelayCall] = []
    private var borrowed: GestureMCPServer?
    private var failed = false
    private let browserError: String?
    private var hello: Hello
    private var remote: FrameChannel?
    private var welcome: Welcome?
    private var fallback = false
    private var advertised: String?
    private var detached: [String: LeaseKeeper] = [:]

    // Called by the serial worker or by the reader only while the worker is idle.
    // A quit is not an instruction to restart the app just to keep a lease alive.
    private func checkConnection() {
        if sent.isEmpty, remote?.disconnected == true {
            remote?.close()
            remote = nil
            welcome = nil
        }
        guard remote == nil else { return }
        for token in hello.tokens where detached[token] == nil {
            guard let lease = local.store.lease(token: token), lease.pid == getpid() else { continue }
            let ttl = lease.expiresAt.timeIntervalSince(lease.renewedAt)
            _ = try? local.store.renew(token: token, ttl: ttl, detached: true)
            detached[token] = LeaseKeeper(store: local.store, token: token, ttl: ttl, detached: true)
        }
    }

    private func stopDetached() {
        detached.values.forEach { $0.stop() }
        detached.removeAll()
    }

    init(local: GestureMCPServer, host: AppHost, hello: Hello, binary: URL, resume: Int32?) throws {
        local.recordsPresence = false
        self.local = local
        self.host = host
        var greeting = hello
        browserError = RelayCatalog.configure(&greeting, environment: ProcessInfo.processInfo.environment)
        self.hello = greeting
        self.binary = binary
        original = try FileIdentity(binary)
        if let descriptor = resume {
            let restored = try Replacement.read(descriptor)
            self.hello.tokens = restored.tokens
            welcome = restored.welcome
            advertised = restored.advertised
            if let socket = restored.socket {
                remote = FramedChannels.adopt(input: socket, output: socket)
            }
        }
    }

    func run() {
        defer {
            lock.withLock { active?.close() }
            lock.withLock { borrowed }?.closeConnection()
            remoteIfIdle()?.close()
            _ = local.finishForExit()
        }
        RelayInput.run(connected: { hasReader }, check: checkForUpdate, submit: submit)
        while hasReader && workers.wait(timeout: .now() + .milliseconds(50)) == .timedOut {}
    }

    private func checkForUpdate(betweenFrames: Bool) {
        guard workers.wait(timeout: .now()) == .success else { return }
        checkConnection()
        if betweenFrames, (try? FileIdentity(binary)) != original, !fallback {
            try? Replacement.replace(binary, remote, welcome, hello.tokens, advertised)
        }
    }

    private func remoteIfIdle() -> FrameChannel? {
        workers.wait(timeout: .now()) == .success ? remote : nil
    }

    private var hasReader: Bool {
        if lock.withLock({ failed }) { return false }
        var item = pollfd(fd: STDOUT_FILENO, events: Int16(POLLOUT), revents: 0)
        return poll(&item, 1, 0) <= 0 || item.revents & Int16(POLLHUP | POLLERR) == 0
    }

    private func submit(_ bytes: [UInt8]) {
        guard !bytes.allSatisfy({ [9, 13, 32].contains($0) }) else { return }
        let line = String(decoding: bytes, as: Unicode.UTF8.self)
        let frame = Data(line.utf8)
        guard let message = try? JSONSerialization.jsonObject(with: frame) as? [String: Any] else {
            queue.async(group: workers) { self.error(NSNull(), "Parse error", code: -32700) }
            return
        }
        if let method = message["method"] as? String, ["mac-cu/control", "browserctl/control"].contains(method) {
            if let id = message["id"] {
                queue.async(group: workers) { self.error(id, "Method not found: " + method, code: -32601) }
            }
            return
        }
        if message["method"] as? String == "notifications/cancelled" {
            cancel(message, frame: frame)
            return
        }
        guard (message["method"] as? String)?.hasPrefix("notifications/") != true,
              let id = message["id"], !(id is NSNull) else { return }
        let key = GestureMCPServer.encode(id)
        let flag = CancellationFlag()
        guard lock.withLock({ () -> Bool in
            guard pending[key] == nil else { return false }
            pending[key] = flag
            return true
        }) else {
            queue.async(group: workers) { self.error(id, "Request ID is already in use", code: -32600) }
            return
        }
        let call = RelayCall(message: message, id: id, key: key, flag: flag)
        // A request stays open across the asynchronous read, including during EOF and exec checks.
        workers.enter()
        queue.async { [self] in
            // Simulator calls and their token changes finish in input order, while other areas may answer by ID.
            if call.isSimulator {
                simulator.append(call)
                guard simulator.count == 1 else { return }
            }
            start(call)
        }
    }

    private func cancel(_ message: [String: Any], frame: Data) {
        guard let id = (message["params"] as? [String: Any])?["requestId"] else { return }
        let key = GestureMCPServer.encode(id)
        guard let flag = lock.withLock({ pending[key] }) else { return }
        flag.cancel()
        queue.async(group: workers) { [self] in
            guard sent[key]?.flag === flag else { return }
            do { try remote?.write(frame, deadline: .now() + 1) } catch { remote?.close() }
        }
        _ = lock.withLock { borrowed }?.handleRequest(message)
        _ = local.handleRequest(message)
    }

    private func start(_ call: RelayCall) {
        do {
            try forward(call)
            if sent[call.key] != nil { return }
        } catch let failure as HostFailure {
            if let reply = try? RelayCatalog.offline(call, hello: hello, host: host, failure: failure) {
                advertise(call, catalog: RelayCatalog(hello, nil))
                send(reply)
            } else { failedCall(call, failure) }
        } catch is CancellationError {
            error(call.id, "Cancelled", code: -32800)
        } catch {
            lost(error)
            failedCall(call, error)
        }
        finish(call)
    }

    private func finish(_ call: RelayCall) {
        lock.withLock { pending[call.key] = nil }
        if call.isSimulator {
            simulator.removeFirst()
            if let next = simulator.first { queue.async { self.start(next) } }
        }
        workers.leave()
    }

    private func failedCall(_ call: RelayCall, _ problem: Error) {
        if call.metadata, let reply = (try? RelayCatalog.offline(call, hello: hello, host: host))
            ?? local.handleRequest(call.message).map({ GestureMCPServer.encode($0) }) {
            advertise(call, catalog: RelayCatalog(hello, nil))
            send(reply)
            return
        }
        error(call.id, "GestureHub: \(problem.localizedDescription). Call was not retried.")
    }

    private func lost(_ problem: Error) {
        remote?.close()
        remote = nil
        welcome = nil
        lock.withLock { active = nil }
        let lostCalls = sent.values
        sent.removeAll()
        for call in lostCalls {
            failedCall(call, problem)
            finish(call)
        }
    }

    private func receive(_ result: Result<RelayAnswer, Error>, from link: FrameChannel) -> Bool {
        guard remote === link else { return false }
        do {
            let answer = try result.get()
            guard let call = sent.removeValue(forKey: answer.key) else { throw ChannelError.invalidFrame }
            if let tokens = answer.reply.tokens { hello.tokens = tokens }
            send(answer.reply.response)
            if sent.isEmpty { lock.withLock { active = nil } }
            finish(call)
            return !sent.isEmpty
        } catch {
            lost(error)
            return false
        }
    }
}

// MARK: Connection, leases and dispatch

extension Relay {
    // Runs only on the serial worker, before preparing a request. A denied transfer
    // never sends a request, so EOF tells the host to return the markers intact.
    private func reclaimTransfer() throws {
        local.recordsPresence = true
        // A delayed EOF may still fence part of a rollback. Keep its proof for
        // the next call instead of letting a fresh probe discard that lease.
        if try local.resumeLocally(tokens: hello.tokens) {
            stopDetached()
            hello.tokens.removeAll()
        }
    }

    private func returnToApp(_ call: RelayCall) throws {
        if !hello.tokens.isEmpty {
            try reclaimTransfer()
            return
        }
        guard host.fallback.canReturn(host, hello: hello, simulator: call.isSimulator,
                                      blocked: local.handoffBlock) else { return }
        hello.tokens = try local.yieldForHandoff()
        guard let (link, greeting) = host.transfer(hello) else {
            try reclaimTransfer()
            return
        }
        remote = link
        welcome = greeting
        fallback = false
    }

    private func listChanged(to identity: String) {
        advertised = identity
        send(GestureMCPServer.encode(["jsonrpc": "2.0", "method": "notifications/tools/list_changed"]))
    }

    private func advertise(_ call: RelayCall, catalog: RelayCatalog) {
        if let advertised, advertised != catalog.identity { listChanged(to: catalog.identity) }
        if call.method == "tools/list" { advertised = catalog.identity }
    }

    private func connect(for call: RelayCall) throws {
        if call.flag.isCancelled { throw CancellationError() }
        checkConnection()
        if fallback, call.method == "tools/call" { try returnToApp(call) }
        if remote == nil && !fallback {
            if let channel = try host.connect(hello, wait: !call.metadata) {
                stopDetached()
                remote = channel.0
                welcome = channel.1
                if let refused = channel.1.refusedTokens {
                    let lost = Set(refused)
                    hello.tokens.removeAll { lost.contains($0) }
                }
            } else if !call.metadata {
                try reclaimTransfer()
                fallback = true
                host.fallback.began(at: host.now)
            }
        }
    }

    private func forward(_ call: RelayCall) throws {
        try connect(for: call)
        let catalog = RelayCatalog(hello, welcome)
        advertise(call, catalog: catalog)
        if call.flag.isCancelled { throw CancellationError() }
        if let reply = call.invalidBrowserOptions(browserError) { send(reply); return }
        var message = call.message
        let paths = HostPaths(directory: URL(fileURLWithPath: hello.directory, isDirectory: true))
        if paths.resolve(&message, expandHome: !hello.list.isOld), remote != nil {
            do {
                if try serveFile(&message, call) { return }
            } catch {
                send(GestureMCPServer.encode(RelayCatalog.refusal(error, id: call.id, on: hello.list)))
                return
            }
        }
        if let remote, !call.metadata || catalog.askHost {
            try remote.write(GestureMCPServer.encode(message), deadline: .now() + 30)
            sent[call.key] = call
            if sent.count == 1 {
                lock.withLock { active = remote }
                RelayAnswer.read(remote, on: queue, workers: workers) { [self] in receive($0, from: remote) }
            }
        } else if let reply = try RelayCatalog.offline(call, hello: hello, host: host) {
            send(reply)
        } else {
            let work = try local.prepareFrame(GestureMCPServer.encode(message))
            if call.flag.isCancelled { _ = local.handleRequest(call.cancellation) }
            if let reply = work?() { send(reply) }
        }
    }

    private func serveFile(_ message: inout [String: Any], _ call: RelayCall) throws -> Bool {
        guard var params = message["params"] as? [String: Any],
              var args = params["arguments"] as? [String: Any] else { return false }
        // Physical allowance stays on the server. Send only the already bounded document.
        if params["name"] as? String == "physical" {
            if args["action"] as? String == "sensor_replay" {
                args = try GestureMCPServer.physicalFileArguments(args, on: hello.list)
                params["arguments"] = args
                message["params"] = params
            }
            return false
        }
        guard let token = args["token"] as? String, hello.tokens.contains(token) else { return false }
        let client = ClientConnection(pid: getpid(), identity: hello.identity)
        let worker = GestureMCPServer(hub: nil, owner: hello.owner, list: hello.list, connection: client)
        worker.recordsPresence = false
        worker.borrowedToken = token
        lock.withLock { borrowed = worker }
        defer {
            worker.closeConnection()
            lock.withLock { borrowed = nil }
        }
        let work = try worker.prepareFrame(GestureMCPServer.encode(message))
        if call.flag.isCancelled { _ = worker.handleRequest(call.cancellation) }
        if let reply = work?() { send(reply) }
        return true
    }

    private func error(_ id: Any, _ text: String, code: Int = -32000) {
        send(GestureMCPServer.encode(["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": text]]))
    }

    private func send(_ data: Data) {
        let reply = hello.list == .new ? ProgramContract.naming(data) : data
        do {
            try FileHandle.standardOutput.write(contentsOf: reply + Data([10]))
        } catch { lock.withLock { failed = true } }
    }
}
