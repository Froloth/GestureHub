public import ABCore
public import ABProtocol
internal import ABSystem
internal import BrowserKit
internal import Foundation
package import HubIPC

/// Captured at client construction, before a portal, TUI or phone link can spawn detached work.
package enum DaemonRoute: Sendable {
    case standalone
    case hosted(home: @Sendable () throws(ABError) -> String, dial: @Sendable (Bool) throws -> FrameChannel?)

    @TaskLocal package static var current: DaemonRoute = .standalone

    package var environment: [String: String] {
        get throws(ABError) {
            var values = CurrentProcess.environment
            if case .hosted(let home, _) = self { values[AppPaths.homeEnvironmentKey] = try home() }
            return values
        }
    }
}

public struct DaemonClientConfiguration: Sendable {
    public var paths: AppPaths
    /// Absolute path of the `browserctl` binary that belongs to this client. It runs the daemon as
    /// `browserctl daemon`.
    public var daemonExecutable: String
    public var environment: [String: String]
    public var startTimeout: Duration
    package var route = DaemonRoute.current

    package var hosted: Bool {
        if case .hosted = route { return true }
        return false
    }

    public init(
        paths: AppPaths,
        daemonExecutable: String,
        environment: [String: String],
        startTimeout: Duration = .seconds(10)
    ) {
        self.paths = paths
        self.daemonExecutable = daemonExecutable
        self.environment = environment
        self.startTimeout = startTimeout
    }
}

/// One open connection to the daemon. Requests are sent one at a time.
public final class DaemonConnection {
    public let hello: HelloResult
    let channel: FrameChannel
    var nextID = 1

    init(
        hello: HelloResult,
        channel: FrameChannel
    ) {
        self.hello = hello
        self.channel = channel
    }

    public func call<Result: Decodable>(_ method: RPCMethod, as type: Result.Type) async throws(ABError) -> Result {
        try await call(method, encodedParams: nil, as: type)
    }

    public func call<Result: Decodable>(
        _ method: RPCMethod,
        params: some Encodable,
        as type: Result.Type
    ) async throws(ABError) -> Result {
        try await call(method, encodedParams: try Self.encodeParams(params), as: type)
    }

    private func call<Result: Decodable>(
        _ method: RPCMethod,
        encodedParams: JSONValue?,
        as type: Result.Type
    ) async throws(ABError) -> Result {
        nextID += 1
        let value = try await Self.roundTrip(
            RPCRequest(id: nextID, method: method.rawValue, params: encodedParams),
            channel: channel)
        do {
            return try value.decode(type)
        } catch {
            throw ABError(.daemonUnreachable, "unexpected result shape for \(method.rawValue)")
        }
    }

    private static func encodeParams(_ params: some Encodable) throws(ABError) -> JSONValue {
        do {
            return try JSONValue(encoding: params)
        } catch {
            throw ABError(.internalError, "cannot encode request params")
        }
    }

    /// Sends hello as the first request of a new connection and returns the daemon's answer.
    /// Failures other than `ABError` are left for the caller to classify.
    static func greet(
        channel: FrameChannel
    ) async throws -> HelloResult {
        // The same identity BrowserHub's own clients send, so both stand in one write queue.
        let identity = SessionIdentity.detect()
        let params = try JSONValue(
            encoding: HelloParams(
                protocolVersion: ProtocolVersion.current, clientBuild: BuildIdentity.version,
                agent: identity.agent, agentSession: identity.session,
                project: identity.project.isEmpty ? nil : identity.project))
        let value = try await roundTrip(
            RPCRequest(id: 1, method: RPCMethod.hello.rawValue, params: params),
            channel: channel)
        return try value.decode(HelloResult.self)
    }

    static func roundTrip(
        _ request: RPCRequest,
        channel: FrameChannel
    ) async throws(ABError) -> JSONValue {
        let frame: [UInt8]?
        do {
            let bytes = try RPCCodec.encode(request)
            guard bytes.count <= WireLimits.maxFrameLength else { throw ChannelError.invalidFrame }
            try await channel.sendFrame(bytes)
            frame = try await channel.nextFrame(limit: WireLimits.maxFrameLength)
        } catch let error as ABError {
            throw error
        } catch {
            throw ABError(.daemonUnreachable, "lost the connection to the daemon", retryable: true)
        }
        guard let frame else {
            throw ABError(.daemonUnreachable, "the daemon closed the connection", retryable: true)
        }
        let response = try RPCCodec.decodeResponse(frame)
        guard response.id == request.id else {
            throw ABError(.daemonUnreachable, "the daemon answered a different request")
        }
        return try response.get()
    }
}

public struct DaemonClient: Sendable {
    public var configuration: DaemonClientConfiguration
    private let clock = ContinuousClock()

    public init(configuration: DaemonClientConfiguration) {
        self.configuration = configuration
    }

