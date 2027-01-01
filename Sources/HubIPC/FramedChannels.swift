import Darwin
import Foundation
import Synchronization

public final class FrameListener: Sendable {
    private let source: Mutex<any DispatchSourceRead>

    init(descriptor: Int32, lock: Int32, path: String, framing: Framing,
         accept: @escaping @Sendable (FrameChannel) -> Void) {
        let queue = DispatchQueue(label: "hub.accept", qos: .userInitiated)
        let reader = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
        reader.setEventHandler {
            let client = Darwin.accept(descriptor, nil, nil)
            guard client >= 0 else { return }
            let channel = FrameChannel(input: client, output: client, framing: framing)
            guard channel.setupError == nil else { return }
            Thread.detachNewThread { accept(channel) }
        }
        reader.setCancelHandler {
            Darwin.close(descriptor)
            unlink(path)
            flock(lock, LOCK_UN)
            Darwin.close(lock)
        }
        reader.resume()
        source = Mutex(reader)
    }

    public func close() { source.withLock { $0.cancel() } }
    deinit { source.withLock { $0.cancel() } }
}

public enum FramedChannels {
    public static func adopt(input: Int32, output: Int32, framing: Framing = Framing()) -> FrameChannel {
        FrameChannel(input: input, output: output, framing: framing)
    }

    public static func connect(unixDomainSocketPath path: String, framing: Framing = Framing()) throws -> FrameChannel {
        let descriptor = try openSocket(path, listener: false)
        return adopt(input: descriptor, output: descriptor, framing: framing)
    }

    /// `owned` runs when this process has the lock of the path and before anybody can connect.
    public static func listen(unixDomainSocketPath path: String, framing: Framing = Framing(), owned: () -> Void = {},
                              accept: @escaping @Sendable (FrameChannel) -> Void) throws -> FrameListener {
        let lock = open(path + ".lock", O_RDWR | O_CREAT | O_EXLOCK | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard lock >= 0 else { throw ChannelError.system(errno) }
        do {
            var info = stat()
            if lstat(path, &info) == 0 {
                guard info.st_uid == getuid(), info.st_mode & S_IFMT == S_IFSOCK else { throw ChannelError.refused }
                unlink(path)
            }
            owned()
            let descriptor = try openSocket(path, listener: true)
            return FrameListener(descriptor: descriptor, lock: lock, path: path, framing: framing, accept: accept)
        } catch {
            flock(lock, LOCK_UN)
            close(lock)
            throw error
        }
    }

    private static func openSocket(_ path: String, listener: Bool) throws -> Int32 {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path), !bytes.contains(0) else {
            throw ChannelError.system(ENAMETOOLONG)
        }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw ChannelError.system(errno) }
        _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC)
        let length = socklen_t(address.sun_len)
        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { generic in
                listener ? Darwin.bind(descriptor, generic, length) : Darwin.connect(descriptor, generic, length)
            }
        }
        guard result == 0, !listener || (chmod(path, 0o600) == 0 && Darwin.listen(descriptor, 128) == 0) else {
            let code = errno
            close(descriptor)
            throw ChannelError.system(code)
        }
        if listener { _ = fcntl(descriptor, F_SETFL, O_NONBLOCK) }
        return descriptor
    }
}
