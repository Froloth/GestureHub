import Testing
import Foundation
import Darwin
@testable import GestureCore
@testable import SimulatorCoordination
@testable import GestureKit

private func tempStore() -> LeaseStore {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gesturehub-lease-\(UUID().uuidString)")
    return LeaseStore(directory: dir)
}

@Test func secondAgentIsRejectedWhileDeviceIsLeased() throws {
    let store = tempStore()
    let a = try store.acquire(.init(udid: "D1", owner: "agent-a", ttl: 60))
    #expect(throws: LeaseError.self) {
        try store.acquire(.init(udid: "D1", owner: "agent-b", ttl: 60))
    }
    // 다른 기기는 빌릴 수 있다.
    _ = try store.acquire(.init(udid: "D2", owner: "agent-b", ttl: 60))
    #expect(store.lease(for: "D1")?.token == a.token)
    try store.release(token: a.token)
    let b = try store.acquire(.init(udid: "D1", owner: "agent-b", ttl: 60))
    #expect(b.owner == "agent-b")
}

@Test func sameHolderRenewsInsteadOfFailing() throws {
    let store = tempStore()
    let first = try store.acquire(.init(udid: "D1", owner: "agent-a", ttl: 10))
    let again = try store.acquire(.init(udid: "D1", owner: "agent-a", ttl: 100))
    #expect(first.token == again.token)
    #expect(again.remaining > 50)
}

@Test func expiredLeaseIsReclaimed() throws {
    let store = tempStore()
    // TTL is at least 5 s now, so age the lease in the registry instead of sleeping.
    _ = try store.acquire(.init(udid: "D1", owner: "agent-a", ttl: 5))
    try store.withRegistry { $0.leases["D1"]?.expiresAt = Date().addingTimeInterval(-1) }
    let b = try store.acquire(.init(udid: "D1", owner: "agent-b", ttl: 60))
    #expect(b.owner == "agent-b")
}

// MARK: TTL·wait 경계

@Test func clampTTLAndWaitHandleExtremeValues() {
    #expect(LeaseStore.ttlRange == 5...86_400)
    #expect(LeaseStore.clampTTL(0) == 5)
    #expect(LeaseStore.clampTTL(-1) == 5)
    #expect(LeaseStore.clampTTL(.nan) == 900)
    #expect(LeaseStore.clampTTL(.infinity) == 900)
    #expect(LeaseStore.clampTTL(-.infinity) == 900)
    #expect(LeaseStore.clampTTL(1e9) == 86_400)
    #expect(LeaseStore.clampTTL(120) == 120)
    #expect(LeaseStore.clampWait(-1) == 0)
    #expect(LeaseStore.clampWait(.nan) == 0)
    #expect(LeaseStore.clampWait(.infinity) == 0)
    #expect(LeaseStore.clampWait(1e9) == 3_600)
    #expect(LeaseStore.clampWait(12.5) == 12.5)
}

@Test func requestClampsTTLAndWaitOnInitAndAssignment() {
    let cases: [(TimeInterval, TimeInterval)] = [(0, 5), (-1, 5), (.nan, 900), (1e9, 86_400)]
    #expect(cases.count == 4)
    for (input, expected) in cases {
        var r = LeaseStore.Request(udid: "D1", owner: "a", ttl: input, wait: input)
        #expect(r.ttl == expected, "ttl \(input)")
        #expect(r.wait.isFinite && LeaseStore.waitRange.contains(r.wait), "wait \(input)")
        r.ttl = input
        r.wait = input
        #expect(r.ttl == expected, "assigned ttl \(input)")
        #expect(r.wait.isFinite && LeaseStore.waitRange.contains(r.wait), "assigned wait \(input)")
    }
}

