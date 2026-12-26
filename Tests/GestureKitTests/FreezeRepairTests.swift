import Foundation
import GestureCore
import SimulatorCoordination
import Testing
@testable import GestureAutomationServer
@testable import SimulatorEngine
@testable import SimulatorTurbo

/// Behaviour that the help pages described otherwise. The audit of all pages found it.
@Suite(.watchdog) struct FreezeRepairTests {
    // MARK: device budget

    /// `can_boot` and the check before a start agree: a leased simulator that is off can take its slot at any moment.
    @Test func canBootCountsLeasedSimulatorsThatAreOff() throws {
        let store = connectionStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        // 24 GiB: three simulators, two of them outside Previews.
        let budget = SimulatorBudgetInspector(directory: store.directory, environment: SimulatorBudgetEnvironment(
            memoryBytes: { 24 << 30 }, freeDiskBytes: { 200 << 30 }, processes: { [] },
            claimFiles: { [] }, isProcessAlive: { _ in true }, ownPID: 999_999))
        let devices = [("A", true), ("B", false), ("C", false)].map { SimulatorBudgetDevice(udid: $0.0, name: $0.0, isBooted: $0.1) }
        func answer() -> [String: Any] {
            GestureMCPServer(hub: nil, owner: "test", store: store, budget: budget, budgetDevices: { devices }, heartbeat: false).budgetJSON()
        }
        func starts(_ udid: String) -> Bool {
            (try? budget.checkCanBoot(devices: devices, store: store, excludingUDID: udid)) != nil
        }
        #expect(answer()["can_boot"] as? Bool == true)
        #expect(answer()["leased_off"] == nil)
        #expect(starts("C"))

        let lease = try store.acquire(.init(udid: "B", owner: "other"))
        #expect(answer()["can_boot"] as? Bool == false)
        #expect(answer()["leased_off"] as? [String] == ["B"])
        #expect(!starts("C"))
        // The leased one itself still has room.
        #expect(starts("B"))

        _ = try store.release(token: lease.token)
        #expect(answer()["can_boot"] as? Bool == true)
    }

    // MARK: inspect profile

    private static let jobs = """
        PID\tStatus\tLabel
        -\t0\tUIKitApplication:com.example.off[1a2b][rb-legacy]
        41\t0\tUIKitApplication:com.example.app2[1a2b][rb-legacy]
        42\t0\tcom.example.app.widget
        43\t0\tUIKitApplication:com.example.app[3c4d][rb-legacy]
        44\t0\tcom.apple.SpringBoard
        """
    private static let processes = [(41, "Second"), (42, "Widget"), (43, "First"), (44, "SpringBoard"), (45, "app")].map {
        SimulatorProcessEntry(pid: $0.0, ppid: 1, name: $0.1, state: "S", cpuPercent: 0, rssMB: 1, uptime: "1m", command: "/x/\($0.1)")
    }

    @Test(arguments: [
        ("com.example.app", 43), ("COM.EXAMPLE.APP", 43), ("com.example.app2", 41), ("com.example.app.widget", 42),
        // A name that a process has goes before a part of an identifier.
        ("SpringBoard", 44), ("app", 45), ("Widget", 42),
        // Names nothing exactly: the first that contains it, as before.
        ("com.example", 41), ("com.example.app.wid", 42), ("org.other.First", 43), ("Seco", 41)
    ]) func profileTakesTheExactApp(target: String, pid: Int32) {
        #expect(SimulatorProcessInspector.match(target, jobs: Self.jobs, processes: Self.processes)?.pid == pid)
    }

    @Test func profileFindsNothing() {
        #expect(SimulatorProcessInspector.match("org.none", jobs: Self.jobs, processes: Self.processes) == nil)
    }

    // MARK: inspect wait

    private struct Unreadable: LocalizedError { var errorDescription: String? { "the screen is gone" } }

    private func wait(_ looks: [Bool]) -> SimulatorAXWaitFailure? {
        var left = looks
        do {
            _ = try DeviceController.axWait(query: SimulatorAXQuery(label: "a"), timeout: Double(looks.count - 1) * 0.06, pollInterval: 0.05) {
                guard left.isEmpty || left.removeFirst() else { throw Unreadable() }
                return nil
            }
        } catch { return error as? SimulatorAXWaitFailure }
        return nil
    }

    /// One look that worked is enough to know that the element was not there.
    @Test func onlyAWaitThatSawTheScreenIsATimeout() throws {
        #expect(try #require(wait([true])).unread == nil)
        #expect(try #require(wait([true, false])).unread == nil)
        #expect(try #require(wait([false])).unread is Unreadable)
    }

    @Test func aScreenThatNobodyCanReadIsNoTimeout() throws {
        let call = #"{"action":"wait","target":{"label":"Nothing"},"seconds":0}"#
        let new = try AuditCall("new", "inspect", call)
        #expect(new.isError && !new.text.contains("timeout") && !new.text.contains("appeared within"), "\(new.text)")
        // The old list keeps its text.
        let old = try AuditCall("simulator", "inspect", call)
        #expect(old.isError && old.text.contains("appeared within"), "\(old.text)")
    }

    // MARK: gesture vision_camera

    @Test func aPoseThatNobodySentIsNotTheLastPoseSent() throws {
        let show = #"{"action":"vision_camera"}"#
        let fresh = try AuditCall("new", "gesture", show, family: "Apple Vision Pro")
        #expect(fresh.text.contains("No pose was sent yet") && fresh.text.contains("starting pose"), "\(fresh.text)")
        #expect(!fresh.text.contains("Last pose sent") && !fresh.text.contains("last_command"), "\(fresh.text)")
        #expect(fresh.effects == [])
        let sent = try AuditCall("new", "gesture", show, family: "Apple Vision Pro", before: #"{"action":"vision_camera","op":"reset"}"#)
        #expect(sent.text.contains("Last pose sent") && sent.text.contains("last_command"), "\(sent.text)")
    }
}
