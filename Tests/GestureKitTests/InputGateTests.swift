import Foundation
import Testing
@testable import GestureCore
@testable import SimulatorEngine
@testable import SimulatorTurbo

/// The parts under `closeInput()`: the gate for children, the helper process, what stays unlifted, cut reports, and device
/// calls of several commands.
@Suite(.watchdog) struct InputGateTests {
    private static func isRefusal(_ error: any Error) -> Bool { error.localizedDescription == "Input to x is closed" }

    /// Whatever the order, a child that starts has started before `close()` returns.
    @Test func noChildStartsAfterClose() throws {
        for round in 0..<100 {
            let gate = SpawnGate(name: "x"), child = InputChild("/usr/bin/true"), ready = DispatchSemaphore(value: 0)
            let worker = InputWorker {
                ready.signal()
                try gate.start(child.task)
            }
            try #require(ready.wait(timeout: .now() + InputRecordingSink.limit) == .success)
            if round % 2 == 0 { usleep(UInt32(round * 5)) }
            gate.close()
            let started = child.task.processIdentifier != 0
            switch try #require(worker.result()) {
            case .success: #expect(started)
            case .failure(let error): #expect(!started && Self.isRefusal(error))
            }
            if started { try #require(child.end()) }
        }
    }

    @Test func closingDoesNotWaitForAChild() throws {
        let gate = SpawnGate(name: "x"), stop = Pipe(), child = InputChild("/bin/cat"), task = child.task
        task.standardInput = stop
        task.standardOutput = FileHandle.nullDevice
        try gate.start(task)
        let closing = InputWorker { gate.close() }
        #expect(closing.result() != nil)
        #expect(task.isRunning)
        #expect { try gate.run("/bin/echo", ["a"]) } throws: { Self.isRefusal($0) }
        try stop.fileHandleForWriting.close()
        #expect(child.end())
    }

    @Test func runsLikeShell() throws {
        let gate = SpawnGate(name: "x")
        #expect(try gate.run("/bin/cat", [], input: Data("한글".utf8)) == "한글")
        let arguments = ["-c", "echo out; echo wrong >&2; exit 3"]
        var texts: [String] = []
        let runs: [() throws -> String] = [{ try gate.run("/bin/sh", arguments) }, { try Shell.run("/bin/sh", arguments) }]
        for run in runs {
            do { _ = try run() } catch { texts.append(error.localizedDescription) }
        }
        #expect(texts.count == 2 && texts[0] == texts[1] && texts[0].contains("wrong"))
    }

    /// The refusal of one controller does not count as a fault of the device's helper.
    @Test func aClosedControllerDoesNotStartTheHelper() {
        let gate = SpawnGate(name: "x"), dispatcher = SimHIDDispatcher(udid: UUID().uuidString, gate: gate)
        gate.close()
        for _ in 0..<2 {
            #expect { try dispatcher.send(page: 7, usage: 4, down: false) } throws: { Self.isRefusal($0) }
        }
        #expect(!dispatcher.isServiceMissing(SimHIDDispatcher.externalKeyboardID))
    }

    @Test func namesWhatItCouldNotLift() throws {
        let session = InputFakeSession(.other), device = DeviceController(session: session, developerDir: "", sink: nil)
        try device.key(4, down: true)
        session.refuses = { $0 == "key 4 up" }
        device.closeInput()
        #expect(device.unliftedInput == [.key(4, down: false)])
        session.refuses = nil
        device.closeInput()
        #expect(device.unliftedInput.isEmpty)
    }

    // MARK: The helper process of a device

    /// A stand-in for the helper process: it writes down each request, says that the keyboard service is missing, and
    /// answers `lift` to each lift.
    private struct Helper {
        let child: InputChild
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("input-helper-\(UUID().uuidString)")

