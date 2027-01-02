import ABCore
@testable import ABDaemon
import ABProtocol
@testable import BrowserKit
import Foundation
import HubCatalog
@testable import HubDaemon
import Synchronization
import Testing

extension JoinedChromiumTests {
    @Test func takeoverAndHandbackWhileQueued() async throws {
        try await FixtureThread.run { try Self.queuedWrite() }
    }

    private static func queuedWrite() throws {
        let path = URL(fileURLWithPath: "/tmp/cq-" + UUID().uuidString.prefix(10))
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: path) }
        let file = path.appendingPathComponent("browser.json")
        try JSONEncoder().encode(["pin": #require(commandPin)]).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        let host = try HostedBrowser(settings: BrowserSettings(state: path, isolated: true), build: "5")
        defer { host.stop(until: .now() + 5); host.releaseLocks() }
        let identity = SessionIdentity(agent: "fixture", session: "writer", project: "test",
                                       pid: getpid(), processStart: nil)
        let session = try SessionID("queued")
        let params: [String: JSONValue] = ["session": .string(session.rawValue)]
        let context = BrowserContext(owner: "reader", list: .new, policy: .permissive,
                                     enter: BrowserContext.standalone.enter) { false }
        let reader = host.area.makeSession(identity: identity, context: context)
        let missing = #expect(throws: BrowserError.self) {
            try host.command(.controlWaitHumanDone, params: params, session: session, caller: reader)
        }
        #expect(missing?.code == "session_not_found")
        #expect(missing?.message.contains("browserctl") == false)
        #expect(waitFor { await host.sessionPID(session.rawValue) } == nil)
        _ = try host.command(.tabList, params: params, session: session, caller: reader)
        let daemon = try #require(host.service.current)
        try contend(host, reader: reader, session: session, identity: identity)
        waitFor { await daemon.sessions.markCrashed(session) }
        let failure = #expect(throws: BrowserError.self) {
            try host.command(.tabList, params: params, session: session, caller: reader)
        }
        #expect(failure?.code == "browser_crashed")
        #expect(failure?.message.contains("browser quit") == true)
        let quit = reader.call(["action": "quit", "engine": "chromium", "session": session.rawValue])
        #expect(quit["isError"] == nil, "\(quit)")
        #expect(waitFor { await daemon.sessions.list().isEmpty })
        _ = try host.command(.tabList, params: params, session: session, caller: reader)
    }

    private static func contend(_ host: HostedBrowser, reader: BrowserSession, session: SessionID,
                                identity: SessionIdentity) throws {
        let daemon = try #require(host.service.current)
        let params: [String: JSONValue] = ["session": .string(session.rawValue)]
        let queue = host.area.queue
        let resource = AutomatedChrome.resource(session: session.rawValue)
        _ = try queue.acquire(resource, by: BrowserCaller(identity, owner: "other"), purpose: "click", seconds: 0)
        defer { queue.releaseAll("other") }
        try #require(!HostedDaemon.needsTurn(.controlRequestHuman))
        try #require(!HostedDaemon.needsTurn(.downloadWait))
        let before = waitFor { await daemon.leaseEpoch(session: session) }
        _ = try host.command(.controlRequestHuman, params: params, session: session, caller: reader)
        let after = waitFor { await daemon.leaseEpoch(session: session) }
        #expect(after.human == false && after.epoch == before.epoch && after.asksForPerson)
        let waiting = params.merging(["timeoutMs": 200]) { old, _ in old }
        let timeout = #expect(throws: BrowserError.self) {
            try host.command(.downloadWait, params: waiting, session: session, caller: reader)
        }
        #expect(timeout?.kind == .timeout)
        let done = DispatchSemaphore(value: 0)
        let code = Mutex<String?>(nil)
        Thread.detachNewThread {
            defer { done.signal() }
            do {
                let writer = host.area.makeSession(identity: identity)
                _ = try host.command(.tabNew, params: params, session: session, caller: writer)
            } catch {
                code.withLock { $0 = (error as? BrowserError)?.code }
            }
        }
        let limit = ContinuousClock.now + .seconds(3)
        while queue.waiting(behind: "other").isEmpty, ContinuousClock.now < limit { usleep(5_000) }
        try #require(queue.waiting(behind: "other").count == 1)
        _ = try blocking { () async throws(ABError) in try await daemon.command(.controlTakeover, params) }
        _ = try blocking { () async throws(ABError) in try await daemon.command(.controlHandback, params) }
        queue.releaseAll("other")
        try #require(done.wait(timeout: .now() + 5) == .success)
        #expect(code.withLock { $0 } == "stale_ref")
        let result = try host.command(.tabList, params: params, session: session, caller: reader)
        #expect(result["tabs"]?.arrayValue?.count == 1)
    }
}
