import Foundation
@testable import MacPanel
import Testing

/// Nothing here runs the real `tccutil` or `open`: the runner is a fake, or the script runs with two stand-ins.
@MainActor
@Suite(.serialized)
struct PermissionRelaunchTests {
    private struct Refused: Error {}

    @MainActor
    private final class Log {
        var steps: [String] = []
        var commands: [DetachedCommand] = []
        let folder = URL(filePath: "/tmp/relaunch-\(UUID().uuidString.prefix(8))")
        let name = "PermissionRelaunchTests-\(UUID().uuidString)"
        var lock: URL { folder.appending(path: "state/launch.lock") }
        var defaults: UserDefaults { UserDefaults(suiteName: name) ?? .standard }

        /// As a client of the app does: the same flags as `AppHost.acquireLock()`.
        var isLocked: Bool {
            let found = open(lock.path, O_RDWR | O_CREAT | O_NOFOLLOW | O_EXLOCK | O_NONBLOCK | O_CLOEXEC, 0o600)
            if found >= 0 { close(found) }
            return found < 0 && errno == EWOULDBLOCK
        }

        func note(_ step: String) {
            steps.append(step + (isLocked ? " locked" : "") + (PermissionReturn.isDue(in: defaults) ? " due" : ""))
        }

        func clean() {
            defaults.removePersistentDomain(forName: name)
            try? FileManager.default.removeItem(at: folder)
        }
    }

    private func relaunch(
        _ log: Log, identifier: String? = "dev.gesturehub.GestureHub",
        application: URL = URL(filePath: "/A pp/Gesture.app"), refuses: Bool = false
    ) -> PermissionRelaunch {
        PermissionRelaunch(identifier: identifier, application: application, process: 4242, lock: log.lock,
                           defaults: log.defaults, run: { command in
            if refuses { throw Refused() }
            log.note("run")
            log.commands.append(command)
        }, quit: { log.note("quit") })
    }

