import Testing
import Foundation
import Darwin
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
    _ = try store.acquire(.init(udid: "D1", owner: "agent-a", ttl: 0.2))
    Thread.sleep(forTimeInterval: 0.3)
    let b = try store.acquire(.init(udid: "D1", owner: "agent-b", ttl: 60))
    #expect(b.owner == "agent-b")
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
    DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) { _ = try? store.release(token: a.token) }
    let started = Date()
    let b = try store.acquire(.init(udid: "D1", owner: "agent-b", ttl: 60, wait: 5))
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
        DispatchQueue.global().asyncAfter(deadline: .now() + Double(i) * 0.25) {
            defer { group.leave() }
            guard let lease = try? store.acquire(.init(udid: "D1", owner: name, ttl: 60, wait: 10)) else { return }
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

@Test func protectedDeviceCannotBeLeasedByAgents() throws {
    let store = tempStore()
    try store.protect(udid: "WORK", note: "개인 작업용")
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