        init(for device: DeviceController, lift: String = "ok") throws {
            child = InputChild("/bin/sh", ["-c", """
            echo ready
            while read -r a b c rest; do
              echo "$a $b $c" >> "$0"
              case "$a $c" in
                "has "*) echo "has no" ;;
                0x*" 0") echo "\(lift)" ;;
                *) echo ok ;;
              esac
            done
            """, file.path])
            try device.dispatcher.attach(child.task)
        }

        /// Keys, buttons and commands to the keyboard, without the questions.
        var requests: [String] {
            ((try? String(contentsOf: file, encoding: .utf8)) ?? "").split(separator: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.hasPrefix("0x") || $0.hasPrefix("keyboard") }
        }

        func end() {
            child.task.terminate()
            #expect(child.end())
            try? FileManager.default.removeItem(at: file)
        }
    }

    @Test func aLiftThatTheHelperRefusesGoesThroughIndigo() throws {
        let session = InputFakeSession(.phone), device = DeviceController(session: session, developerDir: "", sink: nil)
        let helper = try Helper(for: device, lift: "error")
        defer { helper.end() }
        let events: [((Bool) throws -> Void, String)] = [
            ({ try device.key(4, down: $0) }, "key 4 up"),
            ({ try device.buttonEvent(.volumeUp, down: $0) }, "usage c/e9 up"),
            ({ try device.hidUsage(page: 11, usage: 45, down: $0) }, "usage b/2d up"),
            ({ try device.keyboardUsage(page: 12, usage: 0xB8, down: $0) }, "usage c/b8 up"),
            ({ try device.softwareKeyboardShift(down: $0, viaHelper: true) }, "key e1 up")
        ]
        for (index, (send, lift)) in events.enumerated() {
            try send(true)
            #expect(session.calls.count == index)
            try send(false)
            #expect(session.calls.count == index + 1 && session.calls.last == lift)
        }
        #expect(device.unliftedInput.isEmpty)

        // Only when both ways fail it is an error, and it stays to be lifted.
        session.refuses = { $0.hasSuffix("up") }
        try device.softwareKeyboardShift(down: true, viaHelper: true)
        #expect(throws: (any Error).self) { try device.softwareKeyboardShift(down: false, viaHelper: true) }
        #expect(device.unliftedInput == [.key(Keyboard.leftShift, down: false)])
        session.refuses = nil
        device.closeInput()
        #expect(session.calls.count == events.count + 1 && device.unliftedInput.isEmpty)
    }

    @Test func theSoftwareKeyboardComesWithoutAShiftThatStays() throws {
        let session = InputFakeSession(.phone), device = DeviceController(session: session, developerDir: "", sink: nil)
        let helper = try Helper(for: device, lift: "error")
        defer { helper.end() }
        try device.setHardwareKeyboard(connected: false)
        device.closeInput()
        // The reset of the lost focus comes from another queue.
        #expect(helper.requests.filter { $0 != "keyboard reset" } == ["keyboard off", "0x7 0xE1 1", "0x7 0xE1 0", "keyboard off"])
        #expect(session.calls == ["hardwareKeyboard false", "key e1 up"])
    }

    /// Closing lifts one key after the other and never resets the keyboard that the controllers share. Loss of focus does.
    @Test func closingKeepsTheHelperKeysOfAnother() throws {
        let session = InputFakeSession(.phone), first = DeviceController(session: session, developerDir: "", sink: nil)
        let second = DeviceController(session: session, developerDir: "", sink: nil), helper = try Helper(for: first)
        defer { helper.end() }
        try first.key(4, down: true)
        try second.key(5, down: true)
        first.closeInput()
        #expect(helper.requests == ["0x7 0x4 1", "0x7 0x5 1", "0x7 0x4 0"])
        second.releaseAllForwardedKeys()
        try second.key(6, down: true) // waits for the queue of the keys
        #expect(Array(helper.requests.suffix(2)) == ["keyboard reset", "0x7 0x6 1"])
        second.closeInput()
        #expect(session.calls.isEmpty)
    }

