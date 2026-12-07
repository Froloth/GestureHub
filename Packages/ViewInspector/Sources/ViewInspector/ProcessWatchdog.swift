import Foundation
import Darwin

/// Runs one helper process under a hard time limit and leaves no process behind.
///
/// The child becomes the leader of a new process group, so every process it spawns (the Python LLDB
/// worker and `debugserver`) belongs to that group. On completion, failure, cancellation or deadline
/// the watchdog reaps the leader and then terminates whatever is still alive in the group.
/// The target app is never a member of that group and is never signalled.
public enum ProcessWatchdog {
    public struct Limits: Equatable {
        /// Wall-clock limit for the whole run, measured on the monotonic clock.
        public var deadline: TimeInterval
        /// How long a process may take to exit after SIGTERM before SIGKILL.
        public var terminationGrace: TimeInterval
        public var pollInterval: TimeInterval
        public init(deadline: TimeInterval, terminationGrace: TimeInterval, pollInterval: TimeInterval = 0.025) {
            self.deadline = deadline; self.terminationGrace = terminationGrace; self.pollInterval = pollInterval
        }
        /// The helper has 45 s to work and 100 s reserved for its own cleanup. The host waits a little longer.
        public static let capture = Limits(deadline: 160, terminationGrace: 3)
        /// Building the resident helper image (three compiler runs and two signature checks).
        public static let build = Limits(deadline: 330, terminationGrace: 3)
    }

    public enum Reason: Equatable {
        /// The process exited by itself.
        case completed
        /// The deadline passed and the watchdog terminated it.
        case deadline
    }

    public struct Outcome: Equatable {
        public let pid: pid_t
        public let reason: Reason
        /// Exit status when the leader exited, `nil` when a signal ended it.
        public let exitStatus: Int32?
        public let terminationSignal: Int32?
        /// SIGKILL was needed for the leader.
        public let forced: Bool
        /// Group members that were still alive after the leader ended and that the watchdog terminated.
        public let reapedStragglers: [pid_t]
        /// Group members that could not be removed within the grace period. Empty in every normal run.
        public let survivors: [pid_t]
        public var isClean: Bool { reason == .completed && !forced && survivors.isEmpty }
    }

    /// Starts `executable` and blocks until it and its whole process group are gone.
    ///
    /// - Parameters:
    ///   - standardOutput: file descriptor that receives the child's stdout, or `nil` for `/dev/null`.
    ///     stdin and stderr are always `/dev/null`, and no other descriptor is inherited.
    ///   - isCancelled: polled on every tick. Cancellation is cooperative: `onCancel` runs once and
    ///     the watchdog keeps waiting, still bounded by `limits.deadline`.
    public static func run(executable: String, arguments: [String], environment: [String: String],
                           standardOutput: Int32? = nil, limits: Limits,
                           isCancelled: () -> Bool = { false }, onCancel: () -> Void = {}) throws -> Outcome {
        guard !Thread.isMainThread else { throw ViewInspectorError("Helper processes must be supervised off the main thread.") }
        guard limits.deadline > 0, limits.terminationGrace >= 0, limits.pollInterval > 0 else {
            throw ViewInspectorError("Invalid watchdog limits.")
        }
        let pid = try spawn(executable: executable, arguments: arguments, environment: environment, standardOutput: standardOutput)
        let deadline = monotonic() + limits.deadline
        var status: Int32 = 0, reason = Reason.completed, forced = false, cancelSent = false
        while !reap(pid, &status) {
            if !cancelSent, isCancelled() { cancelSent = true; onCancel() }
            if monotonic() >= deadline {
                reason = .deadline
                kill(pid, SIGTERM)
                if !wait(pid, &status, seconds: limits.terminationGrace, poll: limits.pollInterval) {
                    forced = true; kill(pid, SIGKILL)
                    var blocking: Int32 = 0
                    while waitpid(pid, &blocking, 0) == -1 && errno == EINTR {}
                    status = blocking
                }
                break
            }
            Thread.sleep(forTimeInterval: limits.pollInterval)
        }
        // The leader is reaped. Its group ID stays reserved while any member is alive.
        let stragglers = members(of: pid)
        var survivors: [pid_t] = []
        if !stragglers.isEmpty || killpg(pid, 0) == 0 {
            killpg(pid, SIGTERM)
            if !waitGroupEmpty(pid, seconds: limits.terminationGrace, poll: limits.pollInterval) {
                killpg(pid, SIGKILL)
                if !waitGroupEmpty(pid, seconds: max(1, limits.terminationGrace), poll: limits.pollInterval) { survivors = members(of: pid) }
            }
        }
        let exited = status & 0x7f == 0
        return Outcome(pid: pid, reason: reason, exitStatus: exited ? (status >> 8) & 0xff : nil,
                       terminationSignal: exited ? nil : status & 0x7f, forced: forced,
                       reapedStragglers: stragglers, survivors: survivors)
    }

