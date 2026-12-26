import AppKit
import Foundation
import HubCore
import HubIPC
import HubMCP
import HubServer
import Synchronization
import Testing

private final class FakeArea: HubArea {
    let started = DispatchSemaphore(value: 0)
    let cancelled = DispatchSemaphore(value: 0)
    let closed = DispatchSemaphore(value: 0)
    let shutdownCalled = DispatchSemaphore(value: 0)

    let closeFinished = DispatchSemaphore(value: 0)
    let blockClose: Bool

    let shutdownDelay: TimeInterval

    init(blockClose: Bool = false, shutdownDelay: TimeInterval = 0) {
        self.blockClose = blockClose
        self.shutdownDelay = shutdownDelay
    }

    func accepts(tool: String, action _: String?) -> Bool { tool == "wait" }

    func prepare(_ frame: Data) -> (@Sendable () -> HubReply?)? {
        if String(data: frame, encoding: .utf8)?.contains("cancelled") == true {
            cancelled.signal()
            return nil
        }
        return { [self] in
            started.signal()
            guard cancelled.wait(timeout: .now() + 15) == .success else { return nil }
            return HubReply(frame)
        }
    }

    func close() {
        closed.signal()
        if blockClose { _ = cancelled.wait(timeout: .now() + 15) }
        closeFinished.signal()
    }

    func shutdown(until _: DispatchTime) {
        cancelled.signal()
        if shutdownDelay > 0 { Thread.sleep(forTimeInterval: shutdownDelay) }
        shutdownCalled.signal()
    }
}

@Test func readerSurvivesBlockedArea() throws {
    let path = "/tmp/\(UUID().uuidString).sock"
    defer { unlink(path + ".lock") }
    let area = FakeArea()
    let versions = Versions(app: "3")
    let verify: @Sendable (FrameChannel) -> Int32 = { _ in getpid() }
    let listener = try HubListener(path: path, versions: versions, verify: verify) { _, client in
        #expect(client.pid == getpid())
        return [area]
    }
    defer { listener.close() }
    let channel = try FramedChannels.connect(unixDomainSocketPath: path)
    let hello = Hello(versions: versions, owner: "test")
    try channel.write(JSONEncoder().encode(hello), deadline: .now() + 10)
    let frame = try #require(try channel.read(deadline: .now() + 10))
    #expect(try JSONDecoder().decode(Welcome.self, from: frame).versions == versions)
    #expect(listener.needsDrain)
    let call = Data(#"{"method":"tools/call","id":1,"params":{"name":"wait"}}"#.utf8)
    try channel.write(call, deadline: .now() + 10)
    #expect(area.started.wait(timeout: .now() + 10) == .success)
    #expect(listener.needsDrain && !listener.hasMacSessions)
    try channel.write(Data(#"{"method":"notifications/cancelled"}"#.utf8), deadline: .now() + 10)
    let answer = try #require(try channel.read(deadline: .now() + 10))
    #expect(try JSONDecoder().decode(HubReply.self, from: answer).response == call)
    channel.close()
    #expect(area.closed.wait(timeout: .now() + 10) == .success)
}

@Test func shutdownCancelsAllBlockedAreas() throws {
    let path = "/tmp/\(UUID().uuidString).sock"
    defer { unlink(path + ".lock") }
    let area = FakeArea()
    let versions = Versions(app: "3")
    let verify: @Sendable (FrameChannel) -> Int32 = { _ in getpid() }
    let listener = try HubListener(path: path, versions: versions, verify: verify) { _, _ in [area] }
    defer { listener.close() }
    let channels = try (0..<2).map { _ in try FramedChannels.connect(unixDomainSocketPath: path) }
    defer { channels.forEach { $0.close() } }
    for channel in channels {
        let hello = Hello(versions: versions, owner: "test")
        try channel.write(JSONEncoder().encode(hello), deadline: .now() + 10)
        _ = try #require(try channel.read(deadline: .now() + 10))
        try channel.write(Data(#"{"method":"tools/call","id":1,"params":{"name":"wait"}}"#.utf8), deadline: .now() + 10)
        try #require(area.started.wait(timeout: .now() + 10) == .success)
    }
    listener.shutdown()
    for channel in channels {
        #expect(area.shutdownCalled.wait(timeout: .now()) == .success)
        #expect(try channel.read(deadline: .now() + 10) == nil)
    }
    #expect(area.closed.wait(timeout: .now()) == .timedOut)
}

@Test func shutdownDrainsAlreadyClosingAreas() throws {
    let path = "/tmp/\(UUID().uuidString).sock"
    defer { unlink(path + ".lock") }
    let area = FakeArea(blockClose: true)
    defer { area.cancelled.signal() }
    let versions = Versions(app: "3")
    let verify: @Sendable (FrameChannel) -> Int32 = { _ in getpid() }
    let listener = try HubListener(path: path, versions: versions, verify: verify) { _, _ in [area] }
    defer { listener.close() }
    let channel = try FramedChannels.connect(unixDomainSocketPath: path)
    let hello = Hello(versions: versions, owner: "test")
    try channel.write(JSONEncoder().encode(hello), deadline: .now() + 10)
    _ = try #require(try channel.read(deadline: .now() + 10))
    channel.close()
    try #require(area.closed.wait(timeout: .now() + 10) == .success)
    #expect(listener.needsDrain)
    listener.shutdown()
    #expect(area.shutdownCalled.wait(timeout: .now()) == .success)
    #expect(area.closeFinished.wait(timeout: .now()) == .success)
}

@Test @MainActor func idleSimulatorDrains() throws {
    let path = "/tmp/\(UUID().uuidString).sock"
    defer { unlink(path + ".lock") }
    let area = FakeArea(shutdownDelay: 0.2)
    let versions = Versions(app: "3")
    let listener = try HubListener(path: path, versions: versions, verify: { _ in getpid() },
                                   factory: { _, _ in [area] })
    defer { listener.close() }
    #expect(!listener.needsDrain)
    let channel = try FramedChannels.connect(unixDomainSocketPath: path)
    try channel.write(JSONEncoder().encode(Hello(versions: versions, owner: "test")), deadline: .now() + 10)
    _ = try #require(try channel.read(deadline: .now() + 10))
    let replied = Mutex(false)
    let quit = HubTermination()
    let result = quit.request(listener) {
        #expect(area.shutdownCalled.wait(timeout: .now()) == .success)
        replied.withLock { $0 = true }
        CFRunLoopStop(CFRunLoopGetMain())
    }
    try #require(result == .terminateLater)
    let deadline = Date().addingTimeInterval(6)
    let timer = Timer(timeInterval: 7, repeats: false) { _ in }
    RunLoop.main.add(timer, forMode: .modalPanel)
    defer { timer.invalidate() }
    while !replied.withLock({ $0 }) && Date() < deadline {
        _ = RunLoop.main.run(mode: .modalPanel, before: deadline)
    }
    #expect(replied.withLock { $0 })
}