    /// The window that loses the focus cannot know which keys the helper still holds, so it lifts all of them.
    @Test func lossOfFocusResetsAlsoTheKeysOfAnother() throws {
        let session = InputFakeSession(.phone), first = DeviceController(session: session, developerDir: "", sink: nil)
        let second = DeviceController(session: session, developerDir: "", sink: nil), helper = try Helper(for: first)
        defer { helper.end() }
        try first.key(4, down: true)
        second.releaseAllForwardedKeys()
        try second.key(5, down: true) // waits for the queue of the keys
        #expect(helper.requests == ["0x7 0x4 1", "keyboard reset", "0x7 0x5 1"])
        first.closeInput()
        second.closeInput()
    }

    /// Reading a device, as `list` does for each one, must not change the signals of the process.
    @Test func aControllerAloneMakesNoHelper() throws {
        let session = InputFakeSession(.phone), device = DeviceController(session: session, developerDir: "", sink: InputRecordingSink())
        #expect(!SimHIDDispatcher.isKnown(udid: session.udid))
        _ = device.dispatcher
        #expect(SimHIDDispatcher.isKnown(udid: session.udid))
    }

    // MARK: Waits outside of an event

    /// A helper that does not start holds up neither a cancelled gesture nor the events of others.
    @Test func aCancelEndsTheStartOfTheHelper() throws {
        let session = InputFakeSession(.phone), device = DeviceController(session: session, developerDir: "", sink: nil)
        let child = InputChild("/bin/cat"), silent = Pipe(), flag = CancellationFlag()
        child.task.standardInput = silent
        let start = InputWorker { try device.dispatcher.attach(child.task, cancel: flag) }
        #expect(start.result(within: 0.3) == nil)
        flag.cancel()
        let result = try #require(start.result())
        #expect(throws: (any Error).self) { try result.get() }
        if child.task.isRunning { child.task.terminate() }
        #expect(child.end())
    }

    @Test func aCancelledGestureDoesNotWaitForTheEventOfAnother() throws {
        let entered = DispatchSemaphore(value: 0), leave = DispatchSemaphore(value: 0), flag = CancellationFlag()
        let sink = InputRecordingSink { event in
            guard case .key = event else { return }
            entered.signal()
            _ = leave.wait(timeout: .now() + InputRecordingSink.limit)
        }
        let device = DeviceController(session: InputFakeSession(.other), developerDir: "", sink: sink)
        let blocking = InputWorker { try device.key(4, down: true) }
        try #require(entered.wait(timeout: .now() + InputRecordingSink.limit) == .success)
        flag.cancel()
        let gesture = InputWorker {
            try GestureRunner(controller: device).play(GestureSpec(kind: .tap).plan(geometry: device.geometry), cancel: flag)
        }
        #expect(gesture.result() != nil)
        #expect(sink.events == [.key(4, down: true)])
        leave.signal()
        #expect(blocking.result() != nil)
    }

    @Test func aChildThatHangsIsEnded() throws {
        let gate = SpawnGate(name: "x")
        #expect(throws: ShellTimeout.self) { try gate.run("/bin/sleep", ["600"], timeout: 0.2) }
        #expect(try gate.run("/bin/echo", ["a"], timeout: InputRecordingSink.limit) == "a\n")
    }

    @Test func aCancelledOrientationReadsNoDisplay() throws {
        let session = InputFakeSession(.phone, screens: 2), sink = InputRecordingSink(), flag = CancellationFlag()
        let device = DeviceController(session: session, developerDir: "", sink: sink)
        var children = 0
        device.gate.beforeStart = { _ in children += 1 }
        flag.cancel()
        try device.setOrientation(.landscapeLeft, cancel: flag)
        #expect(sink.events.isEmpty && children == 0)
    }

