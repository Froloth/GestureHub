import Foundation
import GestureCore

/// Starts the children of one controller (`simctl`, `devicectl`, the input helper), and none after it is closed.
/// The check and the start are one step under the lock. Waiting for a child happens outside it.
final class SpawnGate: @unchecked Sendable {
    @TaskLocal static var step: CancellationFlag?
    private let name: String
    private let lock = NSLock()
    private var closed = false
    /// For checks: sees each child before it starts. Closing here refuses that child.
    var beforeStart: ((Process) -> Void)?

    init(name: String) { self.name = name }

    var isClosed: Bool { lock.withLock { closed } }

    func close() { lock.withLock { closed = true } }

    func check() throws {
        try InputDeadline.active?.check()
        if isClosed { throw refusal }
    }

    private var refusal: GestureHubError { GestureHubError("Input to \(name) is closed") }

    func start(_ task: Process) throws {
        try InputDeadline.active?.check()
        beforeStart?(task)
        try lock.withLock {
            try InputDeadline.active?.check()
            try Self.step?.check()
            if closed { throw refusal }
            try task.runTool()
        }
    }

    /// `Shell.run` with the start behind this gate. `Shell.run` starts and waits in one call, so it cannot do that.
    /// A child that runs longer than `timeout` seconds is ended, and the call throws `ShellTimeout`.
    func run(_ path: String, _ args: [String], input: Data? = nil, timeout: Double? = nil,
             awaitDelivery: Bool = false) throws -> String {
        try autoreleasepool {
            final class Output: @unchecked Sendable { var data = Data() }
            let task = Process()
            task.executableURL = URL(fileURLWithPath: path)
            task.arguments = args
            // Without a locale simctl reads text as Mac Roman.
            task.environment = ProcessInfo.processInfo.environment.merging(["LANG": "en_US.UTF-8", "LC_ALL": "en_US.UTF-8"]) { $1 }
            let out = Pipe(), err = Pipe(), stdin = input.map { _ in Pipe() }
            task.standardOutput = out
            task.standardError = err
            if let stdin { task.standardInput = stdin }
            let step = Self.step
            let stepBudget = (step?.deadline).map { deadline in
                InputDeadline(max(0, min(deadline.timeIntervalSinceNow, timeout ?? .infinity)), cancel: step)
            }
            let budget = InputDeadline.active ?? stepBudget ?? timeout.map { InputDeadline($0, cancel: nil) }
            let reads = DispatchGroup()
            if budget != nil {
                reads.enter()
                task.terminationHandler = { _ in reads.leave() }
            }
            do { try start(task) }
            catch {
                if budget != nil {
                    task.terminationHandler = nil
                    reads.leave()
                }
                throw error
            }
            if let input, let stdin {
                DispatchQueue.global(qos: .userInitiated).async(group: reads) {
                    try? stdin.fileHandleForWriting.write(contentsOf: input)
                    try? stdin.fileHandleForWriting.close()
                }
            }
            // Both pipes are read at the same time, so a full one does not stop the child.
            let outText = Output(), errText = Output()
            for (pipe, output) in [(out, outText), (err, errText)] {
                DispatchQueue.global(qos: .userInitiated).async(group: reads) { output.data = pipe.fileHandleForReading.readDataToEndOfFile() }
            }
            if let budget {
                // EOF can precede exit, or a grandchild can outlive its parent and keep a pipe open.
                do {
                    repeat {
                        if awaitDelivery { try budget.checkTime() } else { try budget.check() }
                        if reads.wait(timeout: .now() + min(0.05, budget.remaining)) == .success { break }
                    } while true
                } catch {
                    if task.isRunning { kill(task.processIdentifier, SIGKILL) }
                    if error is CancellationError { throw error }
                    throw ShellTimeout(command: ([path] + args).joined(separator: " "), seconds: budget.seconds)
                }
            } else {
                reads.wait()
                task.waitUntilExit()
            }
            let output = String(decoding: outText.data, as: UTF8.self)
            guard task.terminationStatus == 0 else {
                let message = String(decoding: errText.data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                throw GestureHubError(String(localized: "\(([path] + args).joined(separator: " ")) 실패: \(message.isEmpty ? output : message)"))
            }
            return output
        }
    }
}

/// Calls of `simctl` for a device without a controller. None starts after a cancel, and none runs longer than the limit.
package struct BoundedSimctl: Sendable {
    package let cancel: CancellationFlag?
    private let seconds: Double
    let gate = SpawnGate(name: "simctl")

    /// Boot has no wall clock limit. A disconnect or explicit cancellation still interrupts the child and its pipes.
    package static func waitingForBoot<T>(cancel: CancellationFlag?, _ work: () throws -> T) rethrows -> T {
        try InputDeadline.$active.withValue(InputDeadline(.infinity, cancel: cancel), operation: work)
    }

    package init(cancel: CancellationFlag?, seconds: Double = 30) {
        self.cancel = cancel
        self.seconds = seconds
    }

    @discardableResult
    package func run(_ args: [String]) throws -> String {
        try InputDeadline.$active.withValue(InputDeadline(seconds, cancel: cancel)) {
            try gate.run("/usr/bin/xcrun", ["simctl"] + args)
        }
    }
}

extension Optional where Wrapped == SpawnGate {
    /// A call for a device without a controller has no gate.
    @discardableResult
    func run(_ path: String, _ args: [String]) throws -> String {
        guard let self else { return try Shell.run(path, args) }
        return try self.run(path, args)
    }

    func start(_ task: Process) throws {
        guard let self else { return try task.runTool() }
        try self.start(task)
    }
}
