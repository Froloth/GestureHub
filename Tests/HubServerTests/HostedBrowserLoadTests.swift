import ABCore
@testable import ABDaemon
import Darwin
import Foundation
import HubIPC
import HubMCP
@testable import HubServer
@testable import MacControl
import Synchronization
import Testing

/// Run only in a watchdog child with its own strict cooperative pool. No other
/// timing work shares this hold. A normal test run must never starve its runner.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["GESTUREHUB_BROWSER_LOAD"] == "1"))
struct HostedBrowserLoadTests {
    private func footprint() throws -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size)
        let code = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { data in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), data, &count)
            }
        }
        try #require(code == KERN_SUCCESS)
        return info.phys_footprint
    }

    @Test func slowReader() async throws {
        var pair: [Int32] = [-1, -1]
        try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0)
        var limit: Int32 = 8192
        try #require(setsockopt(pair[0], SOL_SOCKET, SO_SNDBUF, &limit, 4) == 0)
        let output = FramedChannels.adopt(input: pair[0], output: pair[0])
        let input = FramedChannels.adopt(input: pair[1], output: pair[1])
        defer { output.close(); input.close() }
        let hub = SessionEventHub(session: .default)
        let watch = await hub.subscribe(SessionEventFilter(), replay: false)
        let writer = Task.detached {
            for await event in watch.events {
                try await output.sendFrame(Array(try JSONEncoder().encode(event)))
            }
            output.close()
        }
        let baseline = try footprint()
        var peak = baseline
        for mib in 1...256 {
            for index in 0..<16 {
                var event = SessionEvent(.navigated, session: .default, tab: .first)
                event.url = String(repeating: "a", count: 65_520) + String(format: "%016d", mib * 16 + index)
                hub.post(event)
            }
            await hub.settle()
            if mib == 1 { try await Task.sleep(for: .milliseconds(150)) }
            let bytes = try footprint()
            peak = max(peak, bytes)
            if [1, 128, 256].contains(mib) {
                print("LOAD offeredMiB=\(mib) base=\(baseline) footprint=\(bytes) peak=\(peak)")
            }
        }
        let lost = await hub.droppedCount(of: watch.id)
        await hub.unsubscribe(watch.id)
        var read = 0
        while try await input.nextFrame() != nil { read += 1 }
        try await writer.value
        print("LOAD drained=\(read) dropped=\(lost) footprint=\(try footprint()) peak=\(peak)")
        #expect(read == SessionEventLimits.subscriberBuffer + 1)
        #expect(lost + read == 4096)
    }

    @Test func cooperativePool() async throws {
        try await onIOThread {
            try exercise(stalled: false)
            try exercise(stalled: true)
        }
    }

    private func exercise(stalled: Bool) throws {
        let root = MacListenerTests.root
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let pending = DispatchSemaphore(value: 0)
        let host = try JoinedFixture(mac: MacHost {
            let config = MacListenerTests().config
            let engine = MacEngine(run: { request, _ in
                ["id": request["id"] ?? 0, "result": ["fixture": true]]
            }, ask: { _, _, call in
                pending.signal()
                let deadline = Date(timeIntervalSinceNow: 12)
                while !call.isCancelled(), Date() < deadline { usleep(2_000) }
                throw CocoaError(.userCancelled)
            })
            return try HostedMac(config, engine: engine)
        })
        let link = try host.peer()
        defer { link.close() }
        try link.write(Data("""
        {"method":"tools/call","id":9,"params":{"name":"browser","arguments":{"engine":"extension","action":"tabs"}}}
        """.utf8))
        try #require(pending.wait(timeout: .now() + 5) == .success)
        let other = try host.peer()
        defer { other.close() }
        let barrier = PoolBarrier()
        defer { barrier.release() }
        if stalled { try barrier.fill() }
        try progress(host, link, other, stalled)
        let begin = Date()
        host.listener.shutdown(until: .now() + 5)
        print("LOAD stalled=\(stalled) shutdown=\(Date().timeIntervalSince(begin))")
        if stalled { try barrier.recover() }
    }

    private func progress(_ host: JoinedFixture, _ link: FrameChannel, _ other: FrameChannel,
                          _ stalled: Bool) throws {
        for (tool, args) in [("help", ["query": "browser page"]), ("device", ["action": "sessions"]),
                             ("get_app_state", ["app": "Example"])] {
            let begin = Date()
            let response = try host.call(tool == "get_app_state" ? other : link, args, tool: tool)
            let data = Data(response.utf8)
            let reply = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            let result = try #require(reply["result"] as? [String: Any])
            #expect(result["isError"] as? Bool != true, "\(response.prefix(150))")
            print("LOAD stalled=\(stalled) \(tool)=\(Date().timeIntervalSince(begin))")
        }
        let begin = Date()
        try link.write(Data(#"{"method":"notifications/cancelled","params":{"requestId":9}}"#.utf8))
        let frame = try #require(try link.read(deadline: .now() + 5))
        let answer = try JSONDecoder().decode(HubReply.self, from: frame)
        let message = try #require(try JSONSerialization.jsonObject(with: answer.response) as? [String: Any])
        #expect(message["id"] as? Int == 9)
        print("LOAD stalled=\(stalled) cancellation=\(Date().timeIntervalSince(begin))")
    }
}

/// The watchdog test has one independent I/O thread and parks cooperative tasks
/// only for this experiment. The sentinel must be unable to run until release.
private final class PoolBarrier: Sendable {
    private let gate = DispatchSemaphore(value: 0)
    private let count = Mutex(0)
    private let probe = DispatchSemaphore(value: 0)
    private let width = ProcessInfo.processInfo.activeProcessorCount

    func fill() throws {
        for _ in 0..<width {
            Task.detached { [self] in park() }
        }
        let limit = Date(timeIntervalSinceNow: 1)
        while count.withLock({ $0 }) < width, Date() < limit { usleep(10_000) }
        let entered = count.withLock { $0 }
        print("LOAD cooperative entered=\(entered) offered=\(width)")
        try #require(entered > 0)
        Task.detached { [probe] in probe.signal() }
        try #require(probe.wait(timeout: .now() + 0.25) == .timedOut)
    }

    private func park() {
        count.withLock { $0 += 1 }
        _ = gate.wait(timeout: .now() + 25)
    }

    func release() {
        for _ in 0..<width { gate.signal() }
    }

    func recover() throws {
        let begin = Date()
        try #require(probe.wait(timeout: .now()) == .timedOut)
        release()
        try #require(probe.wait(timeout: .now() + 5) == .success)
        print("LOAD recovery=\(Date().timeIntervalSince(begin))")
    }
}
