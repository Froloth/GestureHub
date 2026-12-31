import Foundation

/// What a connection wants to do with a real device, and for how long. Only the agent decides it, as with the lease of a simulator.
/// The approval of the device is another thing: it belongs to the person and has no end.
public struct PhysicalWork: Sendable {
    /// 30 days. The person sees the time in the app and can stop the use, so this is only a limit against a wrong number.
    public static let range: ClosedRange<TimeInterval> = 5...2_592_000
    /// For a selection that says no time.
    public static let usualSeconds: TimeInterval = 86_400

    /// From now. Without it a selection that is still there keeps its end, and a new one gets the usual time.
    public var seconds: TimeInterval?
    public var purpose: String?

    public init(seconds: TimeInterval? = nil, purpose: String? = nil) { (self.seconds, self.purpose) = (seconds, purpose) }
}

/// The device that a connection has selected.
package struct PhysicalSelection: Sendable {
    package let device: PhysicalDeviceInfo
    package let purpose: String?
    package let end: Date
}

/// What a host gives a connection for one device: whether the approval still counts, and where the connection says its end.
package struct PhysicalAccess {
    let isValid: () -> Bool
    let ends: (Date) -> Void

    package init(isValid: @escaping () -> Bool, ends: @escaping (Date) -> Void = { _ in }) { (self.isValid, self.ends) = (isValid, ends) }
}

/// The wall clock, because the work goes on while the Mac sleeps. Tests give their own.
package struct PhysicalClockSource: Sendable {
    package var now: @Sendable () -> Date
    /// Calls back at a moment, or at once after the Mac wakes when that moment has passed. Each call has a queue of its own: the
    /// shared queues call nobody while all their threads wait, and one end can wait for the running input of its device.
    package var wake: @Sendable (Date, @escaping @Sendable () -> Void) -> Void

    package init(now: @escaping @Sendable () -> Date = { Date() },
                 wake: @escaping @Sendable (Date, @escaping @Sendable () -> Void) -> Void = { date, body in
                     DispatchQueue(label: "gesturehub.physical.end", qos: .utility)
                         .asyncAfter(wallDeadline: .now() + max(0, date.timeIntervalSinceNow), execute: body)
                 }) { (self.now, self.wake) = (now, wake) }
}
