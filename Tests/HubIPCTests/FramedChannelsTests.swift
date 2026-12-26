import Darwin
import Foundation
import HubIPC
import Testing

@Test func socketAPI() throws {
    let path = "/tmp/\(UUID().uuidString).sock"
    defer { unlink(path + ".lock") }
    let rejected = DispatchSemaphore(value: 0)
    let listener = try FramedChannels.listen(unixDomainSocketPath: path) { channel in
        do {
            _ = try channel.verifiedPeer(executable: URL(fileURLWithPath: "/bin/ls"), identifier: "com.apple.ls")
        } catch {
            rejected.signal()
        }
        if let frame = try? channel.read(deadline: .now() + 10) {
            try? channel.write(frame, deadline: .now() + 10)
        }
    }
    defer { listener.close() }
    var info = stat()
    #expect(lstat(path, &info) == 0)
    #expect(info.st_mode & 0o777 == 0o600)
    #expect(throws: ChannelError.self) {
        try FramedChannels.listen(unixDomainSocketPath: path) { _ in }
    }
    let client = try FramedChannels.connect(unixDomainSocketPath: path)
    try client.write(Data("ping".utf8), deadline: .now() + 10)
    #expect(try client.read(deadline: .now() + 10) == Data("ping".utf8))
    #expect(rejected.wait(timeout: .now() + 10) == .success)
    #expect(try client.read(deadline: .now() + 10) == nil)
}

@Test func adoptedPipe() throws {
    var pair = [Int32](repeating: -1, count: 2)
    try #require(pipe(&pair) == 0)
    let channel = FramedChannels.adopt(input: pair[0], output: pair[1], framing: .ndjson(maxFrameLength: 4))
    try channel.write(Data("1234".utf8), deadline: .now() + 10)
    try channel.write(Data(), deadline: .now() + 10)
    #expect(try channel.read(deadline: .now() + 10) == Data("1234".utf8))
    #expect(try channel.read(deadline: .now() + 10) == Data())
    #expect(throws: ChannelError.self) { try channel.write(Data("12345".utf8), deadline: .now() + 10) }
    #expect(throws: ChannelError.self) { try channel.write(Data([10]), deadline: .now() + 10) }
    channel.close()
    #expect(throws: ChannelError.self) { try channel.read(deadline: .now() + 10) }
}

#if DEBUG
@Test func idleSocketBlocksUntilShutdown() throws {
    var pair = [Int32](repeating: -1, count: 2)
    try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0)
    defer { close(pair[1]) }
    let channel = FramedChannels.adopt(input: pair[0], output: pair[0])
    let done = DispatchSemaphore(value: 0)
    Thread.detachNewThread {
        _ = try? channel.read()
        done.signal()
    }
    defer { channel.close() }
    let deadline = DispatchTime.now() + 10
    while channel.readPollCount == 0 && DispatchTime.now() < deadline { Thread.sleep(forTimeInterval: 0.01) }
    try #require(channel.readPollCount > 0)
    let before = channel.readPollCount
    #expect(done.wait(timeout: .now() + 10) == .timedOut)
    let wakeups = channel.readPollCount - before
    print("Idle server socket poll wakeups over 10 s: \(wakeups)")
    #expect(wakeups == 0)
    channel.close()
    #expect(done.wait(timeout: .now() + 10) == .success)
}
#endif
