import Foundation

/// Keeps the lock state of one device fresh in the background while input is being sent, so that a tap does not
/// wait for a `devicectl` process each time.
///
/// Input passes only on an "unlocked" answer that is at most `validity` seconds old, counted from the start of the
/// probe, or on a new probe that it waits for. A locked device or a failed probe clears the answer, so the next input
/// asks again and gets the error itself. When two probes overlap, the one that started last decides.
final class PhysicalUnlockWatch: @unchecked Sendable {
    static let validity = 3.0
    static let interval = 1.0
    /// Background probes stop this long after the last input.
    static let idleLimit = 30.0

    private let probe: () throws -> Bool
    private let now: () -> Double
    private let schedule: (Double, @escaping () -> Void) -> Void
    private let lock = NSLock()
    /// The answer of the probe that started last: its start, or why no input may go out.
    private var newest: Result<Double, any Error>?
    private var newestStart = -Double.infinity
    private var lastUse = -Double.infinity
    private var refreshing = false

    /// The clock goes on while the Mac sleeps, so an answer from before the sleep is old after it.
    /// - Parameter probe: returns whether the device asks for its passcode.
    init(now: @escaping () -> Double = { Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9 },
         schedule: @escaping (Double, @escaping () -> Void) -> Void = {
             DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + $0, execute: $1)
         },
         probe: @escaping () throws -> Bool) {
        self.now = now
        self.schedule = schedule
        self.probe = probe
    }

    func requireUnlocked() throws {
        let time = now()
        let fresh = lock.withLock {
            lastUse = time
            guard case .success(let start) = newest else { return false }
            return time - start <= Self.validity
        }
        if !fresh { try check() }
        let start = lock.withLock {
            defer { refreshing = true }
            return !refreshing
        }
        if start { next() }
    }

    private func check() throws {
        let began = now()
        let answer = Result {
            guard try !probe() else { throw PhysicalDeviceError.locked }
            return began
        }
        _ = try lock.withLock {
            guard began >= newestStart else { return newest ?? answer }
            (newestStart, newest) = (began, answer)
            return answer
        }.get()
    }

    private func next() {
        schedule(Self.interval) { [weak self] in
            guard let self else { return }
            let active = self.lock.withLock { self.now() - self.lastUse <= Self.idleLimit }
            guard active, (try? self.check()) != nil else {
                self.lock.withLock { self.refreshing = false }
                return
            }
            self.next()
        }
    }
}