@Test func acquireAndRenewNeverStoreNonFiniteOrTinyExpiry() throws {
    let store = tempStore()
    let cases: [(String, TimeInterval, TimeInterval)] = [("Z0", 0, 5), ("ZM", -1, 5), ("ZN", .nan, 900), ("ZB", 1e9, 86_400)]
    #expect(cases.count == 4)
    for (udid, ttl, expected) in cases {
        let lease = try store.acquire(.init(udid: udid, owner: "a", ttl: ttl, wait: .nan))
        let length = lease.expiresAt.timeIntervalSince(lease.acquiredAt)
        #expect(length.isFinite)
        #expect(abs(length - expected) < 1, "\(udid): \(length)")
        // Still held right away (ttl 0 used to expire on the spot).
        #expect(store.lease(for: udid)?.token == lease.token)
        let renewed = try store.renew(token: lease.token, ttl: .infinity)
        #expect(renewed.expiresAt.timeIntervalSinceNow.isFinite)
        #expect(renewed.expiresAt.timeIntervalSinceNow <= 86_400 + 1)
        let validated = try store.validate(token: lease.token, udid: udid, extend: 1e12)
        #expect(validated.expiresAt.timeIntervalSinceNow <= 86_400 + 1)
    }
}

@Suite(.serialized) struct LeaseTimingTests {
    @Test func leaseKeeperClampsTTLSoTheTimerNeverStorms() throws {
        let store = tempStore()
        let lease = try store.acquire(.init(udid: "K1", owner: "a", ttl: 60))
        let cases: [(TimeInterval, TimeInterval)] = [(0, 5), (-1, 5), (.nan, 900), (.infinity, 900), (1e9, 86_400)]
        #expect(cases.count == 5)
        for (input, expected) in cases {
            let keeper = LeaseKeeper(store: store, token: lease.token, ttl: input)
            defer { keeper.stop() }
            #expect(keeper.ttl == expected, "ttl \(input)")
            #expect(keeper.renewInterval.isFinite && keeper.renewInterval >= 5.0 / 3, "interval \(keeper.renewInterval)")
        }
        // A keeper on the minimum ttl renews within ~1.7 s and keeps the lease alive.
        let keeper = LeaseKeeper(store: store, token: lease.token, ttl: 0)
        defer { keeper.stop() }
        let before = try #require(store.lease(token: lease.token)).renewedAt
        let pollDeadline = Date().addingTimeInterval(6.0)
        var after = try #require(store.lease(token: lease.token))
        while after.renewedAt <= before && Date() < pollDeadline {
            Thread.sleep(forTimeInterval: 0.1)
            after = try #require(store.lease(token: lease.token))
        }
        #expect(after.renewedAt > before)
        #expect(after.expiresAt > Date())
        keeper.stop()
        keeper.stop() // idempotent
    }

    @Test func leaseOfDeadProcessIsReclaimed() throws {
        let store = tempStore()
        // 바로 끝나는 프로세스의 pid로 임대를 잡는다.
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/true")
        try task.run()
        let pid = task.processIdentifier
        _ = try store.acquire(.init(udid: "D1", owner: "dead", ttl: 600, pid: pid))
        task.waitUntilExit()
        Thread.sleep(forTimeInterval: 0.1)
        #expect(store.lease(for: "D1") == nil)
    }

    @Test func waiterGetsDeviceWhenReleased() throws {
        let store = tempStore()
        let a = try store.acquire(.init(udid: "D1", owner: "agent-a", ttl: 60))
        Thread.detachNewThread {
            Thread.sleep(forTimeInterval: 0.5)
            _ = try? store.release(token: a.token)
        }
        let started = Date()
        let b = try store.acquire(.init(udid: "D1", owner: "agent-b", ttl: 60, wait: 15))
        #expect(b.owner == "agent-b")
        #expect(Date().timeIntervalSince(started) >= 0.4)
    }

