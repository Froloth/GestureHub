import Darwin
import Foundation
import HubIPC
import Synchronization

/// Only tests bind TCP. The accept queue never waits on a client.
final class FixtureTCP: Sendable {
    typealias Handler = @Sendable (FrameChannel, Int) throws -> Void
    let port: Int
    private let source: Mutex<any DispatchSourceRead>
    private let stopped: AsyncStream<Void>
    private let clients = Mutex<[Int32: FrameChannel]>([:])

    private init(descriptor: Int32, port: Int, handler: @escaping Handler) {
        self.port = port
        let (stream, finished) = AsyncStream<Void>.makeStream()
        stopped = stream
        let queue = DispatchQueue(label: "fixture.accept")
        let reader = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
        source = Mutex(reader)
        reader.setEventHandler { [weak self] in
            guard let self else { return }
            let child = Darwin.accept(descriptor, nil, nil)
            guard child >= 0 else { return }
            let channel = FramedChannels.adopt(input: child, output: child)
            self.clients.withLock { $0[child] = channel }
            Thread.detachNewThread {
                defer {
                    channel.close()
                    self.clients.withLock { $0[child] = nil }
                }
                try? handler(channel, port)
            }
        }
        reader.setCancelHandler {
            Darwin.close(descriptor)
            finished.finish()
        }
        reader.resume()
    }

    static func start(_ handler: @escaping Handler) async throws -> FixtureTCP {
        try await withCheckedThrowingContinuation { continuation in
            Thread.detachNewThread {
                continuation.resume(with: Result { try bind(handler) })
            }
        }
    }

    private static func bind(_ handler: @escaping Handler) throws -> FixtureTCP {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw FixtureServerError.noPort }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = UInt32(INADDR_LOOPBACK).bigEndian
        var size = socklen_t(address.sin_len)
        let bound = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { generic in
                Darwin.bind(descriptor, generic, size) == 0 && getsockname(descriptor, generic, &size) == 0
            }
        }
        guard bound, fcntl(descriptor, F_SETFD, FD_CLOEXEC) == 0,
            fcntl(descriptor, F_SETFL, O_NONBLOCK) == 0, listen(descriptor, 128) == 0 else {
            Darwin.close(descriptor)
            throw FixtureServerError.noPort
        }
        return FixtureTCP(descriptor: descriptor, port: Int(address.sin_port.bigEndian), handler: handler)
    }

    var openConnections: Int { clients.withLock { $0.count } }

    func dropConnections() {
        for client in clients.withLock({ Array($0.values) }) { client.close() }
    }

    func stop() async {
        source.withLock { $0.cancel() }
        for await _ in stopped {}
        dropConnections()
    }

    deinit { source.withLock { $0.cancel() } }
}
