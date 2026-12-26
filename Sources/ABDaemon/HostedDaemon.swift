public import ABCore
internal import ABProtocol
internal import ABSystem
package import Foundation
package import HubIPC

/// The automated Chrome engine without a lock or socket of its own: sessions, profiles, the control lease
/// between a person and the agent, and the JSON-RPC commands of `browserctl`. The `browserctl` daemon
/// owns the lock, the socket and its lifetime, and hands over each connection whose first line is
/// JSON-RPC.
public final class HostedDaemon: Sendable {
    public let configuration: DaemonConfiguration
    let sessions: SessionManager
    let router: Router
    let activity = Activity()
    private let background: Task<Void, Never>

    private init(
        configuration: DaemonConfiguration, sessions: SessionManager,
        router: Router
    ) {
        self.configuration = configuration
        self.sessions = sessions
        self.router = router
        background = Task {
            await Self.closeIdleSessions(sessions, after: configuration.sessionIdleAfter)
        }
    }

    /// Prepares the home after the caller took the instance lock: creates its folders, clears what a
    /// previous daemon left behind, and copies the named profiles of the retired froloth-browserd home.
    /// `shutdown` is triggered by `daemon.stop`.
    public static func start(
        configuration: DaemonConfiguration, shutdown: ShutdownRequest, turns: (any WriteTurns)?
    ) async throws(ABError) -> HostedDaemon {
        let paths = configuration.paths
        do {
            for directory in [
                paths.home, paths.runDirectory, paths.logsDirectory, paths.sessionsDirectory, paths.profilesDirectory
            ] {
                try PrivateDirectory.ensure(directory)
            }
        } catch {
            throw ABError(.internalError, "cannot create \(paths.home): \(error)")
        }
        // This daemon owns the home now and has no session yet: whatever is there is a leftover.
        await Janitor.sweep(paths: paths, log: Daemon.log)
        ProfileMigration.removeInterruptedCopies(in: paths.profilesDirectory)
        if let retiredHome = configuration.retiredHome {
            for line in ProfileMigration.copyProfiles(from: retiredHome, to: paths.profilesDirectory) {
                Daemon.log(line)
            }
        }
        let manager = SessionManager(
            paths: paths, environment: configuration.environment,
            retiredHome: configuration.retiredHome)
        var commands = Router(configuration: configuration, sessions: manager, shutdown: shutdown)
        commands.turns = turns
        return HostedDaemon(configuration: configuration, sessions: manager, router: commands)
    }

    /// Serves a connected socket that the caller accepted, until the client hangs up. HubIPC owns `descriptor`
    /// from then on. `peer` is the process at the other end, read from the socket.
    public func serve(socket descriptor: CInt, peer: PeerProcess?, reset: (@Sendable () -> Void)? = nil) async {
        let channel = FramedChannels.adopt(
            input: descriptor, output: descriptor, framing: .ndjson(maxFrameLength: WireLimits.maxFrameLength))
        await serve(channel, peer: peer, reset: reset)
    }

    func serve(_ client: FrameChannel, peer: PeerProcess?, reset: (@Sendable () -> Void)? = nil) async {
        activity.connectionOpened()
        defer { activity.connectionClosed() }
        var connection = ConnectionState(peer: peer)
        // A client that disconnects or sends garbage only ends its own connection.
        do {
            defer { client.close() }
            // An event stream runs beside the read loop, so a client that hangs up ends it at once.
            try await withThrowingDiscardingTaskGroup { streams in
                var streaming = false
                while let frame = try await client.nextFrame() {
                    activity.touch()
                    guard !streaming else { continue }
                    let reply = await router.respond(to: frame, connection: &connection)
                    // A hosted stop is a barrier: a new session may use the same name after the reply.
                    if reply.shutdownAfterwards, let reset {
                        await withCheckedContinuation { continuation in
                            Thread.detachNewThread {
                                reset()
                                continuation.resume()
                            }
                        }
                    }
                    try await client.sendFrame(try RPCCodec.encode(reply.response))
                    if reply.shutdownAfterwards, reset == nil {
                        router.shutdown.trigger()
                    }
                    if let plan = reply.stream {
                        streaming = true
                        streams.addTask { await EventStreamer.run(plan, outbound: client) }
                    }
                }
                streams.cancelAll()
            }
        } catch {
            client.close()
        }
        if let holder = connection.holder, let turns = router.turns {
            await turns.giveAll(by: holder.session)
        }
    }

