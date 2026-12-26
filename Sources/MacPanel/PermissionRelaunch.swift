import Darwin
package import Foundation

/// 이 프로세스보다 오래 사는 명령.
package struct DetachedCommand: Equatable, Sendable {
    package struct Failure: Error, Equatable { package let code: Int32 }

    /// 명령이 잠금 파일을 받는 번호.
    package static let lockDescriptor: Int32 = 9

    package let executable: String
    package let arguments: [String]
    /// 명령이 끝날 때까지 쥐고 있을 잠금 파일. 물려주는 파일은 이것뿐이다.
    package var lock: Int32?

    package init(executable: String, arguments: [String], lock: Int32? = nil) {
        self.executable = executable
        self.arguments = arguments
        self.lock = lock
    }

    /// 새 세션에서 시작하고, 이 프로세스의 파일과 신호 설정을 물려주지 않는다. 앱이 끝나거나 죽어도 계속 돈다.
    @discardableResult
    package func start() throws -> pid_t {
        var attributes: posix_spawnattr_t?
        var files: posix_spawn_file_actions_t?
        try check(posix_spawnattr_init(&attributes))
        defer { posix_spawnattr_destroy(&attributes) }
        try check(posix_spawn_file_actions_init(&files))
        defer { posix_spawn_file_actions_destroy(&files) }
        let flags = POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK
        try check(posix_spawnattr_setflags(&attributes, Int16(flags)))
        var signals = sigset_t()
        sigemptyset(&signals)
        try check(posix_spawnattr_setsigmask(&attributes, &signals))
        // 앱은 이 신호들을 무시한다.
        for number in [SIGTERM, SIGINT, SIGHUP, SIGPIPE] { sigaddset(&signals, number) }
        try check(posix_spawnattr_setsigdefault(&attributes, &signals))
        for descriptor in 0...2 as ClosedRange<Int32> {
            try check(posix_spawn_file_actions_addopen(&files, descriptor, "/dev/null", O_RDWR, 0))
        }
        // 같은 번호로 옮기는 dup2는 아무 일도 하지 않으므로, 다른 번호의 사본에서 옮긴다.
        let copy = lock.map { fcntl($0, F_DUPFD_CLOEXEC, Self.lockDescriptor + 1) }
        defer { copy.map { _ = close($0) } }
        if let copy {
            guard copy >= 0 else { throw Failure(code: errno) }
            try check(posix_spawn_file_actions_adddup2(&files, copy, Self.lockDescriptor))
        }
        var words = ([executable] + arguments).map { strdup($0) } + [nil]
        defer { words.forEach { free($0) } }
        var process: pid_t = 0
        try check(posix_spawn(&process, executable, &files, &attributes, &words, environ))
        return process
    }

    private func check(_ code: Int32) throws {
        guard code == 0 else { throw Failure(code: code) }
    }
}

/// `gesturectl`의 `AppHost.acquireLock()`과 같은 잠금. 쥔 동안 다른 클라이언트는 앱을 띄우지 않고 기다린다.
enum LaunchLock {
    struct Busy: Error {}

    /// 클라이언트는 앱이 답하는지 보는 잠깐만 쥐므로 1초까지 다시 해 본다.
    static func acquire(_ file: URL, tries: Int = 20) throws -> Int32 {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let flags = O_RDWR | O_CREAT | O_NOFOLLOW | O_EXLOCK | O_NONBLOCK | O_CLOEXEC
        for attempt in 1...tries {
            let descriptor = open(file.path, flags, 0o600)
            if descriptor >= 0 { return descriptor }
            guard errno == EWOULDBLOCK else { throw DetachedCommand.Failure(code: errno) }
            if attempt < tries { usleep(50_000) }
        }
        throw Busy()
    }
}