    /// Runs `body` with a greeted connection.
    ///
    /// With `autoStart` the daemon is started when it is not running, and a daemon left over
    /// from another build is replaced as long as it has no sessions.
    /// Returns nil only when `autoStart` is false and no daemon is running.
    public func withConnection<Result: Sendable>(
        autoStart: Bool,
        _ body: (DaemonConnection) async throws(ABError) -> Result
    ) async throws(ABError) -> Result? {
        let expectedBuild = configuration.hosted ? nil
            : BuildIdentity.ofExecutable(atPath: configuration.daemonExecutable)
        var replacedStaleDaemon = false
        while true {
            guard let channel = try await connect(autoStart: autoStart) else { return nil }
            let outcome: Outcome<Result>
            do {
                defer { channel.close() }
                outcome = try await { () async throws -> Outcome<Result> in
                    let hello = try await DaemonConnection.greet(channel: channel)
                    let connection = DaemonConnection(hello: hello, channel: channel)
                    if autoStart, let expectedBuild, hello.daemonBuild != expectedBuild {
                        guard hello.sessionCount == 0, !replacedStaleDaemon else {
                            throw ABError(
                                .protocolMismatch,
                                "the running daemon is from another build and has \(hello.sessionCount) session(s)",
                                hint: "close the sessions, then run `browserctl daemon stop`")
                        }
                        _ = try await connection.call(.daemonStop, as: Acknowledgement.self)
                        return .staleDaemonStopped
                    }
                    return .finished(try await body(connection))
                }()
            } catch let error as ABError {
                throw error
            } catch {
                throw ABError(.daemonUnreachable, "lost the connection to the daemon: \(error)", retryable: true)
            }
            switch outcome {
            case .finished(let result):
                return result
            case .staleDaemonStopped:
                replacedStaleDaemon = true
                try await waitUntilStopped()
            }
        }
    }

    private enum Outcome<Result: Sendable>: Sendable {
        case finished(Result)
        case staleDaemonStopped
    }

    private func tryConnect() async -> FrameChannel? {
        try? await FramedChannels.dial(
            unixDomainSocketPath: configuration.paths.socketPath,
            framing: .ndjson(maxFrameLength: WireLimits.maxFrameLength))
    }

    private enum StartLockOutcome {
        case acquired(FileLock)
        case connected(FrameChannel)
    }

    private func connect(autoStart: Bool) async throws(ABError) -> FrameChannel? {
        if case .hosted(_, let dial) = configuration.route {
            do {
                return try await onIOThread { try dial(autoStart) }
            } catch let error as ABError {
                throw error
            } catch {
                throw ABError(.daemonUnreachable, error.localizedDescription)
            }
        }
        return try await standalone(autoStart: autoStart)
    }

    private func standalone(autoStart: Bool) async throws(ABError) -> FrameChannel? {
        if let channel = await tryConnect() { return channel }
        guard autoStart else { return nil }

        let deadline = clock.now + configuration.startTimeout
        try ensureHomeDirectories()

        let startLock: FileLock
        switch try await acquireStartLock(until: deadline) {
        case .connected(let channel):
            return channel
        case .acquired(let lock):
            startLock = lock
        }
        defer { withExtendedLifetime(startLock) {} }

        if let channel = await tryConnect() { return channel }
        let daemon = try spawnDaemon()
        while true {
            if let channel = await tryConnect() { return channel }
            if let status = daemon.exitStatus {
                // Our daemon is gone. A daemon started by someone else may still answer.
                if let channel = await tryConnect() { return channel }
                throw ABError(
                    .daemonUnreachable, "the daemon exited during startup (\(status))",
                    hint: "see \(configuration.paths.daemonLogPath)")
            }
            try await pause(until: deadline)
        }
    }

    private func ensureHomeDirectories() throws(ABError) {
        do {
            try PrivateDirectory.ensure(configuration.paths.home)
            try PrivateDirectory.ensure(configuration.paths.runDirectory)
            try PrivateDirectory.ensure(configuration.paths.logsDirectory)
        } catch {
            throw ABError(.daemonUnreachable, "cannot create \(configuration.paths.home): \(error)")
        }
    }

    /// Only one client starts the daemon; the others wait for its socket.
    private func acquireStartLock(until deadline: ContinuousClock.Instant) async throws(ABError) -> StartLockOutcome {
        while true {
            let startLock: FileLock?
            do {
                startLock = try FileLock.tryAcquire(path: configuration.paths.startLockPath)
            } catch {
                throw ABError(.daemonUnreachable, "cannot take the daemon start lock: \(error.description)")
            }
            if let startLock { return .acquired(startLock) }
            if let channel = await tryConnect() { return .connected(channel) }
            try await pause(until: deadline)
        }
    }

    private func spawnDaemon() throws(ABError) -> ChildProcess {
        do {
            return ChildProcess(
                pid: try ProcessSpawner.spawn(
                    SpawnRequest(
                        executable: configuration.daemonExecutable,
                        arguments: ["daemon"],
                        environment: configuration.environment,
                        outputPath: configuration.paths.daemonLogPath,
                        detachment: .session
                    )))
        } catch {
            throw ABError(
                .daemonUnreachable, "cannot start the daemon: \(error.description)",
                hint: "expected the daemon binary at \(configuration.daemonExecutable)")
        }
    }

    /// Waits until no daemon owns this home any more.
    ///
    /// The daemon holds its instance lock until it has closed every browser and exited,
    /// so being able to take the lock is the proof that it is gone.
    public func waitUntilStopped() async throws(ABError) {
        if configuration.hosted { return }
        let deadline = clock.now + configuration.startTimeout
        while true {
            do {
                if try FileLock.tryAcquire(path: configuration.paths.instanceLockPath) != nil { return }
            } catch {
                // No lock file can be opened: no daemon has ever run in this home.
                return
            }
            try await pause(until: deadline)
        }
    }

    private func pause(until deadline: ContinuousClock.Instant) async throws(ABError) {
        guard clock.now < deadline else {
            throw ABError(
                .daemonUnreachable, "the daemon did not become ready in time", retryable: true,
                details: ["log": .string(configuration.paths.daemonLogPath)])
        }
        try? await clock.sleep(for: .milliseconds(20))
    }
}