    /// The signed hub connection keeps reading during a request. EOF cancels queued turns and streams.
    package func serveHosted(
        _ channel: FrameChannel, frames: AsyncStream<Data>, client: (peer: PeerProcess, owner: String),
        hooks: (cancelled: @Sendable () -> Bool, stop: @Sendable () -> Bool),
        pinError: @escaping @Sendable () -> ABError?
    ) async {
        var connection = ConnectionState(owner: client.owner, cancelled: hooks.cancelled, peer: client.peer)
        defer { channel.close() }
        do {
            try await withThrowingDiscardingTaskGroup { streams in
                var streaming = false
                defer { streams.cancelAll() }
                for await frame in frames {
                    guard !hooks.cancelled(), !Task.isCancelled else { break }
                    guard !streaming else { continue }
                    guard frame.count <= WireLimits.maxFrameLength else { throw ChannelError.invalidFrame }
                    var reply = await hostedReply(frame, connection: &connection, pinError: pinError)
                    if reply.shutdownAfterwards {
                        let ended = try await onIOThread(hooks.stop)
                        if !ended {
                            reply.response = RPCResponse(id: reply.response.id, error: ABError(
                                .timeout, "Browser sessions are still closing. Try again."))
                        }
                    }
                    let bytes = try RPCCodec.encode(reply.response)
                    guard bytes.count <= WireLimits.maxFrameLength else { throw ChannelError.invalidFrame }
                    try await channel.sendFrame(bytes)
                    if reply.shutdownAfterwards { break }
                    if let plan = reply.stream {
                        streaming = true
                        streams.addTask { await EventStreamer.run(plan, outbound: channel) }
                    }
                }
            }
        } catch {
            channel.close()
        }
        await router.turns?.giveAll(by: client.owner)
    }

    private func hostedReply(
        _ frame: Data, connection: inout ConnectionState, pinError: @Sendable () -> ABError?
    ) async -> Router.Reply {
        let request: RPCRequest
        do {
            request = try RPCCodec.decodeRequest(Array(frame))
        } catch {
            return Router.Reply(response: RPCResponse(id: nil, error: error))
        }
        if connection.greeted, let method = RPCMethod(rawValue: request.method),
           ![.hello, .daemonStatus, .daemonStop, .sessionList, .sessionClose].contains(method),
           let error = pinError() {
            return Router.Reply(response: RPCResponse(id: request.id, error: error))
        }
        return await router.respond(to: request, connection: &connection)
    }

    /// True while a browser session is open or a client is connected: the daemon must stay up.
    public var hasWork: Bool {
        get async {
            if activity.hasOpenConnections { return true }
            return await !sessions.isEmpty
        }
    }

    /// True when no session is open and no client has been seen for `limit`.
    public func isIdle(for limit: Duration) async -> Bool {
        guard await sessions.isEmpty else { return false }
        return activity.isIdle(for: limit, now: ContinuousClock().now)
    }

    /// Closes every browser session and its event streams. Call once, as the daemon exits.
    package func stop(until deadline: DispatchTime) async {
        background.cancel()
        await sessions.closeAll(resettingDaemon: true, deadline: deadline)
    }

    public func stop() async {
        background.cancel()
        await closeSessions()
    }

    public func closeSessions() async {
        await sessions.closeAll(resettingDaemon: true)
    }

    private static func closeIdleSessions(_ sessions: SessionManager, after limit: Duration) async {
        let clock = ContinuousClock()
        let pollInterval = min(limit / 4, .seconds(5))
        while !Task.isCancelled {
            guard (try? await clock.sleep(for: pollInterval)) != nil else { return }
            for id in await sessions.closeIdle(after: limit, now: clock.now) {
                Daemon.log("closed session \(id): not used for \(limit)")
            }
        }
    }
}
