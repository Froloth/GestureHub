import AppKit
import HubCore
@testable import MacControl
import Testing

func macTestFolder() throws -> URL {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("m-" + UUID().uuidString.prefix(10))
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    return root
}

@Suite(.serialized)
struct AreaTests {
    /// Short: the path of a socket below it must stay under 100 bytes.
    static let areaURL = URL(fileURLWithPath: "/tmp").appendingPathComponent("a-" + UUID().uuidString.prefix(10))
    @Test func restartArea() throws {
        let root = Self.areaURL
        defer { try? FileManager.default.removeItem(at: root) }
        let config = hostedConfiguration(root)
        let slot = FocusSlot<AgentSession>()
        let queue = CoordinationCoordinator()
        let drained = DispatchSemaphore(value: 0)
        var log = EventLog()
        let area = MacArea(configuration: config, didQuit: { drained.signal() }, closeFocus: { session in
            guard slot.current === session else { return }
            #expect(log.types == [.keyDown, .keyUp])
            #expect(session.services.tutor.isOwned(by: session))
            _ = slot.close(session, owner: session.activityID.uuidString, coordinator: queue) { true }
        })
        let identity = MacAgentIdentity(agent: "test", session: "fixture", pid: getpid())
        for round in 0..<3 {
            if round != 1 { try area.start() }
            #expect(FileManager.default.fileExists(atPath: config.companion.path))
            let conn = try initialized(area, identity: identity, config: config)
            #expect(!MacCall(conn).postsEvents)
            log = EventLog()
            try slot.install(conn)
            _ = queue.acquire(resource: .desktopFocus, holder: conn.coordinationHolder(tool: "act"), waitSeconds: 0)
            // The queue of the walkthrough belongs to the process, and other tests use it at the same time.
            let holder = conn.coordinationHolder(tool: "tutor")
            _ = coordination.acquire(resource: .tutor, holder: holder, waitSeconds: 10)
            let engine = try TutorEngine.start(title: nil, app: "Test", bundleID: nil, steps: [["title": "Test"]])
            conn.services.tutor.install(engine, session: conn, target: nil, args: [:], pins: [:])
            let call = MacCall(conn, prepare: { _, _ in }, recorder: log.record)
            try call.bind(.background(-21))
            let event = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 1, keyDown: true))
            try call.deliver(event, to: -21)
            let snapshot = area.snapshot()
            #expect(snapshot.sessions.first?.label == "test")
            #expect(snapshot.status.str("version") == config.version && snapshot.status.str("tutor") != nil)
            #expect(snapshot.coordination.holders[.tutor]?.sessionID == conn.activityID.uuidString)
            if round == 0 {
                area.handle(["mac-cu": "quit"], for: conn)
            } else {
                area.stop { drained.signal() }
            }
            try #require(drained.wait(timeout: .now() + 10) == .success)
            #expect(call.approvalCancellation.isCancelled && log.types == [.keyDown, .keyUp])
            #expect(slot.current == nil && queue.holder(for: .desktopFocus) == nil)
            #expect(area.snapshot().sessions.isEmpty && area.snapshot().status.str("tutor") == nil)
            #expect(coordination.holder(for: .tutor)?.sessionID != holder.sessionID)
            #expect(FileManager.default.fileExists(atPath: config.companion.path) == (round == 0))
        }
    }

    private func initialized(_ area: MacArea, identity: MacAgentIdentity,
                             config: MacConfiguration) throws -> AgentSession {
        var reply = [String: Any]()
        let wrote = DispatchSemaphore(value: 0)
        let conn = try #require(area.open(identity: identity, version: "probe") { reply = $0; wrote.signal() })
        area.handle(["mac-cu": "hello", "agent": "spoof"], for: conn)
        try #require(wrote.wait(timeout: .now() + 10) == .success)
        #expect(reply.str("version") == config.version)
        #expect(conn.identity == identity && conn.version == "probe")
        area.handle(["jsonrpc": "2.0", "method": "initialize", "id": 1], for: conn)
        try #require(wrote.wait(timeout: .now() + 10) == .success)
        #expect(reply.dict("result")?.dict("serverInfo")?.str("version") == config.version)
        return conn
    }
}

