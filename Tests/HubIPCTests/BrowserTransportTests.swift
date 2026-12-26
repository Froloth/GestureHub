import Darwin
import Foundation
import Testing

@testable import HubIPC

@Suite(.serialized)
struct BrowserTransportTests {
    private static let limit = 256 * 1024 * 1024

    private static func makePipe() throws -> FrameChannel {
        var pair = [Int32](repeating: -1, count: 2)
        try #require(pipe(&pair) == 0)
        return try FramedChannels.pipe(input: pair[0], output: pair[1], framing: .cdpPipe)
    }

    private static func receive(extra: Bool) throws -> Data? {
        let channel = try makePipe()
        defer { channel.close() }
        let deadline = DispatchTime.now() + 90
        let done = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            defer { done.signal() }
            let chunk = Data(repeating: 10, count: 1024 * 1024)
            do {
                for _ in 0..<256 { try channel.writeBytes(chunk, deadline: deadline) }
                try channel.writeBytes(Data(extra ? [10, 0] : [0]), deadline: deadline)
            } catch {
                channel.close()
            }
        }
        defer { #expect(done.wait(timeout: deadline) == .success) }
        return try channel.read(deadline: deadline)
    }

    @Test func fullCDPFrame() throws {
        let frame = try #require(try Self.receive(extra: false))
        #expect(frame.count == Self.limit)
        #expect(frame.first == 10)
        #expect(frame.last == 10)
    }

    @Test func oneByteOverLimit() throws {
        do {
            _ = try Self.receive(extra: true)
            Issue.record("accepted an oversized CDP frame")
        } catch ChannelError.invalidFrame {}
    }

    @Test func peerClosedBeforeAdoption() throws {
        var pair = [Int32](repeating: -1, count: 2)
        try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0)
        let payload: [UInt8] = [42, 10]
        let count = payload.withUnsafeBytes { Darwin.write(pair[0], $0.baseAddress, $0.count) }
        close(pair[0])
        let reader = FramedChannels.adopt(input: pair[1], output: pair[1])
        try #require(count == 2)
        #expect(try reader.read(deadline: .now() + 10) == Data([42]))
        #expect(try reader.read(deadline: .now() + 10) == nil)
        do {
            try reader.write(Data([1]), deadline: .now() + 10)
            Issue.record("wrote to a closed peer")
        } catch ChannelError.system(let code) {
            #expect(code == EPIPE)
        }
    }

    @Test func halfCloseStillAllowsReply() throws {
        var pair = [Int32](repeating: -1, count: 2)
        try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0)
        let client = FramedChannels.adopt(input: pair[0], output: pair[0])
        let server = FramedChannels.adopt(input: pair[1], output: pair[1])
        let deadline = DispatchTime.now() + 10
        try client.write(Data([1]), deadline: deadline)
        try client.finishWriting()
        #expect(try server.read(deadline: deadline) == Data([1]))
        #expect(try server.read(deadline: deadline) == nil)
        try server.write(Data([2]), deadline: deadline)
        #expect(try client.read(deadline: deadline) == Data([2]))
    }

    @Test func slowReaderBackpressure() throws {
        // A pipe with no reader draining it cannot hold this frame. A buffered writer that
        // returns success before the kernel accepts the last byte violates backpressure.
        let channel = try Self.makePipe()
        defer { channel.close() }
        let payload = Data(repeating: 1, count: 4 * 1024 * 1024)
        do {
            try channel.write(payload, deadline: .now() + 1)
            Issue.record("the writer accepted a frame larger than an undrained pipe")
        } catch ChannelError.timeout {}
        #expect(try channel.readBytes(deadline: .now() + 5)?.first == 1)

        // A second reader drains a fresh pipe. The writer must resume after each partial write.
        let drained = try Self.makePipe()
        let done = DispatchSemaphore(value: 0)
        let deadline = DispatchTime.now() + 30
        Thread.detachNewThread {
            defer { done.signal() }
            do {
                try drained.write(payload, deadline: deadline)
            } catch {
                drained.close()
            }
        }
        defer {
            drained.close()
            #expect(done.wait(timeout: deadline) == .success)
        }
        let frame = try #require(try drained.read(deadline: deadline))
        #expect(frame.count == payload.count)
        #expect(frame == payload)
    }

    #if DEBUG
    @Test func cancelBlockedPipe() async throws {
        try await Self.cancelOne()
        let before = Self.openCount()
        for _ in 0..<100 { try await Self.cancelOne() }
        if ProcessInfo.processInfo.environment["HUBIPC_ISOLATED"] == "1" {
            let after = Self.openCount()
            print("Open descriptors before and after 100 cancelled reads: \(before), \(after)")
            #expect(after == before)
        }
    }

    private static func cancelOne() async throws {
        var pair = [Int32](repeating: -1, count: 2)
        try #require(pipe(&pair) == 0)
        let probe = fcntl(pair[0], F_DUPFD_CLOEXEC, 0)
        try #require(probe >= 0)
        defer { close(probe) }
        try await Self.cancel(FramedChannels.pipe(input: pair[0], output: pair[1], framing: .cdpPipe))
        // The I/O thread may still hold the last reference as it returns from resume().
        let ended = await withCheckedContinuation { continuation in
            Thread.detachNewThread {
                var item = pollfd(fd: probe, events: Int16(POLLIN), revents: 0)
                var byte: UInt8 = 0
                let eof = poll(&item, 1, 5000) == 1 && Darwin.read(probe, &byte, 1) == 0
                continuation.resume(returning: eof)
            }
        }
        try #require(ended)
    }

    private static func cancel(_ channel: FrameChannel) async throws {
        defer { channel.close() }
        let watchdog = DispatchWorkItem { [weak channel] in
            try? channel?.writeBytes(Data([0]), deadline: .now() + 1)
        }
        defer { watchdog.cancel() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 5, execute: watchdog)
        let reader = Task { try await channel.nextFrame(deadline: .now() + 15) }
        let began = await withCheckedContinuation { continuation in
            Thread.detachNewThread {
                continuation.resume(returning: channel.firstRead.wait(timeout: .now() + 10) == .success)
            }
        }
        try #require(began)
        let clock = ContinuousClock()
        let start = clock.now
        reader.cancel()
        await #expect(throws: CancellationError.self) { try await reader.value }
        try #require(clock.now - start < .seconds(1))
    }
    #endif

    private static func openCount() -> Int {
        (0..<getdtablesize()).count { fcntl($0, F_GETFD) >= 0 }
    }

    @Test func thousandConnections() throws {
        let path = "/tmp/\(UUID().uuidString).sock"
        defer { unlink(path + ".lock") }
        let server = try FramedChannels.listen(unixDomainSocketPath: path) { connection in
            _ = try? connection.read(deadline: .now() + 10)
        }
        defer { server.close() }
        func cycle() throws {
            let client = try FramedChannels.connect(unixDomainSocketPath: path)
            let flags = fcntl(client.input, F_GETFD)
            try #require(flags >= 0 && flags & FD_CLOEXEC != 0)
            try client.write(Data([1]), deadline: .now() + 10)
            try #require(try client.read(deadline: .now() + 10) == nil)
        }
        try cycle()
        let before = Self.openCount()
        for _ in 0..<1000 { try cycle() }
        // The stage hook runs this case alone so other suites cannot open or close descriptors.
        if ProcessInfo.processInfo.environment["HUBIPC_ISOLATED"] == "1" {
            let after = Self.openCount()
            print("Open descriptors before and after 1000 connections: \(before), \(after)")
            #expect(after == before)
        }
    }
}
