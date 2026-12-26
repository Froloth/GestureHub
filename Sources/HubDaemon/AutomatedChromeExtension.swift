internal import ABCore
public import ABDaemon
internal import ABSystem
public import BrowserKit
internal import Darwin
public import Foundation
internal import Synchronization

/// The automated Chrome engine inside the BrowserHub daemon. It serves the JSON-RPC connections of the
/// automated Chrome commands of `browserctl` and its terminal browser, and puts their writes in the daemon's queue.
/// BrowserKit's daemon keeps the lock, the socket, the peer check and the lifetime. BrowserKit calls it from
/// several threads; its mutable state is behind mutexes.
public final class AutomatedChromeExtension: DaemonExtension, Sendable {
    private let configuration: DaemonConfiguration
    private let shutdown: ShutdownRequest?
    private let hosted = Mutex<HostedDaemon?>(nil)
    private let stopped = Mutex(false)
    private let automatedChrome = AutomatedChromeEngine()
    let chromiumRoute: ChromiumBackendRoute
    private let webKitRoute: WebKitBackendRoute

    public init(configuration: DaemonConfiguration, shutdown: ShutdownRequest? = nil) {
        self.shutdown = shutdown
        self.configuration = configuration
        chromiumRoute = ChromiumBackendRoute(
            chrome: automatedChrome, environment: configuration.environment, home: configuration.paths.home)
        webKitRoute = WebKitBackendRoute(
            home: configuration.paths.home, sessionIdleAfter: configuration.sessionIdleAfter)
    }

    public func start(coordination: any BrowserQueue) throws {
        let turns = QueueTurns(coordination)
        let started: Result<HostedDaemon, ABError> = waitFor { [configuration, shutdown] in
            do throws(ABError) {
                return .success(try await HostedDaemon.start(
                    configuration: configuration, shutdown: shutdown ?? ShutdownRequest(), turns: turns))
            } catch {
                return .failure(error)
            }
        }
        switch started {
        case .success(let daemon):
            hosted.withLock { $0 = daemon }
            automatedChrome.attach(daemon)
        case .failure(let error):
            Self.log("startup failed: \(error.message)")
            throw error
        }
    }

    public func closeSessions() {
        guard let daemon = hosted.withLock({ $0 }) else { return }
        waitFor { await daemon.closeSessions() }
        webKitRoute.closeAll()
        automatedChrome.clearWorlds()
    }

    /// The `browser` tool's `automated_chrome` engine, on the same sessions as the JSON-RPC connections.
    public var hostedEngines: [String: any HostedEngine] {
        [
            AutomatedChrome.engine: automatedChrome, backendEngineName("chromium"): chromiumRoute,
            backendEngineName("webkit"): webKitRoute
        ]
    }

    /// A connection is the engine's when its first line is a JSON-RPC request. BrowserHub's own clients
    /// start with `{"hello": …}` or `{"status": …}` and never send `jsonrpc`.
    public func claims(_ line: Data) -> Bool {
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return false }
        return object["jsonrpc"] != nil
    }

    public func serve(_ fd: Int32, closeSessions: @escaping @Sendable () -> Void) {
        guard let daemon = hosted.withLock({ $0 }) else {
            close(fd)
            return
        }
        let peer = Self.peer(of: fd)
        let reset: (@Sendable () -> Void)? = shutdown == nil ? closeSessions : nil
        waitFor { await daemon.serve(socket: fd, peer: peer, reset: reset) }
    }

    var current: HostedDaemon? { hosted.withLock { $0 } }

    public var keepsDaemonAlive: Bool {
        guard let daemon = hosted.withLock({ $0 }) else { return false }
        return waitFor { await daemon.hasWork }
    }

    /// WebKit needs the main run loop. Chromium waits for child processes. Neither waits for the other.
    @available(*, noasync)
    func stop(until deadline: DispatchTime) {
        guard stopped.withLock({ value in defer { value = true }; return !value }), let daemon = current else { return }
        let web = DispatchGroup()
        web.enter()
        Thread.detachNewThread { [webKitRoute] in
            defer { web.leave() }
            let left = Int64(deadline.uptimeNanoseconds) - Int64(DispatchTime.now().uptimeNanoseconds)
            webKitRoute.closeAll(seconds: max(0, Double(left) / 1e9))
        }
        waitFor { await daemon.stop(until: deadline) }
        web.wait()
        automatedChrome.detach()
        hosted.withLock { $0 = nil }
    }

    public func stop() {
        guard stopped.withLock({ was in defer { was = true }; return !was }),
            let daemon = hosted.withLock({ $0 })
        else { return }
        Self.log("shutting down")
        waitFor { await daemon.stop() }
        webKitRoute.closeAll()
        automatedChrome.detach()
        hosted.withLock { $0 = nil }
    }

    /// The process at the other end of a Unix socket, as the kernel reports it.
    static func peer(of fd: Int32) -> PeerProcess? {
        var pid: pid_t = 0
        var length = socklen_t(MemoryLayout<pid_t>.size)
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &length) == 0, pid > 0 else { return nil }
        return PeerProcess(pid: pid, startTime: processStartTime(pid))
    }

    static func log(_ message: String) {
        FileHandle.standardError.write(Data("\(Date().ISO8601Format()) \(message)\n".utf8))
    }
}
