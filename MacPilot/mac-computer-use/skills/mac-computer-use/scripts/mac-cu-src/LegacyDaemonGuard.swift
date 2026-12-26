import Foundation

/// Held by the host from before MacArea.start until stop completes. Start on a dedicated worker.
public final class LegacyDaemonGuard {
    public enum Failure: LocalizedError, Equatable {
        case running(Int32, program: String? = nil)
        case unsafePath
        case replaced

        public var reason: String {
            switch self {
            case .running(let pid, _): "The old mac-cu daemon (PID \(pid)) is running"
            case .unsafePath: "Cannot reserve the mac-cu daemon socket safely"
            case .replaced: "Another process replaced the mac-cu daemon socket during startup"
            }
        }

        public var cure: String {
            switch self {
            case .running(_, let program?): "Quit it with `\(Self.word(program)) --quit-daemon`, then try again."
            case .running: "Quit it with `mac-cu --quit-daemon` of the old program, then try again."
            case .unsafePath: "Check ownership and permissions of the socket folder, then try again."
            case .replaced: "Check which process owns the socket, then try again."
            }
        }

        public var errorDescription: String? { reason + ". " + cure }

        /// A path as one word of a shell.
        private static func word(_ path: String) -> String {
            let plain = path.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_./".contains($0)) }
            return plain ? path : "'" + path.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
        }
    }

    private struct Node: Equatable {
        let device: dev_t
        let inode: ino_t

        init?(_ path: String) {
            var info = stat()
            guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFSOCK, info.st_uid == geteuid() else { return nil }
            device = info.st_dev
            inode = info.st_ino
        }
    }

    private let url: URL
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "mac-cu.legacy")
    private var listener: DispatchSourceRead?
    private var bound: Node?

    public init(configuration: MacConfiguration) { url = configuration.socket }

    public func start() throws {
        try start {
            _ = DispatchSemaphore(value: 0).wait(timeout: .now() + 1)
        }
    }

    func start(retry: () throws -> Void = { _ = DispatchSemaphore(value: 0).wait(timeout: .now() + .milliseconds(100)) },
               beforeBind: () throws -> Void = {}, settle: () throws -> Void) throws {
        try lock.withLock {
            guard listener == nil, url.path.utf8.count < MemoryLayout.size(ofValue: sockaddr_un().sun_path) else {
                throw Failure.unsafePath
            }
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try checkExisting(retry: retry)
            try beforeBind()
            let fd = socket(AF_UNIX, SOCK_STREAM, 0)
            guard fd >= 0 else { throw Failure.unsafePath }
            guard fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else { close(fd); throw Failure.unsafePath }
            guard withAddress(url, { bind(fd, $0, $1) }) == 0 else {
                let occupied = errno == EADDRINUSE
                close(fd)
                if occupied { try checkExisting(retry: retry, removeStale: false) }
                throw Failure.unsafePath
            }
            guard let node = Node(url.path) else { close(fd); throw Failure.unsafePath }
            bound = node
            let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
            source.setCancelHandler { close(fd) }
            source.setEventHandler {
                let client = accept(fd, nil, nil)
                if client >= 0 { DispatchQueue.global().async { Self.refuse(client) } }
            }
            listener = source
            source.resume()
            do {
                guard chmod(url.path, 0o600) == 0, listen(fd, 16) == 0 else { throw Failure.unsafePath }
                try settle()
                guard Node(url.path) == node else { throw Failure.replaced }
            } catch {
                removeListener()
                throw error
            }
        }
    }

    private func checkExisting(retry: () throws -> Void, removeStale: Bool = true) throws {
        let previous = Node(url.path)
        // An older daemon may have bound the socket without reaching listen yet.
        for attempt in 0...2 {
            if attempt > 0 { try retry() }
            let failure = try probe()
            if failure == ENOENT { return }
            guard failure == ECONNREFUSED else { throw Failure.unsafePath }
        }
        guard removeStale, let previous, Node(url.path) == previous, unlink(url.path) == 0 else {
            throw Failure.unsafePath
        }
    }

    private func probe() throws -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw Failure.unsafePath }
        defer { close(fd) }
        guard Self.configure(fd) else { throw Failure.unsafePath }
        if withAddress(url, { connect(fd, $0, $1) }) == 0 {
            let pid = peerProcess(of: fd)
            // The old daemon can be blocked in a dialog. Even a silent listener is unsafe to replace.
            _ = writeLine(fd, ["mac-cu": "status"])
            _ = Self.line(fd)
            throw Failure.running(pid, program: executablePath(of: pid))
        }
        return errno
    }

    private static func configure(_ fd: Int32) -> Bool {
        var on: Int32 = 1
        var timeout = timeval(tv_sec: 3, tv_usec: 0)
        let size = socklen_t(MemoryLayout<timeval>.size)
        return fcntl(fd, F_SETFL, 0) == 0 &&
            setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size)) == 0 &&
            setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, size) == 0 &&
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, size) == 0
    }

    private static func line(_ fd: Int32) -> Data? {
        var data = Data()
        var bytes = [UInt8](repeating: 0, count: 4096)
        let deadline = DispatchTime.now() + 3
        while data.count < 65536 && DispatchTime.now() < deadline {
            let count = read(fd, &bytes, bytes.count)
            guard count > 0 else { return nil }
            data.append(contentsOf: bytes.prefix(count))
            if let end = data.firstIndex(of: 10) { return data.prefix(upTo: end) }
        }
        return nil
    }

    private static func refuse(_ fd: Int32) {
        defer { close(fd) }
        guard configure(fd), let data = line(fd) else { return }
        let command = parseJSONDict(data)?.str("mac-cu") ?? "hello"
        _ = writeLine(fd, ["mac-cu": command, "error": "GestureHub owns Mac control. Use the GestureHub mac-cu connection."])
    }

    private func removeListener() {
        listener?.cancel()
        listener = nil
        if let bound, Node(url.path) == bound { unlink(url.path) }
        bound = nil
    }

    public func stop() { lock.withLock { removeListener() } }
    deinit { stop() }
}
