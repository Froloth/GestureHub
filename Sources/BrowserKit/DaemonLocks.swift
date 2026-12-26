import Darwin
import Foundation

/// Acquire both homes before publishing a PID. The open files, not their paths, identify a home.
public final class DaemonLocks: Sendable {
    private let held: [Int32]

    public init(home: BrowserHome, defaultHome: BrowserHome? = nil, waitingUpTo seconds: Double = 0) throws {
        var devices = [ino_t: dev_t]()
        var held: [Int32] = []
        do {
            for location in [home, defaultHome].compactMap({ $0 }) {
                try FileManager.default.createDirectory(at: location.folder, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
                let path = location.daemonLock.path
                let fd = open(path, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)
                guard fd >= 0 else { throw BrowserError(.refused, "Cannot open \(path).") }
                var info = stat()
                guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid() else {
                    close(fd)
                    throw BrowserError(.refused, "Invalid daemon lock at \(path).")
                }
                if devices[info.st_ino] == info.st_dev {
                    close(fd)
                    continue
                }
                devices[info.st_ino] = info.st_dev
                guard lockDaemon(fd, waitingUpTo: seconds) else {
                    let pid = Self.owner(fd)
                    close(fd)
                    let program = pid.flatMap { executablePath(of: $0) }
                    let owner = pid.map { " (PID \($0), \(program ?? "unknown executable"))" } ?? ""
                    let advice = program?.contains("BrowserHub.app/Contents/") == true ? " Quit BrowserHub and retry." : ""
                    throw BrowserError(.busy, "Another daemon\(owner) owns \(path).\(advice)")
                }
                held.append(fd)
            }
            for fd in held {
                let bytes = Array("\(getpid())\n".utf8)
                guard ftruncate(fd, 0) == 0,
                      bytes.withUnsafeBytes({ pwrite(fd, $0.baseAddress, $0.count, 0) }) == bytes.count else {
                    throw BrowserError(.refused, "Cannot record the daemon owner.")
                }
            }
        } catch {
            Self.unlock(held)
            throw error
        }
        self.held = held
    }

    private static func owner(_ fd: Int32) -> Int32? {
        var bytes = [UInt8](repeating: 0, count: 32)
        let count = pread(fd, &bytes, 32, 0)
        guard count > 0, let pid = Int32(String(decoding: bytes.prefix(count), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)), isProcessAlive(pid, start: nil) else { return nil }
        return pid
    }

    // A concurrent fork can keep a close-on-exec descriptor alive until exec.
    private static func unlock(_ descriptors: [Int32]) {
        for fd in descriptors {
            flock(fd, LOCK_UN)
            close(fd)
        }
    }

    deinit { Self.unlock(held) }
}
