import Foundation
import HubIPC
package import HubMCP
import Synchronization

/// Opens the window of a session and answers once. The value that it gives ends the window when the command is gone.
package typealias PortalOpener =
    @Sendable (PortalRequest, @escaping @Sendable (PortalAnswer) -> Void) -> @Sendable () -> Void

/// The windows of the app, for the connections of the browser area. Empty until the app has them.
final class PortalDesk: Sendable {
    private let value = Mutex<PortalOpener?>(nil)

    var opener: PortalOpener? {
        get { value.withLock { $0 } }
        set { value.withLock { $0 = newValue } }
    }
}

extension HubListener {
    package func openPortals(_ opener: @escaping PortalOpener) { browser.portal.opener = opener }
}

extension BrowserConnection {
    /// Serves a connection of `browserctl portal`. False for every other one: MCP relays, the remote bridge and the
    /// other commands say no `portal` in their hello, and then the message is an unknown request.
    func servePortal(_ frame: Data) throws -> Bool {
        guard hello.browser?.portal == true, let request = PortalRequest(frame), let open = service.portal.opener else {
            return false
        }
        let end = open(request) { [channel] answer in
            if let reply = try? answer.frame() { try? channel.write(reply, deadline: .now() + 1) }
            channel.close()
        }
        // The command is gone, or the area stops: the window does not outlive either.
        defer { end() }
        // One more message means that the command wants to leave. It still waits for the answer.
        while try channel.read() != nil { end() }
        return true
    }
}
