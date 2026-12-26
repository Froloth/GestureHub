import Foundation
import HubIPC
@testable import MacControl
import os
import Testing

struct ExtensionPeerTests {
    @Test func keepMacPeerPath() throws {
        var pair = [Int32](repeating: -1, count: 2)
        try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0)
        defer { close(pair[0]); close(pair[1]) }
        let path = try #require(executablePath(of: getpid()))
        let config = hostedConfiguration()
        #expect(extensionRefusal(of: pair[0], host: path, configuration: config) == nil)
        let refusal = extensionRefusal(of: pair[0], host: "other", configuration: config)
        #expect(refusal?.contains("only GestureHub at other may use the extension") == true)
        #expect(refusal?.contains("the reload button of the extension") == true && refusal?.contains("setup") == false)
    }

    /// Two hosts have a socket. The one whose program is gone takes one more client, removes its own socket and ends.
    @Test func aHostWithoutItsProgramGoes() throws {
        let folder = try macTestFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let own = folder.appendingPathComponent("own"), other = folder.appendingPathComponent("other")
        let servers = try [own, other].map { path in
            let server = socket(AF_UNIX, SOCK_STREAM, 0)
            try #require(server >= 0)
            try #require(withAddress(path) { bind(server, $0, $1) } == 0 && listen(server, 4) == 0)
            return server
        }
        defer { servers.forEach { close($0) } }
        // At the start, for the first client and for the second one.
        let paths = OSAllocatedUnfairLock(initialState: ["/app/host", "/app/host", nil])
        let served = DispatchSemaphore(value: 0), ended = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            acceptExtensionClients(servers[0], at: own, path: {
                paths.withLock { $0.isEmpty ? nil : $0.removeFirst() }
            }, serve: { client in
                close(client)
                served.signal()
            })
            ended.signal()
        }
        let first = try #require(connectSocket(own))
        defer { close(first) }
        try #require(served.wait(timeout: .now() + 10) == .success)
        #expect(FileManager.default.fileExists(atPath: own.path))
        let second = try #require(connectSocket(own))
        defer { close(second) }
        try #require(ended.wait(timeout: .now() + 10) == .success)
        #expect(served.wait(timeout: .now()) == .timedOut)
        #expect(!FileManager.default.fileExists(atPath: own.path))
        #expect(FileManager.default.fileExists(atPath: other.path))
    }

    /// After an update of the app the host that Chrome started still runs, and the file at its path is another one.
    @Test func keepHostAfterAnUpdate() throws {
        let folder = try macTestFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let socketPath = folder.appendingPathComponent("s")
        let listener = socket(AF_UNIX, SOCK_STREAM, 0)
        try #require(listener >= 0)
        defer { close(listener) }
        try #require(withAddress(socketPath) { bind(listener, $0, $1) } == 0 && listen(listener, 1) == 0)
        let program = folder.appendingPathComponent("host"), update = folder.appendingPathComponent("update")
        try FileManager.default.copyItem(atPath: "/usr/bin/nc", toPath: program.path)
        try FileManager.default.copyItem(atPath: "/bin/echo", toPath: update.path)
        // A copy of a program of the system runs only with a signature of its own.
        let sign = Process()
        sign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        sign.arguments = ["--force", "--sign", "-", program.path]
        sign.standardError = FileHandle.nullDevice
        try run(sign) { ended in
            try #require(ended.wait(timeout: .now() + 30) == .success)
            ended.signal()
        }
        try #require(sign.terminationStatus == 0)

        let host = Process(), input = Pipe()
        host.executableURL = program
        host.arguments = ["-U", socketPath.path]
        host.standardInput = input
        host.standardOutput = FileHandle.nullDevice
        try run(host) { _ in
            var event = pollfd(fd: listener, events: Int16(POLLIN), revents: 0)
            try #require(poll(&event, 1, 10_000) == 1)
            let client = accept(listener, nil, nil)
            try #require(client >= 0)
            defer { close(client) }
            try #require(rename(update.path, program.path) == 0)
            let path = URL(fileURLWithPath: try #require(executablePath(of: host.processIdentifier)))
            let other = folder.appendingPathComponent("other")
            #expect(throws: (any Error).self) { try FrameChannel.verifiedPeer(of: client, allowing: [path]) }
            for (app, helper, isTaken) in [(path, other, true), (other, path, true), (other, other, false)] {
                let config = MacConfiguration(application: other, resources: other, executable: app, helper: helper,
                                              identifier: "fixture", support: folder)
                let refused = extensionRefusal(of: client, host: "other", configuration: config)
                #expect((refused == nil) == isTaken)
            }
            // `acceptExtensionClients` sees by this that the app is gone. A file in its place kept the path.
            try FileManager.default.removeItem(at: program)
            #expect(executablePath(of: host.processIdentifier) != path.path)
        }
    }

    /// Runs `body` while `child` lives, and ends it. The end of `child` signals the semaphore.
    private func run(_ child: Process, while body: (DispatchSemaphore) throws -> Void) throws {
        let done = DispatchSemaphore(value: 0)
        child.terminationHandler = { _ in done.signal() }
        try child.run()
        defer {
            if child.isRunning { child.terminate() }
            #expect(done.wait(timeout: .now() + 5) == .success)
        }
        try body(done)
    }

    /// The stage's signedSocketPeer hook supplies one signed reference, a copy and a re-signed peer.
    @Test func signedSocketPeerMacControl() throws {
        guard let directory = ProcessInfo.processInfo.environment["HUB_PEER_FIXTURES"] else { return }
        let root = URL(fileURLWithPath: directory)
        let folder = try macTestFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appendingPathComponent("peer.sock")
        let listener = socket(AF_UNIX, SOCK_STREAM, 0)
        try #require(listener >= 0)
        defer { close(listener) }
        try #require(withAddress(path) { bind(listener, $0, $1) } == 0 && listen(listener, 2) == 0)
        for name in ["copy", "other"] {
            let child = Process()
            child.executableURL = root.appendingPathComponent(name)
            child.arguments = [path.path]
            let done = DispatchSemaphore(value: 0)
            child.terminationHandler = { _ in done.signal() }
            try child.run()
            defer {
                if child.isRunning { child.terminate() }
                #expect(done.wait(timeout: .now() + 5) == .success)
            }
            var event = pollfd(fd: listener, events: Int16(POLLIN), revents: 0)
            try #require(poll(&event, 1, 10000) == 1)
            let client = accept(listener, nil, nil)
            try #require(client >= 0)
            defer { close(client) }
            let reference = root.appendingPathComponent("reference")
            for app in [true, false] {
                let config = MacConfiguration(
                    application: root, resources: root, executable: app ? reference : folder,
                    helper: app ? folder : reference, identifier: "fixture", support: folder
                )
                let refused = extensionRefusal(of: client, host: reference.path, configuration: config)
                #expect((refused == nil) == (name == "copy"))
            }
        }
    }
}
