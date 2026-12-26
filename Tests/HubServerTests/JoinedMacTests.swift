import Foundation
import HubCatalog
import HubIPC
import HubMCP
@testable import HubServer
@testable import MacControl
import Synchronization
import Testing

private final class ReaderProbe: Sendable {
    let opening = DispatchSemaphore(value: 0)
    let proceed = DispatchSemaphore(value: 0)
    let ended = DispatchSemaphore(value: 0)
    let delivered = DispatchSemaphore(value: 0)
    let sessions = Mutex(0)
    let questions = Mutex(0)
    struct Close: Sendable { let call: @Sendable () -> Void }
    let retire = Mutex<Close?>(nil)
    let messages = Mutex<[Data]>([])
    let peer: FrameChannel
    let channel: FrameChannel
    let calls: JoinedCalls

    init() throws {
        var pair = [Int32](repeating: 0, count: 2)
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0 else { throw ChannelError.system(errno) }
        channel = FramedChannels.adopt(input: pair[0], output: pair[0])
        peer = FramedChannels.adopt(input: pair[1], output: pair[1])
        calls = JoinedCalls(channel)
    }

    deinit { channel.close(); peer.close() }

    func make() -> JoinedMac {
        JoinedMac(calls: calls) { [self] closed, _ in
            sessions.withLock { $0 += 1 }
            opening.signal()
            try #require(proceed.wait(timeout: .now() + 3) == .success)
            retire.withLock { $0 = Close(call: closed) }
            let approved = Mutex<Set<String>>([])
            return MacReader(receive: { [self] frame in
                messages.withLock { $0.append(frame) }
                delivered.signal()
            }, end: { [ended] in ended.signal() }, sessionID: UUID().uuidString, approve: { [self] _, id, _ in
                if approved.withLock({ $0.insert(id).inserted }) { questions.withLock { $0 += 1 } }
            }, live: { _ in .available })
        }
    }
}

struct JoinedMacTests {
    @Test func cancelledDuringOpenNeverReachesTheReader() throws {
        let probe = try ReaderProbe()
        let mac = probe.make()
        defer { mac.close() }
        mac.submit(Data([1]), id: 1)
        try #require(probe.opening.wait(timeout: .now() + 2) == .success)
        let ticket = try #require(probe.calls.cancel(1))
        mac.cancel(Data([2]), ticket: ticket)
        mac.submit(Data([3]), id: 3)
        probe.proceed.signal()
        try #require(probe.delivered.wait(timeout: .now() + 2) == .success)
        #expect(probe.messages.withLock { $0 } == [Data([3])])
        #expect(probe.sessions.withLock { $0 } == 1)
        let data = try #require(try probe.peer.read(deadline: .now() + 2))
        let response = try JSONDecoder().decode(HubReply.self, from: data).response
        #expect(response.contains(Data("-32800".utf8)))
    }

    @Test func closingWhileOpeningDiscardsTheReader() throws {
        let probe = try ReaderProbe()
        let mac = probe.make()
        mac.submit(Data([1]), id: 1)
        try #require(probe.opening.wait(timeout: .now() + 2) == .success)
        mac.close()
        probe.proceed.signal()
        #expect(probe.ended.wait(timeout: .now() + 2) == .success)
        #expect(probe.messages.withLock { $0.isEmpty })
    }

    @Test func twoFirstUsersAndConsentAfterRetirement() throws {
        let probe = try ReaderProbe()
        let mac = probe.make()
        defer { mac.close() }
        let group = DispatchGroup()
        for _ in 0..<2 {
            group.enter()
            Thread.detachNewThread {
                defer { group.leave() }
                do {
                    try mac.acquire().reader.approve("Fixture", "test.app") { false }
                } catch { Issue.record(error) }
            }
        }
        try #require(probe.opening.wait(timeout: .now() + 2) == .success)
        probe.proceed.signal()
        try #require(group.wait(timeout: .now() + 2) == .success)
        #expect(probe.sessions.withLock { $0 } == 1)
        #expect(probe.questions.withLock { $0 } == 1)
        let closed = try #require(probe.retire.withLock { $0 })
        closed.call()
        closed.call()
        #expect(probe.ended.wait(timeout: .now() + 1) == .success)
        #expect(probe.ended.wait(timeout: .now()) == .timedOut)
        probe.proceed.signal()
        try mac.acquire().reader.approve("Fixture", "test.app") { false }
        #expect(probe.questions.withLock { $0 } == 2)
    }
}