/// 다시 뜬 앱이 권한 탭을 열 기한. `open`은 이미 도는 앱에 인수를 주지 않으므로 인수만으로는 모자란다.
package enum PermissionReturn {
    package static let key = "showPermissionsUntil"
    static let seconds = 60.0

    static func mark(in defaults: UserDefaults, now: Date = Date()) {
        defaults.set(now.timeIntervalSince1970 + seconds, forKey: key)
        // 곧 끝나는 이 프로세스가 아니라 다음 프로세스가 읽는다.
        CFPreferencesAppSynchronize(kCFPreferencesCurrentApplication)
    }

    package static func isDue(in defaults: UserDefaults, now: Date = Date()) -> Bool {
        let left = defaults.double(forKey: key) - now.timeIntervalSince1970
        return left > 0 && left <= seconds
    }

    /// 한 번만 쓴다. 지난 기한도 지운다.
    package static func take(from defaults: UserDefaults, now: Date = Date()) -> Bool {
        defer { defaults.removeObject(forKey: key) }
        return isDue(in: defaults, now: now)
    }
}

/// 권한을 초기화하고 앱을 다시 연다. `tccd`가 권한을 잃은 프로세스를 죽일 수 있으므로 앱이 끝난 다음 다른 프로세스가 한다.
package struct PermissionRelaunch {
    package enum Failure: Error, Equatable { case notAnApp, badIdentifier }

    /// `$1` 번들 ID, `$2` 앱, `$3` 이 프로세스, 그 뒤는 `tccutil`의 권한 이름. 값은 모두 인수로만 온다.
    /// 앱이 30초 안에 끝나지 않으면 아무것도 초기화하지 않는다. 앱이 막 끝난 때에는 `open`이 실패할 수 있어 다시 연다.
    /// 9번 파일은 `launch.lock`이다. 이 셸이 끝나야 풀리므로, 초기화하는 동안 다른 클라이언트가 앱을 띄우지 못한다.
    package static let script = #"""
    [[ -n "$1" && -d "$2" && "$3" == <2-> ]] || exit 64
    integer waited=0
    while kill -0 "$3" 2>/dev/null; do
        (( waited++ < 300 )) || exit 75
        /bin/sleep 0.1
    done
    for service in "${(@)argv[4,-1]}"; do
        /usr/bin/tccutil reset "$service" "$1"
    done
    repeat 10; do
        /usr/bin/open "$2" --args --show-permissions && exit 0
        /bin/sleep 0.5
    done
    exit 1
    """#

    package let identifier: String?
    package let application: URL
    package let process: Int32
    package let lock: URL
    package let defaults: UserDefaults
    package let run: @MainActor (DetachedCommand) throws -> Void
    package let quit: @MainActor () -> Void

    package init(
        identifier: String?, application: URL, process: Int32, lock: URL, defaults: UserDefaults,
        run: @escaping @MainActor (DetachedCommand) throws -> Void, quit: @escaping @MainActor () -> Void
    ) {
        self.identifier = identifier
        self.application = application
        self.process = process
        self.lock = lock
        self.defaults = defaults
        self.run = run
        self.quit = quit
    }

    /// 번들 ID가 비면 `tccutil`은 모든 앱의 권한을 지운다. 그래서 틀린 번들 ID로는 명령을 만들지 않는다.
    package func command(resetting services: [PermissionService]) throws -> DetachedCommand {
        guard application.isFileURL, application.pathExtension == "app", application.path.hasPrefix("/") else {
            throw Failure.notAnApp
        }
        guard let identifier, identifier.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9\-]*(\.[A-Za-z0-9\-]+)+/) != nil else {
            throw Failure.badIdentifier
        }
        let values = [identifier, application.path, String(process)] + services.map(\.rawValue)
        // -f는 사람의 셸 설정을 읽지 않는다. 스크립트 다음의 값은 $0이다.
        let shell = ["-f", "-c", Self.script, "gesturehub-relaunch"]
        return DetachedCommand(executable: "/bin/zsh", arguments: shell + values)
    }

    /// 도우미가 잠금을 받아 뜬 다음에만 기한을 적고 앱을 끝낸다.
    @MainActor
    package func start(resetting services: [PermissionService]) throws {
        var command = try command(resetting: services)
        let held = try LaunchLock.acquire(lock)
        // 닫기만 한다. LOCK_UN은 도우미가 함께 쥔 잠금까지 푼다.
        defer { close(held) }
        command.lock = held
        try run(command)
        PermissionReturn.mark(in: defaults)
        quit()
    }
}
