import Foundation
import Synchronization

/// Engine stores are shared by the connections of this area. Each connection owns a separate BrowserTool.
/// Blocking entry points run on the host's connection threads, never in a cooperative task.
public final class BrowserArea: @unchecked Sendable {
    public let activity: DaemonActivity
    let queue: any BrowserQueue
    let engines: DevToolsEngines
    private let extensions: ExtensionEngines
    private let appleEvents = AppleEventsEngines()
    private let service: DaemonExtension?
    private let generation = Mutex(0)
    private let reset = NSLock()

    /// The app gives a `queue` whose holders are connections. The standalone daemon keeps the queue of its activity.
    @available(*, noasync)
    public init(home: BrowserHome, service: DaemonExtension?, activity: DaemonActivity = DaemonActivity(),
                queue: (any BrowserQueue)? = nil) throws {
        self.activity = activity
        self.queue = queue ?? activity.queue
        self.service = service
        engines = DevToolsEngines(home: home)
        extensions = ExtensionEngines(home: home)
        try service?.start(coordination: self.queue)
        let routes = (service?.hostedEngines ?? [:]).filter { $0.key.hasPrefix("backend:") }.sorted { $0.key < $1.key }
        activity.backendRoutes.withLock { $0 = routes.map(\.value) }
    }

    public func makeSession(identity: SessionIdentity, host: BrowserHost? = nil, context: BrowserContext = .standalone) -> BrowserSession {
        let key = UUID()
        let tool = BrowserTool(devTools: engines, extensions: extensions, appleEvents: appleEvents,
                               hosted: service?.hostedEngines ?? [:], host: host, list: context.list)
        activity.connections.withLock { $0[key] = identity }
        let session = BrowserSession(identity: identity, tool: tool, coordination: queue, context: context)
        session.ended = { [activity, queue] in
            activity.connections.withLock { $0[key] = nil }
            queue.releaseAll(context.owner ?? identity.session)
        }
        session.generation = { [self] in generation.withLock { $0 } }
        return session
    }

    /// What `help` shows. It can wait for a browser, so the caller bounds it. nil: one engine did not say.
    package func openSessions() -> [BackendSessionRow]? {
        var rows: [BackendSessionRow] = []
        for route in activity.backendRoutes.withLock({ $0 }) {
            guard let known = route.knownSessions() else { return nil }
            rows += known
        }
        return rows
    }

    /// Call it after a cancellation flag of a caller changed, and outside the lock of that flag.
    public func wakeWaiters() { queue.wakeWaiters() }

    public func claims(_ line: Data) -> Bool { service?.claims(line) == true }

    @available(*, noasync)
    public func serve(_ fd: Int32) {
        guard let service else { close(fd); return }
        service.serve(fd) { [self] in closeSessions() }
    }

    public func status() -> [String: Any] {
        let snap = queue.snapshot()
        return ["holders": snap.holders.mapValues { $0.label }, "queues": snap.queues.mapValues { $0.map(\.label) }]
    }

    @available(*, noasync)
    public func closeSessions(until deadline: DispatchTime? = nil) {
        // Only the hosted stop supplies a deadline. Its extension is draining concurrently.
        if let deadline { engines.lifetime.stop(until: deadline) }
        reset.withLock {
            if deadline == nil { service?.closeSessions() }
            engines.reset()
            if deadline != nil { engines.lifetime.expire() }
            extensions.reset()
            appleEvents.reset()
            generation.withLock { $0 += 1 }
        }
    }

    @available(*, noasync)
    public func stop() {
        reset.withLock { service?.stop() }
    }
}
