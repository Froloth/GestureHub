import Darwin
package import Dispatch
import Foundation

/// Blocking work has its own thread, including when all cooperative or GCD workers are busy.
/// Callers await each operation before submitting another in that direction.
package func onIOThread<Value: Sendable>(_ operation: @escaping @Sendable () throws -> Value) async throws -> Value {
    try Task.checkCancellation()
    let value = try await withCheckedThrowingContinuation { continuation in
        Thread.detachNewThread {
            continuation.resume(with: Result(catching: operation))
        }
    }
    try Task.checkCancellation()
    return value
}

extension FrameChannel {
    func perform<Value: Sendable>(_ operation: @escaping @Sendable () throws -> Value) async throws -> Value {
        try await withTaskCancellationHandler {
            do {
                return try await onIOThread(operation)
            } catch {
                try Task.checkCancellation()
                throw error
            }
        } onCancel: {
            self.close()
        }
    }

    package func nextFrame(deadline: DispatchTime? = nil, limit: Int = .max) async throws -> [UInt8]? {
        try await perform { try self.read(deadline: deadline, limit: limit).map(Array.init) }
    }

    package func sendFrame(_ bytes: [UInt8]) async throws {
        try await perform { try self.write(Data(bytes)) }
    }

    package func nextBytes() async throws -> [UInt8]? {
        try await perform { try self.readBytes() }
    }

    package func sendBytes(_ bytes: [UInt8]) async throws {
        try await perform { try self.writeBytes(Data(bytes)) }
    }
}

extension FramedChannels {
    package static func pipe(input: Int32, output: Int32, framing: Framing) throws -> FrameChannel {
        let channel = adopt(input: input, output: output, framing: framing)
        if let code = channel.setupError { throw ChannelError.system(code) }
        return channel
    }

    package static func dial(unixDomainSocketPath path: String, framing: Framing) async throws -> FrameChannel {
        try await onIOThread { try connect(unixDomainSocketPath: path, framing: framing) }
    }

    /// DevTools only allows loopback literals and localhost. Avoid DNS and try both loopback families.
    package static func loopback(host: String, port: Int) async throws -> FrameChannel {
        guard ["127.0.0.1", "::1", "localhost"].contains(host), (1...65535).contains(port) else {
            throw ChannelError.refused
        }
        let deadline = DispatchTime.now() + 10
        if host == "localhost" {
            do {
                return try await dial(address: "127.0.0.1", port: port, deadline: deadline)
            } catch {
                try Task.checkCancellation()
            }
        }
        return try await dial(address: host == "localhost" ? "::1" : host, port: port, deadline: deadline)
    }

    private static func dial(address: String, port: Int, deadline: DispatchTime) async throws -> FrameChannel {
        let descriptor = socket(address == "::1" ? AF_INET6 : AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw ChannelError.system(errno) }
        let channel = adopt(input: descriptor, output: descriptor)
        if let code = channel.setupError { throw ChannelError.system(code) }
        try await channel.perform {
            var enabled: Int32 = 1
            let length = socklen_t(MemoryLayout<Int32>.size)
            guard setsockopt(descriptor, IPPROTO_TCP, TCP_NODELAY, &enabled, length) == 0 else {
                throw ChannelError.system(errno)
            }
            var hints = addrinfo()
            hints.ai_flags = AI_NUMERICHOST | AI_NUMERICSERV
            hints.ai_socktype = SOCK_STREAM
            var result: UnsafeMutablePointer<addrinfo>?
            guard getaddrinfo(address, String(port), &hints, &result) == 0, let result else {
                throw ChannelError.refused
            }
            defer { freeaddrinfo(result) }
            if Darwin.connect(descriptor, result.pointee.ai_addr, result.pointee.ai_addrlen) == 0 { return }
            guard errno == EINPROGRESS else { throw ChannelError.system(errno) }
            try channel.wait(descriptor, events: POLLOUT, deadline: deadline)
            var code: Int32 = 0
            var size = socklen_t(MemoryLayout<Int32>.size)
            guard getsockopt(descriptor, SOL_SOCKET, SO_ERROR, &code, &size) == 0 else {
                throw ChannelError.system(errno)
            }
            if code != 0 { throw ChannelError.system(code) }
        }
        return channel
    }
}
