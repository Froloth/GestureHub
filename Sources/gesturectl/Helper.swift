import AppKit
import GestureKit
import HubCore
import HubIPC
import HubMCP

enum Helper {
    static func run() throws {
        let binary = try ClientImage.executable()
        let host = binary.deletingLastPathComponent().appendingPathComponent("GestureHub")
        guard let parent = NSRunningApplication(processIdentifier: getppid()),
              parent.executableURL?.resolvingSymlinksInPath().path == host.path,
              parent.bundleIdentifier == "dev.gesturehub.GestureHub" ||
                parent.bundleIdentifier == "dev.gesturehub.GestureHub.dev" else { throw ChannelError.refused }
        signal(SIGPIPE, SIG_IGN)
        let channel = FramedChannels.adopt(input: STDIN_FILENO, output: STDOUT_FILENO)
        guard let data = try channel.read(deadline: .now() + 10) else { throw ChannelError.ended }
        let session = try JSONDecoder().decode(HelperSession.self, from: data)
        guard session.pid > 0 else { throw ChannelError.refused }
        let client = ClientConnection(id: session.connection, pid: session.pid, identity: session.hello.identity)
        let server = GestureMCPServer(hub: nil, owner: session.hello.owner, list: session.hello.list, connection: client)
        server.recordsPresence = false
        server.borrowedToken = session.token
        let queue = DispatchQueue(label: "gesturectl.helper", qos: .userInitiated)
        Thread.detachNewThread {
            defer {
                server.closeConnection()
                exit(0)
            }
            do {
                while let frame = try channel.read(), frame != Data("end".utf8) {
                    if let work = try server.prepareFrame(frame) {
                        queue.async {
                            let reply = DeviceController.$sendingHinge.withValue({ duration in
                                try channel.write(HelperMovement.starting(duration), deadline: .now() + 1)
                            }, operation: work)
                            if let response = reply {
                                do { try channel.write(response, deadline: .now() + 30) }
                                catch { channel.close() }
                            }
                        }
                    }
                }
            } catch { return }
        }
        dispatchMain()
    }
}
