import Foundation
@testable import GestureAutomationServer
@testable import GestureHub
import MacPanel
@testable import PhysicalDeviceKit
import SimulatorPanel
import Synchronization
import Testing

/// The rows for real devices in the device menu and in the menu bar.
@MainActor
struct RealDevicesTests {
    private let pad = PhysicalDeviceInfo(identifier: UUID(), name: "Test iPad", platform: .iPad, transport: "wired",
                                         connectionState: "connected", pairingState: "paired", tunnelState: "connected",
                                         hardwareUDID: "00008000-000B")

    private func select(_ host: PhysicalDeviceHost, label: String = "Codex", pid: Int32 = 7) throws -> PhysicalDeviceAllowanceStore {
        let store = host.selection(name: label, label: label, pid: pid)
        try store.allow(deviceID: pad.identifier.uuidString, in: [pad], for: PhysicalWork(seconds: 1_800, purpose: "Check the login"))
        return store
    }

    private func withFile(_ body: (URL) async throws -> Void) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("real-devices-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
            try? FileManager.default.removeItem(at: folder)
        }
        try await body(folder.appendingPathComponent("physical-devices.json"))
    }

    @Test func thePersonStopsAUseAndAllowsAgain() async throws {
        let host = PhysicalDeviceHost(), model = RealDevicesModel { host }
        await model.update()
        #expect(model.uses.isEmpty)
        let store = try select(host)
        await model.update()
        let use = try #require(model.uses.first)
        #expect(RealDeviceMenus.holders(use) == "Codex" && use.agents.first?.purpose == "Check the login")
        await model.stop(use)
        #expect(store.current == nil && model.uses.map(\.isRevoked) == [true] && model.acting.isEmpty)
        await model.allowAgain(use)
        #expect(model.uses.isEmpty && model.refused.isEmpty)
        #expect(try select(host).current != nil)
        // Before the server of the app runs there is nothing to show.
        let early = RealDevicesModel { nil }
        await early.update()
        #expect(early.uses.isEmpty)
    }

    @Test func aRefusalToAllowAgainIsShownUntilItWorks() async throws {
        try await withFile { file in
            let host = PhysicalDeviceHost(approvals: file), model = RealDevicesModel { host }
            host.openApprovals()
            let store = try select(host)
            await model.update()
            let use = try #require(model.uses.first), folder = file.deletingLastPathComponent().path
            await model.stop(use)
            #expect(store.current == nil)
            try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder)
            await model.allowAgain(use)
            #expect(model.refused == [use.id] && model.uses.map(\.isRevoked) == [true])
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder)
            await model.allowAgain(use)
            #expect(model.refused.isEmpty && model.uses.isEmpty)
        }
    }

    /// The names of stopped devices come from devicectl once, also when it has none.
    @Test func theNamesAreReadOnce() async throws {
        try await withFile { file in
            let first = PhysicalDeviceHost(approvals: file)
            first.openApprovals()
            _ = try select(first)
            try first.saveApprovals()
            _ = try first.revoke(pad.identifier)
            first.closeApprovals()
            let calls = Mutex(0)
            let host = PhysicalDeviceHost(approvals: file, devicectl: { _, _ in
                calls.withLock { $0 += 1 }
                return ["devices": [Any]()]
            })
            host.openApprovals()
            let model = RealDevicesModel { host }
            await model.update()
            await model.update()
            #expect(calls.withLock { $0 } == 1 && model.uses.map(\.name) == [nil])
        }
    }

    @Test func theMenuBarCountsRealDevices() throws {
        let host = PhysicalDeviceHost()
        let stores = try [select(host, pid: 7), select(host, label: "Claude Code", pid: 8)]
        let counts = HubCounts(simulatorPIDs: [7], leases: 1, waiting: 0, mac: nil, real: host.uses())
        #expect(counts.sessions == 2 && counts.held == 2)
        try host.stop(#require(host.uses().first))
        let stopped = HubCounts(simulatorPIDs: [7], leases: 1, waiting: 0, mac: nil, real: host.uses())
        #expect(host.uses().count == 1 && stopped.sessions == 1 && stopped.held == 1)
        withExtendedLifetime(stores) {}
    }

    /// Many devices are called iPhone, and devicectl can leave a name out.
    @Test func equalNamesAreToldApart() throws {
        let one = "11111111-2222-3333-4444-55555555AAAA", two = "11111111-2222-3333-4444-55555555BBBB"
        /// The names in the menus for devices that a person has stopped.
        func names(_ devices: [(name: String, id: String, hardware: String?)]) throws -> [String] {
            let host = PhysicalDeviceHost()
            for device in devices {
                let info = try PhysicalDeviceInfo(identifier: #require(UUID(uuidString: device.id)), name: device.name, platform: .iPhone,
                                                  connectionState: "connected", pairingState: "paired", hardwareUDID: device.hardware)
                let store = host.selection(name: "session")
                try store.allow(deviceID: device.id, in: [info])
                try host.stop(#require(host.uses().first { !$0.isRevoked }))
            }
            let names = RealDeviceMenus.names(host.uses())
            #expect(names.count == devices.count)
            return names.values.sorted()
        }
        #expect(try names([("iPhone", one, "00008000-000A"), ("iPad", two, "00008000-000B")]) == ["iPad", "iPhone"])
        #expect(try names([("iPhone", one, "00008000-000A"), ("iPhone ", two, "00008000-000B"), ("iPad", UUID().uuidString, nil)])
            == ["iPad", "iPhone (000A)", "iPhone (000B)"])
        #expect(try names([("iPhone", one, nil), ("iPhone", two, nil)]) == ["iPhone (AAAA)", "iPhone (BBBB)"])
        // One of the two identifiers can be the same, and also the end of it.
        #expect(try names([("iPhone", one, "00008000-000A"), ("iPhone", two, "00008000-000A")]) == ["iPhone (AAAA)", "iPhone (BBBB)"])
        #expect(try names([("iPhone", one, "00008000-000A"), ("iPhone", one, "00008001-000A")])
            == ["iPhone (\(one) 00008000-000A)", "iPhone (\(one) 00008001-000A)"])
        // A third device can really have the name that was made for the first one.
        let three = "11111111-2222-3333-4444-55555555CCCC"
        #expect(try names([("iPhone", one, "00008000-000A"), ("iPhone", two, "00008000-000B"), ("iPhone (000A)", three, "00008000-000C")])
            == ["iPhone (000A) (\(three) 00008000-000C)", "iPhone (\(one) 00008000-000A)", "iPhone (\(two) 00008000-000B)"])
        #expect(try names([("", one, "00008000-000A"), (" ", two, "00008000-000B")]) == [one, two])
        #expect(try names([("", one, "00008000-000A"), ("", one, "00008000-000B")]) == ["\(one) (000A)", "\(one) (000B)"])
    }

    @Test func theTimeIsReadableForDaysAndForSeconds() {
        func time(_ seconds: Int) -> String { RealDeviceMenus.time(seconds, locale: Locale(identifier: "en_US")) }
        #expect(time(30 * 86_400) == "30 days")
        #expect(time(86_400 + 3 * 3_600 + 59 * 60) == "1 day, 3 hours")
        #expect(time(3_660) == "1 hour, 1 minute" && time(1_800) == "30 minutes" && time(45) == "45 seconds" && time(0) == "0 seconds")
    }
}
