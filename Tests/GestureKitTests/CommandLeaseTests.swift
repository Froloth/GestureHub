import Foundation
import GestureCore
import HubCatalog
import SimulatorCoordination
import Testing
@testable import GestureAutomationServer
@testable import SimulatorEngine

/// sim-F2: one gate for every command that operates a device.
@Suite(.watchdog) struct CommandLeaseTests {
    /// The commands that change something on a device, each with what it needs.
    static let operating = [
        "tap 0.5 0.5", "longpress 0.5 0.5", "drag 0 0 1 1", "swipe up", "pinch 0.5 0.5", "rotate 0.5 0.5", "edge top",
        "touch began 0.5,0.5", "button home", "hid 12 233", "type a", "keyboard next", "keyboard caps", "keyboard remove ko_KR", "keyboard hardware on", "shake",
        "orientation portrait", "hinge open", "crown 1", "biometric match", "ax tap --label Continue", "ax action --label Continue",
        "ui appearance dark", "app install a.app", "app launch a.b", "photos a.png", "run a.json", "monkey --app a.b", "selftest",
        "console a.b", "sensor-replay a.b a.json", "vision tap 0.5 0.5", "screenshot a.png --dual",
        // These took no lease before.
        "ocr tap Continue", "pointer click", "trackpad on", "env --language ko-KR", "net capture a.b on", "net mock-add /a",
        "net mock-clear", "fidelity fast", "app-cache install a.app", "benchmark", "benchmark --freeze-test"
    ]
    static let reading = ["screenshot a.png", "ax", "ax audit", "ocr", "logs a.b", "compare a.png", "fidelity",
                          "record a.mov"]
    /// They read without a controller, so a test that runs them would look at the real Mac.
    static let readingFiles = ["ps", "profile", "net log --app a.b", "net mock-list", "app-cache diff a.app"]

    /// Files that hold steps are read before a device is chosen, so they must be there.
    private static let files: URL = {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lease-files-\(getpid())")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? Data(#"{"name":"a","steps":[]}"#.utf8).write(to: folder.appendingPathComponent("steps.json"))
        try? Data(#"{"version":1,"events":[{"offsetMs":0,"motion":{"steps":1}}]}"#.utf8)
            .write(to: folder.appendingPathComponent("sensors.json"))
        return folder
    }()

    static func words(_ words: [String]) -> [String] {
        let isReplay = words.first == "sensor-replay"
        guard isReplay || ["run", "export-xctest"].contains(words.first) else { return words }
        let file = files.appendingPathComponent(isReplay ? "sensors.json" : "steps.json").path
        return words.map { $0.hasSuffix(".json") ? file : $0 }
    }

    private final class Mac {
        let store = LeaseStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("lease-\(UUID().uuidString)"))
        var opened: [String] = []
        var devices = ["A", "B"]

        deinit { try? FileManager.default.removeItem(at: store.directory) }

        /// The device cannot be opened, so a command ends right after the gate and touches nothing.
        func run(_ words: String, udid: String? = nil, token: String? = nil, inherited: String? = nil) -> any Error {
            var options = SimulatorCommandLine.Options(owner: "me")
            options.inheritedToken = inherited
            (options.udid, options.token, options.wait) = (udid, token, 0)
            let host = SimulatorCommandLine.Host(devices: { [devices] in
                devices.map { .init(udid: $0, name: "Phone \($0)", isBooted: true) }
            }, open: { udid in
                self.opened.append(udid)
                throw Stop()
            }, store: store) { _ in }
            do {
                let list = CommandLeaseTests.words(words.split(separator: " ").map(String.init))
                _ = try SimulatorCommandLine(list, options: options, host: host).run()
                return Stop()
            } catch {
                return error
            }
        }

        @discardableResult func lease(_ udid: String) throws -> DeviceLease {
            try store.acquire(.init(udid: udid, owner: "other", ttl: 60, pid: getpid()))
        }
    }

    private struct Stop: Error {}

    @Test func leaseCEFinishingAndAllDevices() throws {
        let mac = Mac()
        mac.devices = ["A"]
        _ = mac.run("run a.json --all-devices", inherited: "ended")
        #expect(mac.opened == ["A"])
        try mac.store.protect(udid: "A", note: nil)
        _ = mac.run("touch ended 0.5,0.5")
        _ = mac.run("pointer up")
        #expect(mac.opened == ["A", "A", "A"])
    }

    @Test func protectionAllowsOnlyFinishingInput() throws {
        for token in [false, true] {
            let mac = Mac()
            let held = try token ? mac.lease("A").token : nil
            _ = mac.run("touch began 0.5,0.5", udid: "A", token: held)
            try mac.store.protect(udid: "A", note: nil)
            _ = mac.run("touch began 0.5,0.5", udid: "A", token: held)
            #expect(mac.opened == ["A"])
            _ = mac.run("touch ended 0.5,0.5", udid: "A", token: held)
            _ = mac.run("pointer up", udid: "A", token: held)
            #expect(mac.opened == ["A", "A", "A"])
        }
    }

    @Test("sim-F2 error", arguments: operating) func aBusyDeviceIsRefused(_ words: String) throws {
        let mac = Mac()
        try mac.lease("A")
        let error = mac.run(words, udid: "A")
        #expect(error is LeaseError, "\(error)")
        #expect(mac.opened == [])
        #expect(mac.store.lease(for: "A")?.owner == "other")
    }

    @Test("sim-R10 error") func benchmarkIsNotReading() throws {
        let mac = Mac()
        try mac.lease("A")
        #expect(mac.run("benchmark", udid: "A") is LeaseError)
        #expect(mac.opened == [])
    }

