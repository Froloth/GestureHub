import Foundation
import GestureCore
import Testing
@testable import SimulatorCoordination

struct SimulatorAccessTests {
    private struct Item: SimulatorIdentity {
        let udid: String
        let name: String
        let isBooted: Bool
        var runtimeName = "iOS"
    }

    @Test func leaseENewRestoreDestinationIgnoresEndedDefault() throws {
        let store = connectionStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let words = ["saved", "restore"]
        let fresh = CommandLease.use(words, named: false, force: false)
        #expect(try CommandLease.select(fresh, explicit: nil, inherited: "ended", target: nil, store: store) == nil)
        let existing = CommandLease.use(words, named: true, force: false)
        #expect(throws: LeaseError.self) {
            try CommandLease.select(existing, explicit: nil, inherited: "ended", target: nil, store: store)
        }
    }

    @Test func unreadableRegistryIsNeverReplaced() throws {
        let store = connectionStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        try store.checkReadable()
        let file = store.directory.appendingPathComponent("registry.json")
        let corrupt = Data("bad".utf8)
        try corrupt.write(to: file)
        let error = try #require(throws: LeaseError.self) { try store.checkReadable() }
        #expect(error.localizedDescription.contains(file.path) && error.localizedDescription.contains("backup"))
        #expect(throws: LeaseError.self) { try store.acquire(.init(udid: "A", owner: "test")) }
        #expect(try Data(contentsOf: file) == corrupt)
    }

    @Test func repliesToACommandArePrivateToItsSession() throws {
        let store = connectionStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let holder = try store.acquire(.init(udid: "A", owner: "first"))
        let handoffs = HandoffStore(directory: store.directory, leases: store)
        let from = AgentIdentity(agentName: "agent", provider: "test", sessionID: "session")
        try handoffs.requestHandoff(udid: "A", from: from)
        try handoffs.releaseTo(token: holder.token, recipientOwner: "session")
        #expect(handoffs.pendingNotices(forOwner: "agent").isEmpty)
        #expect(handoffs.pendingNotices(forOwner: "session").count == 1)
    }

    @Test func reservationsNameTheCaller() throws {
        let store = connectionStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        try store.withAccess(.command, devices: ["A"], owner: "build", purpose: "restart") { _ in
            let held = try #require(store.lease(for: "A"))
            #expect(held.owner.hasPrefix("build-") && held.purpose == "restart" && held.identity != nil)
        }
        #expect(store.leases().isEmpty)
    }

    @Test("device-R2 result error") func namesAndIdentifiers() throws {
        let list = [Item(udid: "A", name: "Phone", isBooted: false), Item(udid: "B", name: "phone", isBooted: true),
                    Item(udid: "C", name: "A", isBooted: true)]
        #expect(try resolveSimulator("a", in: list, changing: true).udid == "A")
        #expect(try resolveSimulator("Phone", in: list, changing: false).udid == "B")
        #expect(throws: GestureHubError.self) { try resolveSimulator("absent", in: list, changing: false) }
        do {
            _ = try resolveSimulator("PHONE", in: list, changing: true)
            Issue.record("Ambiguous name accepted")
        } catch { #expect(error.localizedDescription.contains("A, B")) }
        for changing in [false, true] {
            var list = [Item(udid: "A", name: "Phone", isBooted: false), Item(udid: "B", name: "phone", isBooted: false, runtimeName: "")]
            #expect(try resolveSimulator("Phone", in: list, changing: changing).udid == "A")
            #expect(try resolveSimulator("b", in: list, changing: changing).udid == "B")
            list.removeFirst()
            #expect(throws: GestureHubError.self) { try resolveSimulator("Phone", in: list, changing: changing) }
        }
    }

    @Test func accessAfterProtection() throws {
        let store = connectionStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let own = try store.acquire(.init(udid: "A", owner: "one"))
        let caller = SimulatorCaller.mcp(legacy: false) { $0.token == own.token }
        let other = SimulatorCaller.mcp(legacy: true) { _ in false }
        #expect(try store.authorize(caller, udid: "a", intent: .operate)?.token == own.token)
        #expect(try store.authorize(.command, udid: "A", intent: .operate, token: own.token) != nil)
        #expect(throws: GestureHubError.self) { try store.authorize(other, udid: "A", intent: .operate, token: own.token) }
        #expect(throws: GestureHubError.self) { try store.authorize(.remote, udid: "A", intent: .operate, force: true) }
        #expect(try store.authorize(.web, udid: "A", intent: .operate, force: true) == nil)
        #expect(try store.authorize(other, udid: "B", intent: .change) == nil)
        try store.protect(udid: "a", note: nil)
        let file = store.directory.appendingPathComponent("registry.json")
        let before = try Data(contentsOf: file)
        for source in [caller, other, .command, .web, .remote] {
            #expect(throws: GestureHubError.self) { try store.authorize(source, udid: "A", intent: .operate, token: own.token) }
            #expect(throws: GestureHubError.self) { try store.authorize(source, udid: "A", intent: .change, force: true) }
        }
        #expect(try store.authorize(caller, udid: "A", intent: .finish)?.token == own.token)
        #expect(try Data(contentsOf: file) == before)
    }
}

@Test func inheritedCommandLeaseOnlyAppliesToItsWork() throws {
    let store = connectionStore()
    defer { try? FileManager.default.removeItem(at: store.directory) }
    let mine = try store.acquire(.init(udid: "A", owner: "one"))
    func select(_ use: CommandLease.Use, _ target: String? = nil, explicit: String? = nil) throws -> String? {
        try CommandLease.select(use, explicit: explicit, inherited: mine.token, target: target, store: store)
    }
    #expect(try select(.ignore) == nil)
    #expect(try select(.read, "B") == nil)
    #expect(try select(.read, "A") == mine.token)
    #expect(try select(.poolDown) == nil)
    #expect(throws: LeaseError.self) { try select(.operate, "B") }
    #expect(throws: LeaseError.self) { try select(.ignore, "B", explicit: mine.token) }
    try store.registerPool(.init(udid: "A", name: "phone", createdAt: Date(), createdBy: "one"))
    #expect(try select(.poolDown) == mine.token)
    try store.protect(udid: "A", note: nil)
    #expect(try select(.poolDown) == nil)
    #expect(try select(.poolDown, explicit: mine.token) == mine.token)
    _ = try store.release(token: mine.token)
    #expect(try select(.release, "A") == mine.token)
    #expect(try select(.read) == nil)
    #expect(throws: LeaseError.self) { try select(.operate) }
}
