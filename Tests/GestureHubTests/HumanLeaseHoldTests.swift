import Foundation
import GestureKit
@testable import SimulatorPanel
import Testing

@MainActor
struct HumanLeaseHoldTests {
    private func lease(in body: (LeaseStore, HumanLeaseHold, DeviceLease) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = LeaseStore(directory: directory)
        let human = try store.acquire(.init(udid: "device", owner: "human", kind: .human, ttl: 20, pid: getpid()))
        try body(store, HumanLeaseHold(store: store), human)
    }

    @Test func releaseWaitsForTheLastAction() throws {
        try lease { store, hold, human in
            hold.begin(human.token)
            hold.begin(human.token)
            hold.release(human.token)
            #expect(store.lease(for: "device")?.token == human.token)
            hold.end(human.token)
            #expect(store.lease(for: "device")?.token == human.token)
            hold.end(human.token)
            #expect(store.lease(for: "device") == nil)
            #expect(!hold.isRunning(human.token))
        }
    }

    @Test func releaseWithoutAnActionIsImmediate() throws {
        try lease { store, hold, human in
            hold.release(human.token)
            #expect(store.lease(for: "device") == nil)
        }
    }

    @Test func returningToTheDeviceKeepsTheLease() throws {
        try lease { store, hold, human in
            hold.begin(human.token)
            hold.release(human.token)
            hold.keep(human.token)
            hold.end(human.token)
            #expect(store.lease(for: "device")?.token == human.token)
        }
    }

    @Test func aRunningActionRenewsItsLease() throws {
        try lease { store, hold, human in
            hold.begin(human.token)
            defer { hold.end(human.token) }
            hold.renew()
            let renewed = try #require(store.lease(for: "device"))
            #expect(renewed.expiresAt > human.expiresAt + 10)
        }
    }
}
