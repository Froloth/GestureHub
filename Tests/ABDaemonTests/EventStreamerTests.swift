import ABCore
import ABProtocol
import Darwin
import Foundation
import Testing

@testable import ABDaemon
@testable import HubIPC

struct EventStreamerTests {
    private static func pair() throws -> (FrameChannel, FrameChannel) {
        var descriptors = [Int32](repeating: -1, count: 2)
        try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &descriptors) == 0)
        var size: Int32 = 4096
        let length = socklen_t(MemoryLayout<Int32>.size)
        let result = setsockopt(descriptors[0], SOL_SOCKET, SO_SNDBUF, &size, length)
        let framing = Framing.ndjson(maxFrameLength: WireLimits.maxFrameLength)
        let server = FramedChannels.adopt(input: descriptors[0], output: descriptors[0], framing: framing)
        let client = FramedChannels.adopt(input: descriptors[1], output: descriptors[1], framing: framing)
        try #require(result == 0)
        return (server, client)
    }

    /// Fire the timer only after the first frame is in flight. Leave the bytes in the socket.
    private static func waitForBytes(_ client: FrameChannel) async throws {
        let readable = await withCheckedContinuation { continuation in
            Thread.detachNewThread {
                var item = pollfd(fd: client.input, events: Int16(POLLIN), revents: 0)
                continuation.resume(returning: poll(&item, 1, 10000) == 1)
            }
        }
        try #require(readable)
    }

    @Test func timeoutDrainsCurrentFrameAndReportsDrops() async throws {
        let (server, client) = try Self.pair()
        defer { client.close() }
        let hub = SessionEventHub(session: .default)
        let subscription = await hub.subscribe(SessionEventFilter(), replay: false)
        hub.post(SessionEvent(.sessionOpened, session: .default))
        var large = SessionEvent(.navigated, session: .default)
        large.url = String(repeating: "a", count: 512 * 1024)
        hub.post(large)
        for _ in 1..<SessionEventLimits.subscriberBuffer { hub.post(SessionEvent(.tabOpened, session: .default)) }
        await hub.settle()
        let plan = EventStreamPlan(hub: hub, subscription: subscription, timeout: .seconds(30))
        let (timeout, signal) = AsyncStream<Void>.makeStream()
        let writer = Task {
            await EventStreamer.run(plan, outbound: server, sleep: { _ in
                try await Self.waitForBytes(client)
            }, didTimeOut: { signal.finish() })
        }
        defer { writer.cancel() }
        try await withDeadline(.seconds(20), clock: ContinuousClock(), what: "timeout signal") {
            for await _ in timeout {}
        }
        let deadline = DispatchTime.now() + 15
        let frame = try #require(try await client.nextFrame(deadline: deadline))
        #expect(try RPCCodec.decodeEventFrame(frame).event?.seq == 2)
        let last = try #require(try await client.nextFrame(deadline: deadline))
        let end = try RPCCodec.decodeEventFrame(last).end
        #expect(end == EventStreamEnd(reason: .timeout, delivered: 1, dropped: 1))
        await writer.value
    }

    @Test func oversizedEventClosesStream() async throws {
        let (server, client) = try Self.pair()
        let hub = SessionEventHub(session: .default)
        let subscription = await hub.subscribe(SessionEventFilter(), replay: false)
        var event = SessionEvent(.navigated, session: .default)
        event.url = "data:," + String(repeating: "x", count: WireLimits.maxFrameLength)
        hub.post(event)
        let plan = EventStreamPlan(hub: hub, subscription: subscription)
        let writer = Task { await EventStreamer.run(plan, outbound: server) }
        defer { writer.cancel() }
        let frame = try await client.nextFrame(deadline: .now() + 20)
        #expect(frame == nil)
        await writer.value
    }
}

extension EventStreamerTests {
    /// Run in isolation because the high-water mark belongs to the whole process.
    @Test func unreadEventStreamMemory() async throws {
        guard ProcessInfo.processInfo.environment["HUB_STREAM_MEASURE"] == "1" else { return }
        func peak() -> Int {
            var usage = rusage()
            _ = getrusage(RUSAGE_SELF, &usage)
            return Int(usage.ru_maxrss)
        }
        let (server, client) = try Self.pair()
        defer { client.close() }
        let hub = SessionEventHub(session: .default)
        let subscription = await hub.subscribe(SessionEventFilter(), replay: false)
        let plan = EventStreamPlan(hub: hub, subscription: subscription)
        let writer = Task { await EventStreamer.run(plan, outbound: server) }
        defer { writer.cancel() }
        let payload = String(repeating: "a", count: 32 * 1024)
        var event = SessionEvent(.navigated, session: .default)
        event.url = payload
        hub.post(event)
        try await Self.waitForBytes(client)
        var samples = [peak()]
        for batch in 0..<2 {
            for index in 0..<4096 {
                event.url = "data:,\(batch)-\(index)-" + payload
                hub.post(event)
                if index.isMultiple(of: 16) { await hub.settle() }
            }
            await hub.settle()
            samples.append(peak())
        }
        let dropped = await hub.droppedCount(of: subscription.id)
        print("Unread event stream: peak RSS bytes before and after each 128 MiB batch \(samples), dropped \(dropped)")
        #expect(dropped == 8192 - SessionEventLimits.subscriberBuffer)
        #expect(samples[0] > 0 && samples[2] - samples[1] < 64 * 1024 * 1024)
        // A read shutdown at the peer need not make a saturated Darwin socket writable.
        writer.cancel()
        server.close()
        client.close()
        await writer.value
        await hub.close()
    }
}