    @Test func waitersAreServedInOrder() throws {
        let store = tempStore()
        let holder = try store.acquire(.init(udid: "D1", owner: "holder", ttl: 60))
        let order = OrderLog()
        let group = DispatchGroup()
        for (i, name) in ["first", "second", "third"].enumerated() {
            group.enter()
            Thread.detachNewThread {
                defer { group.leave() }
                if i > 0 { Thread.sleep(forTimeInterval: Double(i) * 0.25) }
                guard let lease = try? store.acquire(.init(udid: "D1", owner: name, ttl: 60, wait: 15)) else { return }
                order.append(name)
                Thread.sleep(forTimeInterval: 0.2)
                _ = try? store.release(token: lease.token)
            }
        }
        Thread.sleep(forTimeInterval: 1.0)
        try store.release(token: holder.token)
        group.wait()
        #expect(order.items == ["first", "second", "third"])
    }
}

@Test func protectedDeviceCannotBeLeasedByAgents() throws {
    let store = tempStore()
    try store.protect(udid: "WORK", note: "개인 작업용")
    for spelling in ["WORK", "work", "Work"] { #expect(store.isProtected(spelling)) }
    #expect(!store.isProtected("OTHER"))
    #expect(throws: LeaseError.self) {
        try store.acquire(.init(udid: "WORK", owner: "agent-a", ttl: 60))
    }
    // 사람(앱)은 보호를 무시하고 쓸 수 있다.
    let human = try store.acquire(.init(udid: "WORK", owner: "me", kind: .human, ttl: 60, ignoreProtection: true))
    #expect(human.kind == .human)
    try store.unprotect(udid: "WORK")
    #expect(!store.isProtected("WORK"))
}

@Test func tokenIsBoundToItsDevice() throws {
    let store = tempStore()
    let a = try store.acquire(.init(udid: "D1", owner: "agent-a", ttl: 60))
    #expect(throws: LeaseError.self) { try store.validate(token: a.token, udid: "D2") }
    let extended = try store.validate(token: a.token, udid: "D1", extend: 300)
    #expect(extended.remaining > 200)
}

@Test func forceReleaseTakesDeviceBack() throws {
    let store = tempStore()
    _ = try store.acquire(.init(udid: "D1", owner: "agent-a", ttl: 60))
    let taken = try store.acquire(.init(udid: "D1", owner: "me", kind: .human, ttl: 60, force: true))
    #expect(taken.kind == .human)
    #expect(store.lease(for: "D1")?.owner == "me")
}

private final class OrderLog: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var items: [String] = []
    func append(_ s: String) { lock.lock(); items.append(s); lock.unlock() }
}

@Test(arguments: [("WORK-A", "work-a"), ("work-a", "WORK-A")])
func protectionCoversEverySpellingOfALease(_ stored: String, _ requested: String) throws {
    let store = tempStore()
    try store.protect(udid: stored, note: "fixture")
    // Version 2.3.0 kept the spelling of the caller in this file.
    let file = store.directory.appendingPathComponent("registry.json")
    try Data(String(contentsOf: file, encoding: .utf8).replacingOccurrences(of: "WORK-A", with: stored).utf8).write(to: file)
    var refused: DeviceProtection?
    do {
        _ = try store.acquire(.init(udid: requested, owner: "agent-a", ttl: 60))
    } catch LeaseError.protected(let protection) {
        refused = protection
    }
    #expect(refused?.udid.uppercased() == "WORK-A")
    #expect(refused?.note == "fixture")
    let human = try store.acquire(.init(udid: requested, owner: "me", kind: .human, ttl: 60, ignoreProtection: true))
    #expect(human.udid == "WORK-A")
}

@Test(arguments: [("WORK-A", "work-a"), ("work-a", "WORK-A")])
func aSecondLeaseIsRefusedInEverySpelling(_ held: String, _ requested: String) throws {
    let store = tempStore()
    let first = try store.acquire(.init(udid: held, owner: "agent-a", ttl: 60))
    #expect {
        try store.acquire(.init(udid: requested, owner: "agent-b", ttl: 60))
    } throws: { error in
        if case LeaseError.busy(let lease) = error { lease.token == first.token } else { false }
    }
    #expect(store.lease(for: requested)?.token == first.token)
}
