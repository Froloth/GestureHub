import XCTest
import Darwin
@testable import ViewInspector

/// The watchdog with harmless local processes (`/bin/sh`, `/bin/sleep`). No debugger, Simulator or window.
final class ProcessWatchdogTests: XCTestCase {
    private let fast = ProcessWatchdog.Limits(deadline: 20, terminationGrace: 2, pollInterval: 0.01)

    private func run(_ executable: String, _ arguments: [String], environment: [String: String] = ["PATH": "/usr/bin:/bin"], output: Int32? = nil,
                     limits: ProcessWatchdog.Limits? = nil, isCancelled: @escaping () -> Bool = { false }, onCancel: @escaping () -> Void = {}) throws -> ProcessWatchdog.Outcome {
        let limits = limits ?? fast
        return try offMain {
            try ProcessWatchdog.run(executable: executable, arguments: arguments, environment: environment, standardOutput: output,
                                    limits: limits, isCancelled: isCancelled, onCancel: onCancel)
        }
    }
    /// No process is left in the group the watchdog created: not running, not stopped, not a zombie.
    private func assertGroupGone(_ outcome: ProcessWatchdog.Outcome, file: StaticString = #filePath, line: UInt = #line) {
        errno = 0
        XCTAssertEqual(killpg(outcome.pid, 0), -1, "the process group still has members", file: file, line: line)
        XCTAssertEqual(errno, ESRCH, file: file, line: line)
        XCTAssertTrue(ProcessWatchdog.members(of: outcome.pid).isEmpty, file: file, line: line)
        XCTAssertTrue(outcome.survivors.isEmpty, file: file, line: line)
    }
    private func captured(_ body: (Int32) throws -> ProcessWatchdog.Outcome) throws -> (String, ProcessWatchdog.Outcome) {
        let folder = try Fixture.scratch("watchdog"); defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("stdout").path
        let descriptor = open(file, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        XCTAssertGreaterThanOrEqual(descriptor, 0)
        defer { close(descriptor) }
        let outcome = try body(descriptor)
        return (try String(contentsOfFile: file, encoding: .utf8), outcome)
    }

    func testCompletedProcessReportsItsExitStatus() throws {
        let outcome = try run("/bin/sh", ["-c", "exit 7"])
        XCTAssertEqual(outcome.reason, .completed)
        XCTAssertEqual(outcome.exitStatus, 7)
        XCTAssertNil(outcome.terminationSignal)
        XCTAssertFalse(outcome.forced)
        XCTAssertTrue(outcome.reapedStragglers.isEmpty)
        XCTAssertTrue(outcome.isClean)
        assertGroupGone(outcome)
    }

    func testChildSeesOnlyTheGivenEnvironmentAndOutput() throws {
        let (text, outcome) = try captured { try self.run("/usr/bin/env", [], environment: ["ONLY": "this"], output: $0) }
        XCTAssertEqual(text, "ONLY=this\n", "the caller's environment is not inherited")
        XCTAssertEqual(outcome.exitStatus, 0)
        // Descriptors other than the three standard ones are closed in the child.
        let (listing, _) = try captured { try self.run("/bin/sh", ["-c", "for fd in 3 4 5 6 7 8 9; do if [ -e /dev/fd/$fd ]; then echo open:$fd; fi; done; echo done"], output: $0) }
        XCTAssertEqual(listing, "done\n")
    }

    func testDeadlineTerminatesTheProcess() throws {
        let started = Date()
        let outcome = try run("/bin/sleep", ["30"], limits: .init(deadline: 0.3, terminationGrace: 2, pollInterval: 0.01))
        XCTAssertEqual(outcome.reason, .deadline)
        XCTAssertEqual(outcome.terminationSignal, SIGTERM)
        XCTAssertNil(outcome.exitStatus)
        XCTAssertFalse(outcome.forced, "a process that honors SIGTERM is not killed")
        XCTAssertFalse(outcome.isClean)
        XCTAssertLessThan(Date().timeIntervalSince(started), 10, "the wait is bounded by the deadline, not by the child")
        assertGroupGone(outcome)
    }

    func testDeadlineKillsAProcessThatIgnoresTermination() throws {
        let outcome = try run("/bin/sh", ["-c", "trap '' TERM; /bin/sleep 30; /bin/sleep 30"], limits: .init(deadline: 0.3, terminationGrace: 0.3, pollInterval: 0.01))
        XCTAssertEqual(outcome.reason, .deadline)
        XCTAssertTrue(outcome.forced)
        XCTAssertEqual(outcome.terminationSignal, SIGKILL)
        XCTAssertFalse(outcome.reapedStragglers.isEmpty, "the ignoring child outlived its leader and was removed with the group")
        assertGroupGone(outcome)
    }

    func testChildrenLeftBehindByTheLeaderAreReaped() throws {
        // The leader starts two background children and exits at once, as a supervisor that lost track of its workers would.
        let outcome = try run("/bin/sh", ["-c", "/bin/sleep 30 & /bin/sleep 30 & exit 0"])
        XCTAssertEqual(outcome.reason, .completed)
        XCTAssertEqual(outcome.exitStatus, 0)
        XCTAssertEqual(outcome.reapedStragglers.count, 2, "both orphaned children were found in the leader's process group")
        XCTAssertFalse(outcome.reapedStragglers.contains(outcome.pid))
        for pid in outcome.reapedStragglers {
            var info = proc_bsdinfo()
            let alive = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0 && info.pbi_status != 5
            XCTAssertFalse(alive, "child \(pid) is still running")
        }
        assertGroupGone(outcome)
    }

    func testNestedChildrenAreReapedAfterADeadline() throws {
        // Leader → worker → sleep: the shape of supervisor → debugger worker → debug server.
        let outcome = try run("/bin/sh", ["-c", "/bin/sh -c '/bin/sleep 30 & wait' & wait"], limits: .init(deadline: 0.4, terminationGrace: 1, pollInterval: 0.01))
        XCTAssertEqual(outcome.reason, .deadline)
        assertGroupGone(outcome)
    }

    func testCancellationIsCooperativeAndRunsOnce() throws {
        let folder = try Fixture.scratch("cancel"); defer { try? FileManager.default.removeItem(at: folder) }
        let flag = folder.appendingPathComponent("cancel").path
        let cancels = Counter()
        let outcome = try run("/bin/sh", ["-c", "while [ ! -e \"$0\" ]; do /bin/sleep 0.05; done; exit 3", flag],
                              isCancelled: { true }, onCancel: { cancels.increment(); FileManager.default.createFile(atPath: flag, contents: nil) })
        XCTAssertEqual(cancels.value, 1, "the cancel request is delivered exactly once")
        XCTAssertEqual(outcome.reason, .completed, "the child ended by itself after seeing the request")
        XCTAssertEqual(outcome.exitStatus, 3)
        assertGroupGone(outcome)
    }

    func testIgnoredCancellationIsStillBoundedByTheDeadline() throws {
        let cancels = Counter()
        let outcome = try run("/bin/sleep", ["30"], limits: .init(deadline: 0.4, terminationGrace: 1, pollInterval: 0.01),
                              isCancelled: { true }, onCancel: { cancels.increment() })
        XCTAssertEqual(cancels.value, 1)
        XCTAssertEqual(outcome.reason, .deadline)
        assertGroupGone(outcome)
    }

    func testInvalidUseIsRefusedBeforeAnythingStarts() throws {
        XCTAssertTrue(Thread.isMainThread)
        XCTAssertThrowsError(try ProcessWatchdog.run(executable: "/bin/sleep", arguments: ["30"], environment: [:], limits: fast), "the main thread never blocks on a helper")
        XCTAssertThrowsError(try run("/bin/sleep", ["30"], limits: .init(deadline: 0, terminationGrace: 1)))
        XCTAssertThrowsError(try run("/bin/sleep", ["30"], limits: .init(deadline: 1, terminationGrace: -1)))
        XCTAssertThrowsError(try run("/nonexistent/helper", []))
        XCTAssertEqual(ProcessWatchdog.Limits.capture.deadline, 160)
        XCTAssertEqual(ProcessWatchdog.Limits.capture.terminationGrace, 3)
        XCTAssertGreaterThan(ProcessWatchdog.Limits.build.deadline, ProcessWatchdog.Limits.capture.deadline)
    }
}
