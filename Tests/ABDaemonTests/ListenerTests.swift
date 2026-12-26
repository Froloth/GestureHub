import Darwin
import Foundation
import HubIPC
import Testing

struct ListenerTests {
    /// The first peer vanishes before sending anything. Only that connection may end.
    @Test func aConnectionThatFailsAsItIsAcceptedLeavesTheListenerOpen() throws {
        let path = "/tmp/\(UUID().uuidString).sock"
        defer { unlink(path + ".lock") }
        let server = try FramedChannels.listen(unixDomainSocketPath: path) { channel in
            guard let bytes = try? channel.read(deadline: .now() + 10) else {
                return
            }
            try? channel.write(bytes, deadline: .now() + 10)
        }
        defer { server.close() }
        try FramedChannels.connect(unixDomainSocketPath: path).close()
        let client = try FramedChannels.connect(unixDomainSocketPath: path)
        try client.write(Data([42]), deadline: .now() + 10)
        #expect(try client.read(deadline: .now() + 10) == Data([42]))
    }
}
