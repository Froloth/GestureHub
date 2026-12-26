import Foundation
import GestureCore

/// A single monotonic budget follows synchronous resolution, compilation, launch, and the request itself.
/// A nested attempt can spend only what is left of its caller's budget.
struct InputDeadline: Sendable {
    @TaskLocal static var active: InputDeadline?
    let cancel: CancellationFlag?
    let seconds: Double
    private let end: DispatchTime

    init(_ seconds: Double, cancel: CancellationFlag?) {
        self.seconds = seconds
        self.cancel = cancel
        end = seconds.isFinite ? .now() + seconds : .distantFuture
    }

    var remaining: Double {
        let now = DispatchTime.now().uptimeNanoseconds
        return end.uptimeNanoseconds > now ? Double(end.uptimeNanoseconds - now) / 1e9 : 0
    }

    func check() throws {
        try cancel?.check()
        try checkTime()
    }

    func checkTime() throws {
        guard remaining > 0 else { throw ShellTimeout(command: "Simulator input helper", seconds: seconds) }
    }

    static func limited<T>(_ seconds: Double, cancel: CancellationFlag?, _ body: () throws -> T) rethrows -> T {
        try $active.withValue(active ?? InputDeadline(seconds, cancel: cancel), operation: body)
    }

    static func lock(_ mutex: NSLock) throws {
        guard let active else { mutex.lock(); return }
        repeat {
            try active.check()
            if mutex.lock(before: Date().addingTimeInterval(min(active.remaining, 0.05))) { return }
        } while true
    }
}