    @Test func theValuesAreArgumentsAndNeverPartOfTheScript() throws {
        let log = Log()
        defer { log.clean() }
        try relaunch(log).start(resetting: [.accessibility, .screenRecording, .automation])
        #expect(PermissionReturn.take(from: log.defaults))
        try relaunch(log).start(resetting: [])
        // The app writes the deadline after the helper has the lock, and before it quits.
        #expect(log.steps == ["run locked", "quit locked due", "run locked", "quit locked due"])
        #expect(!log.isLocked)
        #expect(log.commands.allSatisfy { $0.lock != nil })
        let command = try #require(log.commands.first)
        #expect(command.executable == "/bin/zsh")
        #expect(command.arguments == [
            "-f", "-c", PermissionRelaunch.script, "gesturehub-relaunch",
            "dev.gesturehub.GestureHub", "/A pp/Gesture.app", "4242", "Accessibility", "ScreenCapture", "AppleEvents"
        ])
        #expect(log.commands.last?.arguments.count == 7)
    }

    /// `tccutil reset <service>` with an empty bundle ID would take the permission from every app.
    @Test(arguments: [nil, "", " ", "GestureHub", "-x.y", "a.b; rm -rf ~", "a.b\n", "a.$(id)", "a..b", "All a.b"])
    func aWrongBundleIDRunsNothing(identifier: String?) {
        let log = Log()
        defer { log.clean() }
        #expect(throws: PermissionRelaunch.Failure.badIdentifier) {
            try relaunch(log, identifier: identifier).start(resetting: [.accessibility])
        }
        #expect(log.steps.isEmpty)
    }

    @Test func aProgramOutsideAnAppRunsNothing() {
        let log = Log()
        defer { log.clean() }
        #expect(throws: PermissionRelaunch.Failure.notAnApp) {
            try relaunch(log, application: URL(filePath: "/tmp/build/debug")).start(resetting: [])
        }
        #expect(log.steps.isEmpty)
    }

    /// Without the helper nobody would open the app again.
    @Test func theAppStaysWhenTheHelperDoesNotStart() {
        let log = Log()
        defer { log.clean() }
        #expect(throws: Refused.self) { try relaunch(log, refuses: true).start(resetting: [.accessibility]) }
        #expect(log.steps.isEmpty && !log.isLocked && !PermissionReturn.isDue(in: log.defaults))
        var system = FakeMac().system
        system.relaunch = { _ in throw Refused() }
        let model = PermissionsModel(system: system, application: URL(filePath: "/tmp/Test.app"))
        model.perform(.relaunch(resetting: [.accessibility]))
        #expect(model.problem == .notReset && !model.isRelaunching)
        model.perform(.relaunch(resetting: []))
        #expect(model.problem == .notRelaunched)
        #expect(PermissionsText.problem(.notRelaunched) != PermissionsText.problem(.notReset))
    }

    /// A client that starts or replaces the app holds the lock. Nothing is reset under it.
    @Test func aLockOfAClientStopsTheRelaunch() throws {
        let log = Log()
        defer { log.clean() }
        let client = try LaunchLock.acquire(log.lock)
        defer { close(client) }
        #expect(throws: LaunchLock.Busy.self) { try relaunch(log).start(resetting: [.accessibility]) }
        #expect(log.steps.isEmpty && !PermissionReturn.isDue(in: log.defaults))
    }

    @Test func theReturnCountsOnceAndNotForLong() {
        let log = Log(), now = Date()
        defer { log.clean() }
        #expect(!PermissionReturn.take(from: log.defaults, now: now))
        PermissionReturn.mark(in: log.defaults, now: now)
        #expect(PermissionReturn.isDue(in: log.defaults, now: now + 59))
        #expect(PermissionReturn.take(from: log.defaults, now: now + 59))
        #expect(!PermissionReturn.take(from: log.defaults, now: now + 59))
        PermissionReturn.mark(in: log.defaults, now: now)
        #expect(!PermissionReturn.take(from: log.defaults, now: now + 61))
        #expect(log.defaults.object(forKey: PermissionReturn.key) == nil)
        // The clock went back.
        PermissionReturn.mark(in: log.defaults, now: now)
        #expect(!PermissionReturn.isDue(in: log.defaults, now: now - 100))
    }

    // MARK: - The script itself

    /// A folder with stand-ins for `tccutil` and `open` that write down their arguments and whether the app still ran.
    private struct Stage {
        let folder: URL
        var log: URL { folder.appending(path: "log") }

        /// `delay`: how long each stand-in takes.
        init(delay: Double = 0) throws {
            folder = URL(filePath: "/tmp/relaunch-\(UUID().uuidString.prefix(8))")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for name in ["tccutil", "open"] {
                let tool = folder.appending(path: name)
                let text = """
                #!/bin/zsh -f
                /bin/sleep \(delay)
                kill -0 "$APP_PID" 2>/dev/null && state=running || state=ended
                print -rl -- "\(name) $state" "${(@)argv/#/  }" >> "\(log.path)"
                """
                try text.write(to: tool, atomically: true, encoding: .utf8)
                try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
            }
        }

        func script() throws -> String {
            var text = PermissionRelaunch.script
            for name in ["tccutil", "open"] {
                try #require(text.components(separatedBy: "/usr/bin/\(name) ").count == 2)
                text.replace("/usr/bin/\(name) ", with: "\"\(folder.path)/\(name)\" ")
            }
            try #require(!text.contains("/usr/bin/"))
            return text
        }

        func run(_ values: [String], app: Int32) async throws -> Int32 {
            let helper = Process()
            helper.executableURL = URL(filePath: "/bin/zsh")
            helper.arguments = try ["-f", "-c", script(), "gesturehub-relaunch"] + values
            helper.environment = ["APP_PID": String(app)]
            helper.standardError = FileHandle.nullDevice
            // `waitUntilExit` can miss the end on a thread that did not start the process.
            let (ends, end) = AsyncStream.makeStream(of: Int32.self)
            helper.terminationHandler = { end.yield($0.terminationStatus) }
            try helper.run()
            return await ends.first { _ in true } ?? -1
        }

        var lines: [String] {
            (try? String(contentsOf: log, encoding: .utf8))?.split(separator: "\n").map(String.init) ?? []
        }
    }

    @Test func theScriptWaitsThenResetsThenOpens() async throws {
        let stage = try Stage()
        defer { try? FileManager.default.removeItem(at: stage.folder) }
        // Every character that a shell could read as its own.
        let app = stage.folder.appending(path: #"A $(touch pwned) `id` "b" 'c'; & *.app"#)
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        let running = Process()
        running.executableURL = URL(filePath: "/bin/sleep")
        running.arguments = ["0.6"]
        try running.run()
        let pid = running.processIdentifier
        let status = try await stage.run(["a.b", app.path, String(pid), "Accessibility", "ScreenCapture"], app: pid)
        #expect(status == 0)
        #expect(stage.lines == [
            "tccutil ended", "  reset", "  Accessibility", "  a.b",
            "tccutil ended", "  reset", "  ScreenCapture", "  a.b",
            "open ended", "  \(app.path)", "  --args", "  --show-permissions"
        ])
        #expect(try FileManager.default.contentsOfDirectory(atPath: stage.folder.path).count == 4)
    }

    @Test func aRestartResetsNothing() async throws {
        let stage = try Stage()
        defer { try? FileManager.default.removeItem(at: stage.folder) }
        let app = stage.folder.appending(path: "Test.app")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        #expect(try await stage.run(["a.b", app.path, "999999"], app: 999_999) == 0)
        #expect(stage.lines == ["open ended", "  \(app.path)", "  --args", "  --show-permissions"])
    }

    /// The lock goes from the app to the helper and stays until the app is open again.
    @Test func clientsWaitUntilTheAppIsOpenAgain() async throws {
        let stage = try Stage(delay: 0.2), log = Log()
        defer {
            log.clean()
            try? FileManager.default.removeItem(at: stage.folder)
        }
        let app = stage.folder.appending(path: "Test.app")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        var arguments = try PermissionRelaunch(
            identifier: "a.b", application: app, process: 999_999, lock: log.lock, defaults: log.defaults,
            run: { _ in }, quit: {}
        ).command(resetting: [.accessibility, .automation]).arguments
        arguments[2] = try stage.script()
        var helper: pid_t = 0
        try PermissionRelaunch(
            identifier: "a.b", application: app, process: 999_999, lock: log.lock, defaults: log.defaults,
            run: { helper = try DetachedCommand(executable: "/bin/zsh", arguments: arguments, lock: $0.lock).start() },
            quit: {}
        ).start(resetting: [.accessibility, .automation])
        #expect(log.isLocked && stage.lines.isEmpty)
        #expect(await eventually { !log.isLocked })
        #expect(stage.lines.count { $0.hasPrefix("tccutil") } == 2 && stage.lines.last == "  --show-permissions")
        let pid = helper
        #expect(await offMain { var status: Int32 = 1; return waitpid(pid, &status, 0) == pid && status == 0 })
    }

    @Test(arguments: [
        ["", "/tmp", "999999"], ["a.b", "/no/such.app", "999999"], ["a.b", "/tmp", "-1"], ["a.b", "/tmp"], []
    ])
    func theScriptRefusesMissingValues(values: [String]) async throws {
        let stage = try Stage()
        defer { try? FileManager.default.removeItem(at: stage.folder) }
        #expect(try await stage.run(values, app: 999_999) == 64)
        #expect(stage.lines.isEmpty)
    }

    // MARK: - The helper process

    /// It leads its own session, holds no file of the app and does not ignore signals as the app does.
    @Test func theHelperIsDetached() async throws {
        let stage = try Stage()
        defer { try? FileManager.default.removeItem(at: stage.folder) }
        // A high number: `ls` opens the low ones itself. Without FD_CLOEXEC a usual child would get it.
        let secret = fcntl(STDERR_FILENO, F_DUPFD, 200)
        #expect(secret >= 200)
        defer { close(secret) }
        let lock = try LaunchLock.acquire(stage.folder.appending(path: "launch.lock"))
        defer { close(lock) }
        let ready = stage.folder.appending(path: "ready")
        let text = "ls /dev/fd > \"$1.part\"; mv \"$1.part\" \"$1\"; exec /bin/sleep 20"
        let earlier = signal(SIGTERM, SIG_IGN)
        defer { signal(SIGTERM, earlier) }
        let pid = try DetachedCommand(executable: "/bin/zsh", arguments: ["-f", "-c", text, "x", ready.path],
                                      lock: lock).start()
        #expect(await eventually { FileManager.default.fileExists(atPath: ready.path) })
        #expect(getsid(pid) == pid && getpgid(pid) == pid && getsid(pid) != getsid(0))
        let open = try String(contentsOf: ready, encoding: .utf8).split(separator: "\n").compactMap { Int32($0) }
        #expect(open.contains(0) && open.contains(DetachedCommand.lockDescriptor) && !open.contains(secret), "\(open)")
        kill(pid, SIGTERM)
        let status = await offMain {
            var status: Int32 = 0
            return waitpid(pid, &status, 0) == pid ? status & 0x7f : -1
        }
        #expect(status == SIGTERM)
    }

    @Test func aMissingProgramIsAnError() {
        let command = DetachedCommand(executable: "/no/such", arguments: [])
        #expect(throws: DetachedCommand.Failure.self) { try command.start() }
    }
}
