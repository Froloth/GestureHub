import Foundation

/// What a connection wants to do with a real device, and for how long. Only the agent decides it, as with the lease of a simulator.
/// The approval of the device is another thing: it belongs to the person and has no end.
public struct PhysicalWork: Sendable {
    /// 30 days. The person sees the time in the app and can stop the use, so this is only a limit against a wrong number.
    public static let range: ClosedRange<TimeInterval> = 5...2_592_000
    /// For a selection that says no time.
    public static let usualSeconds: TimeInterval = 86_400
    /// Three hundred years, for a selection of the app itself.
    package static let endless: TimeInterval = 1e10

    /// From now. Without it a selection that is still there keeps its end, and a new one gets the usual time.
    public var seconds: TimeInterval?
    public var purpose: String?

    public init(seconds: TimeInterval? = nil, purpose: String? = nil) { (self.seconds, self.purpose) = (seconds, purpose) }
}

/// The device that a connection has selected.
package struct PhysicalSelection: Sendable {
    package let device: PhysicalDeviceInfo
    package let purpose: String?
    package let end: ContinuousClock.Instant
    let clock: PhysicalClockSource

    /// The end for a client and for the person.
    package var endDate: Date { clock.date(of: end) }
}

/// What a host gives a connection for one device: whether the approval still counts, and where the connection says its end.
package struct PhysicalAccess {
    let isValid: () -> Bool
    let ends: (ContinuousClock.Instant) -> Void

    package init(isValid: @escaping () -> Bool, ends: @escaping (ContinuousClock.Instant) -> Void = { _ in }) {
        (self.isValid, self.ends) = (isValid, ends)
    }
}

/// The time of the work. Its clock goes on while the Mac sleeps, and nobody can set it back, so an end that has passed stays passed.
/// The wall clock only says how a client and the person read an end. Tests give their own clocks.
package struct PhysicalClockSource: Sendable {
    package var now: @Sendable () -> ContinuousClock.Instant
    package var date: @Sendable () -> Date
    /// Calls back at a moment, at once when it has passed, and possibly more than once. Each call has a queue of its own: the shared
    /// queues call nobody while all their threads wait, and one end can wait for the running input of its device.
    package var wake: @Sendable (ContinuousClock.Instant, @escaping @Sendable () -> Void) -> Void

    package init(now: @escaping @Sendable () -> ContinuousClock.Instant = { .now }, date: @escaping @Sendable () -> Date = { Date() },
                 wake: @escaping @Sendable (ContinuousClock.Instant, @escaping @Sendable () -> Void) -> Void = Self.wake) {
        (self.now, self.date, self.wake) = (now, date, wake)
    }

    /// The timers of Dispatch stop while the Mac sleeps or follow the wall clock. The sleep of a task does neither, but it needs a
    /// free thread of the concurrency pool.
    @Sendable package static func wake(at end: ContinuousClock.Instant, _ body: @escaping @Sendable () -> Void) {
        let queue = DispatchQueue(label: "gesturehub.physical.end", qos: .utility)
        queue.asyncAfter(deadline: .now() + max(0, ContinuousClock.now.duration(to: end) / .seconds(1)), execute: body)
        Task.detached(priority: .utility) {
            try? await Task.sleep(until: end, clock: .continuous)
            queue.async(execute: body)
        }
    }

    /// The end of a time that starts now, up to the next whole second of the wall clock. So the end that a client reads is the one
    /// that counts.
    func end(after seconds: TimeInterval) -> ContinuousClock.Instant {
        let start = date().timeIntervalSince1970
        return now() + .seconds((start + seconds).rounded(.up) - start)
    }

    /// The whole second of an end. It moves with the wall clock when somebody sets that.
    package func date(of end: ContinuousClock.Instant) -> Date {
        Date(timeIntervalSince1970: (date().timeIntervalSince1970 + now().duration(to: end) / .seconds(1)).rounded())
    }
}