    /// Without --udid a device of another agent is not picked, also when no other is there.
    @Test(arguments: operating) func aBusyDeviceIsNotChosen(_ words: String) throws {
        let mac = Mac()
        mac.devices = ["A"]
        try mac.lease("A")
        #expect(!(mac.run(words) is Stop))
        #expect(mac.opened == [] && mac.store.leases().map(\.owner) == ["other"])
    }

    @Test func aFreeDeviceIsChosen() throws {
        let mac = Mac()
        try mac.lease("A")
        #expect(mac.run("tap 0.5 0.5") is Stop)
        #expect(mac.opened == ["B"])
        // The short lease ends with the command.
        #expect(mac.store.leases().map(\.udid) == ["A"])
    }

    @Test func theTokenOfTheCallerIsUsed() throws {
        let mac = Mac()
        let lease = try mac.lease("B")
        #expect(mac.run("tap 0.5 0.5", token: lease.token) is Stop)
        #expect(mac.opened == ["B"])
        #expect(mac.store.lease(token: lease.token) != nil, "The lease of the caller stays")
        #expect(mac.run("tap 0.5 0.5", udid: "A", token: lease.token) is LeaseError)
        #expect(mac.run("tap 0.5 0.5", token: "wrong") is LeaseError)
        #expect(mac.opened == ["B"])
    }

    /// Reading takes no lease, so it also works on a device that another agent uses.
    @Test(arguments: reading) func readingNeedsNoLease(_ words: String) throws {
        let mac = Mac()
        try mac.lease("A")
        let error = mac.run(words, udid: "A")
        #expect(error is Stop, "\(error)")
        #expect(mac.opened == ["A"])
        #expect(mac.store.leases().map(\.owner) == ["other"])
    }

    @Test(arguments: readingFiles) func readingFilesNeedsNoLease(_ words: String) throws {
        let host = SimulatorCommandLine.Host(devices: { [] }, open: { _ in throw Stop() }) { _ in }
        let command = try SimulatorCommandLine(words.split(separator: " ").map(String.init), options: .init(owner: "me"), host: host)
        #expect(try !command.needsLease())
    }

    @Test func protectedAfterAcquisitionAndUnknownTargets() throws {
        let mac = Mac()
        let lease = try mac.lease("B")
        try mac.store.protect(udid: "B", note: nil)
        #expect(!(mac.run("tap 0.5 0.5", token: lease.token) is Stop))
        #expect(!(mac.run("ax", udid: "A", token: lease.token) is Stop))
        #expect(!(mac.run("tap 0.5 0.5", udid: "unknown") is Stop))
        #expect(mac.opened.isEmpty)
        #expect(mac.store.leases().map(\.token) == [lease.token])
    }

    @Test("device-R6 result") func describeWakesOnlyWithAccess() throws {
        let mac = Mac()
        let lease = try mac.lease("A")
        var wakes = 0
        var host = SimulatorCommandLine.Host(devices: { [.init(udid: "A", name: "Phone", isBooted: true)] },
                                             open: { _ in throw Stop() }, store: mac.store)
        host.paused = { _ in true }
        host.wake = { _ in wakes += 1; return true }
        var options = SimulatorCommandLine.Options(owner: "reader")
        options.udid = "A"
        func describe() throws {
            _ = try SimulatorCommandLine(["ax", "describe"], options: options, host: host).run()
        }
        let error = try #require(throws: GestureHubError.self) { try describe() }
        #expect(error.localizedDescription.contains("paused") && wakes == 0)
        options.token = lease.token
        #expect(throws: Stop.self) { try describe() }
        #expect(wakes == 1)
        try mac.store.protect(udid: "A", note: nil)
        #expect(throws: GestureHubError.self) { try describe() }
        #expect(wakes == 1)
    }

    @Test func wrongWordsAreRefusedFirst() {
        let mac = Mac()
        _ = mac.run("tap 0.5 0.5 --finger 2")
        #expect(mac.opened == [] && mac.store.leases().isEmpty)
    }

    /// scripts/record-commands.py runs each command with an unknown option on the real Mac, because it ends here.
    @Test func everyCommandRefusesAnUnknownOption() {
        let host = SimulatorCommandLine.Host(devices: { [] }, open: { _ in throw Stop() }) { _ in }
        // Every word after these is text.
        let takesText = [["type"], ["ocr", "tap"]]
        for use in SimulatorCatalog.simulatorEntries.flatMap(\.commands) where use.list == .command && !takesText.contains(use.words) {
            #expect(throws: InputError.self, "\(use.words)") {
                _ = try SimulatorCommandLine(use.words + ["--unknown-option"], options: .init(owner: "me"), host: host)
            }
        }
    }

    /// Only these take no lease. A new command needs one until it is written here.
    @Test func everyOtherCommandNeedsALease() throws {
        let free = [
            "app-cache clear", "app-cache diff", "app-cache inspect", "ax", "ax audit", "ax describe", "ax wait", "compare", "example",
            "export-xctest", "keyboard catalog", "logs", "net", "net log", "net mock-list", "ocr", "ps", "profile", "record", "screenshot"
        ]
        let host = SimulatorCommandLine.Host(devices: { [] }, open: { _ in throw Stop() }) { _ in }
        var found: Set<String> = []
        for use in SimulatorCatalog.simulatorEntries.flatMap(\.commands) where use.list == .command {
            let command = try SimulatorCommandLine(Self.words(use.words + use.example), options: .init(owner: "me"), host: host)
            if try !command.needsLease() { found.insert(use.words.joined(separator: " ")) }
        }
        #expect(found.symmetricDifference(free) == [])
    }
}
