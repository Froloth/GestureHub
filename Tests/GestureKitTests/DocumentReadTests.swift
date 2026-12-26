import Foundation
import GestureCore
import SimulatorCoordination
import Testing
@testable import GestureAutomationServer
@testable import SimulatorEngine

/// A document that a call names is read once, by the process that runs the call, and not for a call that is cancelled.
@Suite(.watchdog) struct DocumentReadTests {
    /// The helper of a device: a server of its own that has borrowed the lease.
    private final class OtherProcess: DeviceHelper, @unchecked Sendable {
        let server: GestureMCPServer

        init(_ server: GestureMCPServer) { self.server = server }

        func execute(_ request: Data, cancellation: Data, cancelled: @Sendable () -> Bool) throws -> Data {
            guard let work = try server.prepareFrame(request), let reply = work() else { throw CocoaError(.fileReadUnknown) }
            return reply
        }

        func end(force: Bool) { server.closeConnection() }
    }

    private static let good = try? JSONEncoder().encode(Scenario(name: "Demo", steps: [.init(.wait(0.01))]))

    /// A named pipe whose writer waits for the first reader, writes everything once, and goes.
    private static func pipe(in folder: URL, _ content: Data) throws -> String {
        let path = folder.appendingPathComponent("pipe-\(UUID().uuidString)").path
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try #require(mkfifo(path, 0o600) == 0)
        Thread.detachNewThread {
            for _ in 0..<20_000 {
                let writer = open(path, O_WRONLY | O_NONBLOCK)
                guard writer < 0 else {
                    _ = content.withUnsafeBytes { write(writer, $0.baseAddress, $0.count) }
                    close(writer)
                    return
                }
                usleep(1000)
            }
        }
        return path
    }

    /// F2: the server that has a helper leaves the file to it. A wrong file touches no device and no lease.
    @Test(arguments: [true, false]) func hosted(_ isRight: Bool) throws {
        let store = connectionStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let server = connectionServer(store)
        defer { server.closeConnection() }
        nonisolated(unsafe) var opened = 0
        server.makeHelper = { [connection = server.connection] token in
            let worker = GestureMCPServer(hub: nil, owner: "same", list: .simulator, store: store, connection: connection) { id in
                opened += 1
                return connectionController(id)
            }
            worker.recordsPresence = false
            worker.borrowedToken = token
            return OtherProcess(worker)
        }
        let token = try #require(connectionAcquire(server, "SIM-A"))
        let before = try #require(store.lease(token: token)).expiresAt
        let content = isRight ? try #require(Self.good) : Data(#"{"name":"Demo","typo":1,"steps":[]}"#.utf8)
        let path = try Self.pipe(in: store.directory, content)
        let reply = connectionCall(server, ["action": "scenario", "token": token, "path": path], tool: "app")
        let text = GestureMCPServer.compactJSON(reply)
        #expect(reply["isError"] as? Bool != isRight, "\(text)")
        #expect(text.contains("typo") != isRight, "\(text)")
        #expect(opened == (isRight ? 1 : 0))
        if !isRight { #expect(store.lease(token: token)?.expiresAt == before) }
    }

    /// F8: spaces inside the text count too. The error comes before the device is opened or its lease grows.
    @Test func largeTextInTheCall() throws {
        let store = connectionStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        nonisolated(unsafe) var opened = 0
        let server = GestureMCPServer(hub: nil, owner: "large", list: .simulator, store: store, controllerFactory: { id in
            opened += 1
            return connectionController(id)
        })
        defer { server.closeConnection() }
        let token = try #require(connectionAcquire(server, "SIM-A"))
        let before = try #require(store.lease(token: token)).expiresAt
        let spaces = String(repeating: " ", count: SensorReplayTimeline.byteLimit)
        let timeline = "{" + spaces + #""version":1,"events":[{"offsetMs":0,"motion":{"steps":1}}]}"#
        let reply = connectionCall(server, ["action": "sensor_replay", "token": token, "bundle_id": "a.b", "timeline": timeline], tool: "app")
        let text = GestureMCPServer.compactJSON(reply)
        #expect(reply["isError"] as? Bool == true && text.contains("timeline: "), "\(text.prefix(300))")
        #expect(opened == 0)
        #expect(store.lease(token: token)?.expiresAt == before)
    }

    private static func cancel(_ server: GestureMCPServer, _ id: Int) {
        _ = server.handleRequest(["method": "notifications/cancelled", "params": ["requestId": id]])
    }

    /// F4: the content of the pipe stays for the next caller.
    @Test func cancelledBefore() throws {
        let store = connectionStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let server = connectionServer(store)
        defer { server.closeConnection() }
        let token = try #require(connectionAcquire(server, "SIM-A")), content = try #require(Self.good)
        let pipe = Pipe()
        try pipe.fileHandleForWriting.write(contentsOf: content)
        try pipe.fileHandleForWriting.close()
        let arguments = ["action": "scenario", "token": token, "path": "/dev/fd/\(pipe.fileHandleForReading.fileDescriptor)"]
        let call: [String: Any] = ["id": 7, "method": "tools/call", "params": ["name": "app", "arguments": arguments]]
        let work = try #require(try server.prepareFrame(GestureMCPServer.encode(call)))
        Self.cancel(server, 7)
        #expect(work().map { String(decoding: $0, as: UTF8.self) }?.contains(#""isError":true"#) == true)
        #expect(try pipe.fileHandleForReading.readToEnd() == content)
    }

    /// F4: a pipe that sends nothing holds a cancelled call for a moment, not for 30 seconds.
    @Test func cancelledWhileItWaits() throws {
        let store = connectionStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let server = connectionServer(store)
        defer { server.closeConnection() }
        let token = try #require(connectionAcquire(server, "SIM-A"))
        let path = store.directory.appendingPathComponent("silent").path
        try #require(mkfifo(path, 0o600) == 0)
        let done = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            let reply = connectionCall(server, ["action": "scenario", "token": token, "path": path], tool: "app", id: 8)
            #expect(reply["isError"] as? Bool == true)
            done.signal()
        }
        // A writer can open the pipe only when the call reads it.
        var writer = Int32(-1)
        for _ in 0..<20_000 where writer < 0 {
            writer = open(path, O_WRONLY | O_NONBLOCK)
            if writer < 0 { usleep(1000) }
        }
        try #require(writer >= 0)
        defer { close(writer) }
        Self.cancel(server, 8)
        #expect(done.wait(timeout: .now() + 15) == .success)
    }
}
