import Darwin
public import Foundation
import Synchronization

public enum ChannelError: Error, CustomStringConvertible {
    case system(Int32)
    case refused
    case invalidFrame
    case ended
    case timeout

    public var description: String {
        switch self {
        case .system(let code): "\(String(cString: strerror(code))) (errno \(code))"
        case .refused: "The connection was refused."
        case .invalidFrame: "The frame is invalid or too large."
        case .ended: "The connection has closed."
        case .timeout: "The operation timed out."
        }
    }
}

public struct Framing: Sendable, Equatable {
    public let delimiter: UInt8
    public let maxFrameLength: Int

    public init(delimiter: UInt8 = 10, maxFrameLength: Int = 256 * 1024 * 1024) {
        self.delimiter = delimiter
        self.maxFrameLength = maxFrameLength
    }

    public static func ndjson(maxFrameLength: Int) -> Self { Self(maxFrameLength: maxFrameLength) }
    public static let cdpPipe = Self(delimiter: 0)
}

/// Owns the descriptors until the last reader/writer returns. shutdown interrupts a socket
/// without racing fd reuse. A separate descriptor interrupts pipe waits. Use on dedicated I/O threads.
public final class FrameChannel: Sendable {
    let input: Int32
    private let output: Int32
    private let framing: Framing
    private let pending = Mutex(Data())
    private let interrupt: [Int32]
    private let peerGone: Bool
    let setupError: Int32?
    private let writer = NSLock()
    private let stopped = Mutex(false)
    #if DEBUG
    package let firstRead = DispatchSemaphore(value: 0)
    private let polls = Mutex(0)
    package var readPollCount: Int { polls.withLock { $0 } }
    #endif