    static func monotonic() -> TimeInterval { TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC)) / 1_000_000_000 }

    private static func reap(_ pid: pid_t, _ status: inout Int32) -> Bool {
        var value: Int32 = 0
        while true {
            let result = waitpid(pid, &value, WNOHANG)
            if result == pid { status = value; return true }
            if result == -1 && errno == EINTR { continue }
            // ECHILD cannot happen for a child this function spawned and has not reaped yet.
            return result == -1
        }
    }
    private static func wait(_ pid: pid_t, _ status: inout Int32, seconds: TimeInterval, poll: TimeInterval) -> Bool {
        let end = monotonic() + seconds
        repeat {
            if reap(pid, &status) { return true }
            Thread.sleep(forTimeInterval: poll)
        } while monotonic() < end
        return reap(pid, &status)
    }
    private static func waitGroupEmpty(_ group: pid_t, seconds: TimeInterval, poll: TimeInterval) -> Bool {
        let end = monotonic() + seconds
        repeat {
            if killpg(group, 0) == -1 && errno == ESRCH { return true }
            Thread.sleep(forTimeInterval: poll)
        } while monotonic() < end
        return killpg(group, 0) == -1 && errno == ESRCH
    }
    /// Live members of a process group, for the report. Zombies waiting for their new parent are not listed.
    static func members(of group: pid_t) -> [pid_t] {
        var pids = [pid_t](repeating: 0, count: 256)
        // `proc_listpids` reports bytes written (the `proc_listpgrppids` wrapper reports a count instead).
        let bytes = proc_listpids(UInt32(PROC_PGRP_ONLY), UInt32(group), &pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        guard bytes > 0 else { return [] }
        return pids.prefix(Int(bytes) / MemoryLayout<pid_t>.size).filter { pid in
            guard pid > 0 else { return false }
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            return proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size && info.pbi_status != 5
        }
    }

    private static func spawn(executable: String, arguments: [String], environment: [String: String], standardOutput: Int32?) throws -> pid_t {
        var attributes: posix_spawnattr_t?
        var actions: posix_spawn_file_actions_t?
        guard posix_spawnattr_init(&attributes) == 0 else { throw ViewInspectorError("Cannot prepare helper process attributes.") }
        defer { posix_spawnattr_destroy(&attributes) }
        guard posix_spawn_file_actions_init(&actions) == 0 else { throw ViewInspectorError("Cannot prepare helper process files.") }
        defer { posix_spawn_file_actions_destroy(&actions) }
        // New process group led by the child; close every descriptor the actions below do not name.
        // Default signal dispositions and an empty mask too: a SIGTERM that the caller ignores or blocks
        // would otherwise be inherited, and the child could not be asked to stop.
        var defaults = sigset_t(), unblocked = sigset_t()
        sigfillset(&defaults); sigdelset(&defaults, SIGKILL); sigdelset(&defaults, SIGSTOP); sigemptyset(&unblocked)
        posix_spawnattr_setsigdefault(&attributes, &defaults)
        posix_spawnattr_setsigmask(&attributes, &unblocked)
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK))
        posix_spawnattr_setpgroup(&attributes, 0)
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        if let standardOutput { posix_spawn_file_actions_adddup2(&actions, standardOutput, 1) }
        else { posix_spawn_file_actions_addopen(&actions, 1, "/dev/null", O_WRONLY, 0) }
        posix_spawn_file_actions_addopen(&actions, 2, "/dev/null", O_WRONLY, 0)

        let argv = ([executable] + arguments).map { strdup($0) } + [nil]
        let envp = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { (argv + envp).forEach { free($0) } }
        var pid: pid_t = 0
        let code = posix_spawn(&pid, executable, &actions, &attributes, argv, envp)
        guard code == 0, pid > 0 else { throw ViewInspectorError("Cannot start helper process: \(String(cString: strerror(code)))") }
        return pid
    }
}
