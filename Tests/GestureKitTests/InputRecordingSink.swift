import Foundation
import Testing
@testable import GestureCore
@testable import SimulatorEngine

/// Records the events of one controller and, unless `delivers`, keeps them from the device.
final class InputRecordingSink: InputSink, @unchecked Sendable {
    /// Only for a condition that never comes: a check waits for an event, not for a time.
    static let limit: TimeInterval = 60

    private let condition = NSCondition()
    private var recorded: [InputEvent] = []
    private let delivers: Bool
    private let before: (@Sendable (InputEvent) throws -> Void)?

    init(delivers: Bool = false, before: (@Sendable (InputEvent) throws -> Void)? = nil) {
        self.delivers = delivers
        self.before = before
    }

    func willSend(_ event: InputEvent) throws -> Bool {
        condition.lock()
        recorded.append(event)
        condition.broadcast()
        condition.unlock()
        try before?(event)
        return delivers
    }

    var events: [InputEvent] {
        condition.lock()
        defer { condition.unlock() }
        return recorded
    }

    /// What the events so far leave pressed.
    var pressed: [InputHold] {
        events.reduce(into: []) { held, event in
            guard let hold = event.hold else { return }
            held.removeAll { $0 == hold }
            if event.lift != nil { held.append(hold) }
        }
    }

    /// Waits until the events meet `condition`. false after `limit`.
    func wait(until met: ([InputEvent]) -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(Self.limit)
        condition.lock()
        defer { condition.unlock() }
        while !met(recorded) {
            if !condition.wait(until: deadline) { return met(recorded) }
        }
        return true
    }
}

/// Work on a thread of its own, as a server runs a call.
final class InputWorker: @unchecked Sendable {
    private let done = DispatchSemaphore(value: 0)
    private var outcome: Result<Void, any Error>?
    private(set) var endedAt: UInt64 = 0

    init(_ body: @escaping () throws -> Void) {
        let thread = Thread { [self] in
            outcome = Result { try body() }
            endedAt = DispatchTime.now().uptimeNanoseconds
            done.signal()
        }
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    /// The result, or nil when the work does not end.
    func result(within limit: TimeInterval = InputRecordingSink.limit) -> Result<Void, any Error>? {
        guard done.wait(timeout: .now() + limit) == .success else { return nil }
        done.signal()
        return outcome
    }
}

/// A child process of a check. `waitUntilExit()` has no limit, and it can miss the end of a child that another thread
/// started, because it waits in the run loop of its own thread.
final class InputChild: @unchecked Sendable {
    let task = Process()
    private let ended = DispatchSemaphore(value: 0)

    init(_ path: String, _ arguments: [String] = []) {
        task.executableURL = URL(fileURLWithPath: path)
        task.arguments = arguments
        task.terminationHandler = { [ended] _ in ended.signal() }
    }

    /// Waits for the end of the started child. false after the limit; the child is killed then.
    func end() -> Bool {
        if ended.wait(timeout: .now() + InputRecordingSink.limit) == .success { return true }
        kill(task.processIdentifier, SIGKILL)
        return false
    }
}

/// Ends the test process when a test does not end. A test that hangs in the code under test cannot be stopped in another
/// way, and it would keep the build lock.
struct InputWatchdog: SuiteTrait, TestTrait, TestScoping {
    private static let queue = DispatchQueue(label: "input-watchdog", qos: .userInitiated)
    var isRecursive: Bool { true }

    func provideScope(for test: Test, testCase: Test.Case?, performing function: @Sendable () async throws -> Void) async throws {
        let bite = DispatchWorkItem { fatalError("\(test.name) did not end within 10 minutes") }
        Self.queue.asyncAfter(deadline: .now() + 600, execute: bite)
        defer { bite.cancel() }
        try await function()
    }
}

extension Trait where Self == InputWatchdog {
    static var watchdog: Self { Self() }
}