    init(input: Int32, output: Int32, framing: Framing) {
        self.input = input
        self.output = output
        self.framing = framing
        var wake = [Int32](repeating: -1, count: 2)
        var failure: Int32?
        var disconnectedAtSetup = false
        if input != output, pipe(&wake) != 0 { failure = errno }
        interrupt = wake.filter { $0 >= 0 }
        for descriptor in Set([input, output] + interrupt) {
            let flags = fcntl(descriptor, F_GETFL)
            guard flags >= 0, fcntl(descriptor, F_SETFD, FD_CLOEXEC) == 0,
                fcntl(descriptor, F_SETFL, flags | O_NONBLOCK) == 0 else {
                failure = errno
                continue
            }
            if input == output {
                var enabled: Int32 = 1
                let size = socklen_t(MemoryLayout<Int32>.size)
                if setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &enabled, size) != 0 {
                    // Darwin may reject this option after a full peer close. Buffered bytes
                    // are still readable, but never attempt an unprotected write.
                    if errno == EINVAL {
                        disconnectedAtSetup = true
                    } else {
                        failure = errno
                    }
                }
            } else {
                _ = fcntl(descriptor, F_SETNOSIGPIPE, 1)
            }
        }
        peerGone = disconnectedAtSetup
        setupError = failure
    }

    deinit {
        for descriptor in interrupt { Darwin.close(descriptor) }
        Darwin.close(input)
        if output != input { Darwin.close(output) }
    }

    public var disconnected: Bool {
        var item = pollfd(fd: input, events: Int16(POLLIN), revents: 0)
        guard poll(&item, 1, 0) > 0 else { return false }
        var byte: UInt8 = 0
        return recv(input, &byte, 1, MSG_PEEK) == 0 || item.revents & Int16(POLLHUP | POLLERR) != 0
    }

    /// gesturectl passes this one copy through exec as --resume-fd. The original stays close-on-exec.
    package func duplicateSocket() throws -> Int32 {
        let descriptor = dup(input)
        guard descriptor >= 0 else { throw ChannelError.system(errno) }
        return descriptor
    }

    public func close() {
        let alreadyClosed = stopped.withLock { value in
            defer { value = true }
            return value
        }
        guard !alreadyClosed else { return }
        if let descriptor = interrupt.last {
            var byte: UInt8 = 1
            while Darwin.write(descriptor, &byte, 1) < 0 && errno == EINTR {}
        } else {
            shutdown(input, SHUT_RDWR)
        }
    }

    package func finishWriting() throws {
        guard input == output, shutdown(output, SHUT_WR) == 0 else { throw ChannelError.system(errno) }
    }

    func wait(_ descriptor: Int32, events: Int32, deadline: DispatchTime?) throws {
        if let setupError { throw ChannelError.system(setupError) }
        var items = [pollfd(fd: descriptor, events: Int16(events), revents: 0)]
        if let wake = interrupt.first { items.append(pollfd(fd: wake, events: Int16(POLLIN), revents: 0)) }
        let size = nfds_t(items.count)
        while !stopped.withLock({ $0 }) {
            var timeout: Int32 = -1
            if let deadline {
                let now = DispatchTime.now()
                guard now < deadline else { throw ChannelError.timeout }
                let remaining = (deadline.uptimeNanoseconds - now.uptimeNanoseconds) / 1_000_000
                timeout = max(1, Int32(clamping: remaining))
            }
            #if DEBUG
            if events == POLLIN {
                polls.withLock { count in
                    if count == 0 { firstRead.signal() }
                    count += 1
                }
            }
            #endif
            let count = poll(&items, size, timeout)
            if count > 0 {
                if stopped.withLock({ $0 }) { throw ChannelError.ended }
                return
            }
            if count < 0 && errno != EINTR { throw ChannelError.system(errno) }
        }
        throw ChannelError.ended
    }

    public func read(deadline: DispatchTime? = nil) throws -> Data? {
        try read(deadline: deadline, limit: framing.maxFrameLength)
    }

    /// A negotiated subprotocol may lower the limit. Keep bytes read ahead on the same channel.
    package func read(deadline: DispatchTime? = nil, limit: Int) throws -> Data? {
        let maximum = min(limit, framing.maxFrameLength)
        return try pending.withLock { buffer in
            var offset = buffer.startIndex
            var chunk = [UInt8](repeating: 0, count: 16384)
            while true {
                if let index = buffer.range(of: Data([framing.delimiter]), in: offset..<buffer.endIndex)?.lowerBound {
                    guard index - buffer.startIndex <= maximum else { throw ChannelError.invalidFrame }
                    defer {
                        if index == buffer.index(before: buffer.endIndex) {
                            buffer = Data()
                        } else {
                            buffer.removeSubrange(...index)
                        }
                    }
                    return Data(buffer[..<index])
                }
                guard buffer.count <= maximum else { throw ChannelError.invalidFrame }
                try wait(input, events: POLLIN, deadline: deadline)
                let count = chunk.withUnsafeMutableBytes { Darwin.read(input, $0.baseAddress, $0.count) }
                if count < 0 && (errno == EINTR || errno == EAGAIN) { continue }
                guard count >= 0 else { throw ChannelError.system(errno) }
                guard count > 0 else {
                    if buffer.isEmpty { return nil }
                    throw ChannelError.invalidFrame
                }
                offset = buffer.endIndex
                buffer.append(contentsOf: chunk.prefix(count))
            }
        }
    }

    public func write(_ data: Data, deadline: DispatchTime? = nil) throws {
        guard data.count <= framing.maxFrameLength, !data.contains(framing.delimiter) else {
            throw ChannelError.invalidFrame
        }
        try writeBytes(data, delimiter: framing.delimiter, deadline: deadline)
    }

    package func readBytes(deadline: DispatchTime? = nil) throws -> [UInt8]? {
        var chunk = [UInt8](repeating: 0, count: 16384)
        while true {
            try wait(input, events: POLLIN, deadline: deadline)
            let count = chunk.withUnsafeMutableBytes { Darwin.read(input, $0.baseAddress, $0.count) }
            if count < 0 && (errno == EINTR || errno == EAGAIN) { continue }
            guard count >= 0 else { throw ChannelError.system(errno) }
            return count == 0 ? nil : Array(chunk.prefix(count))
        }
    }

    package func writeBytes(_ data: Data, delimiter: UInt8? = nil, deadline: DispatchTime? = nil) throws {
        try writer.withLock {
            try send(data, deadline: deadline)
            if let delimiter { try send(Data([delimiter]), deadline: deadline) }
        }
    }

    private func send(_ data: Data, deadline: DispatchTime?) throws {
        if peerGone { throw ChannelError.system(EPIPE) }
        try data.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            var offset = 0
            while offset < bytes.count {
                try wait(output, events: POLLOUT, deadline: deadline)
                let count = Darwin.write(output, base + offset, min(65536, bytes.count - offset))
                if count < 0 && (errno == EINTR || errno == EAGAIN) { continue }
                guard count > 0 else { throw ChannelError.system(errno) }
                offset += count
            }
        }
    }
}
