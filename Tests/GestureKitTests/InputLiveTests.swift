import Foundation
import os
import SimBridge
import Testing
@testable import GestureCore
@testable import SimulatorEngine
@testable import SimulatorTurbo

private let liveUDID = ProcessInfo.processInfo.environment["GESTUREHUB_LIVE_UDID"]

/// The functions that need a screen, accessibility or `simctl`. Runs only with a booted foldable that the caller leased:
/// `GESTUREHUB_LIVE_UDID=<udid> swift test --filter InputLiveTests`
@Suite(.serialized, .watchdog, .enabled(if: liveUDID != nil, "Needs GESTUREHUB_LIVE_UDID, a leased foldable simulator"))
struct InputLiveTests {
    private static let app = "com.apple.Preferences"
    private let hub: SimulatorHub

    init() throws { hub = try SimulatorHub() }

    /// A session starts with the largest screen. A foldable boots closed, with only its outer screen lit, so input goes to
    /// the lit screen, as in the command line and the server.
    private func controller(_ sink: InputRecordingSink? = nil) throws -> DeviceController {
        let device = DeviceController(session: try hub.service.session(forUDID: #require(liveUDID)), developerDir: hub.developerDir, sink: sink)
        device.followLitDisplay()
        return device
    }

    private enum Moment {
        /// As soon as the child process with this argument has ended, before the first event.
        case afterChild(String)
        /// While the first event that meets the condition is sent. After it only lifts are allowed.
        case during((InputEvent) -> Bool)
        /// So long after the first event that meets the condition.
        case after(TimeInterval, (InputEvent) -> Bool)
        /// As soon as the controller is in this state.
        case once((DeviceController) -> Bool)
    }

    /// Runs `body` once to its end and then with a cancel, and returns the events of the cancelled run.
    /// The time from the cancel to the end is printed with the load; only `InputCancelTests` judges it. A run whose moment
    /// was missed (it had ended, or it had sent events although the moment lies before them) is repeated.
    @discardableResult
    private func cut(_ name: String, at moment: Moment, hasResult: Bool,
                     _ body: @escaping (DeviceController, CancellationFlag?) throws -> Void) throws -> [InputEvent] {
        let began = Date()
        try body(controller(), nil)
        let whole = Date().timeIntervalSince(began)
        for attempt in 1...5 {
            let flag = CancellationFlag(), cutAt = OSAllocatedUnfairLock(initialState: UInt64(0))
            let cancel = {
                cutAt.withLock { if $0 == 0 { $0 = DispatchTime.now().uptimeNanoseconds } }
                flag.cancel()
            }
            let sink = InputRecordingSink(delivers: true) { event in
                if case .during(let met) = moment, met(event) { cancel() }
            }
            let device = try controller(sink)
            let childEnded = DispatchSemaphore(value: 0)
            if case .afterChild(let argument) = moment {
                device.gate.beforeStart = { task in
                    if task.arguments?.contains(argument) == true { task.terminationHandler = { _ in childEnded.signal() } }
                }
            }
            let worker = InputWorker { try body(device, flag) }
            switch moment {
            case .afterChild:
                try #require(childEnded.wait(timeout: .now() + InputRecordingSink.limit) == .success, "\(name)")
            case .during(let met):
                try #require(sink.wait { $0.contains(where: met) }, "\(name)")
            case .after(let time, let met):
                try #require(sink.wait { $0.contains(where: met) }, "\(name)")
                Thread.sleep(forTimeInterval: time / Double(attempt))
            case .once(let met):
                let deadline = Date().addingTimeInterval(InputRecordingSink.limit)
                while !met(device), worker.endedAt == 0, Date() < deadline { usleep(1000) }
            }
            var missed = false
            if case .afterChild = moment { missed = !sink.events.isEmpty }
            cancel()
            let result = try #require(worker.result(), "\(name) hangs"), cancelled = cutAt.withLock { $0 }
            if case .during(let met) = moment, let index = sink.events.firstIndex(where: met) {
                let late = sink.events[(index + 1)...].filter { $0.hold == nil || $0.lift != nil }
                #expect(late.isEmpty, "\(name)")
            }
            #expect(sink.pressed.isEmpty, "\(name)")
            guard !missed, worker.endedAt > cancelled else {
                print("LIVE \(name): attempt \(attempt) missed its moment")
                continue
            }
            var load = [0.0]
            getloadavg(&load, 1)
            print(String(format: "LIVE %@: whole %.2f s, ended %.1f ms after the cancel, %d events, load %.1f", name, whole,
                         Double(worker.endedAt - cancelled) / 1_000_000, sink.events.count, load[0]))
            if hasResult {
                #expect(throws: CancellationError.self, "\(name)") { try result.get() }
            } else if case .once = moment {
                #expect { try result.get() } throws: { $0.localizedDescription == "Cancelled after sending hinge" }
            } else {
                #expect(throws: Never.self, "\(name)") { try result.get() }
            }
            return sink.events
        }
        Issue.record("\(name): no run was cancelled in time")
        return []
    }

    private func openSettings() throws {
        let device = try controller()
        try? device.terminate(bundleID: Self.app)
        try GestureRunner(controller: device).launchAndWaitUntilReady(bundleID: Self.app)
    }

    private func textField(_ inspection: SimulatorAXInspection) -> SimulatorAXElement? {
        inspection.snapshot.elements.first { inspection.editRefusal(for: $0) == nil && $0.isVisible }
    }

    /// Waits until the element stays at its place. After a launch the list comes late, and rows are added to it.
    private func steady(_ device: DeviceController, _ find: (SimulatorAXInspection) -> SimulatorAXElement?) throws
        -> (SimulatorAXInspection, SimulatorAXElement) {
        let deadline = Date().addingTimeInterval(InputRecordingSink.limit)
        var frame: CGRect?, reads = 0
        while Date() < deadline {
            if let inspection = try? device.axInspect(), let element = find(inspection) {
                reads = element.frame == frame ? reads + 1 : 1
                frame = element.frame
                if reads == 3 { return (inspection, element) }
            } else {
                (frame, reads) = (nil, 0)
            }
            Thread.sleep(forTimeInterval: 0.5)
        }
        throw GestureHubError("The element did not come to rest")
    }

    /// Opens Settings with its search field. On a foldable the field comes only after a tap on the search button.
    private func openSearch() throws {
        try openSettings()
        let device = try controller()
        let isButton = { (e: SimulatorAXElement) in e.role == "Button" && e.label == "Search" && e.identifier.isEmpty && e.isVisible }
        let (inspection, element) = try steady(device) { read in textField(read) ?? read.snapshot.elements.first(where: isButton) }
        guard isButton(element) else { return }
        try device.axTapVerified(element, expectedPID: inspection.frontmostPID, runner: GestureRunner(controller: device))
        _ = try steady(device, textField)
    }

    @Test func launchAndPaste() throws {
        try cut("launchAndWaitUntilReady", at: .afterChild("launch"), hasResult: false) {
            try? $0.terminate(bundleID: Self.app)
            try GestureRunner(controller: $0).launchAndWaitUntilReady(bundleID: Self.app, cancel: $1)
        }
        // Cancelled before the keys: ⌘V is not sent.
        let events = try cut("paste", at: .afterChild("pbcopy"), hasResult: false) { try $0.paste("stage", cancel: $1) }
        #expect(events.isEmpty)
    }

    private static func isTouchDown(_ event: InputEvent) -> Bool {
        if case .touch(let sample) = event { sample.phase == .began } else { false }
    }

    @Test func accessibility() throws {
        try openSettings()
        let query = SimulatorAXQuery(label: "General", role: "Button", exact: true)
        try cut("axTap", at: .during(Self.isTouchDown), hasResult: true) {
            try? $0.terminate(bundleID: Self.app)
            let runner = GestureRunner(controller: $0)
            try runner.launchAndWaitUntilReady(bundleID: Self.app)
            _ = try steady($0) { $0.snapshot.matches(query).first(where: \.isVisible) }
            _ = try $0.axTap(query: query, runner: runner, cancel: $1)
            try requireGeneralPage($0)
        }
        try cut("axTapVerified", at: .during(Self.isTouchDown), hasResult: true) {
            try? $0.terminate(bundleID: Self.app)
            let runner = GestureRunner(controller: $0)
            try runner.launchAndWaitUntilReady(bundleID: Self.app)
            let (inspection, row) = try steady($0) { $0.snapshot.matches(query).first(where: \.isVisible) }
            try $0.axTapVerified(row, expectedPID: inspection.frontmostPID, runner: runner, cancel: $1)
            try requireGeneralPage($0)
        }
    }

    /// The tap reached the app: the page of the row is open.
    private func requireGeneralPage(_ device: DeviceController) throws {
        _ = try device.axWait(query: SimulatorAXQuery(label: "About", exact: true), timeout: InputRecordingSink.limit)
    }

    @Test func replaceText() throws {
        try openSearch()
        let backspace = InputEvent.key(Keyboard.backspace, down: false)
        var outcomes: [String] = []
        try cut("axReplaceText", at: .during { $0 == backspace }, hasResult: true) {
            let inspection = try $0.axInspect()
            let field = try #require(textField(inspection))
            let new = field.value == "2468" ? "1357" : "2468" // no letters: the field writes the first one large
            let edit = try $0.axReplaceText(field, expectedPID: inspection.frontmostPID, expectedValue: field.value, newValue: new,
                                            runner: GestureRunner(controller: $0), cancel: $1)
            print("LIVE edit \"\(edit.before)\" -> \"\(edit.after)\", read back \"\(edit.observed ?? "nothing")\"")
            outcomes.append("\(edit.outcome)")
        }
        #expect(outcomes == ["applied"])

        // Cancelled after "select all": the text is not deleted.
        try openSearch()
        let events = try cut("axReplaceText, before the delete key", at: .during { $0 == .key(0x04, down: true) }, hasResult: true) {
            let inspection = try $0.axInspect()
            let field = try #require(textField(inspection))
            _ = try $0.axReplaceText(field, expectedPID: inspection.frontmostPID, expectedValue: field.value, newValue: field.value + "x",
                                     runner: GestureRunner(controller: $0), cancel: $1)
        }
        #expect(!events.contains(.key(Keyboard.backspace, down: true)))
    }

    @Test func monkeyRun() throws {
        var executed: [Int] = [], cutShort: [Bool] = []
        try cut("Monkey.run", at: .during(Self.isTouchDown), hasResult: false) {
            let config = MonkeyConfig(bundleID: Self.app, seed: 7, count: 10)
            let report = try Monkey.run(runner: GestureRunner(controller: $0), config: config, cancel: $1)
            executed.append(report.executed)
            cutShort.append(report.cutShort)
        }
        #expect(executed == [10, 0])
        #expect(cutShort == [false, true])
    }

    @Test func fold() throws {
        let isHinge = { (event: InputEvent) in if case .hinge = event { true } else { false } }
        var position = 1.0
        // The movement itself (0.3 s and the answer of SpringBoard) cannot be cut, only the waits after it.
        for (name, moment) in [("setHinge, moving", Moment.during(isHinge)), ("setHinge, after the movement", Moment.once { $0.hingePosition != nil })] {
            try cut(name, at: moment, hasResult: false) {
                position = 1 - position
                try $0.setHinge(position: position, duration: 0.3, cancel: $1)
            }
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("input-live-\(UUID().uuidString).png")
        defer {
            for part in ["folded", "unfolded"] {
                try? FileManager.default.removeItem(atPath: file.path.replacingOccurrences(of: ".png", with: "-\(part).png"))
            }
        }
        try cut("fold capture", at: .after(6, isHinge), hasResult: true) {
            _ = try FoldableDualScreenshot.capture(controller: $0, baseOutputURL: file, settleSeconds: $1 == nil ? 1.2 : 20, cancel: $1)
        }
        try controller().setHinge(position: 1)
    }

    @Test func closingDuringADrag() throws {
        let sink = InputRecordingSink(delivers: true), device = try controller(sink)
        var spec = GestureSpec(kind: .drag)
        spec.duration = 5
        let worker = InputWorker { try GestureRunner(controller: device).run(.gesture(spec)) }
        try #require(sink.wait { $0.count > 10 })
        let began = DispatchTime.now().uptimeNanoseconds
        device.closeInput()
        print(String(format: "LIVE closeInput in a drag: returned after %.1f ms", Double(DispatchTime.now().uptimeNanoseconds - began) / 1_000_000))
        let count = sink.events.count
        #expect(sink.pressed.isEmpty)
        #expect(throws: (any Error).self) { try #require(worker.result()).get() }
        #expect(throws: (any Error).self) { try device.launch(bundleID: Self.app) }
        #expect(sink.events.count == count)
    }
}
