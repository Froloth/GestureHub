import Foundation

/// The two browser implementations share only the physical desktop and the app they address.
public enum BrowserTurn: Sendable {
    case foreground
    case app(String)
    case appSection(String)
    case frontSection
}

public struct BrowserGrant: Sendable {
    public let check: @Sendable () throws -> Void
    public let release: @Sendable () -> Void
    /// What the answer of the call must say, such as a missing permission.
    public let notice: String?

    public init(check: @escaping @Sendable () throws -> Void, release: @escaping @Sendable () -> Void,
                notice: String? = nil) {
        self.check = check
        self.release = release
        self.notice = notice
    }
}

/// Both NSAppleScript run loops are synchronous. Lock on the executing thread, so even a script whose
/// caller timed out holds its turn until the Apple event returns. Bound how long cancellation goes unseen.
public enum BrowserScriptSection {
    public enum Failure: Error { case timedOut }

    private static let lock = NSLock()

    @available(*, noasync)
    public static func run<T>(
        until deadline: ContinuousClock.Instant, cancelled: @Sendable () -> Bool, _ body: () throws -> T
    ) throws -> T {
        let clock = ContinuousClock()
        while true {
            if cancelled() { throw CancellationError() }
            guard clock.now < deadline else { throw Failure.timedOut }
            guard lock.lock(before: Date(timeIntervalSinceNow: 0.025)) else { continue }
            defer { lock.unlock() }
            if cancelled() { throw CancellationError() }
            guard clock.now < deadline else { throw Failure.timedOut }
            return try body()
        }
    }
}
