import Foundation
import GestureCore
import HubCatalog
import SimulatorCoordination
import Testing
@testable import GestureAutomationServer
@testable import SimulatorEngine

@Suite(.watchdog) struct EngineRepairCommands {
    private typealias Line = SimulatorCommandLine

    @Test("sim-R15 result") func cacheWithoutBootedDevice() throws {
        let store = LeaseStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let lease = try store.acquire(.init(udid: "B", owner: "test"))
        var removed: [String?] = [], output: [String] = [], lookups = 0
        let uuid = UUID().uuidString
        var host = Line.Host(devices: { lookups += 1; return [.init(udid: "B", name: "Phone B", isBooted: false)] },
                             open: { _ in throw GestureHubError("unexpected open") }, store: store) { output.append($0) }
        host.clearCache = { removed.append($0); return 2 }
        for args in [[], ["--udid", uuid], ["--lease", lease.token]] {
            let line = try Line(["app-cache", "clear", "--json"] + args, options: .init(owner: "test"), host: host)
            #expect(try line.run() == 0)
        }
        #expect(removed == [nil, uuid, "B"] && lookups == 0)
        #expect(output == Array(repeating: #"{"ok":true,"removed":2}"#, count: 3))
        let wrong = try Line(["app-cache", "clear", "--lease", lease.token, "--udid", uuid],
                             options: .init(owner: "test"), host: host)
        #expect(throws: LeaseError.self) { try wrong.run() }
        var options = Line.Options(owner: "test")
        options.udid = "A"
        options.inheritedToken = "expired"
        for words in [[], ["--udid", "phone b"], ["--lease", lease.token, "--udid", "PHONE B"]] {
            let clear = try Line(["app-cache", "clear"] + words, options: options, host: host)
            #expect(try clear.run() == 0)
        }
        let missing = try Line(["app-cache", "clear", "--udid", "missing"], options: options, host: host)
        #expect(throws: GestureHubError.self) { try missing.run() }
        #expect(removed == [nil, uuid, "B", nil, "B", "B"] && lookups == 3)
    }

    @Test func unsignedSeed() throws {
        let prefix = ["monkey", "--app", "a.b", "--seed"]
        for value in [UInt64.zero, UInt64.max, UInt64.max / 2 + 1] {
            let args = try GestureMCPServer.catalog.command(prefix + [String(value)]).arguments
            #expect(try SimulatorLimits.seed(args) == value)
        }
        for invalid in ["18446744073709551616", "-1", "1e308"] {
            #expect(throws: InputError.self) { try GestureMCPServer.catalog.command(prefix + [invalid]) }
        }
    }

    @Test func noFalseSelftestPass() throws {
        let store = LeaseStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: store.directory) }
        var opened = 0, output: [String] = []
        var host = Line.Host(devices: { [.init(udid: "A", name: "Test", isBooted: true)] }, open: { udid in
            opened += 1
            return DeviceController(session: InputFakeSession(.phone, udid: udid), developerDir: "", sink: InputRecordingSink())
        }, store: store) { output.append($0) }
        host.lab = { _, _ in throw GestureHubError("GestureLab missing") }
        let empty = try Line(["selftest", "--only", "no-such-case"], options: .init(owner: "test"), host: host)
        #expect { try empty.run() } throws: { $0.localizedDescription.contains("--only") }
        #expect(opened == 0)
        let missing = try Line(["selftest"], options: .init(owner: "test"), host: host)
        #expect { try missing.run() } throws: { $0.localizedDescription.contains("GestureLab missing") }
        #expect(opened == 1)
        #expect(output.isEmpty)
    }
}
