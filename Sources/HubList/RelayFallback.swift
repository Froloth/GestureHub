package import Foundation
package import HubCatalog
package import HubMCP

/// Owned by the serial stdio worker. Only a verified Welcome supplies version evidence.
package final class RelayFallback {
    private var running: Versions?
    private var nextProbe: TimeInterval = 0
    private var local: LiveState?

    package init() {}

    package func observed(_ version: Versions?) { running = version }

    package func began(at time: TimeInterval) {
        nextProbe = time + 5
        local = nil
    }

    package func canReturn(_ host: some HostServices, hello: Hello, simulator: Bool,
                           blocked: @autoclosure () -> LiveState?) -> Bool {
        guard !simulator || host.now >= nextProbe else { return false }
        nextProbe = host.now + 5
        local = blocked()
        // Recheck even during an allowance. No marker moves while local work owns the simulator.
        let ready = host.supportsHandoff(hello)
        return ready && local == nil
    }

    package func state(_ host: some HostServices, client: Versions, failure: (any Error)? = nil) -> LiveState {
        if let local { return local }
        if let running, running.older(than: client) {
            return .unavailable(reason: "GestureHub \(running.app) is running, older than this program (\(client.app))",
                                cure: "Ask the person to quit it and open it again.")
        }
        if host.requiresHost {
            return .unavailable(reason: "No compatible GestureHub in the selected state folder",
                                cure: "Open this GestureHub with the same state folder.")
        }
        if host.copies().contains(where: { $0.path != host.path && host.alive($0) }) {
            return .unavailable(reason: "Another GestureHub is open", cure: "Quit it and open " + host.path + ".")
        }
        return .unavailable(reason: failure?.localizedDescription ?? "No compatible GestureHub is connected",
                            cure: "Open " + host.path + " and try again.")
    }
}
