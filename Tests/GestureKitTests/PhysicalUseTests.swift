import Foundation
@testable import GestureAutomationServer
@testable import PhysicalDeviceKit
import Synchronization
import Testing

/// What the person sees about real devices in the menus of the app, and the two things that they can do there.
struct PhysicalUseTests {
    private let day = Int(PhysicalWork.usualSeconds)

    private func device(_ name: String = "Test iPad", _ id: UUID = UUID(), hardware: String? = "00008000-000B") -> PhysicalDeviceInfo {
        PhysicalDeviceInfo(identifier: id, name: name, platform: .iPad, transport: "wired", connectionState: "connected",
                           pairingState: "paired", tunnelState: "connected", hardwareUDID: hardware)
    }

    /// A connection that has selected the device.
    private func agent(_ host: PhysicalDeviceHost, _ device: PhysicalDeviceInfo, _ seconds: TimeInterval? = nil, _ purpose: String? = nil,
                       label: String = "Codex · app", pid: Int32 = 7, as choice: PhysicalDeviceChoice = .ordinary) throws -> PhysicalDeviceAllowanceStore {
        let store = host.selection(name: "session", label: label, pid: pid)
        try store.allow(deviceID: device.identifier.uuidString, in: [device], as: choice, for: PhysicalWork(seconds: seconds, purpose: purpose))
        try host.saveApprovals()
        return store
    }

    private func host(_ file: URL? = nil, _ clock: ManualClock = ManualClock()) -> PhysicalDeviceHost {
        let host = PhysicalDeviceHost(approvals: file, clock: clock.source)
        host.openApprovals()
        return host
    }