extension AreaTests {
    @Test func unstartedStatus() throws {
        let root = try macTestFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let config = hostedConfiguration(root)
        try Data(#"{"input":"foreground"}"#.utf8).write(to: config.modes)
        let snapshot = MacArea(configuration: config).snapshot()
        #expect(snapshot.modes["input"] == "foreground" && snapshot.status.bool("running") == false)
    }

    @Test func boundedDrain() throws {
        let root = Self.areaURL
        defer { try? FileManager.default.removeItem(at: root) }
        let config = hostedConfiguration(root)
        let drained = DispatchSemaphore(value: 0)
        let closed = DispatchSemaphore(value: 0)
        var expire: (() -> Void)?
        let area = MacArea(configuration: config, didQuit: { drained.signal() }, scheduleLimit: { seconds, action in
            #expect(seconds == 5)
            expire = action
        }, closeFocus: releaseDesktopFocus)
        try area.start()
        let identity = MacAgentIdentity(agent: "test", session: "blocked", pid: getpid())
        for quit in [true, false] {
            let conn = try #require(area.open(identity: identity, version: "1", closed: { closed.signal() },
                                              writer: { _ in }))
            let script = ScriptBlock(owner: conn)
            try script.start()
            defer { script.release.signal() }
            if quit { area.handle(["mac-cu": "quit"], for: conn) } else { area.stop { drained.signal() } }
            try #require(script.reply.wait(timeout: .now() + 10) == .success)
            let trigger = try #require(expire)
            trigger()
            trigger()
            try #require(drained.wait(timeout: .now() + 10) == .success)
            #expect(drained.wait(timeout: .now()) == .timedOut)
            #expect(area.snapshot().status.dicts("sessions")?.first?.bool("alive") == false)
            #expect(coordination.holder(for: .browser(script.engine))?.sessionID == conn.activityID.uuidString)
            if quit {
                let next = try initialized(area, identity: identity, config: config)
                area.end(next)
            } else {
                #expect(area.snapshot().status.bool("running") == false)
            }
            try #require(closed.wait(timeout: .now() + 10) == .success)
            script.release.signal()
            let rival = AgentSession().coordinationHolder(tool: "browser")
            let key = CoordinationResource.browser(script.engine)
            guard case .acquired = coordination.acquire(resource: key, holder: rival, waitSeconds: 10) else {
                Issue.record("Script grant survived its worker")
                return
            }
            coordination.release(resource: key, sessionID: rival.sessionID)
        }
    }

    @Test func unlinkBeforeEOF() throws {
        let config = hostedConfiguration(Self.areaURL)
        defer { try? FileManager.default.removeItem(at: Self.areaURL) }
        var pair = [Int32](repeating: -1, count: 2)
        try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0)
        defer { close(pair[0]) }
        let listener = socket(AF_UNIX, SOCK_STREAM, 0)
        try #require(listener >= 0)
        defer { close(listener) }
        let stopped = DispatchSemaphore(value: 0)
        var unlinks = 0
        let area = MacArea(configuration: config, didQuit: { stopped.signal() }, relinquish: {
            unlinks += 1
            unlink(config.socket.path)
        }, closeFocus: releaseDesktopFocus)
        try area.start()
        try #require(withAddress(config.socket) { bind(listener, $0, $1) } == 0 && listen(listener, 1) == 0)
        let busy = try #require(area.open(identity: nil, version: "1") { _ in })
        busy.scripts.enter()
        let client = try #require(area.open(identity: nil, version: "1", closed: { close(pair[1]) }, writer: { _ in }))
        area.handle(["mac-cu": "quit"], for: client)
        var event = pollfd(fd: pair[0], events: Int16(POLLIN), revents: 0)
        let ready = poll(&event, 1, 10000)
        var byte: UInt8 = 0
        #expect(ready == 1 && read(pair[0], &byte, 1) == 0)
        #expect(!FileManager.default.fileExists(atPath: config.socket.path))
        busy.scripts.leave()
        try #require(stopped.wait(timeout: .now() + 10) == .success)
        #expect(unlinks == 1)
    }
}
