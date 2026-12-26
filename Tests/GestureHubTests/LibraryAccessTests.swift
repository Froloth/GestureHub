import Foundation
@testable import GestureAutomationServer
import GestureKit
@testable import SimulatorPanel
@testable import SimulatorTurbo
import Testing

/// The library window and the pairing panel follow the rules of `gesturectl`: the boot budget and the leases.
struct LibraryAccessTests {
    private struct Full: Error {}

    private func store(_ body: (LeaseStore) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(LeaseStore(directory: directory))
    }

    @Test func aFullBudgetCreatesNothing() throws {
        try store { store in
            #expect(throws: Full.self) {
                try NewDevice.create(boots: true, store: store, checkBudget: { _ in throw Full() }, make: {
                    Issue.record("created")
                    return "NEW"
                }, boot: { _ in Issue.record("booted") })
            }
            // Without a boot the budget does not matter.
            let made = try NewDevice.create(boots: false, store: store, checkBudget: { _ in throw Full() }, make: { "NEW" },
                                            boot: { _ in Issue.record("booted") })
            #expect(made == "NEW")
        }
    }

    @Test func theNewDeviceIsLeasedWhileItBoots() throws {
        try store { store in
            var checked: [String] = [], held: DeviceLease?
            _ = try NewDevice.create(boots: true, store: store, checkBudget: { checked.append($0) }, make: { "NEW" },
                                     boot: { held = store.lease(for: $0) })
            #expect(checked == ["", "NEW"])
            #expect(held?.kind == .command)
            #expect(store.lease(for: "NEW") == nil)
        }
    }

    @Test func aFailedBootSaysThatTheDeviceExists() throws {
        try store { store in
            #expect(throws: GestureHubError.self) {
                try NewDevice.create(boots: true, store: store, checkBudget: { _ in }, make: { "NEW" }, boot: { _ in throw Full() })
            }
            #expect(store.lease(for: "NEW") == nil)
        }
    }

    private func pairing(_ store: LeaseStore, _ lease: DeviceLease?, _ done: @escaping (String) -> Void) -> Pairing {
        var pairing = Pairing(person: lease, store: store)
        pairing.devices = { ["W", "P"].map { .init(udid: $0, name: $0, isBooted: false, runtimeName: "") } }
        pairing.list = { [SimDevicePairInfo(pairUDID: "PAIR", watchUDID: "W", watchName: "W", watchState: "", phoneUDID: "P", phoneName: "P",
                                            phoneState: "", isActive: true)] }
        pairing.create = { watch, phone in done("create \(watch) \(phone)"); return "PAIR" }
        pairing.unpair = { done("unpair \($0)") }
        return pairing
    }

    @Test func pairingRespectsTheLeaseOfAnAgent() throws {
        try store { store in
            var done: [String] = []
            let agent = try store.acquire(.init(udid: "P", owner: "agent", pid: getpid()))
            #expect(throws: (any Error).self) { try pairing(store, nil) { done.append($0) }.run("create", "W", "P") }
            #expect(throws: (any Error).self) { try pairing(store, nil) { done.append($0) }.run("unpair", "PAIR") }
            #expect(done.isEmpty)
            _ = try store.release(token: agent.token)
            _ = try pairing(store, nil) { done.append($0) }.run("create", "W", "P")
            _ = try pairing(store, nil) { done.append($0) }.run("unpair", "PAIR")
            #expect(done == ["create W P", "unpair PAIR"] && store.leases().isEmpty)
        }
    }

    /// The person holds a lease on the device that the window shows. It must not stand in the way, and it stays.
    @Test func theLeaseOfThisWindowIsUsed() throws {
        try store { store in
            var done: [String] = []
            for udid in ["W", "OTHER"] {
                let human = try store.acquire(.init(udid: udid, owner: "human", kind: .human, ttl: 60, pid: getpid()))
                _ = try pairing(store, human) { done.append($0) }.run("create", "W", "P")
                #expect(store.lease(for: udid)?.token == human.token && store.lease(for: "P") == nil)
                _ = try store.release(token: human.token)
            }
            #expect(done == ["create W P", "create W P"])
        }
    }
}