    @Test func nothingIsShownWithoutADevice() throws {
        let clock = ManualClock(), host = host(nil, clock)
        #expect(host.uses().isEmpty)
        let store = try agent(host, device(), 60)
        #expect(host.uses().count == 1)
        clock.pass(60)
        #expect(host.uses().isEmpty)
        try store.allow(deviceID: #require(store.lastDevice).uuidString, in: [device("Test iPad", #require(store.lastDevice))])
        store.releaseAll()
        // An approved device that nobody uses is no use.
        #expect(host.uses().isEmpty)
    }

    @Test func eachAgentIsShownWithItsPurposeAndTime() throws {
        let clock = ManualClock(), host = host(nil, clock), pad = device(), phone = device("A phone", hardware: "00008000-000A")
        let first = try agent(host, pad, 3_661, "Check the login", label: "Claude Code · shop", pid: 11)
        let second = try agent(host, pad, 90, label: "Codex · shop", pid: 12)
        let third = try agent(host, phone)
        #expect(host.uses().map(\.name) == ["A phone", "Test iPad"])
        // Whole minutes, and seconds in the last one.
        #expect(host.uses().map(\.agents) == [
            [.init(label: "Codex · app", pid: 7, purpose: nil, secondsLeft: day)],
            [.init(label: "Claude Code · shop", pid: 11, purpose: "Check the login", secondsLeft: 3_660),
             .init(label: "Codex · shop", pid: 12, purpose: nil, secondsLeft: 60)]
        ])
        clock.pass(31)
        #expect(host.uses().last?.agents.map(\.secondsLeft) == [3_600, 59])
        clock.pass(59)
        #expect(host.uses().last?.agents.map(\.pid) == [11])
        withExtendedLifetime((first, second, third)) {}
    }

    /// The name and the process are those of the lease of a simulator.
    @Test func aConnectionIsShownAsInTheLeaseOfASimulator() throws {
        let fixture = PhysicalFixture(device: UUID()), server = fixture.connect(owner: "owner")
        _ = connectionCall(server, ["action": "allow", "device": fixture.device.uuidString], tool: "physical")
        let agent = try #require(fixture.host.uses().first?.agents.first)
        #expect(agent.label == server.identity.label && agent.label != "owner" && agent.pid == getpid())
    }

    @Test(.watchdog) func aWaitingRunnerIsShownUntilItStops() throws {
        let fixture = PhysicalFixture(device: UUID()), server = fixture.connect()
        func call(_ action: String, _ fields: [String: Any] = [:]) {
            let reply = connectionCall(server, fields.merging(["action": action]) { $1 }, tool: "physical")
            #expect(reply["isError"] as? Bool == false, "\(action): \(reply)")
        }
        call("allow", ["device": fixture.device.uuidString, "ttl_seconds": 600])
        call("xctest_start", ["bundle_id": "org.example.one"])
        call("xctest_status")
        let runner = try #require(fixture.launches.last)
        // The person can look while an input goes out.
        var during: [PhysicalUse] = []
        runner.beforeReply = { [host = fixture.host] _ in during = host.uses() }
        call("xctest_tap", ["x": 0.5, "y": 0.5])
        #expect(during.count == 1 && during.first?.agents.count == 1)
        call("release")
        #expect(fixture.host.uses().map(\.runnerSecondsLeft) == [600] && fixture.host.uses().first?.agents.isEmpty == true)
        fixture.clock.pass(600)
        #expect(runner.closed && fixture.host.uses().isEmpty)

        // XCTest ends it a day after its start, also when the work was longer.
        call("allow", ["device": fixture.device.uuidString, "ttl_seconds": 3 * day])
        call("xctest_start", ["bundle_id": "org.example.one"])
        fixture.clock.pass(3_600)
        call("release")
        #expect(fixture.host.uses().map(\.runnerSecondsLeft) == [day - 3_600])
    }

    @Test func aStopIsARevokeAndThePersonCanAllowAgain() throws {
        try withApprovals { (file: URL) throws in
            let host = host(file), pad = device()
            let first = try agent(host, pad), second = try agent(host, pad, label: "Other")
            try host.stop(#require(host.uses().first))
            #expect(first.current == nil && second.current == nil && host.isRevoked(pad.identifier))
            #expect(throws: PhysicalDeviceError.approvalRevoked(pad.identifier)) { try agent(host, pad) }
            let stopped = try #require(host.uses().first)
            #expect(host.uses().count == 1 && stopped.isRevoked && !stopped.isUnsaved && stopped.name == "Test iPad" && stopped.agents.isEmpty)

            // After a restart it is still there. The file has no names, so the inventory gives them.
            let next = PhysicalDeviceHost(approvals: file, devicectl: { _, _ in
                ["devices": [["identifier": pad.identifier.uuidString, "deviceProperties": ["name": "Test iPad"],
                              "hardwareProperties": ["deviceType": "iPad", "reality": "physical", "udid": "00008000-000B"]]]]
            })
            next.openApprovals()
            let kept = try #require(next.uses().first)
            #expect(kept.id == stopped.id && kept.isRevoked && kept.name == nil)
            next.readNames()
            #expect(next.uses().map(\.name) == ["Test iPad"])

            try next.allowAgain(kept)
            #expect(next.uses().isEmpty)
            let back = try agent(next, pad, as: .approvedOnly)
            // A menu that was drawn before does nothing to the new use.
            try next.allowAgain(kept)
            #expect(back.current != nil && self.host(file).uses().isEmpty)
        }
    }

    @Test func aDecisionThatCannotBeSavedSaysSo() throws {
        try withApprovals { (file: URL) throws in
            let host = host(file), pad = device()
            let store = try agent(host, pad)
            let folder = file.deletingLastPathComponent().path
            func lock(_ isLocked: Bool) throws {
                try FileManager.default.setAttributes([.posixPermissions: isLocked ? 0o500 : 0o700], ofItemAtPath: folder)
            }
            try lock(true)
            let use = try #require(host.uses().first)
            #expect(throws: (any Error).self) { try host.stop(use) }
            #expect(store.current == nil && host.uses().map(\.isUnsaved) == [true])
            try lock(false)
            try host.saveApprovals()
            #expect(host.uses().map(\.isUnsaved) == [false])
            // The device stays stopped, as it would be after a restart.
            try lock(true)
            #expect(throws: (any Error).self) { try host.allowAgain(use) }
            #expect(host.uses().map(\.isRevoked) == [true] && host.isRevoked(pad.identifier))
            try lock(false)
            try host.allowAgain(use)
            #expect(host.uses().isEmpty && !host.isRevoked(pad.identifier))
        }
    }

    /// An agent must not get the device from a decision that then cannot be saved.
    @Test(.watchdog) func aDeviceIsAllowedAgainOnlyWhenThatIsSaved() throws {
        try withApprovals { (file: URL) throws in
            let host = host(file), pad = device(), store = try agent(host, pad), use = try #require(host.uses().first)
            try host.stop(use)
            try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: file.deletingLastPathComponent().path)
            let isDone = Mutex(false)
            Thread.detachNewThread {
                for _ in 0..<500 { #expect(throws: (any Error).self) { try host.allowAgain(use) } }
                isDone.withLock { $0 = true }
            }
            var wasAllowed = false
            while !isDone.withLock({ $0 }) { wasAllowed = wasAllowed || !host.isRevoked(pad.identifier) }
            #expect(!wasAllowed && host.isRevoked(pad.identifier) && store.current == nil)
        }
    }

    /// The menu shows a device. Before the next reading of it an agent selects another one that has the same UUID.
    @Test func aRowThatIsOutOfDateStopsNothing() throws {
        let host = host(), id = UUID(), first = try agent(host, device("Old", id, hardware: "00008000-000C"))
        let row = try #require(host.uses().first), second = try agent(host, device("New", id))
        try host.stop(row)
        #expect(first.current == nil && second.current != nil && host.uses().map(\.name) == ["New"])
        try host.stop(#require(host.uses().first))
        #expect(second.current == nil && host.uses().map(\.isRevoked) == [true])
    }

    /// Two devices had one UUID. Each row is for one of them.
    @Test func eachRowIsForOnePieceOfHardware() throws {
        let host = host(), id = UUID(), old = device("Old", id, hardware: "00008000-000C"), new = device("New", id)
        for pad in [old, new] {
            let store = try agent(host, pad)
            try host.stop(#require(host.uses().first { !$0.isRevoked }))
            #expect(store.current == nil)
        }
        #expect(host.uses().map(\.name) == ["New", "Old"])
        try host.allowAgain(#require(host.uses().last))
        #expect(host.uses().map(\.name) == ["New"])
        #expect(throws: PhysicalDeviceError.approvalRevoked(id)) { try agent(host, new) }
        let store = try agent(host, old, as: .approvedOnly)
        // The other device replaces it.
        try host.allowAgain(#require(host.uses().first { $0.isRevoked }))
        #expect(store.current == nil && host.uses().isEmpty)
    }
}
