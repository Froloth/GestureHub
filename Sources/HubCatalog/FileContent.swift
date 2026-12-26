import Foundation

/// One read of a file or a pipe, with a limit for its size and, for a pipe, for its time.
enum FileContent {
    struct Problem: Error { let text: String }

    /// Longest time that a pipe may send nothing.
    private static let silence = Duration.seconds(30)
    private static let step = 1 << 16

    /// `check` throws when nobody wants the content any more.
    static func read(_ path: String, limit: Int, check: () throws -> Void) throws -> Data {
        try check()
        // Without a writer a blocking open of a pipe never returns.
        let file = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard file >= 0 else {
            throw Problem(text: errno == ENOENT ? "there is no file \(path)" : "cannot read \(path): \(reason)")
        }
        defer { close(file) }
        var status = stat()
        guard fstat(file, &status) == 0 else { throw Problem(text: "cannot read \(path): \(reason)") }
        let kind = status.st_mode & S_IFMT
        guard kind != S_IFDIR else { throw Problem(text: "\(path) is a folder") }
        // The size is known before the first byte.
        guard kind != S_IFREG || status.st_size <= Int64(limit) else { throw tooLarge(path, limit) }
        return try content(of: file, path, limit, kind, check: check)
    }

    /// It reads only what is there. `/dev/fd/3` is a copy of the descriptor of the caller, so a read may block in spite
    /// of the flag of `open`, and setting the flag on the copy would change the pipe of the caller too.
    static func content(of file: Int32, _ path: String, _ limit: Int, _ kind: mode_t,
                        check: () throws -> Void) throws -> Data {
        var data = Data(), buffer = [UInt8](repeating: 0, count: step)
        var deadline = ContinuousClock.now + silence
        while true {
            try check()
            guard ContinuousClock.now < deadline else {
                throw Problem(text: "\(path) sent nothing for \(silence.components.seconds) seconds")
            }
            let found = kind == S_IFREG ? 1 : wait(for: file)
            guard found > 0 else {
                guard found == 0 || errno == EINTR else { throw Problem(text: "cannot read \(path): \(reason)") }
                continue
            }
            let count = Foundation.read(file, &buffer, step)
            if count > 0 {
                data.append(contentsOf: buffer[..<count])
                guard data.count <= limit else { throw tooLarge(path, limit) }
                deadline = .now + silence
                continue
            }
            // A pipe that nobody has opened for writing yet looks like one at its end.
            let isWaiting = count == 0 ? kind == S_IFIFO && data.isEmpty : errno == EAGAIN || errno == EINTR
            guard isWaiting else {
                guard count == 0 else { throw Problem(text: "cannot read \(path): \(reason)") }
                return data
            }
            usleep(20_000)
        }
    }

    /// 1 when a read does not block: something is there, or the end. 0 after a moment without either. `poll` and
    /// `kqueue` do not tell the end of a named pipe on Darwin.
    private static func wait(for file: Int32) -> Int32 {
        guard let select else {
            errno = ENOSYS
            return -1
        }
        var files = [UInt32](repeating: 0, count: Int(file) / 32 + 1)
        var moment = timeval(tv_sec: 0, tv_usec: 50_000)
        files[Int(file) / 32] = 1 << UInt32(file % 32)
        return select(file + 1, &files, nil, nil, &moment)
    }

    private typealias Select = @convention(c) @Sendable (
        Int32, UnsafeMutablePointer<UInt32>?, UnsafeMutablePointer<UInt32>?, UnsafeMutablePointer<UInt32>?,
        UnsafeMutablePointer<timeval>?
    ) -> Int32

    /// The `select` that Swift imports refuses a descriptor of 1024 or more, which a process with many open files gets.
    /// This is the one that C has with `_DARWIN_UNLIMITED_SELECT`.
    private static let select = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "select$DARWIN_EXTSN")
        .map { unsafeBitCast($0, to: Select.self) }

    private static func tooLarge(_ path: String, _ limit: Int) -> Problem {
        Problem(text: "\(path) is larger than \(limit) bytes")
    }

    private static var reason: String { String(cString: strerror(errno)) }
}