    /// The default of `wake` wakes a stopped simulator. Here a child stands for its processes.
    @Test func theDefaultWakeThaws() throws {
        let udid = UUID().uuidString, stop = Pipe(), child = InputChild("/bin/cat")
        child.task.standardInput = stop
        child.task.standardOutput = FileHandle.nullDevice
        try child.task.run()
        let pid = child.task.processIdentifier
        defer {
            kill(pid, SIGCONT)
            try? stop.fileHandleForWriting.close()
            #expect(child.end())
        }
        let entry = FrozenProcessEntry(pid: pid, startSec: try #require(SimulatorFreezeManager.processIdentity(pid: pid)).startSec)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(udid)
        defer { try? FileManager.default.removeItem(at: directory) }
        let manager = SimulatorFreezeManager(directory: directory, discover: { _ in (pid, [pid]) })
        manager.remember(.init(udid: udid, frozenAt: Date(), rootPID: pid, processes: [entry]))
        kill(pid, SIGSTOP)
        #expect(manager.isFrozen(udid: udid))
        DeviceTools(freezeManager: manager).wake(udid)
        #expect(!manager.isFrozen(udid: udid))
    }

    // MARK: Children of a longer operation

    /// Runs `body` with a stand-in for each child and closes the controller when child number `count` is about to start.
    /// The operation must end with the refusal of that child, not with the result of an earlier one.
    private func refusesChild(_ count: Int, _ body: (DeviceController) throws -> Void) {
        let device = DeviceController(session: InputFakeSession(.other), developerDir: "", sink: nil)
        var children = 0
        device.gate.beforeStart = { task in
            guard !device.isInputClosed else { return }
            children += 1
            if children == count { device.closeInput() }
            // devicectl writes its result to the file of its last argument.
            task.arguments = ["-c", "case \"$0\" in *.json) echo '{\"result\":{\"capabilities\":[]}}' > \"$0\";; esac", task.arguments?.last ?? ""]
            task.executableURL = URL(fileURLWithPath: "/bin/sh")
        }
        #expect { try body(device) } throws: { $0.localizedDescription == "Input to \(device.name) is closed" }
        #expect(children == count)
        device.gate.beforeStart = nil
    }

    @Test func aLongOperationStartsNoFurtherChild() {
        for count in 1...2 { refusesChild(count) { _ = try $0.probeCapabilities() } }
    }

    @Test func aConsoleLaunchStopsBeforeTheLaunch() {
        refusesChild(2) { try $0.launchWithConsolePTY(bundleID: "x", seconds: 1) { _ in } }
    }

    /// The switch asks the helper for the state of the keyboard after a pause. Closed before that, it starts no helper.
    @Test func theKeyboardSwitchStartsNoHelperAfterClose() throws {
        let session = InputFakeSession(.phone), device = DeviceController(session: session, developerDir: "", sink: nil)
        // The gate closes first when `closeInput()` has to wait for the event in progress.
        session.refuses = { _ in
            device.gate.close()
            return false
        }
        var children = 0
        device.gate.beforeStart = { _ in children += 1 }
        try device.setHardwareKeyboard(connected: true)
        #expect(session.calls == ["hardwareKeyboard true"])
        #expect(children == 0)
        device.gate.beforeStart = nil
        session.refuses = nil
    }

    // MARK: Runs that were cut

    /// The last look at the app is refused: the run must not say that the app survived it.
    @Test func aMonkeyRunWithoutItsLastCheckIsCut() throws {
        let device = DeviceController(session: InputFakeSession(.other), developerDir: "", sink: InputRecordingSink())
        device.gate.beforeStart = { task in
            if task.arguments?.contains("launchctl") == true { device.closeInput() }
            task.executableURL = URL(fileURLWithPath: "/usr/bin/true")
        }
        let report = try Monkey.run(runner: GestureRunner(controller: device), config: MonkeyConfig(bundleID: "x", count: 1))
        #expect(device.isInputClosed)
        #expect(report.cutShort && !report.crashed && report.executed == 1)
        device.gate.beforeStart = nil
    }

    @Test func aMonkeyRunCancelledBeforeItStartsOnlySaysSo() throws {
        let sink = InputRecordingSink(), flag = CancellationFlag()
        let device = DeviceController(session: InputFakeSession(.other), developerDir: "", sink: sink)
        flag.cancel()
        let report = try Monkey.run(runner: GestureRunner(controller: device), config: MonkeyConfig(bundleID: "x", count: 5), cancel: flag)
        #expect(report.cutShort && !report.crashed && report.executed == 0)
        #expect(sink.events.isEmpty)
    }

    @Test func aCutSelfTestSaysSo() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("input-lab-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: file) }
        let device = DeviceController(session: InputFakeSession(.other), developerDir: "", sink: InputRecordingSink())
        let log = GestureLabLog(url: file), runner = GestureRunner(controller: device)
        let cases = (0..<3).map { LabTestCase("\($0)", .wait(0), expect: [], settle: 0) }
        let whole = try runner.runLabSuite(cases, log: log)
        #expect(whole.map(\.passed) == [true, true, true] && !whole.contains(where: \.cutShort))

        // Between two cases: what ran keeps its result.
        let between = CancellationFlag()
        let first = try runner.runLabSuite(cases, log: log, cancel: between) { index, _ in if index == 1 { between.cancel() } }
        #expect(first.map(\.passed) == [true, true] && first.map(\.cutShort) == [false, true])

        // During a case: it has not passed, although nothing is missing. Only the last case touches the screen.
        let during = CancellationFlag(), touched = InputRecordingSink { _ in during.cancel() }
        let touching = GestureRunner(controller: DeviceController(session: InputFakeSession(.other), developerDir: "", sink: touched))
        let last = LabTestCase("tap", .gesture(GestureSpec(kind: .tap)), expect: [], settle: 0)
        let cut = try touching.runLabSuite(cases.dropLast() + [last], log: log, cancel: during)
        #expect(cut.map(\.passed) == [true, true, false] && cut.map(\.cutShort) == [false, false, true])
        #expect(cut.last?.missing.isEmpty == true)
    }

    // MARK: Device calls of several commands

    /// Runs `body` whole, then cancels it during each command in turn: no later command starts, and only the last cut is no error.
    private func stopsAfterEachCommand(_ expected: [String], _ body: (DeviceTools) throws -> Void) throws {
        for cut in 0...expected.count {
            let flag = CancellationFlag()
            var commands: [String] = []
            var tools = DeviceTools(cancel: flag)
            tools.wake = { _ in }
            tools.run = { _, arguments in
                commands.append(arguments.dropFirst().joined(separator: " "))
                if commands.count == cut { flag.cancel() }
                return ""
            }
            if cut == 0 || cut == expected.count {
                try body(tools)
                #expect(commands == expected)
            } else {
                #expect { try body(tools) } throws: { ($0 as? PartialChange)?.cause is CancellationError || $0 is CancellationError }
                #expect(commands == Array(expected.prefix(cut)))
            }
        }
    }

    private func environment(_ udid: String, _ tools: DeviceTools) throws {
        _ = try SimulatorDeterministicTools.applyEnvironment(
            udid: udid, appearance: "dark", language: "ko,en", locale: "ko_KR", timezone: "UTC", location: (1, 2),
            grants: [("photos", "a"), ("camera", "b")], resetKeychain: true, restart: true, tools: tools)
    }

    @Test func aRestartStopsAfterEachCommand() throws {
        let udid = UUID().uuidString
        try stopsAfterEachCommand(["shutdown \(udid)", "boot \(udid)", "bootstatus \(udid)"]) {
            try SimulatorLifecycle.restart(udid: udid, tools: $0)
        }
    }

    @Test func controllerBootWaitCancelsWithAppliedSettingsAndShutdown() throws {
        let device = DeviceController(session: InputFakeSession(.other), developerDir: "", sink: InputRecordingSink())
        let flag = CancellationFlag()
        var tools = DeviceTools(device, cancel: flag)
        tools.wake = { _ in }
        device.gate.beforeStart = { task in
            let boot = task.arguments?.contains("bootstatus") == true
            task.executableURL = URL(fileURLWithPath: boot ? "/bin/sleep" : "/usr/bin/true")
            task.arguments = boot ? ["15"] : []
            // The global queue can be full of other simulated calls waiting for their children.
            if boot {
                Thread.detachNewThread {
                    let end = Date().addingTimeInterval(5)
                    while !task.isRunning && Date() < end { Thread.sleep(forTimeInterval: 0.01) }
                    if task.isRunning { flag.cancel() }
                }
            }
        }
        let partial = try #require(throws: PartialChange.self) { try environment(device.udid, tools) }
        #expect(partial.cause is CancellationError)
        #expect(partial.applied.contains("appearance=dark"))
        #expect(partial.applied.contains { $0.contains("shutdown of") })
    }

    @Test func anEnvironmentStopsAfterEachCommand() throws {
        let udid = UUID().uuidString, write = "spawn \(udid) defaults write"
        try stopsAfterEachCommand([
            "ui \(udid) appearance dark", "\(write) -g AppleLanguages (\"ko\",\"en\")", "\(write) -g AppleLocale ko_KR",
            "\(write) com.apple.preferences.datetime timezone UTC",
            "spawn \(udid) defaults read com.apple.preferences.datetime timezone", "location \(udid) set 1.0,2.0", "privacy \(udid) grant photos a",
            "privacy \(udid) grant camera b", "keychain \(udid) reset", "shutdown \(udid)", "boot \(udid)", "bootstatus \(udid)"
        ]) { try environment(udid, $0) }
    }

    @Test func aCaptureStopsAfterEachCommand() throws {
        let udid = UUID().uuidString, manager = SimulatorNetworkManager.shared
        defer { try? FileManager.default.removeItem(at: manager.directory(for: udid)) }
        try stopsAfterEachCommand(["terminate \(udid) x", "launch \(udid) x"]) {
            _ = try manager.setCapture(udid: udid, bundleID: "x", enabled: false, relaunch: true, tools: $0)
        }
        // With the capture on, the launch goes through `start`.
        let flag = CancellationFlag()
        var launched = false
        var tools = DeviceTools(cancel: flag)
        tools.wake = { _ in }
        tools.run = { _, _ in
            flag.cancel()
            return ""
        }
        tools.start = { _ in launched = true }
        #expect {
            _ = try manager.setCapture(udid: udid, bundleID: "x", enabled: true, relaunch: true, tools: tools)
        } throws: { ($0 as? PartialChange)?.cause is CancellationError }
        #expect(!launched)
    }

