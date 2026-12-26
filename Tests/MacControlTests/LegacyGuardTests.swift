import Foundation
@testable import MacControl
import Testing

struct LegacyGuardTests {
    @Test func refuseOldClient() throws {
        let root = try macTestFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let config = hostedConfiguration(root)
        let guardSocket = LegacyDaemonGuard(configuration: config)
        try guardSocket.start()
        defer { guardSocket.stop() }
        var launches = 0
        let result = connectDaemon(hello: ["mac-cu": "hello"], socket: config.socket) { launches += 1 }
        #expect(result == nil && launches == 0)
        let fd = try #require(connectSocket(config.socket))
        defer { close(fd) }
        let reply = try #require(exchange(fd, ["mac-cu": "status"]))
        #expect(reply.str("mac-cu") == "status")
        #expect(reply.str("error")?.contains("GestureHub") == true)
        guardSocket.stop()
        #expect(!FileManager.default.fileExists(atPath: config.socket.path))
    }

    @Test func unsentControlLine() {
        let reply = unsentReply(Data(#"{"mac-cu":"permissions"}"#.utf8))
        #expect(reply?.str("mac-cu") == "permissions" && reply?.str("error") != nil)
        #expect(unsentReply(Data(#"{"method":"ping","id":2}"#.utf8))?.dict("error")?.int("code") == -32000)
        #expect(unsentReply(Data(#"{"method":"notifications/initialized"}"#.utf8)) == nil)
    }

    /// The reply names the command that ends the old daemon. The path is one word of a shell.
    @Test(arguments: [
        ("/opt/old/mac-cu", "`/opt/old/mac-cu --quit-daemon`"),
        ("/A b/it's/mac-cu", #"`'/A b/it'\''s/mac-cu' --quit-daemon`"#),
        (nil, "`mac-cu --quit-daemon` of the old program")
    ]) func theOldDaemonIsNamedWithItsEnd(_ program: String?, _ command: String) {
        let failure = LegacyDaemonGuard.Failure.running(42, program: program)
        #expect(failure.localizedDescription
            == "The old mac-cu daemon (PID 42) is running. Quit it with \(command), then try again.")
    }

    @Test func preserveLiveDaemon() throws { try existingDaemon(phase: "running") }

    @Test func legacyBindRace() throws {
        try existingDaemon(phase: "beforeListen")
        try existingDaemon(phase: "beforeBind")
    }

    private func existingDaemon(phase: String) throws {
        let root = try macTestFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let config = hostedConfiguration(root)
        let listener = socket(AF_UNIX, SOCK_STREAM, 0)
        try #require(listener >= 0)
        defer { close(listener) }
        func bindSocket() throws {
            try #require(withAddress(config.socket) { bind(listener, $0, $1) } == 0)
        }
        if phase != "beforeBind" { try bindSocket() }
        let replied = DispatchSemaphore(value: 0)
        func answer() throws {
            try #require(listen(listener, 1) == 0)
            respond(listener: listener, replied: replied)
        }
        if phase == "running" { try answer() }
        let guardSocket = LegacyDaemonGuard(configuration: config)
        var retries = 0
        let program = executablePath(of: getpid())
        #expect(throws: LegacyDaemonGuard.Failure.running(getpid(), program: program)) {
            try guardSocket.start(retry: {
                retries += 1
                if retries == 2 { try answer() }
            }, beforeBind: {
                if phase == "beforeBind" { try bindSocket(); try answer() }
            }, settle: {})
        }
        #expect(retries == (phase == "beforeListen" ? 2 : 0))
        #expect(replied.wait(timeout: .now() + 10) == .success)
        #expect(FileManager.default.fileExists(atPath: config.socket.path))
    }

    private func respond(listener: Int32, replied: DispatchSemaphore) {
        Thread.detachNewThread {
            var event = pollfd(fd: listener, events: Int16(POLLIN), revents: 0)
            guard poll(&event, 1, 10000) > 0 else { return }
            let client = accept(listener, nil, nil)
            guard client >= 0 else { return }
            defer { close(client) }
            var timeout = timeval(tv_sec: 3, tv_usec: 0)
            setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
            var on: Int32 = 1
            setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
            readLines(client) { data in
                if parseJSONDict(data)?.str("mac-cu") == "status", writeLine(client, ["mac-cu": "status"]) {
                    replied.signal()
                }
                return false
            }
        }
    }

    @Test func keepReplacementSocket() throws {
        let root = try macTestFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let config = hostedConfiguration(root)
        for duringStart in [true, false] {
            let guardSocket = LegacyDaemonGuard(configuration: config)
            let other = socket(AF_UNIX, SOCK_STREAM, 0)
            defer { close(other); unlink(config.socket.path) }
            func replace() throws {
                try FileManager.default.moveItem(at: config.socket, to: root.appendingPathComponent(UUID().uuidString))
                try #require(withAddress(config.socket) { bind(other, $0, $1) } == 0)
            }
            if duringStart {
                #expect(throws: LegacyDaemonGuard.Failure.replaced) { try guardSocket.start(settle: replace) }
            } else {
                try guardSocket.start {}
                try replace()
                guardSocket.stop()
            }
            #expect(FileManager.default.fileExists(atPath: config.socket.path))
        }
    }
}