    /// A folder with an app of one executable, enough for `MachOAppCache`, and with room for a store of fingerprints.
    @Test func networkLogMatchesTheWholeBundleIDIgnoringCase() throws {
        let manager = SimulatorNetworkManager.shared, udid = UUID().uuidString
        let directory = manager.directory(for: udid)
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = """
        {"bundleID":"org.Demo"}
        {"bundleID":"org.demo.other"}
        {}
        """
        try log.write(to: directory.appendingPathComponent("requests.jsonl"), atomically: true, encoding: .utf8)
        #expect(manager.logs(udid: udid, bundleID: "org.demo").map(\.bundleID) == ["org.Demo"])
    }

    private func makeApp() throws -> (folder: URL, app: URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("input-\(UUID().uuidString)")
        let app = folder.appendingPathComponent("x.app")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: app.appendingPathComponent("x"))
        return (folder, app)
    }

    @Test func anInstallStopsAfterEachCommand() throws {
        let udid = UUID().uuidString, (folder, app) = try makeApp(), store = folder.appendingPathComponent("store.json")
        defer { try? FileManager.default.removeItem(at: folder) }
        try stopsAfterEachCommand(["install \(udid) \(app.path)"]) {
            try? FileManager.default.removeItem(at: store)
            _ = try MachOAppCache.installSmart(udid: udid, appURL: app, ifChanged: true, tools: $0, cache: store)
        }
        #expect(FileManager.default.fileExists(atPath: store.path))
        // Known as installed, but gone from the device: the question comes before the install.
        let flag = CancellationFlag()
        var commands: [String] = []
        var tools = DeviceTools(cancel: flag)
        tools.wake = { _ in }
        tools.run = { _, arguments in
            commands.append(arguments[1])
            flag.cancel()
            throw GestureHubError("gone")
        }
        #expect(throws: CancellationError.self) {
            _ = try MachOAppCache.installSmart(udid: udid, appURL: app, ifChanged: true, tools: tools, cache: store)
        }
        #expect(commands == ["get_app_container"])
    }

    @Test func smartInstallKeepsNestedPathsThroughASymlink() throws {
        let (folder, app) = try makeApp(), store = folder.appendingPathComponent("store.json")
        let files = FileManager.default
        defer { try? files.removeItem(at: folder) }
        let framework = app.appendingPathComponent("Frameworks/X.framework")
        try files.createDirectory(at: framework, withIntermediateDirectories: true)
        try files.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: framework.appendingPathComponent("X"))
        let link = folder.appendingPathComponent("source")
        try files.createSymbolicLink(at: link, withDestinationURL: folder)
        let source = link.appendingPathComponent("x.app")
        let installed = folder.resolvingSymlinksInPath().appendingPathComponent("installed/x.app")
        try files.createDirectory(at: installed.deletingLastPathComponent(), withIntermediateDirectories: true)
        try files.copyItem(at: app, to: installed)
        var tools = DeviceTools()
        tools.wake = { _ in }
        tools.run = { _, args in args[1] == "get_app_container" ? installed.path + "\n" : "" }
        let id = UUID().uuidString
        let first = try MachOAppCache.installSmart(udid: id, appURL: source, ifChanged: true, tools: tools, cache: store)
        #expect(!first.skipped)
        #expect(first.fingerprint.slices.contains { $0.relativePath == "Frameworks/X.framework/X" })
        #expect(try MachOAppCache.installSmart(udid: id, appURL: source, ifChanged: true, tools: tools, cache: store).skipped)
    }

    @Test func smartInstallChecksTheCurrentlyInstalledSlices() throws {
        let (folder, app) = try makeApp(), store = folder.appendingPathComponent("store.json")
        defer { try? FileManager.default.removeItem(at: folder) }
        let other = folder.appendingPathComponent("other/x.app"), udid = UUID().uuidString
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/bin/echo"), to: other.appendingPathComponent("x"))
        func skipped(_ installed: String) throws -> Bool {
            var tools = DeviceTools()
            tools.wake = { _ in }
            tools.run = { _, args in args[1] == "get_app_container" ? installed : "" }
            return try MachOAppCache.installSmart(udid: udid, appURL: app, ifChanged: true, tools: tools, cache: store).skipped
        }
        #expect(try !skipped(""))
        #expect(try skipped(app.path + "\n"))
        #expect(try !skipped(other.path))
        #expect(try !skipped(""))
        #expect(try !skipped(folder.appendingPathComponent("gone.app").path))
    }

    /// The record of every device is in one file.
    @Test func installsOnManyDevicesAreAllRecorded() throws {
        let (folder, app) = try makeApp(), store = folder.appendingPathComponent("store.json")
        defer { try? FileManager.default.removeItem(at: folder) }
        var tools = DeviceTools(cancel: nil)
        tools.wake = { _ in }
        tools.run = { _, _ in app.path + "\n" }
        let devices = (0..<200).map { "DEVICE-\($0)" }
        DispatchQueue.concurrentPerform(iterations: devices.count) { [tools] index in
            do {
                _ = try MachOAppCache.installSmart(udid: devices[index], appURL: app, ifChanged: true, tools: tools, cache: store)
            } catch { Issue.record(error) }
        }
        let skipped = try devices.filter { try MachOAppCache.installSmart(udid: $0, appURL: app, ifChanged: true, tools: tools, cache: store).skipped }
        #expect(skipped.count == devices.count)
    }

    /// A frozen device stays frozen when the call is refused, and a cancel during the thaw stops the first command.
    @Test func asksBeforeAndAfterTheThaw() throws {
        let session = InputFakeSession(.other), udid = session.udid, manager = SimulatorNetworkManager.shared, (folder, app) = try makeApp()
        defer {
            try? FileManager.default.removeItem(at: folder)
            try? FileManager.default.removeItem(at: manager.directory(for: udid))
        }
        let calls: [(DeviceTools) throws -> Void] = [
            { try SimulatorLifecycle.restart(udid: udid, tools: $0) },
            { try environment(udid, $0) },
            { _ = try manager.setCapture(udid: udid, bundleID: "x", enabled: false, relaunch: true, tools: $0) },
            { _ = try MachOAppCache.installSmart(udid: udid, appURL: app, ifChanged: true, tools: $0, cache: folder.appendingPathComponent("store.json")) }
        ]
        for (index, call) in calls.enumerated() {
            let closed = DeviceController(session: session, developerDir: "", sink: nil), cancelled = CancellationFlag()
            closed.closeInput()
            cancelled.cancel()
            for var tools in [DeviceTools(closed), DeviceTools(cancel: cancelled)] {
                var steps: [String] = []
                tools.wake = { _ in steps.append("thaw") }
                tools.run = { _, arguments in
                    steps.append(arguments[1])
                    return ""
                }
                #expect(throws: (any Error).self, "call \(index)") { try call(tools) }
                #expect(steps.isEmpty, "call \(index)")
            }
            let flag = CancellationFlag()
            var during = DeviceTools(cancel: flag), steps: [String] = []
            during.wake = { _ in
                steps.append("thaw")
                flag.cancel()
            }
            during.run = { _, arguments in
                steps.append(arguments[1])
                return ""
            }
            #expect { try call(during) } throws: { ($0 as? PartialChange)?.cause is CancellationError || $0 is CancellationError }
            #expect(steps == ["thaw"], "call \(index)")
        }
    }

    /// The public forms hand the flag on. Without it they would ask `simctl` about an unknown device and give its error.
    @Test func aCancelledDeviceCallStartsNothing() throws {
        let session = InputFakeSession(.other), device = DeviceController(session: session, developerDir: "", sink: nil)
        let udid = session.udid, manager = SimulatorNetworkManager.shared, flag = CancellationFlag(), (folder, app) = try makeApp()
        defer {
            try? FileManager.default.removeItem(at: folder)
            try? FileManager.default.removeItem(at: manager.directory(for: udid))
        }
        flag.cancel()
        let calls: [() throws -> Void] = [
            { try SimulatorLifecycle.restart(udid: udid, cancel: flag) },
            { try SimulatorLifecycle.restart(controller: device, cancel: flag) },
            { _ = try SimulatorDeterministicTools.applyEnvironment(udid: udid, timezone: "UTC", cancel: flag) },
            { _ = try SimulatorDeterministicTools.applyEnvironment(controller: device, timezone: "UTC", cancel: flag) },
            { try manager.setCapture(udid: udid, bundleID: "x", enabled: false, relaunch: true, cancel: flag) },
            { try manager.setCapture(controller: device, bundleID: "x", enabled: false, relaunch: true, cancel: flag) },
            { _ = try MachOAppCache.installSmart(udid: udid, appURL: app, cancel: flag) },
            { _ = try MachOAppCache.installSmart(controller: device, appURL: app, cancel: flag) }
        ]
        for (index, call) in calls.enumerated() {
            #expect(throws: CancellationError.self, "call \(index)", performing: call)
        }
    }

    /// The shutdown and the boot ignore their errors; the refusal must come out all the same.
    @Test func aClosedControllerDoesNotRestart() {
        let device = DeviceController(session: InputFakeSession(.other), developerDir: "", sink: nil)
        device.closeInput()
        #expect { try SimulatorLifecycle.restart(controller: device) } throws: {
            $0.localizedDescription == "Input to \(device.name) is closed"
        }
    }
}
